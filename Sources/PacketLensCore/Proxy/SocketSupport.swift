import Darwin
import Foundation

public enum SocketFailure: Error, LocalizedError, Equatable {
    case posix(operation: String, code: Int32)
    case timeout(String)
    case connectionClosed(String)
    case headerTooLarge(Int)
    case bodyTooLarge(Int)
    case invalidHost(String)
    case message(String)

    public var errorDescription: String? {
        switch self {
        case .posix(let operation, let code):
            let text = String(cString: strerror(code))
            return "\(operation) 失败：\(text)（\(code)）"
        case .timeout(let operation):
            return "\(operation) 超时"
        case .connectionClosed(let operation):
            return "\(operation) 时连接已关闭"
        case .headerTooLarge(let limit):
            return "HTTP 头超过 \(limit) 字节限制"
        case .bodyTooLarge(let limit):
            return "请求体超过 \(limit) 字节限制"
        case .invalidHost(let host):
            return "无法绑定监听地址：\(host)"
        case .message(let message):
            return message
        }
    }
}

enum SocketSupport {
    static func makeListenSocket(host: String, port: UInt16) throws -> (fd: Int32, port: UInt16) {
        let resolvedHost = (host == "localhost" || host.isEmpty) ? "127.0.0.1" : host
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw SocketFailure.posix(operation: "socket", code: errno)
        }

