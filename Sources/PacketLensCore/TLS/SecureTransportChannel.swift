import Darwin
import Foundation
import Security

public enum TLSFailure: Error, LocalizedError, Equatable {
    case contextCreation
    case handshake(OSStatus)
    case read(OSStatus)
    case write(OSStatus)
    case trust(String)
    case configuration(String)

    public var errorDescription: String? {
        switch self {
        case .contextCreation:
            return "无法创建 TLS 上下文"
        case .handshake(let status):
            return "TLS 握手失败（\(status)）"
        case .read(let status):
            return "TLS 读取失败（\(status)）"
        case .write(let status):
            return "TLS 写入失败（\(status)）"
        case .trust(let message):
            return "上游 TLS 证书校验失败：\(message)"
        case .configuration(let message):
            return "TLS 配置失败：\(message)"
        }
    }
}

private final class TLSSocketBox {
    let fd: Int32

    init(_ fd: Int32) {
        self.fd = fd
    }
}

private func packetLensSSLReadCallback(
    _ connection: SSLConnectionRef,
    _ data: UnsafeMutableRawPointer,
    _ dataLength: UnsafeMutablePointer<Int>
) -> OSStatus {
    let box = Unmanaged<TLSSocketBox>.fromOpaque(connection).takeUnretainedValue()
    let count = Darwin.recv(box.fd, data, dataLength.pointee, 0)
    if count > 0 {
        dataLength.pointee = count
        return errSecSuccess
    }
    dataLength.pointee = 0
    if count == 0 {
        return errSSLClosedGraceful
    }
    if errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK {
        return errSSLWouldBlock
    }
    return errSecIO
}

private func packetLensSSLWriteCallback(
    _ connection: SSLConnectionRef,
    _ data: UnsafeRawPointer,
    _ dataLength: UnsafeMutablePointer<Int>
) -> OSStatus {
    let box = Unmanaged<TLSSocketBox>.fromOpaque(connection).takeUnretainedValue()
    while true {
        let count = Darwin.send(box.fd, data, dataLength.pointee, 0)
        if count > 0 {
            dataLength.pointee = count
            return errSecSuccess
        }
        if count < 0, errno == EINTR {
            continue
        }
        dataLength.pointee = 0
        if errno == EAGAIN || errno == EWOULDBLOCK {
            return errSSLWouldBlock
        }
        if errno == EPIPE || errno == ECONNRESET {
            return errSSLClosedAbort
        }
        return errSecIO
    }
}

final class SecureTransportChannel: ByteStream {
    let fileDescriptor: Int32
    private let boxPointer: UnsafeMutableRawPointer
    private var context: SSLContext?
    private let lock = NSLock()
    private var closed = false

    private init(fd: Int32, context: SSLContext, boxPointer: UnsafeMutableRawPointer) {
        fileDescriptor = fd
        self.context = context
        self.boxPointer = boxPointer
    }

    deinit {
        close()
    }

    static func accept(
        fd: Int32,
        identity: SecIdentity,
        timeout: TimeInterval
    ) throws -> SecureTransportChannel {
        SocketSupport.configureTimeouts(fd: fd, receive: timeout, send: timeout)
        let prepared = try makeContext(fd: fd, side: .serverSide)
        var failed = true
        defer {
            if failed {
                cleanup(fd: fd, context: prepared.context, pointer: prepared.pointer)
            }
        }

        let certificateStatus = SSLSetCertificate(prepared.context, [identity] as CFArray)
        guard certificateStatus == errSecSuccess else {
            throw TLSFailure.configuration("设置站点证书失败（\(certificateStatus)）")
        }

        let handshakeStatus = SSLHandshake(prepared.context)
        if handshakeStatus == errSecSuccess {
            failed = false
            return SecureTransportChannel(fd: fd, context: prepared.context, boxPointer: prepared.pointer)
        }
        if handshakeStatus == errSSLWouldBlock {
            throw SocketFailure.timeout("客户端 TLS 握手")
        }
        throw TLSFailure.handshake(handshakeStatus)
    }

    static func connect(
        fd: Int32,
        host: String,
        timeout: TimeInterval,
        additionalTrustedCertificates: [SecCertificate]? = nil
    ) throws -> SecureTransportChannel {
        SocketSupport.configureTimeouts(fd: fd, receive: timeout, send: timeout)
        let prepared = try makeContext(fd: fd, side: .clientSide)
        var failed = true
        defer {
            if failed {
                cleanup(fd: fd, context: prepared.context, pointer: prepared.pointer)
            }
        }

        let hostBytes = Array(host.utf8)
        let domainStatus = SSLSetPeerDomainName(prepared.context, host, hostBytes.count)
        guard domainStatus == errSecSuccess else {
            throw TLSFailure.configuration("设置上游 SNI 失败（\(domainStatus)）")
        }
        let optionStatus = SSLSetSessionOption(prepared.context, .breakOnServerAuth, true)
        guard optionStatus == errSecSuccess else {
            throw TLSFailure.configuration("设置证书校验阶段失败（\(optionStatus)）")
        }

        var handshakeStatus = SSLHandshake(prepared.context)
        if handshakeStatus == errSSLPeerAuthCompleted {
            var trust: SecTrust?
            let copyStatus = SSLCopyPeerTrust(prepared.context, &trust)
            guard copyStatus == errSecSuccess, let trust else {
                throw TLSFailure.trust("无法读取服务器证书链（\(copyStatus)）")
            }
            if let additionalTrustedCertificates, !additionalTrustedCertificates.isEmpty {
                SecTrustSetAnchorCertificates(trust, additionalTrustedCertificates as CFArray)
                SecTrustSetAnchorCertificatesOnly(trust, true)
            }
            var trustError: CFError?
            if !SecTrustEvaluateWithError(trust, &trustError) {
                let detail = (trustError as Error?)?.localizedDescription ?? "系统不信任该服务器证书"
                throw TLSFailure.trust(detail)
            }
            handshakeStatus = SSLHandshake(prepared.context)
        }

        if handshakeStatus == errSecSuccess {
            failed = false
            return SecureTransportChannel(fd: fd, context: prepared.context, boxPointer: prepared.pointer)
        }
        if handshakeStatus == errSSLWouldBlock {
            throw SocketFailure.timeout("上游 TLS 握手")
        }
        throw TLSFailure.handshake(handshakeStatus)
    }

