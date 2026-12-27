import Darwin
import Testing
@testable import PacketLensCore

@Suite("Breakpoints")
struct BreakpointTests {
    @Test func matcherPicksFirstEnabledRuleWithActivePhase() throws {
        let target = ResolvedRequestTarget(
            scheme: "https",
            host: "api.example.com",
            port: 443,
            originFormPath: "/v1/items?page=1"
        )
        var disabledBoth = BreakpointRule(
            name: "inactive",
            matchPattern: "api.example.com/v1/items",
            breakOnRequest: false,
            breakOnResponse: false
        )
        disabledBoth.isEnabled = true
        let matching = BreakpointRule(
            name: "request-only",
            matchPattern: "api.example.com/v1/items",
            breakOnRequest: true,
            breakOnResponse: false
        )
        let configuration = BreakpointConfiguration(isEnabled: true, rules: [disabledBoth, matching])
        let matched = BreakpointMatcher.rule(forMethod: "POST", target: target, configuration: configuration)
        #expect(matched?.id == matching.id)

        let disabledConfiguration = BreakpointConfiguration(isEnabled: false, rules: [matching])
        #expect(BreakpointMatcher.rule(forMethod: "POST", target: target, configuration: disabledConfiguration) == nil)
    }

    @Test func matcherMatchesItemsRuleWithQueryString() {
        // 示例断点规则：POST api.example.com/v1/items
        let target = ResolvedRequestTarget(
            scheme: "https",
            host: "api.example.com",
            port: 443,
            originFormPath: "/v1/items?page=1&count=15"
        )
        let rule = BreakpointRule(
            name: "api.example.com/v1/items",
            method: "POST",
            matchPattern: "api.example.com/v1/items",
            matchType: .wildcard,
            includeSubpaths: true,
            breakOnRequest: true,
            breakOnResponse: true
        )
        let configuration = BreakpointConfiguration(isEnabled: true, rules: [rule])
        #expect(BreakpointMatcher.rule(forMethod: "POST", target: target, configuration: configuration)?.id == rule.id)
        // 方法不匹配时不命中。
        #expect(BreakpointMatcher.rule(forMethod: "GET", target: target, configuration: configuration) == nil)
    }

    @Test func matcherMatchesPathRuleAgainstURLWithQueryWhenSubpathsDisabled() {
        let target = ResolvedRequestTarget(
            scheme: "https",
            host: "api.example.com",
            port: 443,
            originFormPath: "/v1/items?page=1&count=15"
        )
        let rule = BreakpointRule(
            name: "path",
            matchPattern: "api.example.com/v1/items",
            includeSubpaths: false,
            breakOnRequest: true,
            breakOnResponse: true
        )
        let configuration = BreakpointConfiguration(isEnabled: true, rules: [rule])
        let matched = BreakpointMatcher.rule(forMethod: "POST", target: target, configuration: configuration)
        #expect(matched?.id == rule.id)
    }

