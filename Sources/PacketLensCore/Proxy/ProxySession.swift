import Darwin
import Foundation
import Security

private final class UpstreamSession {
    let scheme: String
    let host: String
    let port: UInt16
    let remoteAddress: String?
    let stream: ByteStream
    let reader: HTTPStreamReader
    var isClosed = false

    init(
        scheme: String,
        host: String,
        port: UInt16,
        remoteAddress: String?,
        stream: ByteStream,
        headerLimit: Int
    ) {
        self.scheme = scheme
        self.host = host
        self.port = port
        self.remoteAddress = remoteAddress
        self.stream = stream
        self.reader = HTTPStreamReader(stream: stream, headerLimit: headerLimit)
    }

    func matches(_ target: ResolvedRequestTarget) -> Bool {
        scheme == target.scheme && host == target.host && port == target.port
    }
}

private struct TransactionOutcome {
    let keepClientAlive: Bool
    let upstream: UpstreamSession?
}

final class ProxySession: @unchecked Sendable {
    let id = UUID()

    private let clientFD: Int32
    private let configuration: ProxyConfiguration
    private let nextSequence: @Sendable () -> Int
    private let certificateAuthority: CertificateAuthority?
    private let upstreamTrustAnchors: [SecCertificate]
    private let mappingStore: MappingRuleStore?
    private let mockStore: MockRuleStore?
    private let networkConditionStore: NetworkConditionStore?
    private let breakpointController: BreakpointController?
    private let annotator: any FlowAnnotating
    private let onFlow: @Sendable (CaptureFlow) -> Void
    private let onClose: @Sendable (UUID) -> Void
    private let sessionQueue: DispatchQueue
    private let socketLock = NSLock()
    private var activeStreams: [ObjectIdentifier: ByteStream] = [:]
    private var pendingFDs: Set<Int32> = []
    private var didShutdown = false
    private var clientInfo = ClientProcessInfo.unknown
    private let clientAddress: String?
    private let connectionID = UUID()

    init(
        clientFD: Int32,
        configuration: ProxyConfiguration,
        nextSequence: @escaping @Sendable () -> Int,
        certificateAuthority: CertificateAuthority?,
        upstreamTrustAnchors: [SecCertificate] = [],
        mappingStore: MappingRuleStore? = nil,
        mockStore: MockRuleStore? = nil,
        networkConditionStore: NetworkConditionStore? = nil,
        breakpointController: BreakpointController? = nil,
        annotator: any FlowAnnotating,
        onFlow: @escaping @Sendable (CaptureFlow) -> Void,
        onClose: @escaping @Sendable (UUID) -> Void
    ) {
        self.clientFD = clientFD
        self.configuration = configuration
        self.nextSequence = nextSequence
        self.certificateAuthority = certificateAuthority
        self.upstreamTrustAnchors = upstreamTrustAnchors
        self.mappingStore = mappingStore
        self.mockStore = mockStore
        self.networkConditionStore = networkConditionStore
        self.breakpointController = breakpointController
        self.clientAddress = SocketSupport.peerAddress(fd: clientFD)
        self.annotator = annotator
        self.onFlow = onFlow
        self.onClose = onClose
        self.sessionQueue = DispatchQueue(label: "com.packetlens.session.\(UUID().uuidString)", qos: .userInitiated)
    }

    func start() {
        sessionQueue.async { [weak self] in
            self?.run()
        }
    }

    func shutdown() {
        socketLock.lock()
        guard !didShutdown else {
            socketLock.unlock()
            return
        }
        didShutdown = true
        let streams = Array(activeStreams.values)
        activeStreams.removeAll()
        let pendingDescriptors = pendingFDs
        pendingFDs.removeAll()
        socketLock.unlock()

        for stream in streams {
            stream.shutdown()
        }
        for fd in pendingDescriptors {
            SocketSupport.shutdown(fd: fd)
        }
    }

    private func track(_ stream: ByteStream) {
        socketLock.lock()
        if didShutdown {
            socketLock.unlock()
            stream.shutdown()
            return
        }
        activeStreams[ObjectIdentifier(stream)] = stream
        socketLock.unlock()
    }

    private func untrack(_ stream: ByteStream) {
        socketLock.lock()
        activeStreams.removeValue(forKey: ObjectIdentifier(stream))
        let shouldShutdown = didShutdown
        socketLock.unlock()
        if shouldShutdown {
            stream.shutdown()
        }
    }

    private func closeStream(_ stream: ByteStream) {
        untrack(stream)
        stream.close()
    }

    private func markPendingFD(_ fd: Int32) {
        socketLock.lock()
        if didShutdown {
            socketLock.unlock()
            SocketSupport.shutdown(fd: fd)
        } else {
            pendingFDs.insert(fd)
            socketLock.unlock()
        }
    }

    private func unmarkPendingFD(_ fd: Int32) {
        socketLock.lock()
        pendingFDs.remove(fd)
        socketLock.unlock()
    }

    private func run() {
        clientInfo = ClientProcessResolver.resolve(clientFD: clientFD)
        let rawClient = RawSocketStream(fd: clientFD)
        track(rawClient)
        defer {
            closeStream(rawClient)
            onClose(id)
        }

        let reader = HTTPStreamReader(stream: rawClient, headerLimit: configuration.maxHeaderBytes)
        SocketSupport.configureTimeouts(
            fd: clientFD,
            receive: configuration.keepAliveTimeout,
            send: configuration.upstreamTimeout
        )

        do {
            guard let headData = try reader.readHTTPHead() else { return }
            let head = try HTTPMessageParser.parseRequestHead(headData)
            if head.method.uppercased() == "CONNECT" {
                handleConnect(
                    head: head,
                    headBytes: headData.count,
                    reader: reader,
                    rawClient: rawClient
                )
            } else {
                handlePlainHTTP(
                    initialHead: head,
                    initialHeadBytes: headData.count,
                    reader: reader,
                    clientStream: rawClient
                )
            }
        } catch {
            if let socketFailure = error as? SocketFailure {
                if case .timeout = socketFailure { return }
                if case .connectionClosed = socketFailure { return }
            }
            let message = error.localizedDescription
            try? rawClient.write(simpleResponse(statusCode: 400, reason: "Bad Request", message: message))
            let flow = CaptureFlow(
                sequence: nextSequence(),
                startedAt: Date(),
                kind: .http,
                scheme: "http",
                host: "localhost",
                port: 0,
                method: "INVALID",
                path: "",
                statusCode: 400,
                protocolVersion: nil,
                request: HTTPRequestSnapshot(),
                response: nil,
                errorMessage: message,
                state: .failed,
                clientAppName: clientInfo.name,
                clientPID: clientInfo.pid,
                clientAddress: clientAddress,
                connectionID: connectionID
            )
            emitFinal(flow)
        }
    }

    // MARK: - Plain HTTP

    private func handlePlainHTTP(
        initialHead: ParsedHTTPRequestHead,
        initialHeadBytes: Int,
        reader: HTTPStreamReader,
        clientStream: RawSocketStream
    ) {
        var pendingHead: (ParsedHTTPRequestHead, Int)? = (initialHead, initialHeadBytes)
        var upstream: UpstreamSession?

        while true {
            let head: ParsedHTTPRequestHead
            let headBytes: Int

            if let pending = pendingHead {
                head = pending.0
                headBytes = pending.1
                pendingHead = nil
            } else {
                SocketSupport.configureTimeouts(
                    fd: clientStream.fileDescriptor,
                    receive: configuration.keepAliveTimeout,
                    send: configuration.upstreamTimeout
                )
                do {
                    guard let headData = try reader.readHTTPHead() else { break }
                    head = try HTTPMessageParser.parseRequestHead(headData)
                    headBytes = headData.count
                } catch {
                    if let socketFailure = error as? SocketFailure, case .timeout = socketFailure {
                        break
                    }
                    try? clientStream.write(
                        simpleResponse(statusCode: 400, reason: "Bad Request", message: error.localizedDescription)
                    )
                    break
                }
            }

            let target: ResolvedRequestTarget
            do {
                target = try HTTPMessageParser.resolveRequestTarget(head)
            } catch {
                let message = error.localizedDescription
                try? clientStream.write(simpleResponse(statusCode: 400, reason: "Bad Request", message: message))
                emitUnresolvedError(head: head, headBytes: headBytes, message: message, statusCode: 400)
                break
            }

            guard target.scheme == "http" else {
                let message = "HTTPS 请求应通过 CONNECT 隧道发送"
                try? clientStream.write(simpleResponse(statusCode: 501, reason: "Not Implemented", message: message))
                emitUnresolvedError(head: head, headBytes: headBytes, message: message, statusCode: 501)
                break
            }

            let outcome = performTransaction(
                requestHead: head,
                requestHeadBytes: headBytes,
                target: target,
                clientReader: reader,
                clientStream: clientStream,
                existingUpstream: upstream,
                flowKind: .http,
                makeUpstream: { [self] requestedTarget in
                    try openUpstream(for: requestedTarget)
                }
            )
            upstream = outcome.upstream
            if !outcome.keepClientAlive {
                break
            }
        }

        if let upstream {
            discardUpstream(upstream)
        }
        closeStream(clientStream)
    }

    // MARK: - CONNECT / HTTPS MITM

