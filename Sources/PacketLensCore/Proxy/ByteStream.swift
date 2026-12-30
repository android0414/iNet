import Darwin
import Foundation

public protocol ByteStream: AnyObject {
    var fileDescriptor: Int32 { get }
    func read(maxLength: Int) throws -> Data?
    func write(_ data: Data) throws
    func shutdown()
    func close()
}

extension ByteStream {
    /// Checks whether a pooled (idle) connection is still usable before reusing it.
    /// Returns false when the peer has already closed the connection or the socket is
    /// in an error state (for example an idle keep-alive timeout hit while a request was
    /// paused at a breakpoint). This uses a non-consuming `poll`, so any response data
    /// already waiting is left untouched in the socket buffer.
    func isUsableForReuse() -> Bool {
        var descriptor = pollfd(fd: fileDescriptor, events: Int16(POLLIN), revents: 0)
        let result = Darwin.poll(&descriptor, 1, 0)
        if result < 0 {
            return errno == EINTR
        }
        if result == 0 {
            return true
        }
        let revents = descriptor.revents
        if revents & Int16(POLLHUP | POLLERR | POLLNVAL) != 0 {
            return false
        }
        if revents & Int16(POLLIN) != 0 {
            // The peer either sent data we did not expect (cannot safely reuse a pooled
            // connection with unsolicited bytes) or closed the connection (EOF => POLLIN).
            return false
        }
        return true
    }

    /// True when the peer has already closed this connection (EOF / reset / hangup).
    /// Used to detect that a client gave up while a request was paused at a breakpoint,
    /// so we do not try to write a response into a dead socket (Broken pipe).
    func isPeerClosed() -> Bool {
        var descriptor = pollfd(fd: fileDescriptor, events: Int16(POLLIN), revents: 0)
        let result = Darwin.poll(&descriptor, 1, 0)
        if result <= 0 {
            return false
        }
        let revents = descriptor.revents
        if revents & Int16(POLLHUP | POLLERR | POLLNVAL) != 0 {
            return true
        }
        if revents & Int16(POLLIN) != 0 {
            // Peek without consuming: a zero-byte read means the peer closed (EOF); any
            // readable bytes mean the connection is still alive.
            var byte: UInt8 = 0
            let peeked = Darwin.recv(fileDescriptor, &byte, 1, MSG_PEEK)
            if peeked == 0 {
                return true
            }
            if peeked < 0 {
                return errno == ECONNRESET || errno == ENOTCONN
            }
            return false
        }
        return false
    }
}

enum StreamReadResult {
    case data(Data)
    case wouldBlock
    case eof
}

extension ByteStream {
    func readAvailable(maxLength: Int = 65_536) throws -> StreamReadResult {
        guard let data = try read(maxLength: maxLength) else {
            return .eof
        }
        return data.isEmpty ? .wouldBlock : .data(data)
    }
}

final class RawSocketStream: ByteStream {
    let fileDescriptor: Int32
    private let lock = NSLock()
    private var closed = false

    init(fd: Int32) {
        fileDescriptor = fd
    }

    deinit {
        close()
    }

    func read(maxLength: Int = 65_536) throws -> Data? {
        try SocketSupport.receiveChunk(fd: fileDescriptor, maxLength: maxLength)
    }

    func readAvailable(maxLength: Int = 65_536) throws -> StreamReadResult {
        var buffer = [UInt8](repeating: 0, count: max(1, maxLength))
        while true {
            let count = buffer.withUnsafeMutableBytes { rawBuffer -> Int in
                guard let base = rawBuffer.baseAddress else { return 0 }
                return Darwin.recv(fileDescriptor, base, rawBuffer.count, 0)
            }
            if count > 0 {
                return .data(Data(buffer.prefix(count)))
            }
            if count == 0 {
                return .eof
            }
            if errno == EINTR {
                continue
            }
            if errno == EAGAIN || errno == EWOULDBLOCK {
                return .wouldBlock
            }
            throw SocketFailure.posix(operation: "recv", code: errno)
        }
    }

    func write(_ data: Data) throws {
        try SocketSupport.sendAll(fd: fileDescriptor, data: data)
    }

    func shutdown() {
        SocketSupport.shutdown(fd: fileDescriptor)
    }

    func close() {
        lock.lock()
        guard !closed else {
            lock.unlock()
            return
        }
        closed = true
        lock.unlock()
        Darwin.close(fileDescriptor)
    }