    @Test func replayRequestBuilderAppliesEditedHeadersAndBody() throws {
        let body = Data("a=2".utf8)
        let request = try FlowReplayBuilder.buildRequest(
            method: "POST",
            urlString: "http://127.0.0.1:8080/echo?x=1",
            headers: [
                HTTPHeader(name: "Host", value: "custom.example.com"),
                HTTPHeader(name: "X-Test", value: "1"),
                HTTPHeader(name: "Content-Type", value: "application/x-www-form-urlencoded"),
                HTTPHeader(name: "Content-Length", value: "99")
            ],
            body: body
        )
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "http://127.0.0.1:8080/echo?x=1")
        #expect(request.value(forHTTPHeaderField: "Host") == "custom.example.com")
        #expect(request.value(forHTTPHeaderField: "X-Test") == "1")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
        #expect(request.httpBody == body)
    }

    @Test func codecParsesQueryFormAndRawRequest() throws {
        let url = "http://api.example.com/v1/items?page=1&pagingParams=%7B%22a%22%3A1%7D&flag"
        let pairs = ComposeRequestCodec.queryPairs(from: url)
        #expect(pairs.map(\.key) == ["page", "pagingParams", "flag"])
        #expect(pairs.first?.value == "1")
        #expect(pairs.last?.value == "")

        var edited = pairs
        edited[0].value = "2"
        edited.append(ReplayKeyValuePair(key: "count", value: "15"))
        let rebuilt = ComposeRequestCodec.url(url, replacingQueryPairs: edited)
        #expect(rebuilt.hasPrefix("http://api.example.com/v1/items?"))
        #expect(rebuilt.contains("page=2"))
        #expect(rebuilt.contains("count=15"))

        // URL with fragment keeps the fragment while editing query items.
        let fragmentURL = ComposeRequestCodec.url(
            "http://example.com/path?a=1#section",
            replacingQueryPairs: [ReplayKeyValuePair(key: "b", value: "2")]
        )
        #expect(fragmentURL == "http://example.com/path?b=2#section")

        let form = "page=1&pagingParams=%7B%22session_id%22%3A%22abc%22%7D"
        #expect(ComposeRequestCodec.looksLikeFormBody(form))
        let formPairs = ComposeRequestCodec.formPairs(from: form)
        #expect(formPairs.map(\.key) == ["page", "pagingParams"])
        #expect(ComposeRequestCodec.formBody(from: formPairs) == form)
        #expect(!ComposeRequestCodec.looksLikeFormBody("{\"json\":true}"))

        let raw = ComposeRequestCodec.rawRequestText(
            method: "post",
            urlString: "http://api.example.com/v1/notifications?x=1",
            headers: [
                HTTPHeader(name: "Host", value: "api.example.com"),
                HTTPHeader(name: "Content-Type", value: "application/json")
            ],
            body: "{\"a\":1}"
        )
        #expect(raw.hasPrefix("POST /v1/notifications?x=1 HTTP/1.1\n"))
        let parsed = try #require(ComposeRequestCodec.parseRawRequest(raw, fallbackURL: "http://api.example.com/v1/notifications?x=1"))
        #expect(parsed.method == "POST")
        #expect(parsed.url == "http://api.example.com/v1/notifications?x=1")
        #expect(parsed.headers.firstValue(named: "Host") == "api.example.com")
        #expect(parsed.body == "{\"a\":1}")
        #expect(ComposeRequestCodec.parseRawRequest("not a valid raw message", fallbackURL: "http://a.com") == nil)
    }

    @Test func responseRawCodecRoundTripsStatusHeadersAndBody() throws {
        let raw = ComposeRequestCodec.rawResponseText(
            statusCode: 201,
            reason: "Created",
            headers: [
                HTTPHeader(name: "Content-Type", value: "application/json"),
                HTTPHeader(name: "X-Test", value: "1")
            ],
            body: "{\"ok\":true}"
        )
        #expect(raw.hasPrefix("HTTP/1.1 201 Created\n"))
        let parsed = try #require(ComposeRequestCodec.parseRawResponse(raw))
        #expect(parsed.statusCode == 201)
        #expect(parsed.reason == "Created")
        #expect(parsed.headers.firstValue(named: "X-Test") == "1")
        #expect(parsed.body == "{\"ok\":true}")
        #expect(ComposeRequestCodec.parseRawResponse("invalid response") == nil)
    }

    @Test func controllerCancelAllReleasesPendingRequests() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PacketLensBreakpointCancelTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = BreakpointRuleStore(fileURL: directory.appendingPathComponent("breakpoints.json"))
        let controller = BreakpointController(store: store)
        let rule = BreakpointRule(name: "cancel", matchPattern: "example.com")
        let context = BreakpointRequestContext(
            sequence: 1,
            rule: rule,
            clientAddress: nil,
            method: "GET",
            url: "http://example.com/",
            headers: [],
            body: Data(),
            requestBytes: 0,
            continueWillBreakResponse: false
        )
        let task = Task.detached {
            controller.pauseRequest(context)
        }
        let deadline = Date().addingTimeInterval(3)
        while controller.pendingItems().isEmpty, Date() < deadline {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(controller.pendingItems().count == 1)
        controller.cancelAll()
        let decision = await task.value
        #expect(decision.action == .abort)
        #expect(controller.pendingItems().isEmpty)
    }

    @Test func proxyRequestAndResponseBreakpointsModifyTraffic() async throws {
        let origin = try startOriginServer(responseBody: "{\"message\":\"ok\"}")
        defer { Darwin.close(origin.listenFD) }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PacketLensBreakpointTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = BreakpointRuleStore(fileURL: directory.appendingPathComponent("breakpoints.json"))
        try store.update(
            BreakpointConfiguration(
                isEnabled: true,
                rules: [
                    BreakpointRule(
                        name: "edit",
                        matchPattern: "127.0.0.1",
                        breakOnRequest: true,
                        breakOnResponse: true
                    )
                ]
            )
        )
        let controller = BreakpointController(store: store)

        let (flowStream, flowContinuation) = AsyncStream<CaptureFlow>.makeStream()
        defer { flowContinuation.finish() }
        let engine = ProxyEngine(
            configuration: makeBreakpointConfiguration(),
            breakpointController: controller,
            annotator: PluginManager()
        ) { flow in
            flowContinuation.yield(flow)
        }
        let proxyPort = try engine.start()
        defer { engine.stop() }

        let clientFD = try SocketSupport.connect(host: "127.0.0.1", port: proxyPort, timeout: 2)
        SocketSupport.configureTimeouts(fd: clientFD, receive: 5, send: 5)
        defer { Darwin.close(clientFD) }

        let body = "original=1"
        let request = "POST http://127.0.0.1:\(origin.port)/edit HTTP/1.1\r\nHost: 127.0.0.1:\(origin.port)\r\nContent-Type: application/x-www-form-urlencoded\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
        try SocketSupport.sendAll(fd: clientFD, data: Data(request.utf8))

        let requestItems = await waitForPending(controller, count: 1)
        let requestItem = try #require(requestItems.first)
        #expect(requestItem.phase == .request)
        #expect(requestItem.method == "POST")
        #expect(requestItem.bodyText == body)
        #expect(requestItem.continueWillBreakResponse)

        var editedHeaders = requestItem.requestHeaders
        editedHeaders.append(HTTPHeader(name: "X-Breakpoint", value: "request"))
        let requestEdit = BreakpointRequestEdit(
            method: "POST",
            url: requestItem.url,
            headers: editedHeaders,
            body: Data("original=2".utf8)
        )
        #expect(controller.resolve(id: requestItem.id, action: .proceed, requestEdit: requestEdit))

        let responseItems = await waitForPending(controller, count: 1)
        let responseItem = try #require(responseItems.first)
        #expect(responseItem.phase == .response)
        #expect(responseItem.responseStatusCode == 200)
        #expect(responseItem.responseBodyText == "{\"message\":\"ok\"}")

        let editedResponseHeaders = ComposeRequestCodec.replacingHeader(
            responseItem.responseHeaders,
            name: "X-Response-Edit",
            value: "yes"
        )
        let responseEdit = BreakpointResponseEdit(
            statusCode: 201,
            reason: "Created",
            headers: editedResponseHeaders,
            body: Data("{\"message\":\"patched\"}".utf8)
        )
        #expect(controller.resolve(id: responseItem.id, action: .proceed, responseEdit: responseEdit))

        let responseData = try readUntilEOF(fd: clientFD)
        let responseText = String(decoding: responseData, as: UTF8.self)
        #expect(responseText.contains("HTTP/1.1 201 Created"))
        #expect(responseText.contains("X-Response-Edit: yes"))
        #expect(responseText.contains("{\"message\":\"patched\"}"))

        #expect(origin.capturedRequestBody() == "original=2")
        let flow = try await firstTerminalFlow(from: flowStream)
        #expect(flow.statusCode == 201)
        #expect(flow.request.body.utf8Text == "original=2")
        #expect(flow.response?.body.utf8Text == "{\"message\":\"patched\"}")
    }

    @Test func proxyResponseBreakpointAlsoAppliesToMapLocalResponses() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PacketLensBreakpointMapLocalTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let mockFile = root.appendingPathComponent("local.json")
        try Data("local-body".utf8).write(to: mockFile)

        let mappingStore = MappingRuleStore(fileURL: root.appendingPathComponent("mappings.json"))
        try mappingStore.update(
            MappingConfiguration(
                mapLocalEnabled: true,
                localRules: [
                    MapLocalRule(
                        name: "local",
                        matchPattern: "127.0.0.1",
                        includeSubpaths: true,
                        targetType: .file,
                        path: mockFile.path
                    )
                ]
            )
        )

        let breakpointStore = BreakpointRuleStore(fileURL: root.appendingPathComponent("breakpoints.json"))
        try breakpointStore.update(
            BreakpointConfiguration(
                isEnabled: true,
                rules: [
                    BreakpointRule(
                        name: "maplocal",
                        matchPattern: "127.0.0.1",
                        breakOnRequest: true,
                        breakOnResponse: true
                    )
                ]
            )
        )
        let controller = BreakpointController(store: breakpointStore)

        let (flowStream, flowContinuation) = AsyncStream<CaptureFlow>.makeStream()
        defer { flowContinuation.finish() }
        let engine = ProxyEngine(
            configuration: makeBreakpointConfiguration(),
            mappingStore: mappingStore,
            breakpointController: controller,
            annotator: PluginManager()
        ) { flow in
            flowContinuation.yield(flow)
        }
        let proxyPort = try engine.start()
        defer { engine.stop() }

        let clientFD = try SocketSupport.connect(host: "127.0.0.1", port: proxyPort, timeout: 2)
        SocketSupport.configureTimeouts(fd: clientFD, receive: 5, send: 5)
        defer { Darwin.close(clientFD) }

        let request = "GET http://127.0.0.1:45999/local.json HTTP/1.1\r\nHost: 127.0.0.1:45999\r\nConnection: close\r\n\r\n"
        try SocketSupport.sendAll(fd: clientFD, data: Data(request.utf8))

        let requestItems = await waitForPending(controller, count: 1)
        let requestItem = try #require(requestItems.first)
        #expect(requestItem.phase == .request)
        #expect(controller.resolve(id: requestItem.id, action: .proceed, requestEdit: nil))

        let responseItems = await waitForPending(controller, count: 1)
        let responseItem = try #require(responseItems.first)
        #expect(responseItem.phase == .response)
        #expect(responseItem.responseBodyText == "local-body")

        let edit = BreakpointResponseEdit(
            statusCode: 202,
            reason: "Accepted",
            headers: ComposeRequestCodec.replacingHeader(
                responseItem.responseHeaders,
                name: "X-Breakpoint",
                value: "local"
            ),
            body: Data("local-edited".utf8)
        )
        #expect(controller.resolve(id: responseItem.id, action: .proceed, responseEdit: edit))

        let responseText = String(decoding: try readUntilEOF(fd: clientFD), as: UTF8.self)
        #expect(responseText.contains("HTTP/1.1 202 Accepted"))
        #expect(responseText.contains("X-Breakpoint: local"))
        #expect(responseText.contains("local-edited"))

        let flow = try await firstTerminalFlow(from: flowStream)
        #expect(flow.mappingKind == .mapLocal)
        #expect(flow.statusCode == 202)
        #expect(flow.response?.body.utf8Text == "local-edited")
    }

    @Test func proxyResponseBreakpointAlsoAppliesToMockResponses() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PacketLensBreakpointMockTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let mockStore = MockRuleStore(fileURL: root.appendingPathComponent("mocks.json"))
        let mockCase = MockResponseCase(name: "case", body: "mock-body")
        let endpoint = MockEndpoint(
            name: "mock-endpoint",
            matchPattern: "127.0.0.1",
            includeSubpaths: true,
            defaultCaseID: mockCase.id,
            cases: [mockCase]
        )
        try mockStore.update(MockConfiguration(isEnabled: true, endpoints: [endpoint]))

        let breakpointStore = BreakpointRuleStore(fileURL: root.appendingPathComponent("breakpoints.json"))
        try breakpointStore.update(
            BreakpointConfiguration(
                isEnabled: true,
                rules: [
                    BreakpointRule(
                        name: "mock",
                        matchPattern: "127.0.0.1",
                        breakOnRequest: true,
                        breakOnResponse: true
                    )
                ]
            )
        )
        let controller = BreakpointController(store: breakpointStore)

        let (flowStream, flowContinuation) = AsyncStream<CaptureFlow>.makeStream()
        defer { flowContinuation.finish() }
        let engine = ProxyEngine(
            configuration: makeBreakpointConfiguration(),
            mockStore: mockStore,
            breakpointController: controller,
            annotator: PluginManager()
        ) { flow in
            flowContinuation.yield(flow)
        }
        let proxyPort = try engine.start()
        defer { engine.stop() }

        let clientFD = try SocketSupport.connect(host: "127.0.0.1", port: proxyPort, timeout: 2)
        SocketSupport.configureTimeouts(fd: clientFD, receive: 5, send: 5)
        defer { Darwin.close(clientFD) }

        let request = "GET http://127.0.0.1:45998/mock HTTP/1.1\r\nHost: 127.0.0.1:45998\r\nConnection: close\r\n\r\n"
        try SocketSupport.sendAll(fd: clientFD, data: Data(request.utf8))

        let requestItems = await waitForPending(controller, count: 1)
        let requestItem = try #require(requestItems.first)
        #expect(controller.resolve(id: requestItem.id, action: .proceed, requestEdit: nil))

        let responseItems = await waitForPending(controller, count: 1)
        let responseItem = try #require(responseItems.first)
        #expect(responseItem.phase == .response)
        #expect(responseItem.responseBodyText == "mock-body")

        let edit = BreakpointResponseEdit(
            statusCode: 200,
            reason: "OK",
            headers: responseItem.responseHeaders,
            body: Data("mock-edited".utf8)
        )
        #expect(controller.resolve(id: responseItem.id, action: .execute, responseEdit: edit))

        let responseText = String(decoding: try readUntilEOF(fd: clientFD), as: UTF8.self)
        #expect(responseText.contains("HTTP/1.1 200 OK"))
        #expect(responseText.contains("mock-edited"))

        let flow = try await firstTerminalFlow(from: flowStream)
        #expect(flow.mappingKind == .mock)
        #expect(flow.response?.body.utf8Text == "mock-edited")
    }

    @Test func proxyExecuteSkipsResponseBreakpoint() async throws {
        let origin = try startOriginServer(responseBody: "{\"message\":\"ok\"}")
        defer { Darwin.close(origin.listenFD) }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PacketLensBreakpointExecuteTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = BreakpointRuleStore(fileURL: directory.appendingPathComponent("breakpoints.json"))
        try store.update(
            BreakpointConfiguration(
                isEnabled: true,
                rules: [
                    BreakpointRule(
                        name: "execute",
                        matchPattern: "127.0.0.1",
                        breakOnRequest: true,
                        breakOnResponse: true
                    )
                ]
            )
        )
        let controller = BreakpointController(store: store)

        let (flowStream, flowContinuation) = AsyncStream<CaptureFlow>.makeStream()
        defer { flowContinuation.finish() }
        let engine = ProxyEngine(
            configuration: makeBreakpointConfiguration(),
            breakpointController: controller,
            annotator: PluginManager()
        ) { flow in
            flowContinuation.yield(flow)
        }
        let proxyPort = try engine.start()
        defer { engine.stop() }

        let clientFD = try SocketSupport.connect(host: "127.0.0.1", port: proxyPort, timeout: 2)
        SocketSupport.configureTimeouts(fd: clientFD, receive: 5, send: 5)
        defer { Darwin.close(clientFD) }

        let request = "GET http://127.0.0.1:\(origin.port)/execute HTTP/1.1\r\nHost: 127.0.0.1:\(origin.port)\r\nConnection: close\r\n\r\n"
        try SocketSupport.sendAll(fd: clientFD, data: Data(request.utf8))

        let requestItems = await waitForPending(controller, count: 1)
        let requestItem = try #require(requestItems.first)
        #expect(controller.resolve(id: requestItem.id, action: .execute))

        let responseText = String(decoding: try readUntilEOF(fd: clientFD), as: UTF8.self)
        #expect(responseText.contains("HTTP/1.1 200 OK"))
        #expect(responseText.contains("{\"message\":\"ok\"}"))

        try? await Task.sleep(nanoseconds: 250_000_000)
        #expect(controller.pendingItems().isEmpty)
        let flow = try await firstTerminalFlow(from: flowStream)
        #expect(flow.statusCode == 200)
        #expect(flow.response?.body.utf8Text == "{\"message\":\"ok\"}")
    }

    @Test func proxyAbortAtRequestBreakpointReturnsBadGateway() async throws {
        let origin = try startOriginServer(responseBody: "{\"message\":\"ok\"}")
        defer { Darwin.close(origin.listenFD) }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PacketLensBreakpointAbortTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = BreakpointRuleStore(fileURL: directory.appendingPathComponent("breakpoints.json"))
        try store.update(
            BreakpointConfiguration(
                isEnabled: true,
                rules: [
                    BreakpointRule(
                        name: "abort",
                        matchPattern: "127.0.0.1",
                        breakOnRequest: true,
                        breakOnResponse: false
                    )
                ]
            )
        )
        let controller = BreakpointController(store: store)

        let (flowStream, flowContinuation) = AsyncStream<CaptureFlow>.makeStream()
        defer { flowContinuation.finish() }
        let engine = ProxyEngine(
            configuration: makeBreakpointConfiguration(),
            breakpointController: controller,
            annotator: PluginManager()
        ) { flow in
            flowContinuation.yield(flow)
        }
        let proxyPort = try engine.start()
        defer { engine.stop() }

        let clientFD = try SocketSupport.connect(host: "127.0.0.1", port: proxyPort, timeout: 2)
        SocketSupport.configureTimeouts(fd: clientFD, receive: 5, send: 5)
        defer { Darwin.close(clientFD) }

        let request = "GET http://127.0.0.1:\(origin.port)/abort HTTP/1.1\r\nHost: 127.0.0.1:\(origin.port)\r\nConnection: close\r\n\r\n"
        try SocketSupport.sendAll(fd: clientFD, data: Data(request.utf8))

        let requestItems = await waitForPending(controller, count: 1)
        let requestItem = try #require(requestItems.first)
        #expect(controller.resolve(id: requestItem.id, action: .abort))

        let responseText = String(decoding: try readUntilEOF(fd: clientFD), as: UTF8.self)
        #expect(responseText.contains("HTTP/1.1 502 Bad Gateway"))
        let flow = try await firstTerminalFlow(from: flowStream)
        #expect(flow.state == .failed)
        #expect(flow.errorMessage?.contains("断点") == true)
    }

    // MARK: - Helpers

    private func makeBreakpointConfiguration() -> ProxyConfiguration {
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
            mitmEnabled: false,
            mitmBypassHosts: [],
            keepAliveTimeout: 5
        )
    }

    private func waitForPending(
        _ controller: BreakpointController,
        count: Int,
        timeout: TimeInterval = 4
    ) async -> [BreakpointPendingItem] {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let items = controller.pendingItems()
            if items.count >= count { return items }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return controller.pendingItems()
    }

    private func firstTerminalFlow(from stream: AsyncStream<CaptureFlow>) async throws -> CaptureFlow {
        var iterator = stream.makeAsyncIterator()
        while let flow = await iterator.next() {
            if flow.state.isTerminal { return flow }
        }
        throw CancellationError()
    }

    private func readUntilEOF(fd: Int32) throws -> Data {
        var data = Data()
        while let chunk = try SocketSupport.receiveChunk(fd: fd) {
            data.append(chunk)
        }
        return data
    }

    private final class BodyBox: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Data?

        func store(_ data: Data) {
            lock.lock()
            value = data
            lock.unlock()
        }

        func load() -> Data? {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
    }

    private func startOriginServer(
        responseBody: String
    ) throws -> (listenFD: Int32, port: UInt16, capturedRequestBody: @Sendable () -> String?) {
        let listener = try SocketSupport.makeListenSocket(host: "127.0.0.1", port: 0)
        SocketSupport.setNonBlocking(fd: listener.fd, enabled: false)
        let listenFD = listener.fd
        let bodyBox = BodyBox()
        let responseData = Data(responseBody.utf8)
        let responseHead = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(responseData.count)\r\nConnection: close\r\n\r\n"

        DispatchQueue.global(qos: .userInitiated).async {
            let client = Darwin.accept(listenFD, nil, nil)
            guard client >= 0 else { return }
            SocketSupport.configureTimeouts(fd: client, receive: 3, send: 3)
            defer { Darwin.close(client) }
            do {
                let (headData, initialBody) = try SocketSupport.readHTTPHead(
                    fd: client,
                    initial: Data(),
                    maxBytes: 64 * 1024
                )
                let head = try HTTPMessageParser.parseRequestHead(headData)
                var body = initialBody
                if let length = HTTPMessageParser.contentLength(of: head.headers), length > 0 {
                    while body.count < length {
                        guard let chunk = try SocketSupport.receiveChunk(fd: client) else { break }
                        body.append(chunk)
                    }
                }
                bodyBox.store(body)
                try SocketSupport.sendAll(fd: client, data: Data(responseHead.utf8) + responseData)
            } catch {
                // Assertions in the test report the actual proxy failure.
            }
        }

        return (listenFD, listener.port, { bodyBox.load().map { String(decoding: $0, as: UTF8.self) } })
    }
}

private extension BreakpointPendingItem {
    var bodyText: String {
        String(decoding: requestBody, as: UTF8.self)
    }

    var responseBodyText: String {
        String(decoding: responseBody, as: UTF8.self)
    }
}