    private func handleConnect(
        head: ParsedHTTPRequestHead,
        headBytes: Int,
        reader: HTTPStreamReader,
        rawClient: RawSocketStream
    ) {
        let host: String
        let port: UInt16
        do {
            (host, port) = try HTTPMessageParser.splitHostAndPort(head.target, defaultPort: 443)
        } catch {
            let message = error.localizedDescription
            try? rawClient.write(simpleResponse(statusCode: 400, reason: "Bad Request", message: message))
            emitUnresolvedError(head: head, headBytes: headBytes, message: message, statusCode: 400, kind: .tunnel)
            return
        }

        let leftover = reader.takeBufferedData()
        let shouldMITM = certificateAuthority != nil && configuration.shouldInterceptHTTPS(host: host)
        guard shouldMITM, let ca = certificateAuthority else {
            runTunnel(
                host: host,
                port: port,
                head: head,
                headBytes: headBytes,
                rawClient: rawClient,
                initialClientData: leftover,
                fallbackError: nil
            )
            return
        }

        let identity: SecIdentity
        do {
            identity = try ca.identity(for: host)
        } catch {
            runTunnel(
                host: host,
                port: port,
                head: head,
                headBytes: headBytes,
                rawClient: rawClient,
                initialClientData: leftover,
                fallbackError: "未能生成站点证书，已回退为隧道：\(error.localizedDescription)"
            )
            return
        }

        do {
            try rawClient.write(Data("HTTP/1.1 200 Connection Established\r\nProxy-Agent: \(PacketLensMetadata.proxyAgent)\r\n\r\n".utf8))
        } catch {
            return
        }

        guard let detachedClientFD = rawClient.detachFileDescriptor() else {
            return
        }
        untrack(rawClient)
        markPendingFD(detachedClientFD)

        let clientTLS: SecureTransportChannel
        do {
            clientTLS = try SecureTransportChannel.accept(
                fd: detachedClientFD,
                identity: identity,
                timeout: configuration.upstreamTimeout
            )
            unmarkPendingFD(detachedClientFD)
            track(clientTLS)
        } catch {
            unmarkPendingFD(detachedClientFD)
            emitConnectFailure(
                host: host,
                port: port,
                head: head,
                message: "HTTPS 解密握手失败。请安装并信任 PacketLens 根证书；若目标应用启用了证书固定，请把域名加入 SSL 不拦截列表。\(error.localizedDescription)",
                statusCode: nil
            )
            return
        }

        defer { closeStream(clientTLS) }

        SocketSupport.configureTimeouts(
            fd: clientTLS.fileDescriptor,
            receive: configuration.keepAliveTimeout,
            send: configuration.upstreamTimeout
        )
        let clientReader = HTTPStreamReader(stream: clientTLS, headerLimit: configuration.maxHeaderBytes)
        var upstream: UpstreamSession?

        defer {
            if let upstream {
                discardUpstream(upstream)
            }
        }

        while true {
            SocketSupport.configureTimeouts(
                fd: clientTLS.fileDescriptor,
                receive: configuration.keepAliveTimeout,
                send: configuration.upstreamTimeout
            )

            let requestHeadData: Data
            do {
                guard let data = try clientReader.readHTTPHead() else { break }
                requestHeadData = data
            } catch {
                break
            }

            let requestHead: ParsedHTTPRequestHead
            do {
                requestHead = try HTTPMessageParser.parseRequestHead(requestHeadData)
            } catch {
                try? clientTLS.write(
                    simpleResponse(statusCode: 400, reason: "Bad Request", message: error.localizedDescription)
                )
                break
            }

            let target = resolvedMITMTarget(for: requestHead, host: host, port: port)
            let outcome = performTransaction(
                requestHead: requestHead,
                requestHeadBytes: requestHeadData.count,
                target: target,
                clientReader: clientReader,
                clientStream: clientTLS,
                existingUpstream: upstream,
                flowKind: .https,
                makeUpstream: { [self] requestedTarget in
                    try openUpstream(for: requestedTarget)
                }
            )

            upstream = outcome.upstream

            if !outcome.keepClientAlive {
                break
            }
        }
    }

    private func resolvedMITMTarget(
        for head: ParsedHTTPRequestHead,
        host: String,
        port: UInt16
    ) -> ResolvedRequestTarget {
        if head.target.hasPrefix("/") || head.target == "*" {
            return ResolvedRequestTarget(
                scheme: "https",
                host: host,
                port: port,
                originFormPath: head.target.isEmpty ? "/" : head.target
            )
        }
        if let resolved = try? HTTPMessageParser.resolveRequestTarget(head) {
            return ResolvedRequestTarget(
                scheme: "https",
                host: host,
                port: port,
                originFormPath: resolved.originFormPath
            )
        }
        return ResolvedRequestTarget(
            scheme: "https",
            host: host,
            port: port,
            originFormPath: "/"
        )
    }

    private func runTunnel(
        host: String,
        port: UInt16,
        head: ParsedHTTPRequestHead,
        headBytes: Int,
        rawClient: RawSocketStream,
        initialClientData: Data,
        fallbackError: String?
    ) {
        let flowID = UUID()
        let flowSequence = nextSequence()
        let requestStart = Date()
        let request = HTTPRequestSnapshot(protocolVersion: head.version, headers: head.headers)
        let establishedResponse = HTTPResponseSnapshot(
            protocolVersion: "HTTP/1.1",
            headers: [HTTPHeader(name: "Proxy-Agent", value: PacketLensMetadata.proxyAgent)],
            body: HTTPBody(data: Data())
        )

        do {
            let info = try SocketSupport.connectWithPeerInfo(
                host: host,
                port: port,
                timeout: configuration.connectTimeout
            )
            let upstreamStream = RawSocketStream(fd: info.fd)
            track(upstreamStream)
            defer { closeStream(upstreamStream) }
            let throttle = throttleContext(for: host, port: port)
            SocketSupport.configureTimeouts(
                fd: info.fd,
                receive: configuration.tunnelIdleTimeout,
                send: configuration.tunnelIdleTimeout
            )
            SocketSupport.configureTimeouts(
                fd: rawClient.fileDescriptor,
                receive: configuration.tunnelIdleTimeout,
                send: configuration.tunnelIdleTimeout
            )

            try rawClient.write(
                Data("HTTP/1.1 200 Connection Established\r\nProxy-Agent: \(PacketLensMetadata.proxyAgent)\r\n\r\n".utf8)
            )
            if !initialClientData.isEmpty {
                try throttle?.upload.throttle(initialClientData)
                try upstreamStream.write(initialClientData)
            }

            let activeFlow = CaptureFlow(
                id: flowID,
                sequence: flowSequence,
                startedAt: requestStart,
                durationMs: 0,
                kind: .tunnel,
                scheme: "tcp",
                host: host,
                port: port,
                method: "CONNECT",
                path: "",
                statusCode: 200,
                protocolVersion: head.version,
                request: request,
                response: establishedResponse,
                requestBytes: headBytes + initialClientData.count,
                responseBytes: 0,
                errorMessage: fallbackError,
                state: .active,
                clientAppName: clientInfo.name,
                clientPID: clientInfo.pid,
                clientAddress: clientAddress,
                remoteAddress: info.remoteAddress,
                connectionID: connectionID
            )
            emitLive(activeFlow)

            let relay = TunnelRelay(
                clientFD: rawClient.fileDescriptor,
                upstreamFD: upstreamStream.fileDescriptor,
                uploadController: throttle?.upload,
                downloadController: throttle?.download
            )
            let result = relay.run(initialClientBytes: 0)

            var finalFlow = activeFlow
            finalFlow.durationMs = Date().timeIntervalSince(requestStart) * 1000
            finalFlow.requestBytes = headBytes + initialClientData.count + result.clientToUpstream
            finalFlow.responseBytes = result.upstreamToClient
            if let relayError = result.errorMessage {
                finalFlow.errorMessage = fallbackError.map { "\($0)；\(relayError)" } ?? relayError
                finalFlow.state = .failed
            } else {
                finalFlow.state = .completed
            }
            emitFinal(finalFlow)

        } catch {
            let message = fallbackError.map { "\($0)；\(error.localizedDescription)" } ?? error.localizedDescription
            try? rawClient.write(simpleResponse(statusCode: 502, reason: "Bad Gateway", message: error.localizedDescription))
            let flow = CaptureFlow(
                id: flowID,
                sequence: flowSequence,
                startedAt: requestStart,
                durationMs: Date().timeIntervalSince(requestStart) * 1000,
                kind: .tunnel,
                scheme: "tcp",
                host: host,
                port: port,
                method: "CONNECT",
                path: "",
                statusCode: 502,
                protocolVersion: head.version,
                request: request,
                response: nil,
                requestBytes: headBytes,
                responseBytes: 0,
                errorMessage: message,
                state: .failed,
                clientAppName: clientInfo.name,
                clientPID: clientInfo.pid,
                clientAddress: clientAddress,
                connectionID: connectionID
            )
            emitFinal(flow)
        }
    }

    // MARK: - HTTP transaction