    /// Transfers ownership of the underlying descriptor without closing it.
    func detachFileDescriptor() -> Int32? {
        lock.lock()
        if closed {
            lock.unlock()
            return nil
        }
        closed = true
        lock.unlock()
        return fileDescriptor
    }
}

final class HTTPStreamReader {
    private let stream: ByteStream
    private let headerLimit: Int
    private var buffered = Data()

    init(stream: ByteStream, headerLimit: Int = 64 * 1024) {
        self.stream = stream
        self.headerLimit = headerLimit
    }

    var bufferedByteCount: Int { buffered.count }

    func hasBufferedData() -> Bool {
        !buffered.isEmpty
    }

    func takeBufferedData() -> Data {
        let data = buffered
        buffered = Data()
        return data
    }

    func readSome(maxLength: Int = 65_536) throws -> Data? {
        if !buffered.isEmpty {
            let count = min(maxLength, buffered.count)
            let chunk = Data(buffered.prefix(count))
            buffered.removeFirst(count)
            return chunk
        }
        return try stream.read(maxLength: maxLength)
    }

    /// Reads one CRLF terminated line and consumes the delimiter.
    func readLine(maxLength: Int = 16 * 1024) throws -> Data? {
        let terminator = Data([13, 10])
        while true {
            if let range = buffered.range(of: terminator) {
                let offset = buffered.distance(from: buffered.startIndex, to: range.lowerBound)
                guard offset <= maxLength else { throw SocketFailure.headerTooLarge(maxLength) }
                let line = Data(buffered.prefix(offset))
                let consume = buffered.distance(from: buffered.startIndex, to: range.upperBound)
                buffered.removeFirst(consume)
                return line
            }
            guard buffered.count <= maxLength else { throw SocketFailure.headerTooLarge(maxLength) }
            guard let chunk = try stream.read(maxLength: 65_536) else {
                if buffered.isEmpty { return nil }
                throw SocketFailure.connectionClosed("读取行")
            }
            buffered.append(chunk)
        }
    }

    /// Returns nil when the peer closes cleanly before sending any bytes.
    func readHTTPHead() throws -> Data? {
        let terminator = HTTPMessageParser.crlfcrlf
        while true {
            if let range = buffered.range(of: terminator) {
                let headLength = buffered.distance(from: buffered.startIndex, to: range.lowerBound)
                guard headLength <= headerLimit else { throw SocketFailure.headerTooLarge(headerLimit) }
                let consume = buffered.distance(from: buffered.startIndex, to: range.upperBound)
                let head = Data(buffered.prefix(headLength))
                buffered.removeFirst(consume)
                return head
            }
            guard buffered.count <= headerLimit else { throw SocketFailure.headerTooLarge(headerLimit) }
            guard let chunk = try stream.read(maxLength: 65_536) else {
                if buffered.isEmpty { return nil }
                throw SocketFailure.connectionClosed("读取 HTTP 头")
            }
            buffered.append(chunk)
        }
    }

    func readExact(_ count: Int, maxBytes: Int) throws -> Data {
        guard count >= 0, count <= maxBytes else { throw SocketFailure.bodyTooLarge(maxBytes) }
        var output = Data()
        output.reserveCapacity(min(count, 65_536))
        while output.count < count {
            let remaining = count - output.count
            guard let chunk = try readSome(maxLength: min(remaining, 65_536)) else {
                throw SocketFailure.connectionClosed("读取正文")
            }
            output.append(chunk)
            guard output.count <= maxBytes else { throw SocketFailure.bodyTooLarge(maxBytes) }
        }
        return output
    }

