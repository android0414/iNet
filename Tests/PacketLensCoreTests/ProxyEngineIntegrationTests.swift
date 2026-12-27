import Darwin
import Security
import Testing
@testable import PacketLensCore

@Suite("ProxyEngine integration")
struct ProxyEngineIntegrationTests {
    @Test func connectWithPeerInfoFallsBackAcrossResolvedAddresses() throws {
        let listener = try SocketSupport.makeListenSocket(host: "127.0.0.1", port: 0)
        SocketSupport.setNonBlocking(fd: listener.fd, enabled: false)
        defer { Darwin.close(listener.fd) }

        let accepted = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            let client = Darwin.accept(listener.fd, nil, nil)
            if client >= 0 {
                Darwin.close(client)
            }
            accepted.signal()
        }

        let connected = try SocketSupport.connectWithPeerInfo(
            host: "localhost",
            port: listener.port,
            timeout: 2
        )
        defer { Darwin.close(connected.fd) }

        #expect(connected.fd >= 0)
        #expect(connected.remoteAddress == "127.0.0.1")
        #expect(accepted.wait(timeout: .now() + 2) == .success)
    }

    @Test func forwardsPlainHTTPRequestAndCapturesFlow() async throws {
        let origin = try startOneShotOriginServer()
        defer { Darwin.close(origin.listenFD) }

        let (flowStream, flowContinuation) = AsyncStream<CaptureFlow>.makeStream()
        let timeoutTask = finishStreamAfterTimeout(flowContinuation)
        defer {
            timeoutTask.cancel()
            flowContinuation.finish()
        }

        let engine = ProxyEngine(
            configuration: makeConfiguration(),
            annotator: PluginManager()
        ) { flow in
            flowContinuation.yield(flow)
        }
        let proxyPort = try engine.start()
        defer { engine.stop() }

        let clientFD = try SocketSupport.connect(host: "127.0.0.1", port: proxyPort, timeout: 2)
        SocketSupport.configureTimeouts(fd: clientFD, receive: 3, send: 3)
        defer { Darwin.close(clientFD) }

        let request = "GET http://127.0.0.1:\(origin.port)/hello?x=1 HTTP/1.1\r\nHost: 127.0.0.1:\(origin.port)\r\nConnection: close\r\n\r\n"
        try SocketSupport.sendAll(fd: clientFD, data: Data(request.utf8))

        let response = try readUntilEOF(fd: clientFD)
        let responseText = String(decoding: response, as: UTF8.self)
        #expect(responseText.contains("HTTP/1.1 200 OK"))
        #expect(responseText.contains("{\"message\":\"ok\"}"))

        let flow = try await firstTerminalFlow(from: flowStream)
        #expect(flow.kind == .http)
        #expect(flow.method == "GET")
        #expect(flow.host == "127.0.0.1")
        #expect(flow.port == origin.port)
        #expect(flow.path == "/hello?x=1")
        #expect(flow.statusCode == 200)
        #expect(flow.response?.body.utf8Text == "{\"message\":\"ok\"}")
        #expect(flow.errorMessage == nil)
        #expect(flow.state == .completed)
    }

    @Test func lanModeForwardsPlainHTTPWithoutCertificates() async throws {
        let origin = try startOneShotOriginServer()
        defer { Darwin.close(origin.listenFD) }

        let (flowStream, flowContinuation) = AsyncStream<CaptureFlow>.makeStream()
        let timeoutTask = finishStreamAfterTimeout(flowContinuation)
        defer {
            timeoutTask.cancel()
            flowContinuation.finish()
        }

        var configuration = makeConfiguration()
        configuration.allowLANConnections = true
        let engine = ProxyEngine(configuration: configuration, annotator: PluginManager()) { flow in
            flowContinuation.yield(flow)
        }
        let proxyPort = try engine.start()
        defer { engine.stop() }

        let clientFD = try SocketSupport.connect(host: "127.0.0.1", port: proxyPort, timeout: 2)
        SocketSupport.configureTimeouts(fd: clientFD, receive: 3, send: 3)
        defer { Darwin.close(clientFD) }

        let request = "GET http://127.0.0.1:\(origin.port)/plain HTTP/1.1\r\nHost: 127.0.0.1:\(origin.port)\r\nConnection: close\r\n\r\n"
        try SocketSupport.sendAll(fd: clientFD, data: Data(request.utf8))
        let responseText = String(decoding: try readUntilEOF(fd: clientFD), as: UTF8.self)
        #expect(responseText.contains("HTTP/1.1 200 OK"))

        let flow = try await firstTerminalFlow(from: flowStream)
        #expect(flow.kind == .http)
        #expect(flow.statusCode == 200)
        #expect(flow.errorMessage == nil)
    }

    @Test func recordsConnectTunnelAndRelaysBytes() async throws {
        let echo = try startOneShotEchoServer()
        defer { Darwin.close(echo.listenFD) }

        let (flowStream, flowContinuation) = AsyncStream<CaptureFlow>.makeStream()
        let timeoutTask = finishStreamAfterTimeout(flowContinuation)
        defer {
            timeoutTask.cancel()
            flowContinuation.finish()
        }

        let engine = ProxyEngine(
            configuration: makeConfiguration(mitmEnabled: false),
            annotator: PluginManager()
        ) { flow in
            flowContinuation.yield(flow)
        }
        let proxyPort = try engine.start()
        defer { engine.stop() }

        let clientFD = try SocketSupport.connect(host: "127.0.0.1", port: proxyPort, timeout: 2)
        SocketSupport.configureTimeouts(fd: clientFD, receive: 3, send: 3)
        defer { Darwin.close(clientFD) }

        let connect = "CONNECT 127.0.0.1:\(echo.port) HTTP/1.1\r\nHost: 127.0.0.1:\(echo.port)\r\n\r\n"
        try SocketSupport.sendAll(fd: clientFD, data: Data(connect.utf8))

        let (responseHead, initialTunnelBytes) = try SocketSupport.readHTTPHead(
            fd: clientFD,
            initial: Data(),
            maxBytes: 64 * 1024
        )
        #expect(String(decoding: responseHead, as: UTF8.self).contains("200 Connection Established"))
        #expect(initialTunnelBytes.isEmpty)

        try SocketSupport.sendAll(fd: clientFD, data: Data("ping".utf8))
        var echoed = initialTunnelBytes
        while echoed.count < 4 {
            guard let chunk = try SocketSupport.receiveChunk(fd: clientFD) else { break }
            echoed.append(chunk)
        }
        #expect(String(decoding: echoed.prefix(4), as: UTF8.self) == "ping")
        SocketSupport.shutdown(fd: clientFD)

        let flow = try await firstTerminalFlow(from: flowStream)
        #expect(flow.kind == .tunnel)
        #expect(flow.method == "CONNECT")
        #expect(flow.host == "127.0.0.1")
        #expect(flow.port == echo.port)
        #expect(flow.statusCode == 200)
        #expect(flow.requestBytes > 4)
        #expect(flow.responseBytes >= 4)
        #expect(flow.errorMessage == nil)
        #expect(flow.state == .completed)
    }

    @Test func mitmDecryptsHTTPSAndReusesPersistentConnection() async throws {
        let certDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PacketLensMITMTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: certDirectory) }

        let authority = CertificateAuthority(directoryURL: certDirectory)
        try authority.ensureRootCA()
        let caDER = try authority.rootCertificateDER()
        let caCertificate = try #require(SecCertificateCreateWithData(nil, caDER as CFData))
        let originIdentity = try authority.identity(for: "localhost")
        let origin = try startTLSDualRequestOriginServer(identity: originIdentity)
        defer { Darwin.close(origin.listenFD) }

        let (flowStream, flowContinuation) = AsyncStream<CaptureFlow>.makeStream()
        let timeoutTask = finishStreamAfterTimeout(flowContinuation, seconds: 12)
        defer {
            timeoutTask.cancel()
            flowContinuation.finish()
        }

        let engine = ProxyEngine(
            configuration: makeConfiguration(mitmEnabled: true),
            certificateAuthority: authority,
            upstreamTrustAnchors: [caCertificate],
            annotator: PluginManager()
        ) { flow in
            flowContinuation.yield(flow)
        }
        let proxyPort = try engine.start()
        defer { engine.stop() }

        let rawClientFD = try SocketSupport.connect(host: "127.0.0.1", port: proxyPort, timeout: 2)
        SocketSupport.configureTimeouts(fd: rawClientFD, receive: 5, send: 5)
        let connect = "CONNECT localhost:\(origin.port) HTTP/1.1\r\nHost: localhost:\(origin.port)\r\n\r\n"
        try SocketSupport.sendAll(fd: rawClientFD, data: Data(connect.utf8))
        let (connectHead, leftover) = try SocketSupport.readHTTPHead(
            fd: rawClientFD,
            initial: Data(),
            maxBytes: 64 * 1024
        )
        #expect(String(decoding: connectHead, as: UTF8.self).contains("200 Connection Established"))
        #expect(leftover.isEmpty)

        let clientTLS = try SecureTransportChannel.connect(
            fd: rawClientFD,
            host: "localhost",
            timeout: 5,
            additionalTrustedCertificates: [caCertificate]
        )
        defer { clientTLS.close() }
        let reader = HTTPStreamReader(stream: clientTLS, headerLimit: 64 * 1024)

        let firstResponse = try sendTLSRequest(
            reader: reader,
            stream: clientTLS,
            request: "GET /api/first HTTP/1.1\r\nHost: localhost\r\nConnection: keep-alive\r\n\r\n",
            expectedStatus: 200
        )
        #expect(firstResponse.bodyText == "{\"request\":1}")
        #expect(firstResponse.responseHead.headers.firstValue(named: "Connection")?.lowercased() == "keep-alive")

        let secondResponse = try sendTLSRequest(
            reader: reader,
            stream: clientTLS,
            request: "GET /api/second?token=abc HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n",
            expectedStatus: 200
        )
        #expect(secondResponse.bodyText == "{\"request\":2}")
        #expect(secondResponse.responseHead.headers.firstValue(named: "Connection")?.lowercased() == "close")

        let completed = await terminalFlows(from: flowStream, expectedCount: 2)
        #expect(completed.count == 2)
        #expect(completed[0].kind == .https)
        #expect(completed[0].scheme == "https")
        #expect(completed[0].host == "localhost")
        #expect(completed[0].port == origin.port)
        #expect(completed[0].path == "/api/first")
        #expect(completed[0].statusCode == 200)
        #expect(completed[0].response?.body.utf8Text == "{\"request\":1}")
        #expect(completed[0].errorMessage == nil)
        #expect(completed[0].state == .completed)

        #expect(completed[1].kind == .https)
        #expect(completed[1].path == "/api/second?token=abc")
        #expect(completed[1].queryParameters.map(\.name) == ["token"])
        #expect(completed[1].response?.body.utf8Text == "{\"request\":2}")
        #expect(completed[1].errorMessage == nil)
        #expect(completed[1].connectionID == completed[0].connectionID)
    }

    @Test func relaysWebSocketUpgradeBytesAndRecordsWebSocketFlow() async throws {
        let origin = try startOneShotWebSocketOriginServer()
        defer { Darwin.close(origin.listenFD) }

        let (flowStream, flowContinuation) = AsyncStream<CaptureFlow>.makeStream()
        let timeoutTask = finishStreamAfterTimeout(flowContinuation)
        defer {
            timeoutTask.cancel()
            flowContinuation.finish()
        }

        let engine = ProxyEngine(
            configuration: makeConfiguration(mitmEnabled: false),
            annotator: PluginManager()
        ) { flow in
            flowContinuation.yield(flow)
        }
        let proxyPort = try engine.start()
        defer { engine.stop() }

        let clientFD = try SocketSupport.connect(host: "127.0.0.1", port: proxyPort, timeout: 2)
        SocketSupport.configureTimeouts(fd: clientFD, receive: 3, send: 3)
        defer { Darwin.close(clientFD) }

        let request = "GET http://127.0.0.1:\(origin.port)/ws HTTP/1.1\r\nHost: 127.0.0.1:\(origin.port)\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n\r\n"
        try SocketSupport.sendAll(fd: clientFD, data: Data(request.utf8))
        let (responseHead, leftover) = try SocketSupport.readHTTPHead(
            fd: clientFD,
            initial: Data(),
            maxBytes: 64 * 1024
        )
        #expect(String(decoding: responseHead, as: UTF8.self).contains("101 Switching Protocols"))
        #expect(leftover.isEmpty)

        try SocketSupport.sendAll(fd: clientFD, data: Data("ws-frame-ping".utf8))
        var echoed = Data()
        while echoed.count < 13 {
            guard let chunk = try SocketSupport.receiveChunk(fd: clientFD) else { break }
            echoed.append(chunk)
        }
        #expect(String(decoding: echoed, as: UTF8.self) == "ws-frame-ping")
        SocketSupport.shutdown(fd: clientFD)

        let flow = try await firstTerminalFlow(from: flowStream)
        #expect(flow.kind == .websocket)
        #expect(flow.statusCode == 101)
        #expect(flow.path == "/ws")
        #expect(flow.isWebSocket)
        #expect(flow.state == .completed)
        #expect(flow.errorMessage == nil)
        #expect(flow.responseBytes > 13)
    }

    @Test func mapLocalServesFileWithoutUpstream() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PacketLensMapLocalProxyTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let mockFile = directory.appendingPathComponent("message.json")
        try Data("{\"status\":\"ok\",\"source\":\"local\"}".utf8).write(to: mockFile)
        let mappingStore = MappingRuleStore(fileURL: directory.appendingPathComponent("mappings.json"))
        try mappingStore.update(
            MappingConfiguration(
                mapLocalEnabled: true,
                localRules: [
                    MapLocalRule(
                        name: "mock-items",
                        method: "ANY",
                        matchPattern: "mock.local/api/data",
                        matchType: .exact,
                        includeSubpaths: true,
                        targetType: .file,
                        path: mockFile.path
                    )
                ]
            )
        )

        let (flowStream, flowContinuation) = AsyncStream<CaptureFlow>.makeStream()
        let timeoutTask = finishStreamAfterTimeout(flowContinuation)
        defer {
            timeoutTask.cancel()
            flowContinuation.finish()
        }

        let engine = ProxyEngine(
            configuration: makeConfiguration(mitmEnabled: false),
            mappingStore: mappingStore,
            annotator: PluginManager()
        ) { flow in
            flowContinuation.yield(flow)
        }
        let proxyPort = try engine.start()
        defer { engine.stop() }

        let clientFD = try SocketSupport.connect(host: "127.0.0.1", port: proxyPort, timeout: 2)
        SocketSupport.configureTimeouts(fd: clientFD, receive: 3, send: 3)
        defer { Darwin.close(clientFD) }

        let request = "GET http://mock.local/api/data?x=1 HTTP/1.1\r\nHost: mock.local\r\nConnection: close\r\n\r\n"
        try SocketSupport.sendAll(fd: clientFD, data: Data(request.utf8))
        let responseText = String(decoding: try readUntilEOF(fd: clientFD), as: UTF8.self)
        #expect(responseText.contains("HTTP/1.1 200 OK"))
        #expect(responseText.contains("X-PacketLens-Map-Local: mock-items"))
        #expect(responseText.contains("{\"status\":\"ok\",\"source\":\"local\"}"))

        let flow = try await firstTerminalFlow(from: flowStream)
        #expect(flow.host == "mock.local")
        #expect(flow.path == "/api/data?x=1")
        #expect(flow.statusCode == 200)
        #expect(flow.mappingKind == .mapLocal)
        #expect(flow.mappedRuleName == "mock-items")
        #expect(flow.response?.body.utf8Text?.contains("local") == true)
        #expect(flow.errorMessage == nil)
    }

    @Test func mapRemoteRewritesDestinationBeforeDNS() async throws {
        let origin = try startRequestEchoOriginServer()
        defer { Darwin.close(origin.listenFD) }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PacketLensMapRemoteProxyTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let mappingStore = MappingRuleStore(fileURL: directory.appendingPathComponent("mappings.json"))
        try mappingStore.update(
            MappingConfiguration(
                mapRemoteEnabled: true,
                remoteRules: [
                    MapRemoteRule(
                        name: "remote-route",
                        method: "ANY",
                        matchPattern: "original.test/api",
                        matchType: .wildcard,
                        includeSubpaths: true,
                        scheme: "http",
                        host: "127.0.0.1",
                        port: origin.port,
                        path: "/mapped",
                        query: nil,
                        preserveHostHeader: false
                    )
                ]
            )
        )

        let (flowStream, flowContinuation) = AsyncStream<CaptureFlow>.makeStream()
        let timeoutTask = finishStreamAfterTimeout(flowContinuation)
        defer {
            timeoutTask.cancel()
            flowContinuation.finish()
        }

        let engine = ProxyEngine(
            configuration: makeConfiguration(mitmEnabled: false),
            mappingStore: mappingStore,
            annotator: PluginManager()
        ) { flow in
            flowContinuation.yield(flow)
        }
        let proxyPort = try engine.start()
        defer { engine.stop() }

        let clientFD = try SocketSupport.connect(host: "127.0.0.1", port: proxyPort, timeout: 2)
        SocketSupport.configureTimeouts(fd: clientFD, receive: 3, send: 3)
        defer { Darwin.close(clientFD) }

        let request = "GET http://original.test/api/hello?x=1 HTTP/1.1\r\nHost: original.test\r\nConnection: close\r\n\r\n"
        try SocketSupport.sendAll(fd: clientFD, data: Data(request.utf8))
        let responseText = String(decoding: try readUntilEOF(fd: clientFD), as: UTF8.self)
        #expect(responseText.contains("HTTP/1.1 200 OK"))
        #expect(responseText.contains("/mapped?x=1"))
        #expect(responseText.contains("127.0.0.1:\(origin.port)"))

        let flow = try await firstTerminalFlow(from: flowStream)
        #expect(flow.host == "original.test")
        #expect(flow.path == "/api/hello?x=1")
        #expect(flow.statusCode == 200)
        #expect(flow.mappingKind == .mapRemote)
        #expect(flow.mappedRuleName == "remote-route")
        #expect(flow.remoteAddress == "127.0.0.1")
        #expect(flow.errorMessage == nil)
    }

    @Test func mapRemotePreservesOriginalHostHeaderWhenRequested() async throws {
        let origin = try startRequestEchoOriginServer()
        defer { Darwin.close(origin.listenFD) }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PacketLensMapRemoteHostTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let mappingStore = MappingRuleStore(fileURL: directory.appendingPathComponent("mappings.json"))
        try mappingStore.update(
            MappingConfiguration(
                mapRemoteEnabled: true,
                remoteRules: [
                    MapRemoteRule(
                        name: "preserve-host",
                        method: "ANY",
                        matchPattern: "original.test/api",
                        matchType: .wildcard,
                        includeSubpaths: true,
                        scheme: "http",
                        host: "127.0.0.1",
                        port: origin.port,
                        path: nil,
                        query: nil,
                        preserveHostHeader: true
                    )
                ]
            )
        )

        let (flowStream, flowContinuation) = AsyncStream<CaptureFlow>.makeStream()
        let timeoutTask = finishStreamAfterTimeout(flowContinuation)
        defer {
            timeoutTask.cancel()
            flowContinuation.finish()
        }

        let engine = ProxyEngine(
            configuration: makeConfiguration(mitmEnabled: false),
            mappingStore: mappingStore,
            annotator: PluginManager()
        ) { flow in
            flowContinuation.yield(flow)
        }
        let proxyPort = try engine.start()
        defer { engine.stop() }

        let clientFD = try SocketSupport.connect(host: "127.0.0.1", port: proxyPort, timeout: 2)
        SocketSupport.configureTimeouts(fd: clientFD, receive: 3, send: 3)
        defer { Darwin.close(clientFD) }

        let request = "GET http://original.test/api/hello?x=1 HTTP/1.1\r\nHost: original.test\r\nConnection: close\r\n\r\n"
        try SocketSupport.sendAll(fd: clientFD, data: Data(request.utf8))
        let responseText = String(decoding: try readUntilEOF(fd: clientFD), as: UTF8.self)
        #expect(responseText.contains("HTTP/1.1 200 OK"))
        #expect(responseText.contains("\"path\":\"/api/hello?x=1\""))
        #expect(responseText.contains("\"host\":\"original.test\""))

        let flow = try await firstTerminalFlow(from: flowStream)
        #expect(flow.host == "original.test")
        #expect(flow.path == "/api/hello?x=1")
        #expect(flow.statusCode == 200)
        #expect(flow.mappingKind == .mapRemote)
        #expect(flow.mappedRuleName == "preserve-host")
        #expect(flow.remoteAddress == "127.0.0.1")
        #expect(flow.errorMessage == nil)
    }

    @Test func certificatePortalServesIOSProfileThroughHTTPProxy() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PacketLensPortalProxyTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let authority = CertificateAuthority(directoryURL: root.appendingPathComponent("Certs", isDirectory: true))
        try authority.ensureRootCA()
        let expectedDER = try authority.rootCertificateDER()

        let (flowStream, flowContinuation) = AsyncStream<CaptureFlow>.makeStream()
        let timeoutTask = finishStreamAfterTimeout(flowContinuation)
        defer {
            timeoutTask.cancel()
            flowContinuation.finish()
        }

        let engine = ProxyEngine(
            configuration: makeConfiguration(mitmEnabled: false),
            certificateAuthority: authority,
            annotator: PluginManager()
        ) { flow in
            flowContinuation.yield(flow)
        }
        let proxyPort = try engine.start()
        defer { engine.stop() }

        let clientFD = try SocketSupport.connect(host: "127.0.0.1", port: proxyPort, timeout: 2)
        SocketSupport.configureTimeouts(fd: clientFD, receive: 3, send: 3)
        defer { Darwin.close(clientFD) }

        let request = "GET http://packetlens.local/ssl HTTP/1.1\r\nHost: packetlens.local\r\nUser-Agent: Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X)\r\nConnection: close\r\n\r\n"
        try SocketSupport.sendAll(fd: clientFD, data: Data(request.utf8))
        let responseData = try readUntilEOF(fd: clientFD)
        let separator = try #require(HTTPMessageParser.headerEnd(in: responseData))
        let headData = Data(responseData.prefix(separator.lowerBound))
        let bodyData = Data(responseData.dropFirst(separator.upperBound))
        let head = try HTTPMessageParser.parseResponseHead(headData)
        #expect(head.statusCode == 200)
        #expect(head.headers.firstValue(named: "Content-Type") == "application/x-apple-aspen-config")
        let plist = try #require(PropertyListSerialization.propertyList(from: bodyData, options: [], format: nil) as? [String: Any])
        let payloads = try #require(plist["PayloadContent"] as? [[String: Any]])
        #expect(payloads.first?["PayloadContent"] as? Data == expectedDER)

        let flow = try await firstTerminalFlow(from: flowStream)
        #expect(flow.statusCode == 200)
        #expect(flow.host == "packetlens.local")
        #expect(flow.path == "/ssl")
        #expect(flow.response?.headers.firstValue(named: "X-PacketLens-Certificate-Portal") == "ios-profile")
    }

    @Test func certificatePortalServesLocalLANAddressOnlyOnConfiguredPort() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PacketLensPortalLANTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let authority = CertificateAuthority(directoryURL: root.appendingPathComponent("Certs", isDirectory: true))
        try authority.ensureRootCA()

        let (flowStream, flowContinuation) = AsyncStream<CaptureFlow>.makeStream()
        let timeoutTask = finishStreamAfterTimeout(flowContinuation)
        defer {
            timeoutTask.cancel()
            flowContinuation.finish()
        }

        let engine = ProxyEngine(
            configuration: makeConfiguration(mitmEnabled: false),
            certificateAuthority: authority,
            annotator: PluginManager()
        ) { flow in
            flowContinuation.yield(flow)
        }
        let proxyPort = try engine.start()
        defer { engine.stop() }

        guard let lan = LANAddressResolver.sharedIPv4Addresses().first else {
            return
        }
        let clientFD = try SocketSupport.connect(host: "127.0.0.1", port: proxyPort, timeout: 2)
        SocketSupport.configureTimeouts(fd: clientFD, receive: 3, send: 3)
        defer { Darwin.close(clientFD) }

        let request = "GET http://\(lan.address):\(proxyPort)/ssl/android HTTP/1.1\r\nHost: \(lan.address):\(proxyPort)\r\nConnection: close\r\n\r\n"
        try SocketSupport.sendAll(fd: clientFD, data: Data(request.utf8))
        let responseData = try readUntilEOF(fd: clientFD)
        let separator = try #require(HTTPMessageParser.headerEnd(in: responseData))
        let headData = Data(responseData.prefix(separator.lowerBound))
        let bodyData = Data(responseData.dropFirst(separator.upperBound))
        let head = try HTTPMessageParser.parseResponseHead(headData)
        #expect(head.statusCode == 200)
        #expect(head.headers.firstValue(named: "Content-Type") == "application/x-x509-ca-cert")
        #expect(bodyData == (try authority.rootCertificateDER()))

        let flow = try await firstTerminalFlow(from: flowStream)
        #expect(flow.statusCode == 200)
        #expect(flow.host == lan.address)
        #expect(flow.path == "/ssl/android")
        #expect(flow.response?.headers.firstValue(named: "X-PacketLens-Certificate-Portal") == "android-ca")
    }

    @Test func mapLocalWorksForHTTPSWithoutUpstream() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PacketLensHTTPSMapLocalTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let certDirectory = root.appendingPathComponent("Certs", isDirectory: true)
        let mappingDirectory = root.appendingPathComponent("Mappings", isDirectory: true)
        try FileManager.default.createDirectory(at: mappingDirectory, withIntermediateDirectories: true)
        let authority = CertificateAuthority(directoryURL: certDirectory)
        try authority.ensureRootCA()
        let caCertificate = try #require(SecCertificateCreateWithData(nil, try authority.rootCertificateDER() as CFData))

        let mockFile = mappingDirectory.appendingPathComponent("mock.json")
        try Data("{\"https\":\"mapped\"}".utf8).write(to: mockFile)
        let mappingStore = MappingRuleStore(fileURL: mappingDirectory.appendingPathComponent("mappings.json"))
        try mappingStore.update(
            MappingConfiguration(
                mapLocalEnabled: true,
                localRules: [
                    MapLocalRule(
                        name: "https-local",
                        matchPattern: "localhost",
                        includeSubpaths: true,
                        targetType: .file,
                        path: mockFile.path
                    )
                ]
            )
        )

        let (flowStream, flowContinuation) = AsyncStream<CaptureFlow>.makeStream()
        let timeoutTask = finishStreamAfterTimeout(flowContinuation)
        defer {
            timeoutTask.cancel()
            flowContinuation.finish()
        }

        let engine = ProxyEngine(
            configuration: makeConfiguration(mitmEnabled: true),
            certificateAuthority: authority,
            upstreamTrustAnchors: [caCertificate],
            mappingStore: mappingStore,
            annotator: PluginManager()
        ) { flow in
            flowContinuation.yield(flow)
        }
        let proxyPort = try engine.start()
        defer { engine.stop() }

        let rawClientFD = try SocketSupport.connect(host: "127.0.0.1", port: proxyPort, timeout: 2)
        SocketSupport.configureTimeouts(fd: rawClientFD, receive: 5, send: 5)
        try SocketSupport.sendAll(
            fd: rawClientFD,
            data: Data("CONNECT localhost:4443 HTTP/1.1\r\nHost: localhost:4443\r\n\r\n".utf8)
        )
        let (connectHead, leftover) = try SocketSupport.readHTTPHead(
            fd: rawClientFD,
            initial: Data(),
            maxBytes: 64 * 1024
        )
        #expect(String(decoding: connectHead, as: UTF8.self).contains("200 Connection Established"))
        #expect(leftover.isEmpty)

        let clientTLS = try SecureTransportChannel.connect(
            fd: rawClientFD,
            host: "localhost",
            timeout: 5,
            additionalTrustedCertificates: [caCertificate]
        )
        defer { clientTLS.close() }
        let reader = HTTPStreamReader(stream: clientTLS, headerLimit: 64 * 1024)
        let response = try sendTLSRequest(
            reader: reader,
            stream: clientTLS,
            request: "GET /mock.json HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n",
            expectedStatus: 200
        )
        #expect(response.bodyText == "{\"https\":\"mapped\"}")

        let flow = try await firstTerminalFlow(from: flowStream)
        #expect(flow.kind == .https)
        #expect(flow.host == "localhost")
        #expect(flow.port == 4443)
        #expect(flow.path == "/mock.json")
        #expect(flow.statusCode == 200)
        #expect(flow.mappingKind == .mapLocal)
        #expect(flow.mappedRuleName == "https-local")
        #expect(flow.remoteAddress == nil)
        #expect(flow.errorMessage == nil)
    }

    private func makeConfiguration(mitmEnabled: Bool = false) -> ProxyConfiguration {
        ProxyConfiguration(
            host: "127.0.0.1",
            port: 0,
            connectTimeout: 2,
            upstreamTimeout: 4,
            tunnelIdleTimeout: 5,
            captureBodyLimit: 64 * 1024,
            maxHeaderBytes: 64 * 1024,
            maxRequestBodyBytes: 1_048_576,
            maxFlows: 100,
            mitmEnabled: mitmEnabled,
            mitmBypassHosts: [],
            keepAliveTimeout: 5
        )
    }

    private func finishStreamAfterTimeout(
        _ continuation: AsyncStream<CaptureFlow>.Continuation,
        seconds: UInt64 = 8
    ) -> Task<Void, Never> {
        Task {
            try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
            continuation.finish()
        }
    }

    private func firstTerminalFlow(from stream: AsyncStream<CaptureFlow>) async throws -> CaptureFlow {
        try #require(await terminalFlows(from: stream, expectedCount: 1).first)
    }

    private func terminalFlows(
        from stream: AsyncStream<CaptureFlow>,
        expectedCount: Int
    ) async -> [CaptureFlow] {
        var results: [CaptureFlow] = []
        var seenCompletedIDs = Set<UUID>()
        var iterator = stream.makeAsyncIterator()
        while results.count < expectedCount, let flow = await iterator.next() {
            guard flow.state.isTerminal else { continue }
            guard !seenCompletedIDs.contains(flow.id) else { continue }
            seenCompletedIDs.insert(flow.id)
            results.append(flow)
        }
        return results
    }

    private struct TLSResponse {
        let responseHead: ParsedHTTPResponseHead
        let bodyText: String
    }

    private func sendTLSRequest(
        reader: HTTPStreamReader,
        stream: ByteStream,
        request: String,
        expectedStatus: Int
    ) throws -> TLSResponse {
        try stream.write(Data(request.utf8))
        let headData = try #require(try reader.readHTTPHead())
        let head = try HTTPMessageParser.parseResponseHead(headData)
        #expect(head.statusCode == expectedStatus)

        let body: Data
        if HTTPMessageParser.usesChunkedTransferEncoding(head.headers) {
            body = try reader.readChunkedBody(maxBytes: 1_048_576).decoded
        } else if let length = HTTPMessageParser.contentLength(of: head.headers) {
            body = try reader.readExact(length, maxBytes: 1_048_576)
        } else {
            body = Data()
        }
        return TLSResponse(responseHead: head, bodyText: String(decoding: body, as: UTF8.self))
    }

    private func readUntilEOF(fd: Int32) throws -> Data {
        var data = Data()
        while let chunk = try SocketSupport.receiveChunk(fd: fd) {
            data.append(chunk)
        }
        return data
    }

    private func startOneShotOriginServer() throws -> (listenFD: Int32, port: UInt16) {
        let listener = try SocketSupport.makeListenSocket(host: "127.0.0.1", port: 0)
        SocketSupport.setNonBlocking(fd: listener.fd, enabled: false)
        let listenFD = listener.fd
        let body = Data("{\"message\":\"ok\"}".utf8)
        let responseHead = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"

        DispatchQueue.global(qos: .userInitiated).async {
            let client = Darwin.accept(listenFD, nil, nil)
            guard client >= 0 else { return }
            SocketSupport.configureTimeouts(fd: client, receive: 3, send: 3)
            defer { Darwin.close(client) }
            do {
                _ = try SocketSupport.readHTTPHead(fd: client, initial: Data(), maxBytes: 64 * 1024)
                try SocketSupport.sendAll(fd: client, data: Data(responseHead.utf8) + body)
            } catch {
                // The assertions in the test report the actual proxy failure.
            }
        }

        return (listenFD, listener.port)
    }

    private func startOneShotEchoServer() throws -> (listenFD: Int32, port: UInt16) {
        let listener = try SocketSupport.makeListenSocket(host: "127.0.0.1", port: 0)
        SocketSupport.setNonBlocking(fd: listener.fd, enabled: false)
        let listenFD = listener.fd

        DispatchQueue.global(qos: .userInitiated).async {
            let client = Darwin.accept(listenFD, nil, nil)
            guard client >= 0 else { return }
            SocketSupport.configureTimeouts(fd: client, receive: 5, send: 5)
            defer { Darwin.close(client) }
            do {
                while let chunk = try SocketSupport.receiveChunk(fd: client) {
                    try SocketSupport.sendAll(fd: client, data: chunk)
                }
            } catch {
                // The tunnel test assertion reports relay failures.
            }
        }

        return (listenFD, listener.port)
    }

    private func startOneShotWebSocketOriginServer() throws -> (listenFD: Int32, port: UInt16) {
        let listener = try SocketSupport.makeListenSocket(host: "127.0.0.1", port: 0)
        SocketSupport.setNonBlocking(fd: listener.fd, enabled: false)
        let listenFD = listener.fd

        DispatchQueue.global(qos: .userInitiated).async {
            let client = Darwin.accept(listenFD, nil, nil)
            guard client >= 0 else { return }
            SocketSupport.configureTimeouts(fd: client, receive: 5, send: 5)
            defer { Darwin.close(client) }
            do {
                let (headData, _) = try SocketSupport.readHTTPHead(fd: client, initial: Data(), maxBytes: 64 * 1024)
                let head = try HTTPMessageParser.parseRequestHead(headData)
                #expect(head.method == "GET")
                #expect(head.headers.firstValue(named: "Upgrade")?.lowercased() == "websocket")
                #expect(head.headers.firstValue(named: "Connection")?.lowercased() == "upgrade")
                let response = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n\r\n"
                try SocketSupport.sendAll(fd: client, data: Data(response.utf8))
                while let chunk = try SocketSupport.receiveChunk(fd: client) {
                    try SocketSupport.sendAll(fd: client, data: chunk)
                }
            } catch {
                // The test assertions report the relay failure.
            }
        }

        return (listenFD, listener.port)
    }

    private func startRequestEchoOriginServer() throws -> (listenFD: Int32, port: UInt16) {
        let listener = try SocketSupport.makeListenSocket(host: "127.0.0.1", port: 0)
        SocketSupport.setNonBlocking(fd: listener.fd, enabled: false)
        let listenFD = listener.fd

        DispatchQueue.global(qos: .userInitiated).async {
            let client = Darwin.accept(listenFD, nil, nil)
            guard client >= 0 else { return }
            SocketSupport.configureTimeouts(fd: client, receive: 5, send: 5)
            defer { Darwin.close(client) }
            do {
                let (headData, _) = try SocketSupport.readHTTPHead(fd: client, initial: Data(), maxBytes: 64 * 1024)
                let head = try HTTPMessageParser.parseRequestHead(headData)
                let host = head.headers.firstValue(named: "Host") ?? ""
                let body = Data("{\"path\":\"\(head.target)\",\"host\":\"\(host)\"}".utf8)
                let responseHead = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
                try SocketSupport.sendAll(fd: client, data: Data(responseHead.utf8) + body)
            } catch {
                // The test assertions report forwarding failures.
            }
        }

        return (listenFD, listener.port)
    }

    private func startTLSDualRequestOriginServer(identity: SecIdentity) throws -> (listenFD: Int32, port: UInt16) {
        let listener = try SocketSupport.makeListenSocket(host: "127.0.0.1", port: 0)
        SocketSupport.setNonBlocking(fd: listener.fd, enabled: false)
        let listenFD = listener.fd

        DispatchQueue.global(qos: .userInitiated).async {
            let client = Darwin.accept(listenFD, nil, nil)
            guard client >= 0 else { return }
            do {
                let tls = try SecureTransportChannel.accept(fd: client, identity: identity, timeout: 10)
                defer { tls.close() }
                let reader = HTTPStreamReader(stream: tls, headerLimit: 64 * 1024)
                for index in 1...2 {
                    guard let headData = try reader.readHTTPHead() else { break }
                    let head = try HTTPMessageParser.parseRequestHead(headData)
                    if let length = HTTPMessageParser.contentLength(of: head.headers) {
                        _ = try reader.readExact(length, maxBytes: 1_048_576)
                    }
                    let body = Data("{\"request\":\(index)}".utf8)
                    let connection = index == 1 ? "keep-alive" : "close"
                    let response = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: \(connection)\r\nX-Origin-Request: \(index)\r\n\r\n"
                    try tls.write(Data(response.utf8) + body)
                    if index == 2 { break }
                }
            } catch {
                // The test assertions report TLS upgrade or forwarding failures.
            }
        }

        return (listenFD, listener.port)
    }
}