    private func performTransaction(
        requestHead: ParsedHTTPRequestHead,
        requestHeadBytes: Int,
        target: ResolvedRequestTarget,
        clientReader: HTTPStreamReader,
        clientStream: ByteStream,
        existingUpstream: UpstreamSession?,
        flowKind: CaptureKind,
        makeUpstream: (ResolvedRequestTarget) throws -> UpstreamSession
    ) -> TransactionOutcome {
        let flowID = UUID()
        let flowSequence = nextSequence()
        let requestStart = Date()
        let requestHeaders = requestHead.headers
        let clientWantsClose = connectionCloseRequested(requestHead)
        let throttle = throttleContext(for: target.host, port: target.port)
        let clientOutput: ByteStream = throttle.map {
            ThrottledByteStream(underlying: clientStream, controller: $0.download)
        } ?? clientStream

        let initialRequest = HTTPRequestSnapshot(
            protocolVersion: requestHead.version,
            headers: requestHeaders,
            body: HTTPBody(data: Data())
        )
        emitLive(
            makeFlow(
                id: flowID,
                sequence: flowSequence,
                startedAt: requestStart,
                durationMs: 0,
                kind: flowKind,
                target: target,
                method: requestHead.method,
                path: target.originFormPath,
                statusCode: nil,
                protocolVersion: requestHead.version,
                request: initialRequest,
                response: nil,
                requestBytes: 0,
                responseBytes: 0,
                errorMessage: nil,
                state: .active,
                remoteAddress: existingUpstream?.remoteAddress
            )
        )

        var rawRequestBody = Data()
        var capturedRequestBody = HTTPBody(data: Data())
        var fullDecodedRequestBody = Data()

        do {
            if let expect = requestHeaders.firstValue(named: "Expect"),
               expect.lowercased().contains("100-continue") {
                try clientStream.write(Data("HTTP/1.1 100 Continue\r\n\r\n".utf8))
            }

            if HTTPMessageParser.usesChunkedTransferEncoding(requestHeaders) {
                let result = try clientReader.readChunkedBody(maxBytes: configuration.maxRequestBodyBytes)
                rawRequestBody = result.raw
                fullDecodedRequestBody = result.decoded
                capturedRequestBody = HTTPBody.captured(
                    from: result.decoded,
                    byteCount: result.decoded.count,
                    limit: configuration.captureBodyLimit
                )
            } else if let length = HTTPMessageParser.contentLength(of: requestHeaders) {
                let body = try clientReader.readExact(length, maxBytes: configuration.maxRequestBodyBytes)
                rawRequestBody = body
                fullDecodedRequestBody = body
                capturedRequestBody = HTTPBody.captured(
                    from: body,
                    byteCount: body.count,
                    limit: configuration.captureBodyLimit
                )
            }
        } catch {
            let message = error.localizedDescription
            let status = bodyErrorStatusCode(error)
            let requestSnapshot = HTTPRequestSnapshot(
                protocolVersion: requestHead.version,
                headers: requestHeaders,
                body: capturedRequestBody
            )
            try? clientOutput.write(
                simpleResponse(statusCode: status, reason: statusReason(status), message: message)
            )
            if let existingUpstream {
                discardUpstream(existingUpstream)
            }
            emitFinal(
                makeFlow(
                    id: flowID,
                    sequence: flowSequence,
                    startedAt: requestStart,
                    durationMs: Date().timeIntervalSince(requestStart) * 1000,
                    kind: flowKind,
                    target: target,
                    method: requestHead.method,
                    path: target.originFormPath,
                    statusCode: status,
                    protocolVersion: requestHead.version,
                    request: requestSnapshot,
                    response: nil,
                    requestBytes: requestHeadBytes + rawRequestBody.count,
                    responseBytes: 0,
                    errorMessage: message,
                    state: .failed,
                    remoteAddress: existingUpstream?.remoteAddress
                )
            )
            return TransactionOutcome(keepClientAlive: false, upstream: nil)
        }

        let requestSnapshot = HTTPRequestSnapshot(
            protocolVersion: requestHead.version,
            headers: requestHeaders,
            body: capturedRequestBody
        )

        if let portalResponse = CertificatePortal.response(
            requestHead: requestHead,
            target: target,
            userAgent: requestHeaders.firstValue(named: "User-Agent"),
            certificateDER: try? certificateAuthority?.rootCertificateDER(),
            configurationPort: configuration.port
        ) {
            return respondWithPortal(
                portalResponse,
                flowID: flowID,
                flowSequence: flowSequence,
                requestStart: requestStart,
                flowKind: flowKind,
                target: target,
                requestHead: requestHead,
                requestSnapshot: requestSnapshot,
                requestHeadBytes: requestHeadBytes,
                rawRequestBody: rawRequestBody,
                clientStream: clientOutput,
                clientWantsClose: clientWantsClose,
                existingUpstream: existingUpstream
            )
        }

        // MARK: - 断点（Request）
        var effectiveHead = requestHead
        var effectiveTarget = target
        var effectiveRequestHeaders = requestHeaders
        var effectiveRawRequestBody = rawRequestBody
        // 展示用请求体（chunked 已解码、仍保留 Content-Encoding 原始编码）。
        // 与 effectiveRawRequestBody 分开记录：原始请求若是 chunked，wire body 带分块帧，
        // 直接拿去展示会看到分块边界；请求断点里改了 body 后则两者一致。
        var effectiveDisplayRequestBody = fullDecodedRequestBody
        var effectiveRequestSnapshot = requestSnapshot
        var effectiveClientWantsClose = clientWantsClose
        var matchedBreakpointRule: BreakpointRule?
        var skipResponseBreakpoint = false

        if let breakpointController,
           let rule = breakpointController.matchRule(method: effectiveHead.method, target: effectiveTarget) {
            matchedBreakpointRule = rule
            if rule.breakOnRequest {
                let displayBody = decodedDisplayBody(effectiveRequestHeaders, raw: fullDecodedRequestBody)
                let context = BreakpointRequestContext(
                    sequence: flowSequence,
                    rule: rule,
                    clientAddress: clientAddress,
                    method: effectiveHead.method,
                    url: ComposeRequestCodec.absoluteURL(for: effectiveTarget),
                    headers: effectiveRequestHeaders,
                    body: displayBody,
                    requestBytes: requestHeadBytes + rawRequestBody.count,
                    continueWillBreakResponse: rule.breakOnResponse
                )
                // 断点暂停期间如果客户端已经断开（例如手机请求超时），立即撤回等待项，
                // 避免手机端重试出一条新的断点等待项、看起来像「断点被反复触发」。
                let decision = breakpointController.pauseRequest(context) {
                    !clientStream.isPeerClosed()
                }
                if decision.clientDisconnected {
                    // 客户端在断点暂停期间已经断开（手机请求超时 / 用户取消）。
                    // 不再向死连接写 502，也不把这条记录成网关错误；请求尚未发往上游。
                    if let existingUpstream {
                        discardUpstream(existingUpstream)
                    }
                    var flow = makeFlow(
                        id: flowID,
                        sequence: flowSequence,
                        startedAt: requestStart,
                        durationMs: Date().timeIntervalSince(requestStart) * 1000,
                        kind: flowKind,
                        target: effectiveTarget,
                        method: effectiveHead.method,
                        path: effectiveTarget.originFormPath,
                        statusCode: nil,
                        protocolVersion: effectiveHead.version,
                        request: effectiveRequestSnapshot,
                        response: nil,
                        requestBytes: requestHeadBytes + rawRequestBody.count,
                        responseBytes: 0,
                        errorMessage: nil,
                        state: .failed,
                        remoteAddress: existingUpstream?.remoteAddress
                    )
                    flow.note = "断点暂停期间客户端已断开（例如手机请求超时），请求未发往上游。"
                    emitFinal(flow)
                    return TransactionOutcome(keepClientAlive: false, upstream: nil)
                }
                if decision.action == .abort {
                    let message = "请求已在断点处放弃"
                    try? clientOutput.write(
                        simpleResponse(statusCode: 502, reason: "Bad Gateway", message: message)
                    )
                    if let existingUpstream {
                        discardUpstream(existingUpstream)
                    }
                    emitFinal(
                        makeFlow(
                            id: flowID,
                            sequence: flowSequence,
                            startedAt: requestStart,
                            durationMs: Date().timeIntervalSince(requestStart) * 1000,
                            kind: flowKind,
                            target: effectiveTarget,
                            method: effectiveHead.method,
                            path: effectiveTarget.originFormPath,
                            statusCode: 502,
                            protocolVersion: effectiveHead.version,
                            request: effectiveRequestSnapshot,
                            response: nil,
                            requestBytes: requestHeadBytes + rawRequestBody.count,
                            responseBytes: 0,
                            errorMessage: message,
                            state: .failed,
                            remoteAddress: existingUpstream?.remoteAddress
                        )
                    )
                    return TransactionOutcome(keepClientAlive: false, upstream: nil)
                }

                skipResponseBreakpoint = decision.action == .execute
                if let edit = decision.edit {
                    let bodyChanged = !edit.body.elementsEqual(displayBody)
                    let wireBody = bodyChanged ? edit.body : fullDecodedRequestBody
                    var editedHeaders = edit.headers
                    if bodyChanged {
                        editedHeaders.removeAll { $0.name.caseInsensitiveCompare("Content-Encoding") == .orderedSame }
                    }
                    if let edited = applyRequestEdit(
                        edit,
                        wireBody: wireBody,
                        headers: editedHeaders,
                        to: effectiveHead,
                        target: effectiveTarget
                    ) {
                        effectiveHead = edited.head
                        effectiveTarget = edited.target
                        effectiveRequestHeaders = edited.headers
                        effectiveDisplayRequestBody = edited.body
                        effectiveRawRequestBody = edited.body
                        effectiveRequestSnapshot = HTTPRequestSnapshot(
                            protocolVersion: edited.head.version,
                            headers: edited.headers,
                            body: HTTPBody.captured(
                                from: edited.body,
                                byteCount: edited.body.count,
                                limit: configuration.captureBodyLimit
                            )
                        )
                        effectiveClientWantsClose = connectionCloseRequested(edited.head)
                    }
                }
            }
        }

        let responseBreakpointHandler: ResponseBreakpointHandler? = {
            guard !skipResponseBreakpoint,
                  let breakpointController,
                  let matchedBreakpointRule,
                  matchedBreakpointRule.breakOnResponse else {
                return nil
            }
            return ResponseBreakpointHandler(
                controller: breakpointController,
                rule: matchedBreakpointRule,
                sequence: flowSequence,
                clientAddress: clientAddress,
                method: effectiveHead.method,
                url: ComposeRequestCodec.absoluteURL(for: effectiveTarget),
                requestHeaders: effectiveRequestHeaders,
                requestBody: decodedDisplayBody(effectiveRequestHeaders, raw: effectiveDisplayRequestBody),
                requestBytes: requestHeadBytes + effectiveRawRequestBody.count,
                isClientAlive: { !clientStream.isPeerClosed() }
            )
        }()

        if let mockStore {
            let decodedMockBody = HTTPContentDecoder.decodedBody(
                HTTPBody(data: effectiveRawRequestBody, byteCount: effectiveRawRequestBody.count),
                contentEncoding: effectiveRequestHeaders.firstValue(named: "Content-Encoding")
            ).data
            let mockContext = MockRequestContext(
                method: effectiveHead.method,
                target: effectiveTarget,
                headers: effectiveRequestHeaders,
                body: decodedMockBody
            )
            if let mockResolution = mockStore.resolve(mockContext) {
                return respondWithMock(
                    resolution: mockResolution,
                    flowID: flowID,
                    flowSequence: flowSequence,
                    requestStart: requestStart,
                    flowKind: flowKind,
                    target: effectiveTarget,
                    requestHead: effectiveHead,
                    requestSnapshot: effectiveRequestSnapshot,
                    requestHeadBytes: requestHeadBytes,
                    rawRequestBody: effectiveRawRequestBody,
                    clientStream: clientOutput,
                    clientWantsClose: effectiveClientWantsClose,
                    existingUpstream: existingUpstream,
                    responseBreakpoint: responseBreakpointHandler
                )
            }
        }

        let mappingConfiguration = mappingStore?.snapshot() ?? .empty
        let mappingDecision = MappingEngine.decision(
            for: effectiveHead,
            target: effectiveTarget,
            configuration: mappingConfiguration
        )

        if case .local(let rule) = mappingDecision {
            return respondWithMapLocal(
                rule: rule,
                flowID: flowID,
                flowSequence: flowSequence,
                requestStart: requestStart,
                flowKind: flowKind,
                target: effectiveTarget,
                requestHead: effectiveHead,
                requestSnapshot: effectiveRequestSnapshot,
                requestHeadBytes: requestHeadBytes,
                rawRequestBody: effectiveRawRequestBody,
                clientStream: clientOutput,
                clientWantsClose: effectiveClientWantsClose,
                existingUpstream: existingUpstream,
                responseBreakpoint: responseBreakpointHandler
            )
        }

        var routedTarget = effectiveTarget
        var hostHeaderOverride: String? = nil
        var mappedRuleName: String? = nil
        var mappingKind: MappingKind? = nil
        if case .remote(let rule) = mappingDecision {
            let mapped = MappingEngine.applyRemote(
                rule,
                to: effectiveTarget,
                originalHostHeader: effectiveRequestHeaders.firstValue(named: "Host")
            )
            routedTarget = mapped.target
            hostHeaderOverride = mapped.hostHeaderOverride
            mappedRuleName = rule.name
            mappingKind = .mapRemote
        }

        var upstream: UpstreamSession
        var reusedUpstream = false
        // 复用的 keep-alive 连接可能已被服务端因空闲超时关闭（尤其在请求断点暂停期间）。
        // 复用前先做一次非消耗式的存活探测，已失效就重新建连，避免写入得到 Broken pipe。
        let existingUpstreamUsable = existingUpstream.map {
            !$0.isClosed && $0.matches(routedTarget) && $0.stream.isUsableForReuse()
        } ?? false
        if let existingUpstream, existingUpstreamUsable {
            upstream = existingUpstream
            reusedUpstream = true
        } else {
            if let existingUpstream {
                discardUpstream(existingUpstream)
            }
            do {
                upstream = try makeUpstream(routedTarget)
            } catch {
                let message = error.localizedDescription
                try? clientOutput.write(
                    simpleResponse(statusCode: 502, reason: "Bad Gateway", message: message)
                )
                emitFinal(
                    makeFlow(
                        id: flowID,
                        sequence: flowSequence,
                        startedAt: requestStart,
                        durationMs: Date().timeIntervalSince(requestStart) * 1000,
                        kind: flowKind,
                        target: effectiveTarget,
                        method: effectiveHead.method,
                        path: effectiveTarget.originFormPath,
                        statusCode: 502,
                        protocolVersion: effectiveHead.version,
                        request: effectiveRequestSnapshot,
                        response: nil,
                        requestBytes: requestHeadBytes + effectiveRawRequestBody.count,
                        responseBytes: 0,
                        errorMessage: message,
                        state: .failed,
                        remoteAddress: nil,
                        mappedRuleName: mappedRuleName,
                        mappingKind: mappingKind
                    )
                )
                return TransactionOutcome(keepClientAlive: false, upstream: nil)
            }
        }

        let upstreamRequestData = HTTPMessageParser.buildOriginRequestData(
            head: effectiveHead,
            target: routedTarget,
            rawBody: effectiveRawRequestBody,
            keepAlive: true,
            preferSimpleContentEncoding: true,
            hostHeaderOverride: hostHeaderOverride
        )
        var upstreamOutput: ByteStream = throttle.map {
            ThrottledByteStream(underlying: upstream.stream, controller: $0.upload)
        } ?? upstream.stream

        var responseStarted = false
        do {
            // Configured retries only apply on top of the one-time stale-connection
            // recovery below; default 0 keeps business-level retries off.
            let retries = max(0, configuration.upstreamRetryCount)
            var attempt = 0
            var recoveredStaleConnection = false
            var forwardedInterimResponse = false
            var responseHeadData = Data()
            var parsedResponse = ParsedHTTPResponseHead(
                version: "HTTP/1.1",
                statusCode: 502,
                reason: "Bad Gateway",
                headers: []
            )
            var responseHeadWireBytes = 0

            // 发送请求并读取响应头。如果复用的 keep-alive 连接已被对端关闭，可能表现为写入
            // 失败（EPIPE），也可能写入成功但读响应头时直接 EOF / reset；两种情况都说明请求
            // 没有真正送达，重连新连接再发一次属于连接级恢复（RFC 7230 §6.3.1），不是业务重试。
            while true {
                do {
                    try upstreamOutput.write(upstreamRequestData)
                } catch {
                    let canRecover = reusedUpstream && !recoveredStaleConnection
                        && Self.isConnectionResetFailure(error)
                    if canRecover {
                        recoveredStaleConnection = true
                        discardUpstream(upstream)
                        upstream = try makeUpstream(routedTarget)
                        reusedUpstream = false
                        upstreamOutput = throttle.map {
                            ThrottledByteStream(underlying: upstream.stream, controller: $0.upload)
                        } ?? upstream.stream
                        continue
                    }
                    guard reusedUpstream, attempt < retries else { throw error }
                    attempt += 1
                    discardUpstream(upstream)
                    upstream = try makeUpstream(routedTarget)
                    reusedUpstream = false
                    upstreamOutput = throttle.map {
                        ThrottledByteStream(underlying: upstream.stream, controller: $0.upload)
                    } ?? upstream.stream
                    continue
                }

                do {
                    while true {
                        guard let headData = try upstream.reader.readHTTPHead() else {
                            throw SocketFailure.connectionClosed("上游未返回响应")
                        }
                        let parsed = try HTTPMessageParser.parseResponseHead(headData)
                        if (100..<200).contains(parsed.statusCode), parsed.statusCode != 101 {
                            try clientOutput.write(headData + HTTPMessageParser.crlfcrlf)
                            forwardedInterimResponse = true
                            continue
                        }
                        responseHeadData = headData
                        parsedResponse = parsed
                        responseHeadWireBytes = headData.count + 4
                        break
                    }
                    break
                } catch {
                    // 只有“尚未收到任何响应字节”才能确认请求没有被处理，才允许重连重发；
                    // 已经读到部分响应再断开时直接报错，避免重复执行已送达的请求。
                    let canRecover = reusedUpstream && !recoveredStaleConnection
                        && !forwardedInterimResponse
                        && Self.isStaleResponseFailure(error)
                        && !upstream.reader.hasBufferedData()
                    guard canRecover else { throw error }
                    recoveredStaleConnection = true
                    discardUpstream(upstream)
                    upstream = try makeUpstream(routedTarget)
                    reusedUpstream = false
                    upstreamOutput = throttle.map {
                        ThrottledByteStream(underlying: upstream.stream, controller: $0.upload)
                    } ?? upstream.stream
                }
            }

            let isWebSocketUpgrade = parsedResponse.statusCode == 101 && effectiveHead.headers
                .firstValue(named: "Upgrade")?.lowercased().contains("websocket") == true

            if isWebSocketUpgrade {
                let responseSnapshot = HTTPResponseSnapshot(
                    protocolVersion: parsedResponse.version,
                    headers: parsedResponse.headers,
                    body: HTTPBody(data: Data())
                )
                try clientOutput.write(responseHeadData + HTTPMessageParser.crlfcrlf)
                responseStarted = true
                var flow = makeFlow(
                    id: flowID,
                    sequence: flowSequence,
                    startedAt: requestStart,
                    durationMs: Date().timeIntervalSince(requestStart) * 1000,
                    kind: .websocket,
                    target: effectiveTarget,
                    method: effectiveHead.method,
                    path: effectiveTarget.originFormPath,
                    statusCode: 101,
                    protocolVersion: parsedResponse.version,
                    request: effectiveRequestSnapshot,
                    response: responseSnapshot,
                    requestBytes: upstreamRequestData.count,
                    responseBytes: responseHeadWireBytes,
                    errorMessage: nil,
                    state: .active,
                    remoteAddress: upstream.remoteAddress,
                    mappedRuleName: mappedRuleName,
                    mappingKind: mappingKind
                )
                flow.note = "WebSocket 握手成功，原始数据帧正在双向转发。"
                emitLive(flow)

                let initialClientData = clientReader.takeBufferedData()
                let initialUpstreamData = upstream.reader.takeBufferedData()
                var relayError: String?
                do {
                    if !initialClientData.isEmpty {
                        try upstreamOutput.write(initialClientData)
                    }
                    if !initialUpstreamData.isEmpty {
                        try clientOutput.write(initialUpstreamData)
                    }
                } catch {
                    relayError = error.localizedDescription
                }

                let relay = relayError == nil
                    ? relayBidirectionalBytes(
                        client: clientStream,
                        upstream: upstream.stream,
                        uploadController: throttle?.upload,
                        downloadController: throttle?.download
                    )
                    : (clientToUpstream: 0, upstreamToClient: 0, errorMessage: nil)
                flow.durationMs = Date().timeIntervalSince(requestStart) * 1000
                flow.requestBytes += initialClientData.count + relay.clientToUpstream
                flow.responseBytes += initialUpstreamData.count + relay.upstreamToClient
                flow.errorMessage = relayError ?? relay.errorMessage
                flow.state = flow.errorMessage == nil ? .completed : .failed
                emitFinal(flow)
                discardUpstream(upstream)
                return TransactionOutcome(keepClientAlive: false, upstream: nil)
            }

            let noBody = effectiveHead.method.uppercased() == "HEAD"
                || (100..<200).contains(parsedResponse.statusCode)
                || parsedResponse.statusCode == 204
                || parsedResponse.statusCode == 304
            let isChunked = HTTPMessageParser.usesChunkedTransferEncoding(parsedResponse.headers)
            let contentLength = HTTPMessageParser.contentLength(of: parsedResponse.headers)
            let isCloseDelimited = !noBody && !isChunked && contentLength == nil

            let clientKeepAlive = !effectiveClientWantsClose && !isCloseDelimited && parsedResponse.statusCode != 101
            let upstreamReusable = !isCloseDelimited && responseAllowsKeepAlive(parsedResponse)

            // MARK: - 断点（Response）
            let shouldBreakResponse = !skipResponseBreakpoint && (matchedBreakpointRule?.breakOnResponse ?? false)
            if shouldBreakResponse, let breakpointController {
                let breakpointBodyLimit = max(configuration.maxRequestBodyBytes, 16 * 1024 * 1024)
                let bufferedRawBody: Data
                if noBody {
                    bufferedRawBody = Data()
                } else if isChunked {
                    bufferedRawBody = try upstream.reader.readChunkedBody(maxBytes: breakpointBodyLimit).decoded
                } else if let contentLength {
                    bufferedRawBody = try upstream.reader.readExact(contentLength, maxBytes: breakpointBodyLimit)
                } else {
                    bufferedRawBody = try upstream.reader.readUntilEOF(maxBytes: breakpointBodyLimit)
                }

                let displayBody = decodedDisplayBody(parsedResponse.headers, raw: bufferedRawBody)
                let responseContext = BreakpointResponseContext(
                    sequence: flowSequence,
                    rule: matchedBreakpointRule ?? BreakpointRule(),
                    clientAddress: clientAddress,
                    method: effectiveHead.method,
                    url: ComposeRequestCodec.absoluteURL(for: effectiveTarget),
                    requestHeaders: effectiveRequestHeaders,
                    requestBody: decodedDisplayBody(effectiveRequestHeaders, raw: effectiveDisplayRequestBody),
                    requestBytes: upstreamRequestData.count,
                    statusCode: parsedResponse.statusCode,
                    reason: parsedResponse.reason,
                    headers: parsedResponse.headers,
                    body: displayBody,
                    responseBytes: bufferedRawBody.count
                )
                let decision = breakpointController.pauseResponse(responseContext) {
                    !clientStream.isPeerClosed()
                }

                if decision.clientDisconnected {
                    // 客户端在断点暂停期间已经主动断开（手机请求超时或用户取消）。
                    // 服务器其实已经返回了响应，这里不再向死连接写 502；保留真实状态码与
                    // 用户在断点里改过的响应内容作为记录，并把标记写进备注，避免误判为网关错误。
                    let finalStatusCode = decision.edit?.statusCode ?? parsedResponse.statusCode
                    let finalReason = decision.edit?.reason ?? parsedResponse.reason
                    var finalHeaders = decision.edit?.headers ?? parsedResponse.headers
                    let finalBody: Data
                    if let edit = decision.edit {
                        if edit.body.elementsEqual(displayBody) {
                            finalBody = bufferedRawBody
                        } else {
                            finalBody = edit.body
                            finalHeaders.removeAll {
                                $0.name.caseInsensitiveCompare("Content-Encoding") == .orderedSame
                            }
                        }
                    } else {
                        finalBody = bufferedRawBody
                    }
                    responseStarted = true
                    let responseBody = HTTPBody.captured(
                        from: finalBody,
                        byteCount: finalBody.count,
                        limit: configuration.captureBodyLimit
                    )
                    let responseSnapshot = HTTPResponseSnapshot(
                        protocolVersion: parsedResponse.version,
                        headers: finalHeaders,
                        body: responseBody
                    )
                    var flow = makeFlow(
                        id: flowID,
                        sequence: flowSequence,
                        startedAt: requestStart,
                        durationMs: Date().timeIntervalSince(requestStart) * 1000,
                        kind: flowKind,
                        target: effectiveTarget,
                        method: effectiveHead.method,
                        path: effectiveTarget.originFormPath,
                        statusCode: finalStatusCode,
                        protocolVersion: parsedResponse.version,
                        request: effectiveRequestSnapshot,
                        response: responseSnapshot,
                        requestBytes: upstreamRequestData.count,
                        responseBytes: finalBody.count,
                        errorMessage: nil,
                        state: .completed,
                        remoteAddress: upstream.remoteAddress,
                        mappedRuleName: mappedRuleName,
                        mappingKind: mappingKind
                    )
                    flow.note = "断点暂停期间客户端已断开（例如手机请求超时），修改后的响应未送达客户端。"
                    discardUpstream(upstream)
                    emitFinal(flow)
                    return TransactionOutcome(keepClientAlive: false, upstream: nil)
                }

                if decision.action == .abort {
                    let message = "响应已在断点处放弃"
                    responseStarted = true
                    try? clientOutput.write(
                        simpleResponse(statusCode: 502, reason: "Bad Gateway", message: message)
                    )
                    let failedFlow = makeFlow(
                        id: flowID,
                        sequence: flowSequence,
                        startedAt: requestStart,
                        durationMs: Date().timeIntervalSince(requestStart) * 1000,
                        kind: flowKind,
                        target: effectiveTarget,
                        method: effectiveHead.method,
                        path: effectiveTarget.originFormPath,
                        statusCode: 502,
                        protocolVersion: parsedResponse.version,
                        request: effectiveRequestSnapshot,
                        response: nil,
                        requestBytes: upstreamRequestData.count,
                        responseBytes: 0,
                        errorMessage: message,
                        state: .failed,
                        remoteAddress: upstream.remoteAddress,
                        mappedRuleName: mappedRuleName,
                        mappingKind: mappingKind
                    )
                    discardUpstream(upstream)
                    emitFinal(failedFlow)
                    return TransactionOutcome(keepClientAlive: false, upstream: nil)
                }

                let finalStatusCode = decision.edit?.statusCode ?? parsedResponse.statusCode
                let finalReason = decision.edit?.reason ?? parsedResponse.reason
                var finalHeaders = decision.edit?.headers ?? parsedResponse.headers
                let finalBody: Data
                if let edit = decision.edit {
                    if edit.body.elementsEqual(displayBody) {
                        finalBody = bufferedRawBody
                    } else {
                        finalBody = edit.body
                        finalHeaders.removeAll {
                            $0.name.caseInsensitiveCompare("Content-Encoding") == .orderedSame
                        }
                    }
                } else {
                    finalBody = bufferedRawBody
                }

                var clientHeaders = finalHeaders.filter { header in
                    !["connection", "keep-alive", "proxy-connection", "content-length", "transfer-encoding"]
                        .contains(header.name.lowercased())
                }
                if !noBody {
                    clientHeaders.append(HTTPHeader(name: "Content-Length", value: String(finalBody.count)))
                }
                clientHeaders.append(
                    HTTPHeader(name: "Connection", value: clientKeepAlive ? "keep-alive" : "close")
                )
                let clientHead = buildResponseHead(
                    statusCode: finalStatusCode,
                    reason: finalReason,
                    headers: clientHeaders
                )
                // responseStarted is set before writing so that a failure while writing the
                // response does not produce a second 502 response on top of a status line
                // that may already be on the wire. A write failure here means the client
                // disconnected while the breakpoint was paused, not an upstream failure.
                responseStarted = true
                do {
                    try clientOutput.write(clientHead)
                    if !noBody, !finalBody.isEmpty {
                        try clientOutput.write(finalBody)
                    }
                } catch {
                    let responseBody = HTTPBody.captured(
                        from: finalBody,
                        byteCount: finalBody.count,
                        limit: configuration.captureBodyLimit
                    )
                    let responseSnapshot = HTTPResponseSnapshot(
                        protocolVersion: parsedResponse.version,
                        headers: finalHeaders,
                        body: responseBody
                    )
                    var flow = makeFlow(
                        id: flowID,
                        sequence: flowSequence,
                        startedAt: requestStart,
                        durationMs: Date().timeIntervalSince(requestStart) * 1000,
                        kind: flowKind,
                        target: effectiveTarget,
                        method: effectiveHead.method,
                        path: effectiveTarget.originFormPath,
                        statusCode: finalStatusCode,
                        protocolVersion: parsedResponse.version,
                        request: effectiveRequestSnapshot,
                        response: responseSnapshot,
                        requestBytes: upstreamRequestData.count,
                        responseBytes: 0,
                        errorMessage: nil,
                        state: .completed,
                        remoteAddress: upstream.remoteAddress,
                        mappedRuleName: mappedRuleName,
                        mappingKind: mappingKind
                    )
                    flow.note = "断点暂停期间客户端已断开（例如手机请求超时），修改后的响应未送达客户端。"
                    discardUpstream(upstream)
                    emitFinal(flow)
                    return TransactionOutcome(keepClientAlive: false, upstream: nil)
                }

                let responseBody = HTTPBody.captured(
                    from: finalBody,
                    byteCount: finalBody.count,
                    limit: configuration.captureBodyLimit
                )
                let responseSnapshot = HTTPResponseSnapshot(
                    protocolVersion: parsedResponse.version,
                    headers: finalHeaders,
                    body: responseBody
                )
                let finalFlow = makeFlow(
                    id: flowID,
                    sequence: flowSequence,
                    startedAt: requestStart,
                    durationMs: Date().timeIntervalSince(requestStart) * 1000,
                    kind: flowKind,
                    target: effectiveTarget,
                    method: effectiveHead.method,
                    path: effectiveTarget.originFormPath,
                    statusCode: finalStatusCode,
                    protocolVersion: parsedResponse.version,
                    request: effectiveRequestSnapshot,
                    response: responseSnapshot,
                    requestBytes: upstreamRequestData.count,
                    responseBytes: clientHead.count + finalBody.count,
                    errorMessage: nil,
                    state: .completed,
                    remoteAddress: upstream.remoteAddress,
                    mappedRuleName: mappedRuleName,
                    mappingKind: mappingKind
                )
                emitFinal(finalFlow)

                if !upstreamReusable {
                    discardUpstream(upstream)
                    return TransactionOutcome(keepClientAlive: clientKeepAlive, upstream: nil)
                }
                return TransactionOutcome(keepClientAlive: clientKeepAlive, upstream: upstream)
            }

            var clientHeaders = parsedResponse.headers.filter { header in
                !["connection", "keep-alive", "proxy-connection"].contains(header.name.lowercased())
            }
            clientHeaders.append(
                HTTPHeader(name: "Connection", value: clientKeepAlive ? "keep-alive" : "close")
            )
            let clientHead = buildResponseHead(statusCode: parsedResponse.statusCode, reason: parsedResponse.reason, headers: clientHeaders)
            try clientOutput.write(clientHead)
            responseStarted = true

            let responseBody: HTTPBody
            if noBody {
                responseBody = HTTPBody(data: Data(), byteCount: 0)
            } else if isChunked {
                responseBody = try upstream.reader.streamChunkedBody(
                    to: clientOutput,
                    captureLimit: configuration.captureBodyLimit
                )
            } else if let contentLength {
                responseBody = try upstream.reader.streamFixedBody(
                    length: contentLength,
                    to: clientOutput,
                    captureLimit: configuration.captureBodyLimit
                )
            } else {
                responseBody = try upstream.reader.streamUntilEOF(
                    to: clientOutput,
                    captureLimit: configuration.captureBodyLimit
                )
            }

            let responseSnapshot = HTTPResponseSnapshot(
                protocolVersion: parsedResponse.version,
                headers: parsedResponse.headers,
                body: responseBody
            )
            let finalFlow = makeFlow(
                id: flowID,
                sequence: flowSequence,
                startedAt: requestStart,
                durationMs: Date().timeIntervalSince(requestStart) * 1000,
                kind: flowKind,
                target: effectiveTarget,
                method: effectiveHead.method,
                path: effectiveTarget.originFormPath,
                statusCode: parsedResponse.statusCode,
                protocolVersion: parsedResponse.version,
                request: effectiveRequestSnapshot,
                response: responseSnapshot,
                requestBytes: upstreamRequestData.count,
                responseBytes: responseHeadWireBytes + responseBody.byteCount,
                errorMessage: nil,
                state: .completed,
                remoteAddress: upstream.remoteAddress,
                mappedRuleName: mappedRuleName,
                mappingKind: mappingKind
            )
            emitFinal(finalFlow)

            if !upstreamReusable {
                discardUpstream(upstream)
                return TransactionOutcome(keepClientAlive: clientKeepAlive, upstream: nil)
            }
            return TransactionOutcome(keepClientAlive: clientKeepAlive, upstream: upstream)
        } catch {
            let message = error.localizedDescription
            if !responseStarted {
                try? clientOutput.write(
                    simpleResponse(statusCode: 502, reason: "Bad Gateway", message: message)
                )
            }
            let failureFlow = makeFlow(
                id: flowID,
                sequence: flowSequence,
                startedAt: requestStart,
                durationMs: Date().timeIntervalSince(requestStart) * 1000,
                kind: flowKind,
                target: effectiveTarget,
                method: effectiveHead.method,
                path: effectiveTarget.originFormPath,
                statusCode: 502,
                protocolVersion: effectiveHead.version,
                request: effectiveRequestSnapshot,
                response: nil,
                requestBytes: upstreamRequestData.count,
                responseBytes: 0,
                errorMessage: message,
                state: .failed,
                remoteAddress: upstream.remoteAddress,
                mappedRuleName: mappedRuleName,
                mappingKind: mappingKind
            )
            discardUpstream(upstream)
            emitFinal(failureFlow)
            return TransactionOutcome(keepClientAlive: false, upstream: nil)
        }
    }