    /// Reads and decodes a complete chunked body while preserving the raw chunk framing.
    func readChunkedBody(maxBytes: Int) throws -> (raw: Data, decoded: Data) {
        var raw = Data()
        var decoded = Data()
        while true {
            guard let sizeLine = try readLine() else {
                throw SocketFailure.connectionClosed("读取分块头")
            }
            raw.append(sizeLine)
            raw.append(contentsOf: [13, 10])
            guard raw.count <= maxBytes else { throw SocketFailure.bodyTooLarge(maxBytes) }

            let sizeText = String(decoding: sizeLine, as: UTF8.self)
                .split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)
                .first
                .map(String.init) ?? ""
            guard let size = Int(sizeText.trimmingCharacters(in: .whitespaces), radix: 16), size >= 0 else {
                throw HTTPParseError.invalidChunkedBody
            }
            if size == 0 {
                while true {
                    guard let trailer = try readLine() else { return (raw, decoded) }
                    raw.append(trailer)
                    raw.append(contentsOf: [13, 10])
                    guard raw.count <= maxBytes else { throw SocketFailure.bodyTooLarge(maxBytes) }
                    if trailer.isEmpty { return (raw, decoded) }
                }
            }

            guard raw.count + size + 2 <= maxBytes else { throw SocketFailure.bodyTooLarge(maxBytes) }
            let chunkPayload = try readExact(size + 2, maxBytes: maxBytes)
            raw.append(chunkPayload)
            guard chunkPayload.count >= 2,
                  chunkPayload[chunkPayload.endIndex - 2] == 13,
                  chunkPayload[chunkPayload.endIndex - 1] == 10 else {
                throw HTTPParseError.invalidChunkedBody
            }
            decoded.append(chunkPayload.prefix(size))
        }
    }

    /// Streams a Content-Length body to an optional writer and returns a bounded capture.
    func streamFixedBody(
        length: Int,
        to destination: ByteStream?,
        captureLimit: Int
    ) throws -> HTTPBody {
        guard length >= 0 else { throw SocketFailure.message("无效的 Content-Length") }
        var remaining = length
        var captured = Data()
        while remaining > 0 {
            guard let chunk = try readSome(maxLength: min(remaining, 65_536)) else {
                throw SocketFailure.connectionClosed("读取定长正文")
            }
            remaining -= chunk.count
            if let destination {
                try destination.write(chunk)
            }
            if captured.count < captureLimit {
                captured.append(chunk.prefix(captureLimit - captured.count))
            }
        }
        return HTTPBody.captured(from: captured, byteCount: length, limit: captureLimit)
    }

    /// Streams a chunked body while preserving chunk framing and decoding a bounded preview.
    func streamChunkedBody(
        to destination: ByteStream?,
        captureLimit: Int
    ) throws -> HTTPBody {
        var decoded = Data()
        var totalDecodedBytes = 0
        while true {
            guard let sizeLine = try readLine() else {
                throw SocketFailure.connectionClosed("读取分块头")
            }
            let framedLine = sizeLine + Data([13, 10])
            if let destination {
                try destination.write(framedLine)
            }

            let sizeText = String(decoding: sizeLine, as: UTF8.self)
                .split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)
                .first
                .map(String.init) ?? ""
            guard let size = Int(sizeText.trimmingCharacters(in: .whitespaces), radix: 16), size >= 0 else {
                throw HTTPParseError.invalidChunkedBody
            }

            if size == 0 {
                while true {
                    guard let trailer = try readLine() else { return HTTPBody.captured(from: decoded, byteCount: totalDecodedBytes, limit: captureLimit) }
                    let framedTrailer = trailer + Data([13, 10])
                    if let destination {
                        try destination.write(framedTrailer)
                    }
                    if trailer.isEmpty {
                        return HTTPBody.captured(from: decoded, byteCount: totalDecodedBytes, limit: captureLimit)
                    }
                }
            }

            totalDecodedBytes += size
            var remaining = size
            while remaining > 0 {
                guard let chunk = try readSome(maxLength: min(remaining, 65_536)) else {
                    throw SocketFailure.connectionClosed("读取分块正文")
                }
                remaining -= chunk.count
                if let destination {
                    try destination.write(chunk)
                }
                if decoded.count < captureLimit {
                    decoded.append(chunk.prefix(captureLimit - decoded.count))
                }
            }
            let ending = try readExact(2, maxBytes: 2)
            guard ending.count == 2, ending[0] == 13, ending[1] == 10 else {
                throw HTTPParseError.invalidChunkedBody
            }
            if let destination {
                try destination.write(ending)
            }
        }
    }

    /// Buffers a close-delimited body up to a limit; used by breakpoints before forwarding to the client.
    func readUntilEOF(maxBytes: Int) throws -> Data {
        var output = Data()
        while let chunk = try readSome(maxLength: 65_536) {
            output.append(chunk)
            guard output.count <= maxBytes else { throw SocketFailure.bodyTooLarge(maxBytes) }
        }
        return output
    }

    /// Streams a close-delimited body until EOF.
    func streamUntilEOF(to destination: ByteStream?, captureLimit: Int) throws -> HTTPBody {
        var captured = Data()
        var total = 0
        while let chunk = try readSome(maxLength: 65_536) {
            total += chunk.count
            if let destination {
                try destination.write(chunk)
            }
            if captured.count < captureLimit {
                captured.append(chunk.prefix(captureLimit - captured.count))
            }
        }
        return HTTPBody.captured(from: captured, byteCount: total, limit: captureLimit)
    }
}