        var reuse: Int32 = 1
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.stride)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        guard Darwin.inet_pton(AF_INET, resolvedHost, &address.sin_addr) == 1 else {
            Darwin.close(fd)
            throw SocketFailure.invalidHost(resolvedHost)
        }

        let bindResult = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                Darwin.bind(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_in>.stride))
            }
        }
        guard bindResult == 0 else {
            let code = errno
            Darwin.close(fd)
            throw SocketFailure.posix(operation: "bind \(resolvedHost):\(port)", code: code)
        }

        guard Darwin.listen(fd, 128) == 0 else {
            let code = errno
            Darwin.close(fd)
            throw SocketFailure.posix(operation: "listen", code: code)
        }

        var boundAddress = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.stride)
        let nameResult = withUnsafeMutablePointer(to: &boundAddress) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                Darwin.getsockname(fd, sockaddrPointer, &length)
            }
        }
        guard nameResult == 0 else {
            let code = errno
            Darwin.close(fd)
            throw SocketFailure.posix(operation: "getsockname", code: code)
        }

        setNonBlocking(fd: fd, enabled: true)
        setNoSigPipe(fd: fd)
        return (fd, UInt16(bigEndian: boundAddress.sin_port))
    }

    static func connect(host: String, port: UInt16, timeout: TimeInterval) throws -> Int32 {
        try connectWithPeerInfo(host: host, port: port, timeout: timeout).fd
    }

    static func connectWithPeerInfo(
        host: String,
        port: UInt16,
        timeout: TimeInterval
    ) throws -> (fd: Int32, remoteAddress: String?) {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        hints.ai_protocol = IPPROTO_TCP

        var result: UnsafeMutablePointer<addrinfo>?
        let lookupStatus = Darwin.getaddrinfo(host, String(port), &hints, &result)
        guard lookupStatus == 0, let first = result else {
            throw SocketFailure.posix(operation: "解析 \(host)", code: lookupStatus)
        }
        defer { Darwin.freeaddrinfo(first) }

        var candidates: [ConnectCandidate] = []
        var current: UnsafeMutablePointer<addrinfo>? = first
        while let info = current {
            let pointer = info.pointee
            if let address = pointer.ai_addr, pointer.ai_addrlen > 0 {
                let bytes = Array(
                    UnsafeRawBufferPointer(start: address, count: Int(pointer.ai_addrlen))
                )
                candidates.append(
                    ConnectCandidate(
                        family: pointer.ai_family,
                        socketType: pointer.ai_socktype,
                        proto: pointer.ai_protocol,
                        addressBytes: bytes
                    )
                )
            }
            current = pointer.ai_next
        }
        guard !candidates.isEmpty else {
            throw SocketFailure.posix(operation: "解析 \(host)", code: EAI_NONAME)
        }

        let totalTimeout = max(0.05, min(timeout, 120))
        let fallbackDelay: TimeInterval = 0.25
        let deadline = Date().addingTimeInterval(totalTimeout)
        var pending: [Int32] = []
        var nextCandidateIndex = 0
        var nextStartTime = Date()
        var lastError: Int32 = 0
        var timedOut = false

        func launchNextAttempt() -> Int32? {
            while nextCandidateIndex < candidates.count {
                let candidate = candidates[nextCandidateIndex]
                nextCandidateIndex += 1

                let fd = Darwin.socket(candidate.family, candidate.socketType, candidate.proto)
                guard fd >= 0 else {
                    lastError = errno
                    continue
                }
                setNoSigPipe(fd: fd)
                setNonBlocking(fd: fd, enabled: true)

                let connectResult = candidate.addressBytes.withUnsafeBytes { raw -> Int32 in
                    guard let base = raw.baseAddress?.assumingMemoryBound(to: sockaddr.self) else {
                        return -1
                    }
                    return Darwin.connect(fd, base, socklen_t(raw.count))
                }
                if connectResult == 0 {
                    setNonBlocking(fd: fd, enabled: false)
                    return fd
                }

                let code = errno
                if code == EINPROGRESS || code == EINTR {
                    pending.append(fd)
                    nextStartTime = Date().addingTimeInterval(fallbackDelay)
                    return nil
                }
                lastError = code
                Darwin.close(fd)
            }
            return nil
        }

        func closePending() {
            for fd in pending {
                Darwin.close(fd)
            }
            pending.removeAll()
        }

        while true {
            let now = Date()
            if pending.isEmpty && nextCandidateIndex < candidates.count {
                if let fd = launchNextAttempt() {
                    return (fd, peerAddress(fd: fd))
                }
            }
            if pending.isEmpty && nextCandidateIndex >= candidates.count {
                break
            }

            let remaining = deadline.timeIntervalSince(now)
            if remaining <= 0 {
                timedOut = true
                break
            }

            let waitUntilNextStart = nextCandidateIndex < candidates.count
                ? max(0, nextStartTime.timeIntervalSince(now))
                : remaining
            let wait = min(remaining, waitUntilNextStart)
            let pollTimeout = Int32(max(1, min(wait, 1.0) * 1_000))
            var pollDescriptors = pending.map { pollfd(fd: $0, events: Int16(POLLOUT), revents: 0) }
            let pollResult = Darwin.poll(&pollDescriptors, nfds_t(pollDescriptors.count), pollTimeout)

            if pollResult > 0 {
                var surviving: [Int32] = []
                for (index, fd) in pending.enumerated() {
                    if pollDescriptors[index].revents == 0 {
                        surviving.append(fd)
                        continue
                    }
                    var socketError: Int32 = 0
                    var length = socklen_t(MemoryLayout<Int32>.size)
                    let optionResult = Darwin.getsockopt(fd, SOL_SOCKET, SO_ERROR, &socketError, &length)
                    if optionResult == 0, socketError == 0 {
                        for other in pending where other != fd {
                            Darwin.close(other)
                        }
                        pending.removeAll()
                        setNonBlocking(fd: fd, enabled: false)
                        return (fd, peerAddress(fd: fd))
                    }
                    lastError = socketError != 0 ? socketError : (errno != 0 ? errno : ECONNREFUSED)
                    Darwin.close(fd)
                }
                pending = surviving
                if pending.isEmpty && nextCandidateIndex < candidates.count {
                    continue
                }
            } else if pollResult < 0, errno != EINTR {
                lastError = errno
                break
            }

            let currentTime = Date()
            if currentTime >= deadline {
                timedOut = true
                break
            }
            if nextCandidateIndex < candidates.count, currentTime >= nextStartTime {
                if let fd = launchNextAttempt() {
                    closePending()
                    return (fd, peerAddress(fd: fd))
                }
            }
        }

        let hadPendingAtExit = !pending.isEmpty
        closePending()
        if timedOut, hadPendingAtExit {
            throw SocketFailure.timeout("连接 \(host):\(port)")
        }
        if lastError != 0 {
            throw SocketFailure.posix(operation: "连接 \(host):\(port)", code: lastError)
        }
        throw SocketFailure.timeout("连接 \(host):\(port)")
    }

    private struct ConnectCandidate {
        let family: Int32
        let socketType: Int32
        let proto: Int32
        let addressBytes: [UInt8]
    }

    static func peerAddress(fd: Int32) -> String? {
        var storage = sockaddr_storage()
        var length = socklen_t(MemoryLayout<sockaddr_storage>.size)
        let result = withUnsafeMutablePointer(to: &storage) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                Darwin.getpeername(fd, sockaddrPointer, &length)
            }
        }
        guard result == 0 else { return nil }

        var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let nameResult = withUnsafeMutablePointer(to: &storage) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                Darwin.getnameinfo(
                    sockaddrPointer,
                    length,
                    &hostBuffer,
                    socklen_t(hostBuffer.count),
                    nil,
                    0,
                    NI_NUMERICHOST
                )
            }
        }
        guard nameResult == 0 else { return nil }
        let address = String(cString: hostBuffer)
        if address.hasPrefix("::ffff:") {
            return String(address.dropFirst(7))
        }
        return address
    }

    static func peerPort(fd: Int32) -> UInt16? {
        var storage = sockaddr_storage()
        var length = socklen_t(MemoryLayout<sockaddr_storage>.size)
        let result = withUnsafeMutablePointer(to: &storage) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                Darwin.getpeername(fd, sockaddrPointer, &length)
            }
        }
        guard result == 0 else { return nil }
        if storage.ss_family == sa_family_t(AF_INET) {
            return withUnsafeMutablePointer(to: &storage) { pointer in
                pointer.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { address in
                    UInt16(bigEndian: address.pointee.sin_port)
                }
            }
        }
        if storage.ss_family == sa_family_t(AF_INET6) {
            return withUnsafeMutablePointer(to: &storage) { pointer in
                pointer.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { address in
                    UInt16(bigEndian: address.pointee.sin6_port)
                }
            }
        }
        return nil
    }

    static func setNoSigPipe(fd: Int32) {
        var enabled: Int32 = 1
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
    }

    static func setNonBlocking(fd: Int32, enabled: Bool) {
        let flags = Darwin.fcntl(fd, F_GETFL, 0)
        guard flags >= 0 else { return }
        let updated = enabled ? (flags | O_NONBLOCK) : (flags & ~O_NONBLOCK)
        _ = Darwin.fcntl(fd, F_SETFL, updated)
    }

    static func configureTimeouts(fd: Int32, receive: TimeInterval?, send: TimeInterval?) {
        if let receive {
            var value = timevalFrom(receive)
            _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &value, socklen_t(MemoryLayout<timeval>.size))
        }
        if let send {
            var value = timevalFrom(send)
            _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &value, socklen_t(MemoryLayout<timeval>.size))
        }
    }

    static func shutdown(fd: Int32) {
        guard fd >= 0 else { return }
        _ = Darwin.shutdown(fd, SHUT_RDWR)
    }

    static func sendAll(fd: Int32, data: Data) throws {
        guard !data.isEmpty else { return }
        var offset = 0
        while offset < data.count {
            let sent = data.withUnsafeBytes { rawBuffer -> Int in
                guard let base = rawBuffer.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return Darwin.send(fd, base.advanced(by: offset), data.count - offset, 0)
            }

            if sent > 0 {
                offset += sent
                continue
            }
            if sent == 0 {
                throw SocketFailure.connectionClosed("发送数据")
            }
            if errno == EINTR {
                continue
            }
            if errno == EAGAIN || errno == EWOULDBLOCK {
                throw SocketFailure.timeout("发送数据")
            }
            throw SocketFailure.posix(operation: "send", code: errno)
        }
    }

    /// Returns nil only on orderly EOF.
    static func receiveChunk(fd: Int32, maxLength: Int = 65_536) throws -> Data? {
        var buffer = [UInt8](repeating: 0, count: max(1, maxLength))
        while true {
            let count = buffer.withUnsafeMutableBytes { rawBuffer -> Int in
                guard let base = rawBuffer.baseAddress else { return 0 }
                return Darwin.recv(fd, base, rawBuffer.count, 0)
            }

            if count > 0 {
                return Data(buffer.prefix(count))
            }
            if count == 0 {
                return nil
            }
            if errno == EINTR {
                continue
            }
            if errno == EAGAIN || errno == EWOULDBLOCK {
                throw SocketFailure.timeout("读取数据")
            }
            throw SocketFailure.posix(operation: "recv", code: errno)
        }
    }

    static func readHTTPHead(fd: Int32, initial: Data, maxBytes: Int) throws -> (head: Data, remainder: Data) {
        var buffer = initial
        while true {
            if let range = buffer.range(of: HTTPMessageParser.crlfcrlf) {
                let lower = buffer.distance(from: buffer.startIndex, to: range.lowerBound)
                let upper = buffer.distance(from: buffer.startIndex, to: range.upperBound)
                guard lower <= maxBytes else { throw SocketFailure.headerTooLarge(maxBytes) }
                let head = Data(buffer.prefix(lower))
                let remainder = Data(buffer.dropFirst(upper))
                return (head, remainder)
            }
            guard buffer.count <= maxBytes else { throw SocketFailure.headerTooLarge(maxBytes) }
            guard let chunk = try receiveChunk(fd: fd) else {
                throw SocketFailure.connectionClosed("读取请求头")
            }
            buffer.append(chunk)
        }
    }

    static func readExact(fd: Int32, initial: Data, count: Int, maxBytes: Int) throws -> Data {
        guard count >= 0, count <= maxBytes else { throw SocketFailure.bodyTooLarge(maxBytes) }
        var buffer = initial
        while buffer.count < count {
            guard let chunk = try receiveChunk(fd: fd) else {
                throw SocketFailure.connectionClosed("读取请求体")
            }
            buffer.append(chunk)
            guard buffer.count <= maxBytes else { throw SocketFailure.bodyTooLarge(maxBytes) }
        }
        return Data(buffer.prefix(count))
    }

    static func readChunkedBody(fd: Int32, initial: Data, maxBytes: Int) throws -> (raw: Data, decoded: Data) {
        var buffer = initial
        while true {
            if buffer.count > maxBytes { throw SocketFailure.bodyTooLarge(maxBytes) }
            if let decoded = try HTTPMessageParser.decodeChunkedBody(buffer) {
                return (buffer, decoded)
            }
            guard let chunk = try receiveChunk(fd: fd) else {
                throw SocketFailure.connectionClosed("读取分块请求体")
            }
            buffer.append(chunk)
        }
    }

    private static func timevalFrom(_ seconds: TimeInterval) -> timeval {
        let clamped = max(0, seconds)
        let whole = Int(clamped)
        let micros = Int32((clamped - Double(whole)) * 1_000_000)
        return timeval(tv_sec: whole, tv_usec: micros)
    }
}