    // MARK: - Helpers

    private func decodedDisplayBody(_ headers: [HTTPHeader], raw: Data) -> Data {
        let body = HTTPBody(data: raw, byteCount: raw.count)
        let encoding = headers.firstValue(named: "Content-Encoding")
        return HTTPContentDecoder.decodedBody(body, contentEncoding: encoding).data
    }

    private func applyRequestEdit(
        _ edit: BreakpointRequestEdit,
        wireBody: Data,
        headers editedHeaders: [HTTPHeader],
        to originalHead: ParsedHTTPRequestHead,
        target originalTarget: ResolvedRequestTarget
    ) -> (head: ParsedHTTPRequestHead, target: ResolvedRequestTarget, headers: [HTTPHeader], body: Data)? {
        guard let newTarget = ComposeRequestCodec.resolvedTarget(from: edit.url) else { return nil }
        var headers = editedHeaders
        if let oldHostHeader = headers.firstValue(named: "Host") {
            let oldHostOnly = oldHostHeader.split(separator: ":").first.map(String.init) ?? oldHostHeader
            if oldHostOnly.caseInsensitiveCompare(originalTarget.host) == .orderedSame,
               oldHostOnly.caseInsensitiveCompare(newTarget.host) != .orderedSame {
                headers = ComposeRequestCodec.replacingHeader(
                    headers,
                    name: "Host",
                    value: HTTPMessageParser.hostHeaderValue(for: newTarget)
                )
            }
        }
        let normalizedHeaders = ComposeRequestCodec.normalizeRequestHeaders(headers, body: wireBody)
        let method = edit.method.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let head = ParsedHTTPRequestHead(
            method: method.isEmpty ? "GET" : method,
            target: newTarget.originFormPath,
            version: originalHead.version,
            headers: normalizedHeaders
        )
        return (head, newTarget, normalizedHeaders, wireBody)
    }


