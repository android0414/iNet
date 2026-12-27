import Darwin
import Testing
@testable import PacketLensCore

@Suite("Network conditions")
struct NetworkConditionTests {
    @Test func referencePresetValuesAndHostMatching() throws {
        #expect(NetworkConditionPreset.threeG.profile.downloadKbps == 780)
        #expect(NetworkConditionPreset.threeG.profile.uploadKbps == 330)
        #expect(NetworkConditionPreset.threeG.profile.downloadLatencyMs == 400)
        #expect(NetworkConditionPreset.threeG.profile.uploadLatencyMs == 400)
        #expect(NetworkConditionPreset.loss100.profile.downloadPacketLossPercent == 100)
        #expect(NetworkConditionPreset.editorPresets.last == .custom)

        let store = try makeStore()
        defer { try? FileManager.default.removeItem(at: store.fileURL.deletingLastPathComponent()) }
        let rule = NetworkConditionRule(
            name: "3G 手机网络",
            isEnabled: true,
            host: "api.example.com:443",
            preset: .threeG
        )
        try store.update(
            NetworkConditionsConfiguration(isEnabled: true, activeRuleID: rule.id, rules: [rule])
        )

        #expect(store.resolve(host: "api.example.com", port: 443)?.downloadKbps == 780)
        #expect(store.resolve(host: "api.example.com", port: 8443) == nil)
        #expect(store.resolve(host: "other.example.com", port: 443) == nil)

        _ = try store.mutate { config in
            config.rules[0].applyGlobally = true
        }
        #expect(store.resolve(host: "other.example.com", port: 80)?.uploadKbps == 330)

        _ = try store.mutate { config in
            config.isEnabled = false
        }
        #expect(store.resolve(host: "api.example.com", port: 443) == nil)
    }

    @Test func hostPortParserRejectsWildcardPathAndBadPort() {
        #expect(NetworkConditionStore.parseHostPort("api.example.com")?.host == "api.example.com")
        #expect(NetworkConditionStore.parseHostPort("api.example.com:443")?.port == 443)
        #expect(NetworkConditionStore.parseHostPort("[::1]:8080")?.host == "::1")
        #expect(NetworkConditionStore.parseHostPort("[::1]:8080")?.port == 8080)
        #expect(NetworkConditionStore.parseHostPort("*.example.com") == nil)
        #expect(NetworkConditionStore.parseHostPort("api.example.com/path") == nil)
        #expect(NetworkConditionStore.parseHostPort("api.example.com:nope") == nil)
        #expect(NetworkConditionStore.parseHostPort("  ") == nil)
    }

    @Test func storePersistsConfigurationAndResolvesActiveRule() throws {
        let store = try makeStore()
        defer { try? FileManager.default.removeItem(at: store.fileURL.deletingLastPathComponent()) }
        let first = NetworkConditionRule(name: "first", isEnabled: true, host: "first.example.com", preset: .threeG)
        let second = NetworkConditionRule(name: "second", isEnabled: false, host: "second.example.com", preset: .lte4G)
        try store.update(
            NetworkConditionsConfiguration(isEnabled: true, activeRuleID: first.id, rules: [first, second])
        )

        let reloaded = NetworkConditionStore(fileURL: store.fileURL)
        #expect(reloaded.snapshot() == store.snapshot())
        #expect(reloaded.resolve(host: "first.example.com", port: 443)?.downloadKbps == 780)
        #expect(reloaded.resolve(host: "second.example.com", port: 443) == nil)
    }

    @Test func throttleControllerAppliesLatencyAndBandwidth() throws {
        // 16 kbps = 2000 B/s。200 B 需要 100 ms，加上 60 ms 初始延迟。
        let controller = NetworkThrottleController(
            maxKbps: 16,
            latencyMs: 60,
            packetLossPercent: 0,
            randomizeBandwidth: false
        )
        let start = Date()
        try controller.throttle(Data(repeating: 1, count: 200))
        let elapsed = Date().timeIntervalSince(start)
        #expect(elapsed >= 0.13)
        #expect(elapsed < 0.8)
    }

    @Test func proxyEngineThrottlesMatchingHostInBothDirections() async throws {
        let body = Data(repeating: 0x41, count: 4_096)
        let origin = try startOneShotOriginServer(body: body)
        defer { Darwin.close(origin.listenFD) }

        let store = try makeStore()
        defer { try? FileManager.default.removeItem(at: store.fileURL.deletingLastPathComponent()) }
        let rule = NetworkConditionRule(
            name: "slow loopback",
            isEnabled: true,
            host: "127.0.0.1:\(origin.port)",
            preset: .custom,
            profile: NetworkConditionProfile(
                downloadKbps: 80,
                uploadKbps: 1_000,
                downloadLatencyMs: 180,
                uploadLatencyMs: 80,
                downloadPacketLossPercent: 0,
                uploadPacketLossPercent: 0,
                randomizeBandwidth: false
            )
        )
        try store.update(
            NetworkConditionsConfiguration(isEnabled: true, activeRuleID: rule.id, rules: [rule])
        )

        let (flowStream, continuation) = AsyncStream<CaptureFlow>.makeStream()
        defer { continuation.finish() }
        let engine = ProxyEngine(
            configuration: testProxyConfiguration(),
            networkConditionStore: store,
            annotator: PluginManager()
        ) { flow in
            continuation.yield(flow)
        }
        let proxyPort = try engine.start()
        defer { engine.stop() }

        let fd = try SocketSupport.connect(host: "127.0.0.1", port: proxyPort, timeout: 2)
        SocketSupport.configureTimeouts(fd: fd, receive: 5, send: 5)
        defer { Darwin.close(fd) }

        let request = "GET http://127.0.0.1:\(origin.port)/slow HTTP/1.1\r\nHost: 127.0.0.1:\(origin.port)\r\nConnection: close\r\n\r\n"
        let start = Date()
        try SocketSupport.sendAll(fd: fd, data: Data(request.utf8))
        let responseData = try readUntilEOF(fd: fd)
        let elapsed = Date().timeIntervalSince(start)
        let responseText = String(decoding: responseData, as: UTF8.self)
        #expect(responseText.contains("HTTP/1.1 200 OK"))
        #expect(responseData.count >= body.count)
        // 4 KB / 80 kbps ≈ 410 ms，加上双向初始延迟 260 ms。
        #expect(elapsed >= 0.52)

        let flow = try await firstTerminalFlow(from: flowStream)
        #expect(flow.state == .completed)
        #expect(flow.durationMs >= 500)
    }