    func read(maxLength: Int = 65_536) throws -> Data? {
        guard let context else { return nil }
        var buffer = [UInt8](repeating: 0, count: max(1, maxLength))
        var processed = 0
        let status = SSLRead(context, &buffer, buffer.count, &processed)
        if processed > 0 {
            return Data(buffer.prefix(processed))
        }
        if status == errSecSuccess {
            return Data()
        }
        if status == errSSLClosedGraceful || status == errSSLClosedNoNotify {
            return nil
        }
        if status == errSSLWouldBlock {
            throw SocketFailure.timeout("TLS 读取")
        }
        if status == errSSLClosedAbort {
            throw SocketFailure.connectionClosed("TLS 连接")
        }
        throw TLSFailure.read(status)
    }

    func readAvailable(maxLength: Int = 65_536) throws -> StreamReadResult {
        guard let context else { return .eof }
        var buffer = [UInt8](repeating: 0, count: max(1, maxLength))
        var processed = 0
        let status = SSLRead(context, &buffer, buffer.count, &processed)
        if processed > 0 {
            return .data(Data(buffer.prefix(processed)))
        }
        if status == errSecSuccess || status == errSSLWouldBlock {
            return .wouldBlock
        }
        if status == errSSLClosedGraceful || status == errSSLClosedNoNotify {
            return .eof
        }
        if status == errSSLClosedAbort {
            throw SocketFailure.connectionClosed("TLS 连接")
        }
        throw TLSFailure.read(status)
    }

    func write(_ data: Data) throws {
        guard !data.isEmpty else { return }
        guard let context else {
            throw SocketFailure.connectionClosed("TLS 写入")
        }
        var offset = 0
        while offset < data.count {
            var processed = 0
            let status = data.withUnsafeBytes { rawBuffer -> OSStatus in
                guard let base = rawBuffer.baseAddress else { return errSecParam }
                return SSLWrite(context, base.advanced(by: offset), data.count - offset, &processed)
            }
            if processed > 0 {
                offset += processed
            }
            if offset >= data.count {
                return
            }
            if status == errSecSuccess, processed > 0 {
                continue
            }
            if status == errSSLWouldBlock {
                throw SocketFailure.timeout("TLS 写入")
            }
            if status == errSSLClosedGraceful || status == errSSLClosedNoNotify || status == errSSLClosedAbort {
                throw SocketFailure.connectionClosed("TLS 写入")
            }
            throw TLSFailure.write(status)
        }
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
        let contextToClose = context
        context = nil
        lock.unlock()

        if let contextToClose {
            _ = SSLClose(contextToClose)
        }
        Unmanaged<TLSSocketBox>.fromOpaque(boxPointer).release()
        Darwin.close(fileDescriptor)
    }

    private static func makeContext(
        fd: Int32,
        side: SSLProtocolSide
    ) throws -> (context: SSLContext, pointer: UnsafeMutableRawPointer) {
        guard let context = SSLCreateContext(nil, side, .streamType) else {
            throw TLSFailure.contextCreation
        }
        return try makeContext(fd: fd, context: context)
    }

    private static func makeContext(
        fd: Int32,
        context: SSLContext
    ) throws -> (context: SSLContext, pointer: UnsafeMutableRawPointer) {
        let box = TLSSocketBox(fd)
        let pointer = Unmanaged.passRetained(box).toOpaque()
        let ioStatus = SSLSetIOFuncs(context, packetLensSSLReadCallback, packetLensSSLWriteCallback)
        guard ioStatus == errSecSuccess else {
            Unmanaged<TLSSocketBox>.fromOpaque(pointer).release()
            throw TLSFailure.configuration("设置 TLS IO 回调失败（\(ioStatus)）")
        }
        let connectionStatus = SSLSetConnection(context, pointer)
        guard connectionStatus == errSecSuccess else {
            Unmanaged<TLSSocketBox>.fromOpaque(pointer).release()
            throw TLSFailure.configuration("设置 TLS Socket 失败（\(connectionStatus)）")
        }
        if let tls12 = SSLProtocol(rawValue: 8) {
            _ = SSLSetProtocolVersionMin(context, tls12)
        }
        return (context, pointer)
    }

    private static func cleanup(fd: Int32, context: SSLContext, pointer: UnsafeMutableRawPointer) {
        _ = SSLClose(context)
        Unmanaged<TLSSocketBox>.fromOpaque(pointer).release()
        Darwin.close(fd)
    }
}