    private struct ResponseBreakpointHandler {
        let controller: BreakpointController
        let rule: BreakpointRule
        let sequence: Int
        let clientAddress: String?
        let method: String
        let url: String
        let requestHeaders: [HTTPHeader]
        let requestBody: Data
        let requestBytes: Int
        /// Returns false once the client has closed its connection, so a stale paused
        /// breakpoint can be withdrawn instead of writing into a dead socket.
        let isClientAlive: (@Sendable () -> Bool)?
    }

    private struct BreakpointedResponse {
        let isAborted: Bool
        let statusCode: Int
        let reason: String
        let headers: [HTTPHeader]
        let body: Data
        /// True when the breakpoint paused until the client disconnected.
        let clientDisconnected: Bool
    }

    private func applyResponseBreakpoint(
        _ handler: ResponseBreakpointHandler?,
        statusCode: Int,
        reason: String,
        headers: [HTTPHeader],
        body: Data
    ) -> BreakpointedResponse {
        guard let handler else {
            return BreakpointedResponse(
                isAborted: false,
                statusCode: statusCode,
                reason: reason,
                headers: headers,
                body: body,
                clientDisconnected: false
            )
        }
        let displayBody = decodedDisplayBody(headers, raw: body)
        let context = BreakpointResponseContext(
            sequence: handler.sequence,
            rule: handler.rule,
            clientAddress: handler.clientAddress,
            method: handler.method,
            url: handler.url,
            requestHeaders: handler.requestHeaders,
            requestBody: handler.requestBody,
            requestBytes: handler.requestBytes,
            statusCode: statusCode,
            reason: reason,
            headers: headers,
            body: displayBody,
            responseBytes: body.count
        )
        let decision = handler.controller.pauseResponse(context, isClientAlive: handler.isClientAlive)
        if decision.action == .abort {
            return BreakpointedResponse(
                isAborted: true,
                statusCode: 502,
                reason: "Bad Gateway",
                headers: [],
                body: Data(),
                clientDisconnected: decision.clientDisconnected
            )
        }
        guard let edit = decision.edit else {
            return BreakpointedResponse(
                isAborted: false,
                statusCode: statusCode,
                reason: reason,
                headers: headers,
                body: body,
                clientDisconnected: decision.clientDisconnected
            )
        }
        var finalHeaders = edit.headers
        let finalBody: Data
        if edit.body.elementsEqual(displayBody) {
            finalBody = body
        } else {
            finalBody = edit.body
            finalHeaders.removeAll { $0.name.caseInsensitiveCompare("Content-Encoding") == .orderedSame }
        }
        return BreakpointedResponse(
            isAborted: false,
            statusCode: edit.statusCode,
            reason: edit.reason,
            headers: finalHeaders,
            body: finalBody,
            clientDisconnected: decision.clientDisconnected
        )
    }