    @Test func proxyEngineReturnsFailureForTotalPacketLoss() async throws {
        let origin = try startOneShotOriginServer(body: Data("ok".utf8))
        defer { Darwin.close(origin.listenFD) }
        let store = try makeStore()
        defer { try? FileManager.default.removeItem(at: store.fileURL.deletingLastPathComponent()) }
        let rule = NetworkConditionRule(
            name: "loss",
            isEnabled: true,
            applyGlobally: true,
            preset: .loss100
        )
        try store.update(
            NetworkConditionsConfiguration(isEnabled: true, activeRuleID: rule.id, rules: [rule])
        )

        let (flowStream, continuation) = AsyncStream<CaptureFlow>.makeStream()
        defer { continuation.finish() }
        let engine = ProxyEngine(
            configuration: testProxyConfiguration(),
            networkConditionStore: store,
            annotator: PluginManager()
        ) { flow in
            continuation.yield(flow)
        }
        let proxyPort = try engine.start()
        defer { engine.stop() }

        let fd = try SocketSupport.connect(host: "127.0.0.1", port: proxyPort, timeout: 2)
        SocketSupport.configureTimeouts(fd: fd, receive: 3, send: 3)
        defer { Darwin.close(fd) }
        let request = "GET http://127.0.0.1:\(origin.port)/loss HTTP/1.1\r\nHost: 127.0.0.1:\(origin.port)\r\nConnection: close\r\n\r\n"
        try SocketSupport.sendAll(fd: fd, data: Data(request.utf8))
        let responseText = String(decoding: try readUntilEOF(fd: fd), as: UTF8.self)
        #expect(responseText.isEmpty || responseText.contains("502 Bad Gateway"))

        let flow = try await firstTerminalFlow(from: flowStream)
        #expect(flow.state == .failed)
        #expect(flow.errorMessage?.contains("100%") == true)
    }

    private func makeStore() throws -> NetworkConditionStore {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PacketLensNetworkConditionTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return NetworkConditionStore(fileURL: directory.appendingPathComponent("network-conditions.json"))
    }

    private func testProxyConfiguration() -> ProxyConfiguration {
        ProxyConfiguration(
            host: "127.0.0.1",
            port: 0,
            connectTimeout: 3,
            upstreamTimeout: 5,
            tunnelIdleTimeout: 5,
            captureBodyLimit: 64 * 1024,
            maxHeaderBytes: 64 * 1024,
            maxRequestBodyBytes: 1_048_576,
            maxFlows: 100,
            mitmEnabled: false,
            mitmBypassHosts: [],
            keepAliveTimeout: 5,
            allowLANConnections: false
        )
    }

    private func readUntilEOF(fd: Int32) throws -> Data {
        var data = Data()
        while let chunk = try SocketSupport.receiveChunk(fd: fd) {
            data.append(chunk)
        }
        return data
    }

    private func firstTerminalFlow(from stream: AsyncStream<CaptureFlow>) async throws -> CaptureFlow {
        for await flow in stream where flow.state.isTerminal {
            return flow
        }
        throw NetworkConditionTestError.timeout
    }

    private func startOneShotOriginServer(body: Data) throws -> (listenFD: Int32, port: UInt16) {
        let listener = try SocketSupport.makeListenSocket(host: "127.0.0.1", port: 0)
        SocketSupport.setNonBlocking(fd: listener.fd, enabled: false)
        let listenFD = listener.fd
        let responseHead = "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        DispatchQueue.global(qos: .userInitiated).async {
            let client = Darwin.accept(listenFD, nil, nil)
            guard client >= 0 else { return }
            SocketSupport.configureTimeouts(fd: client, receive: 3, send: 3)
            defer { Darwin.close(client) }
            do {
                _ = try SocketSupport.readHTTPHead(fd: client, initial: Data(), maxBytes: 64 * 1024)
                try SocketSupport.sendAll(fd: client, data: Data(responseHead.utf8) + body)
            } catch {
                // The assertion in the test reports proxy failures.
            }
        }
        return (listenFD, listener.port)
    }
}

private enum NetworkConditionTestError: Error {
    case timeout
}