    private func respondWithPortal(
        _ portalResponse: CertificatePortalResponse,
        flowID: UUID,
        flowSequence: Int,
        requestStart: Date,
        flowKind: CaptureKind,
        target: ResolvedRequestTarget,
        requestHead: ParsedHTTPRequestHead,
        requestSnapshot: HTTPRequestSnapshot,
        requestHeadBytes: Int,
        rawRequestBody: Data,
        clientStream: ByteStream,
        clientWantsClose: Bool,
        existingUpstream: UpstreamSession?
    ) -> TransactionOutcome {
        let reusableUpstream = existingUpstream?.isClosed == false ? existingUpstream : nil
        let keepClientAlive = !clientWantsClose
        var headers = portalResponse.headers.filter { header in
            !["connection", "keep-alive", "proxy-connection", "content-length"].contains(header.name.lowercased())
        }
        headers.append(HTTPHeader(name: "Content-Length", value: String(portalResponse.body.count)))
        headers.append(HTTPHeader(name: "Connection", value: keepClientAlive ? "keep-alive" : "close"))
        headers.append(HTTPHeader(name: "Proxy-Agent", value: PacketLensMetadata.proxyAgent))
        let head = buildResponseHead(
            statusCode: portalResponse.statusCode,
            reason: portalResponse.reason,
            headers: headers
        )

        let isHeadRequest = requestHead.method.uppercased() == "HEAD"
        do {
            try clientStream.write(head)
            if !isHeadRequest, !portalResponse.body.isEmpty {
                try clientStream.write(portalResponse.body)
            }
        } catch {
            return TransactionOutcome(keepClientAlive: false, upstream: reusableUpstream)
        }

        let capturedBody = isHeadRequest
            ? HTTPBody(data: Data())
            : HTTPBody.captured(
                from: portalResponse.body,
                byteCount: portalResponse.body.count,
                limit: configuration.captureBodyLimit
            )
        let responseSnapshot = HTTPResponseSnapshot(
            protocolVersion: "HTTP/1.1",
            headers: headers,
            body: capturedBody
        )
        let flow = makeFlow(
            id: flowID,
            sequence: flowSequence,
            startedAt: requestStart,
            durationMs: Date().timeIntervalSince(requestStart) * 1000,
            kind: flowKind,
            target: target,
            method: requestHead.method,
            path: target.originFormPath,
            statusCode: portalResponse.statusCode,
            protocolVersion: "HTTP/1.1",
            request: requestSnapshot,
            response: responseSnapshot,
            requestBytes: requestHeadBytes + rawRequestBody.count,
            responseBytes: head.count + (isHeadRequest ? 0 : portalResponse.body.count),
            errorMessage: nil,
            state: .completed,
            remoteAddress: nil
        )
        emitFinal(flow)
        return TransactionOutcome(keepClientAlive: keepClientAlive, upstream: reusableUpstream)
    }

    private func respondWithMock(
        resolution: MockResolution,
        flowID: UUID,
        flowSequence: Int,
        requestStart: Date,
        flowKind: CaptureKind,
        target: ResolvedRequestTarget,
        requestHead: ParsedHTTPRequestHead,
        requestSnapshot: HTTPRequestSnapshot,
        requestHeadBytes: Int,
        rawRequestBody: Data,
        clientStream: ByteStream,
        clientWantsClose: Bool,
        existingUpstream: UpstreamSession?,
        responseBreakpoint: ResponseBreakpointHandler? = nil
    ) -> TransactionOutcome {
        let reusableUpstream = existingUpstream?.isClosed == false ? existingUpstream : nil
        let mapped = MockResponseResolver.resolve(resolution)
        let applied = applyResponseBreakpoint(
            responseBreakpoint,
            statusCode: mapped.statusCode,
            reason: mapped.reason,
            headers: mapped.headers,
            body: mapped.body
        )
        if applied.isAborted {
            if applied.clientDisconnected {
                var flow = makeFlow(
                    id: flowID,
                    sequence: flowSequence,
                    startedAt: requestStart,
                    durationMs: Date().timeIntervalSince(requestStart) * 1000,
                    kind: flowKind,
                    target: target,
                    method: requestHead.method,
                    path: target.originFormPath,
                    statusCode: mapped.statusCode,
                    protocolVersion: "HTTP/1.1",
                    request: requestSnapshot,
                    response: nil,
                    requestBytes: requestHeadBytes + rawRequestBody.count,
                    responseBytes: 0,
                    errorMessage: nil,
                    state: .failed,
                    remoteAddress: nil,
                    mappedRuleName: resolution.displayName,
                    mappingKind: .mock
                )
                flow.note = "断点暂停期间客户端已断开（例如手机请求超时），未送达客户端。"
                emitFinal(flow)
                return TransactionOutcome(keepClientAlive: false, upstream: reusableUpstream)
            }
            let message = "响应已在断点处放弃"
            let responseData = simpleResponse(statusCode: 502, reason: "Bad Gateway", message: message)
            try? clientStream.write(responseData)
            let flow = makeFlow(
                id: flowID,
                sequence: flowSequence,
                startedAt: requestStart,
                durationMs: Date().timeIntervalSince(requestStart) * 1000,
                kind: flowKind,
                target: target,
                method: requestHead.method,
                path: target.originFormPath,
                statusCode: 502,
                protocolVersion: "HTTP/1.1",
                request: requestSnapshot,
                response: nil,
                requestBytes: requestHeadBytes + rawRequestBody.count,
                responseBytes: responseData.count,
                errorMessage: message,
                state: .failed,
                remoteAddress: nil,
                mappedRuleName: resolution.displayName,
                mappingKind: .mock
            )
            emitFinal(flow)
            return TransactionOutcome(keepClientAlive: false, upstream: reusableUpstream)
        }

        let keepClientAlive = !clientWantsClose
        let isHeadRequest = requestHead.method.uppercased() == "HEAD"
        var headers = applied.headers.filter { header in
            !["connection", "keep-alive", "proxy-connection"].contains(header.name.lowercased())
        }
        if !isHeadRequest {
            headers.removeAll {
                let name = $0.name.lowercased()
                return name == "content-length" || name == "transfer-encoding"
            }
            headers.append(HTTPHeader(name: "Content-Length", value: String(applied.body.count)))
        }
        headers.append(HTTPHeader(name: "Connection", value: keepClientAlive ? "keep-alive" : "close"))
        let head = buildResponseHead(
            statusCode: applied.statusCode,
            reason: applied.reason,
            headers: headers
        )

        do {
            try clientStream.write(head)
            if !isHeadRequest, !applied.body.isEmpty {
                try clientStream.write(applied.body)
            }

            // 本地响应（Mock / Map Local）的正文本来就已经完整在内存里，抓包记录不再按
            // captureBodyLimit 截断：截断会把 JSON 从中间切掉，界面解析失败就会报格式错误。
            // 这里只用一个较大的安全上限，避免极端大的本地响应撑爆内存。
            let localCaptureLimit = max(configuration.captureBodyLimit, configuration.maxRequestBodyBytes)
            let capturedBody = isHeadRequest
                ? HTTPBody(data: Data(), byteCount: 0)
                : HTTPBody.captured(
                    from: applied.body,
                    byteCount: applied.body.count,
                    limit: localCaptureLimit
                )
            let responseSnapshot = HTTPResponseSnapshot(
                protocolVersion: "HTTP/1.1",
                headers: headers,
                body: capturedBody
            )
            let flow = makeFlow(
                id: flowID,
                sequence: flowSequence,
                startedAt: requestStart,
                durationMs: Date().timeIntervalSince(requestStart) * 1000,
                kind: flowKind,
                target: target,
                method: requestHead.method,
                path: target.originFormPath,
                statusCode: applied.statusCode,
                protocolVersion: "HTTP/1.1",
                request: requestSnapshot,
                response: responseSnapshot,
                requestBytes: requestHeadBytes + rawRequestBody.count,
                responseBytes: head.count + (isHeadRequest ? 0 : applied.body.count),
                errorMessage: nil,
                state: .completed,
                remoteAddress: nil,
                mappedRuleName: resolution.displayName,
                mappingKind: .mock
            )
            emitFinal(flow)
            return TransactionOutcome(keepClientAlive: keepClientAlive, upstream: reusableUpstream)
        } catch {
            let message = error.localizedDescription
            let response = simpleResponse(statusCode: 500, reason: "Mock Error", message: message)
            try? clientStream.write(response)
            let flow = makeFlow(
                id: flowID,
                sequence: flowSequence,
                startedAt: requestStart,
                durationMs: Date().timeIntervalSince(requestStart) * 1000,
                kind: flowKind,
                target: target,
                method: requestHead.method,
                path: target.originFormPath,
                statusCode: 500,
                protocolVersion: requestHead.version,
                request: requestSnapshot,
                response: nil,
                requestBytes: requestHeadBytes + rawRequestBody.count,
                responseBytes: response.count,
                errorMessage: message,
                state: .failed,
                remoteAddress: nil,
                mappedRuleName: resolution.displayName,
                mappingKind: .mock
            )
            emitFinal(flow)
            return TransactionOutcome(keepClientAlive: false, upstream: reusableUpstream)
        }
    }

    private func respondWithMapLocal(
        rule: MapLocalRule,
        flowID: UUID,
        flowSequence: Int,
        requestStart: Date,
        flowKind: CaptureKind,
        target: ResolvedRequestTarget,
        requestHead: ParsedHTTPRequestHead,
        requestSnapshot: HTTPRequestSnapshot,
        requestHeadBytes: Int,
        rawRequestBody: Data,
        clientStream: ByteStream,
        clientWantsClose: Bool,
        existingUpstream: UpstreamSession?,
        responseBreakpoint: ResponseBreakpointHandler? = nil
    ) -> TransactionOutcome {
        let reusableUpstream = existingUpstream?.isClosed == false ? existingUpstream : nil

        do {
            let mapped = try MapLocalResponseResolver.resolve(
                rule: rule,
                requestPath: target.originFormPath
            )
            let applied = applyResponseBreakpoint(
                responseBreakpoint,
                statusCode: mapped.statusCode,
                reason: mapped.reason,
                headers: mapped.headers,
                body: mapped.body
            )
            if applied.isAborted {
                if applied.clientDisconnected {
                    var flow = makeFlow(
                        id: flowID,
                        sequence: flowSequence,
                        startedAt: requestStart,
                        durationMs: Date().timeIntervalSince(requestStart) * 1000,
                        kind: flowKind,
                        target: target,
                        method: requestHead.method,
                        path: target.originFormPath,
                        statusCode: mapped.statusCode,
                        protocolVersion: requestHead.version,
                        request: requestSnapshot,
                        response: nil,
                        requestBytes: requestHeadBytes + rawRequestBody.count,
                        responseBytes: 0,
                        errorMessage: nil,
                        state: .failed,
                        remoteAddress: nil,
                        mappedRuleName: rule.name,
                        mappingKind: .mapLocal
                    )
                    flow.note = "断点暂停期间客户端已断开（例如手机请求超时），未送达客户端。"
                    emitFinal(flow)
                    return TransactionOutcome(keepClientAlive: false, upstream: reusableUpstream)
                }
                let message = "响应已在断点处放弃"
                let responseData = simpleResponse(statusCode: 502, reason: "Bad Gateway", message: message)
                try? clientStream.write(responseData)
                let flow = makeFlow(
                    id: flowID,
                    sequence: flowSequence,
                    startedAt: requestStart,
                    durationMs: Date().timeIntervalSince(requestStart) * 1000,
                    kind: flowKind,
                    target: target,
                    method: requestHead.method,
                    path: target.originFormPath,
                    statusCode: 502,
                    protocolVersion: requestHead.version,
                    request: requestSnapshot,
                    response: nil,
                    requestBytes: requestHeadBytes + rawRequestBody.count,
                    responseBytes: responseData.count,
                    errorMessage: message,
                    state: .failed,
                    remoteAddress: nil,
                    mappedRuleName: rule.name,
                    mappingKind: .mapLocal
                )
                emitFinal(flow)
                return TransactionOutcome(keepClientAlive: false, upstream: reusableUpstream)
            }

            let keepClientAlive = !clientWantsClose
            let isHeadRequest = requestHead.method.uppercased() == "HEAD"
            var headers = applied.headers.filter { header in
                !["connection", "keep-alive", "proxy-connection"].contains(header.name.lowercased())
            }
            if !isHeadRequest {
                headers.removeAll {
                    let name = $0.name.lowercased()
                    return name == "content-length" || name == "transfer-encoding"
                }
                headers.append(HTTPHeader(name: "Content-Length", value: String(applied.body.count)))
            }
            headers.append(
                HTTPHeader(name: "Connection", value: keepClientAlive ? "keep-alive" : "close")
            )
            let head = buildResponseHead(
                statusCode: applied.statusCode,
                reason: applied.reason,
                headers: headers
            )

            try clientStream.write(head)
            if !isHeadRequest, !applied.body.isEmpty {
                try clientStream.write(applied.body)
            }

            // 本地响应（Mock / Map Local）的正文本来就已经完整在内存里，抓包记录不再按
            // captureBodyLimit 截断：截断会把 JSON 从中间切掉，界面解析失败就会报格式错误。
            // 这里只用一个较大的安全上限，避免极端大的本地响应撑爆内存。
            let localCaptureLimit = max(configuration.captureBodyLimit, configuration.maxRequestBodyBytes)
            let capturedBody = isHeadRequest
                ? HTTPBody(data: Data(), byteCount: 0)
                : HTTPBody.captured(
                    from: applied.body,
                    byteCount: applied.body.count,
                    limit: localCaptureLimit
                )
            let responseSnapshot = HTTPResponseSnapshot(
                protocolVersion: "HTTP/1.1",
                headers: headers,
                body: capturedBody
            )
            let flow = makeFlow(
                id: flowID,
                sequence: flowSequence,
                startedAt: requestStart,
                durationMs: Date().timeIntervalSince(requestStart) * 1000,
                kind: flowKind,
                target: target,
                method: requestHead.method,
                path: target.originFormPath,
                statusCode: applied.statusCode,
                protocolVersion: "HTTP/1.1",
                request: requestSnapshot,
                response: responseSnapshot,
                requestBytes: requestHeadBytes + rawRequestBody.count,
                responseBytes: head.count + (isHeadRequest ? 0 : applied.body.count),
                errorMessage: nil,
                state: .completed,
                remoteAddress: nil,
                mappedRuleName: rule.name,
                mappingKind: .mapLocal
            )
            emitFinal(flow)
            return TransactionOutcome(keepClientAlive: keepClientAlive, upstream: reusableUpstream)
        } catch {
            let message = error.localizedDescription
            let response = simpleResponse(statusCode: 500, reason: "Map Local Error", message: message)
            try? clientStream.write(response)
            let flow = makeFlow(
                id: flowID,
                sequence: flowSequence,
                startedAt: requestStart,
                durationMs: Date().timeIntervalSince(requestStart) * 1000,
                kind: flowKind,
                target: target,
                method: requestHead.method,
                path: target.originFormPath,
                statusCode: 500,
                protocolVersion: requestHead.version,
                request: requestSnapshot,
                response: nil,
                requestBytes: requestHeadBytes + rawRequestBody.count,
                responseBytes: response.count,
                errorMessage: message,
                state: .failed,
                remoteAddress: nil,
                mappedRuleName: rule.name,
                mappingKind: .mapLocal
            )
            emitFinal(flow)
            return TransactionOutcome(keepClientAlive: false, upstream: reusableUpstream)
        }
    }

    private func relayBidirectionalBytes(
        client: ByteStream,
        upstream: ByteStream,
        uploadController: NetworkThrottleController? = nil,
        downloadController: NetworkThrottleController? = nil
    ) -> (clientToUpstream: Int, upstreamToClient: Int, errorMessage: String?) {
        SocketSupport.configureTimeouts(fd: client.fileDescriptor, receive: 0.05, send: 5)
        SocketSupport.configureTimeouts(fd: upstream.fileDescriptor, receive: 0.05, send: 5)

        var clientToUpstream = 0
        var upstreamToClient = 0
        var errorMessage: String?
        var finished = false

        let pollIn = Int16(POLLIN)
        let pollHup = Int16(POLLHUP)
        let pollErr = Int16(POLLERR)
        let pollNval = Int16(POLLNVAL)
        let terminatingMask = pollHup | pollErr | pollNval

        while !finished {
            var descriptors = [
                pollfd(fd: client.fileDescriptor, events: pollIn, revents: 0),
                pollfd(fd: upstream.fileDescriptor, events: pollIn, revents: 0)
            ]
            let ready = Darwin.poll(&descriptors, 2, 200)
            if ready < 0 {
                if errno == EINTR { continue }
                errorMessage = SocketFailure.posix(operation: "poll", code: errno).localizedDescription
                break
            }
            if ready == 0 { continue }

            if descriptors[0].revents & (pollIn | terminatingMask) != 0 {
                do {
                    switch try client.readAvailable() {
                    case .data(let data):
                        if let uploadController {
                            try uploadController.throttle(data)
                        }
                        try upstream.write(data)
                        clientToUpstream += data.count
                    case .eof:
                        finished = true
                    case .wouldBlock:
                        if descriptors[0].revents & terminatingMask != 0 { finished = true }
                    }
                } catch {
                    errorMessage = error.localizedDescription
                    finished = true
                }
            }
            if finished { break }

            if descriptors[1].revents & (pollIn | terminatingMask) != 0 {
                do {
                    switch try upstream.readAvailable() {
                    case .data(let data):
                        if let downloadController {
                            try downloadController.throttle(data)
                        }
                        try client.write(data)
                        upstreamToClient += data.count
                    case .eof:
                        finished = true
                    case .wouldBlock:
                        if descriptors[1].revents & terminatingMask != 0 { finished = true }
                    }
                } catch {
                    errorMessage = error.localizedDescription
                    finished = true
                }
            }
        }

        return (clientToUpstream, upstreamToClient, errorMessage)
    }

    private func connectUpstreamTLS(
        host: String,
        port: UInt16,
        initialFD: Int32?,
        initialRemoteAddress: String?
    ) throws -> (channel: SecureTransportChannel, remoteAddress: String?) {
        // Retries follow `configuration.upstreamRetryCount` (default 0 = single attempt).
        let retries = max(0, configuration.upstreamRetryCount)
        var pendingFD = initialFD
        var remoteAddress = initialRemoteAddress
        var lastError: Error?

        for attempt in 0...retries {
            let fd: Int32
            if let pendingFD {
                fd = pendingFD
                self.unmarkPendingFD(fd)
            } else {
                let info = try SocketSupport.connectWithPeerInfo(
                    host: host,
                    port: port,
                    timeout: configuration.connectTimeout
                )
                fd = info.fd
                remoteAddress = info.remoteAddress
            }

            markPendingFD(fd)
            do {
                let channel = try SecureTransportChannel.connect(
                    fd: fd,
                    host: host,
                    timeout: configuration.upstreamTimeout,
                    additionalTrustedCertificates: upstreamTrustAnchors.isEmpty ? nil : upstreamTrustAnchors
                )
                unmarkPendingFD(fd)
                track(channel)
                SocketSupport.configureTimeouts(
                    fd: channel.fileDescriptor,
                    receive: configuration.upstreamTimeout,
                    send: configuration.upstreamTimeout
                )
                return (channel, remoteAddress)
            } catch {
                unmarkPendingFD(fd)
                lastError = error
                if attempt < retries {
                    pendingFD = nil
                    continue
                }
                throw error
            }
        }

        throw lastError ?? SocketFailure.message("上游 TLS 连接失败")
    }

    private func openUpstream(for target: ResolvedRequestTarget) throws -> UpstreamSession {
        if target.scheme.lowercased() == "https" {
            let connected = try connectUpstreamTLS(
                host: target.host,
                port: target.port,
                initialFD: nil,
                initialRemoteAddress: nil
            )
            return UpstreamSession(
                scheme: "https",
                host: target.host,
                port: target.port,
                remoteAddress: connected.remoteAddress,
                stream: connected.channel,
                headerLimit: configuration.maxHeaderBytes
            )
        }

        let info = try SocketSupport.connectWithPeerInfo(
            host: target.host,
            port: target.port,
            timeout: configuration.connectTimeout
        )
        let stream = RawSocketStream(fd: info.fd)
        track(stream)
        SocketSupport.configureTimeouts(
            fd: info.fd,
            receive: configuration.upstreamTimeout,
            send: configuration.upstreamTimeout
        )
        return UpstreamSession(
            scheme: target.scheme.lowercased(),
            host: target.host,
            port: target.port,
            remoteAddress: info.remoteAddress,
            stream: stream,
            headerLimit: configuration.maxHeaderBytes
        )
    }

    private func discardUpstream(_ upstream: UpstreamSession) {
        guard !upstream.isClosed else { return }
        upstream.isClosed = true
        closeStream(upstream.stream)
    }

    private func throttleContext(for host: String, port: UInt16) -> NetworkThrottleContext? {
        guard let profile = networkConditionStore?.resolve(host: host, port: port) else {
            return nil
        }
        return NetworkThrottleContext(profile: profile)
    }

    private func makeFlow(
        id: UUID,
        sequence: Int,
        startedAt: Date,
        durationMs: Double,
        kind: CaptureKind,
        target: ResolvedRequestTarget,
        method: String,
        path: String,
        statusCode: Int?,
        protocolVersion: String?,
        request: HTTPRequestSnapshot,
        response: HTTPResponseSnapshot?,
        requestBytes: Int,
        responseBytes: Int,
        errorMessage: String?,
        state: FlowState,
        remoteAddress: String?,
        mappedRuleName: String? = nil,
        mappingKind: MappingKind? = nil
    ) -> CaptureFlow {
        CaptureFlow(
            id: id,
            sequence: sequence,
            startedAt: startedAt,
            durationMs: durationMs,
            kind: kind,
            scheme: target.scheme,
            host: target.host,
            port: target.port,
            method: method,
            path: path,
            statusCode: statusCode,
            protocolVersion: protocolVersion,
            request: request,
            response: response,
            requestBytes: requestBytes,
            responseBytes: responseBytes,
            errorMessage: errorMessage,
            state: state,
            clientAppName: clientInfo.name,
            clientPID: clientInfo.pid,
            clientAddress: clientAddress,
            remoteAddress: remoteAddress,
            connectionID: connectionID,
            mappedRuleName: mappedRuleName,
            mappingKind: mappingKind
        )
    }

    private func emitUnresolvedError(
        head: ParsedHTTPRequestHead,
        headBytes: Int,
        message: String,
        statusCode: Int,
        kind: CaptureKind = .http
    ) {
        let flow = CaptureFlow(
            sequence: nextSequence(),
            startedAt: Date(),
            durationMs: 0,
            kind: kind,
            scheme: kind == .tunnel ? "tcp" : "http",
            host: "localhost",
            port: 0,
            method: head.method,
            path: head.target,
            statusCode: statusCode,
            protocolVersion: head.version,
            request: HTTPRequestSnapshot(protocolVersion: head.version, headers: head.headers),
            response: nil,
            requestBytes: headBytes,
            responseBytes: 0,
            errorMessage: message,
            state: .failed,
            clientAppName: clientInfo.name,
            clientPID: clientInfo.pid,
            clientAddress: clientAddress,
            connectionID: connectionID
        )
        emitFinal(flow)
    }

    private func emitConnectFailure(
        host: String,
        port: UInt16,
        head: ParsedHTTPRequestHead,
        message: String,
        statusCode: Int?
    ) {
        let flow = CaptureFlow(
            sequence: nextSequence(),
            startedAt: Date(),
            kind: .tunnel,
            scheme: "tcp",
            host: host,
            port: port,
            method: "CONNECT",
            path: "",
            statusCode: statusCode,
            protocolVersion: head.version,
            request: HTTPRequestSnapshot(protocolVersion: head.version, headers: head.headers),
            response: nil,
            errorMessage: message,
            state: .failed,
            clientAppName: clientInfo.name,
            clientPID: clientInfo.pid,
            clientAddress: clientAddress,
            connectionID: connectionID
        )
        emitFinal(flow)
    }

    private func emitLive(_ flow: CaptureFlow) {
        onFlow(flow)
    }

    private func emitFinal(_ flow: CaptureFlow) {
        let annotator = self.annotator
        let onFlow = self.onFlow
        Task {
            let annotated = await annotator.process(flow: flow)
            onFlow(annotated)
        }
    }

    /// True when reading the response head failed because a reused connection was closed
    /// by the peer (EOF before any response bytes, connection reset or timeout).
    private static func isStaleResponseFailure(_ error: Error) -> Bool {
        if let failure = error as? SocketFailure {
            switch failure {
            case .connectionClosed:
                return true
            case .posix(_, let code):
                return code == ECONNRESET || code == EPIPE || code == ENOTCONN || code == ECONNABORTED
            case .timeout:
                return false
            default:
                return false
            }
        }
        return false
    }

    /// True when a write failed because the reused socket was already closed by the peer.
    private static func isConnectionResetFailure(_ error: Error) -> Bool {
        if let failure = error as? SocketFailure {
            switch failure {
            case .posix(_, let code):
                return code == EPIPE || code == ECONNRESET || code == ENOTCONN || code == ECONNABORTED
            case .connectionClosed:
                return true
            default:
                return false
            }
        }
        return false
    }

    private func connectionCloseRequested(_ head: ParsedHTTPRequestHead) -> Bool {
        let tokens = headerTokens(head.headers.firstValue(named: "Connection"))
        if tokens.contains("close") { return true }
        if head.version.uppercased() == "HTTP/1.0", !tokens.contains("keep-alive") { return true }
        return false
    }

    private func responseAllowsKeepAlive(_ response: ParsedHTTPResponseHead) -> Bool {
        let tokens = headerTokens(response.headers.firstValue(named: "Connection"))
        if tokens.contains("close") { return false }
        if response.version.uppercased() == "HTTP/1.0" { return tokens.contains("keep-alive") }
        return true
    }

    private func headerTokens(_ value: String?) -> Set<String> {
        guard let value else { return [] }
        return Set(
            value.lowercased()
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        )
    }

    private func buildResponseHead(statusCode: Int, reason: String, headers: [HTTPHeader]) -> Data {
        var lines = ["HTTP/1.1 \(statusCode) \(reason)"]
        lines.append(contentsOf: headers.map { "\($0.name): \($0.value)" })
        return Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
    }

    private func simpleResponse(statusCode: Int, reason: String, message: String) -> Data {
        let body = Data(message.utf8)
        let head = "HTTP/1.1 \(statusCode) \(reason)\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\nProxy-Agent: \(PacketLensMetadata.proxyAgent)\r\n\r\n"
        return Data(head.utf8) + body
    }

    private func bodyErrorStatusCode(_ error: Error) -> Int {
        guard let failure = error as? SocketFailure else { return 400 }
        switch failure {
        case .bodyTooLarge: return 413
        case .headerTooLarge: return 431
        case .timeout: return 408
        default: return 400
        }
    }

    private func statusReason(_ code: Int) -> String {
        switch code {
        case 400: return "Bad Request"
        case 408: return "Request Timeout"
        case 413: return "Payload Too Large"
        case 431: return "Request Header Fields Too Large"
        default: return "Error"
        }
    }
}

private final class TunnelRelay: @unchecked Sendable {
    private let clientFD: Int32
    private let upstreamFD: Int32
    private let uploadController: NetworkThrottleController?
    private let downloadController: NetworkThrottleController?
    private let group = DispatchGroup()
    private let lock = NSLock()
    private var clientToUpstream = 0
    private var upstreamToClient = 0
    private var firstError: String?
    private var finished = false

    init(
        clientFD: Int32,
        upstreamFD: Int32,
        uploadController: NetworkThrottleController? = nil,
        downloadController: NetworkThrottleController? = nil
    ) {
        self.clientFD = clientFD
        self.upstreamFD = upstreamFD
        self.uploadController = uploadController
        self.downloadController = downloadController
    }

    func run(initialClientBytes: Int) -> (clientToUpstream: Int, upstreamToClient: Int, errorMessage: String?) {
        lock.lock()
        clientToUpstream = initialClientBytes
        lock.unlock()

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            pump(from: clientFD, to: upstreamFD, direction: .clientToUpstream)
            group.leave()
        }

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            pump(from: upstreamFD, to: clientFD, direction: .upstreamToClient)
            group.leave()
        }

        group.wait()

        lock.lock()
        let result = (clientToUpstream, upstreamToClient, firstError)
        lock.unlock()
        return result
    }

    private enum Direction {
        case clientToUpstream
        case upstreamToClient
    }

    private func pump(from source: Int32, to destination: Int32, direction: Direction) {
        do {
            while true {
                guard let chunk = try SocketSupport.receiveChunk(fd: source) else { break }
                switch direction {
                case .clientToUpstream:
                    try uploadController?.throttle(chunk)
                case .upstreamToClient:
                    try downloadController?.throttle(chunk)
                }
                try SocketSupport.sendAll(fd: destination, data: chunk)
                lock.lock()
                switch direction {
                case .clientToUpstream:
                    clientToUpstream += chunk.count
                case .upstreamToClient:
                    upstreamToClient += chunk.count
                }
                lock.unlock()
            }
        } catch {
            if !isTimeout(error) {
                recordErrorIfNeeded(error.localizedDescription)
            }
        }

        finishAndShutdown()
    }

    private func recordErrorIfNeeded(_ message: String) {
        lock.lock()
        if !finished, firstError == nil {
            firstError = message
        }
        lock.unlock()
    }

    private func finishAndShutdown() {
        lock.lock()
        let shouldShutdown = !finished
        finished = true
        lock.unlock()

        if shouldShutdown {
            SocketSupport.shutdown(fd: clientFD)
            SocketSupport.shutdown(fd: upstreamFD)
        }
    }

    private func isTimeout(_ error: Error) -> Bool {
        if case SocketFailure.timeout = error {
            return true
        }
        return false
    }
}
