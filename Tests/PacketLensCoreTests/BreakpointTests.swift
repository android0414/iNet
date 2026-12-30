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

    @Test func codecKeepsExistingPercentEscapesWhenResolvingURLs() throws {
        // A raw `|` (kept as-is by older clients) must not cause Foundation to re-encode
        // the already-escaped JSON parameter into `%257B...`.
        let url = "http://api.example.com/v1/items?pagingParams=%7B%22page%22%3A1%7D&tag=a|b&q=%E4%B8%AD"
        let target = try #require(ComposeRequestCodec.resolvedTarget(from: url))
        #expect(target.host == "api.example.com")
        #expect(target.port == 80)
        #expect(target.originFormPath.contains("pagingParams=%7B%22page%22%3A1%7D"))
        #expect(target.originFormPath.contains("tag=a%7Cb"))
        #expect(target.originFormPath.contains("q=%E4%B8%AD"))
        #expect(!target.originFormPath.contains("%257B"))

        // A plain URL still resolves exactly as before.
        let plain = try #require(ComposeRequestCodec.resolvedTarget(from: "https://example.com:8443/a/b?x=1&y=2"))
        #expect(plain.scheme == "https")
        #expect(plain.port == 8443)
        #expect(plain.originFormPath == "/a/b?x=1&y=2")
    }

    @Test func codecEncodesEditedQueryAndFormValuesWithoutBreakingContract() throws {
        let url = "http://api.example.com/v1/items?page=1&pagingParams=%7B%22a%22%3A1%7D"
        var pairs = ComposeRequestCodec.queryPairs(from: url)
        #expect(pairs.map(\.key) == ["page", "pagingParams"])
        pairs[0].value = "2"
        pairs.append(ReplayKeyValuePair(key: "q", value: "hello world"))
        pairs.append(ReplayKeyValuePair(key: "tag", value: "a&b=c"))
        let rebuilt = ComposeRequestCodec.url(url, replacingQueryPairs: pairs)
        #expect(rebuilt.contains("page=2"))
        #expect(rebuilt.contains("pagingParams=%7B%22a%22%3A1%7D"))
        #expect(!rebuilt.contains("%257B"))
        #expect(rebuilt.contains("q=hello%20world"))
        #expect(rebuilt.contains("tag=a%26b%3Dc"))

        // Unedited form parameters round-trip byte for byte.
        let form = "page=1&pagingParams=%7B%22session_id%22%3A%22abc%22%7D&flag"
        let formPairs = ComposeRequestCodec.formPairs(from: form)
        #expect(ComposeRequestCodec.formBody(from: formPairs) == form)

        // Edited form values get encoded so `&`/`=`/spaces cannot split the body.
        var editedForm = formPairs
        editedForm.append(ReplayKeyValuePair(key: "note", value: "a&b=中文 词"))
        let serialized = ComposeRequestCodec.formBody(from: editedForm)
        #expect(serialized.contains("pagingParams=%7B%22session_id%22%3A%22abc%22%7D"))
        #expect(serialized.contains("note=a%26b%3D%E4%B8%AD%E6%96%87%20%E8%AF%8D"))
    }

    @Test func replayBuilderDoesNotDoubleEncodeSpecialCharactersInURL() throws {
        let urlString = "http://api.example.com/v1/items?pagingParams=%7B%22page%22%3A1%7D&tag=a|b"
        let request = try FlowReplayBuilder.buildRequest(
            method: "GET",
            urlString: urlString,
            headers: [],
            body: Data()
        )
        let absolute = try #require(request.url?.absoluteString)
        #expect(absolute.contains("pagingParams=%7B%22page%22%3A1%7D"))
        #expect(absolute.contains("tag=a%7Cb"))
        #expect(!absolute.contains("%257B"))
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
        // Response 阶段应看到 Request 断点里改过的请求体，而不是原始请求体。
        #expect(responseItem.bodyText == "original=2")
        #expect(responseItem.requestHeaders.firstValue(named: "X-Breakpoint") == "request")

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

    @Test func proxyRequestBreakpointEditedQueryReachesUpstreamIntact() async throws {
        let origin = try startOriginServer(responseBody: "{\"message\":\"ok\"}")
        defer { Darwin.close(origin.listenFD) }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PacketLensBreakpointQueryTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = BreakpointRuleStore(fileURL: directory.appendingPathComponent("breakpoints.json"))
        try store.update(
            BreakpointConfiguration(
                isEnabled: true,
                rules: [
                    BreakpointRule(
                        name: "query-edit",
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

        // The original request already contains a percent-encoded JSON value and a raw `|`.
        let originalTarget = "/items?pagingParams=%7B%22page%22%3A1%7D&tag=a|b&count=1"
        let request = "GET http://127.0.0.1:\(origin.port)\(originalTarget) HTTP/1.1\r\nHost: 127.0.0.1:\(origin.port)\r\nConnection: close\r\n\r\n"
        try SocketSupport.sendAll(fd: clientFD, data: Data(request.utf8))

        let requestItems = await waitForPending(controller, count: 1)
        let requestItem = try #require(requestItems.first)

        // The editor shows the original URL; the user edits one parameter to a value with
        // characters that must be percent-encoded, plus a fresh JSON parameter.
        let editedURL = "http://127.0.0.1:\(origin.port)/items?pagingParams=%7B%22page%22%3A2%7D&tag=hello world&count=1"
        let edit = BreakpointRequestEdit(
            method: "GET",
            url: editedURL,
            headers: requestItem.requestHeaders,
            body: Data()
        )
        #expect(controller.resolve(id: requestItem.id, action: .proceed, requestEdit: edit))

        _ = try readUntilEOF(fd: clientFD)
        _ = try await firstTerminalFlow(from: flowStream)

        let capturedHead = try #require(origin.capturedHead())
        #expect(capturedHead.target.contains("pagingParams=%7B%22page%22%3A2%7D"))
        #expect(capturedHead.target.contains("tag=hello%20world"))
        #expect(!capturedHead.target.contains("%257B"))
    }

    @Test func breakpointResumeAfterUpstreamKeepAliveTimeoutReconnects() async throws {
        // Reproduces Broken pipe (32): a pooled upstream keep-alive connection can be
        // closed by the server while a request is paused at a breakpoint. Resuming must
        // not write to that dead socket; the proxy should open a fresh upstream.
        let origin = try startKeepAliveThenCloseOriginServer()
        defer { Darwin.close(origin.listenFD) }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PacketLensBreakpointKeepAliveTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = BreakpointRuleStore(fileURL: directory.appendingPathComponent("breakpoints.json"))
        try store.update(
            BreakpointConfiguration(
                isEnabled: true,
                rules: [
                    BreakpointRule(
                        name: "keepalive",
                        matchPattern: "127.0.0.1:\(origin.port)/second",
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

        let request1 = "GET http://127.0.0.1:\(origin.port)/first HTTP/1.1\r\nHost: 127.0.0.1:\(origin.port)\r\nConnection: keep-alive\r\n\r\n"
        try SocketSupport.sendAll(fd: clientFD, data: Data(request1.utf8))
        let firstResponse = try readResponse(fd: clientFD)
        #expect(String(decoding: firstResponse.head, as: UTF8.self).contains("200 OK"))

        // Second request reuses the same client connection and hits the breakpoint.
        let request2 = "GET http://127.0.0.1:\(origin.port)/second HTTP/1.1\r\nHost: 127.0.0.1:\(origin.port)\r\nConnection: close\r\n\r\n"
        try SocketSupport.sendAll(fd: clientFD, data: Data(request2.utf8))

        let pending = await waitForPending(controller, count: 1)
        let item = try #require(pending.first)

        // Give the origin time to close its idle keep-alive connection while we are paused.
        try? await Task.sleep(nanoseconds: 400_000_000)

        #expect(controller.resolve(id: item.id, action: .proceed))

        let secondResponse = try readResponse(fd: clientFD)
        let headText = String(decoding: secondResponse.head, as: UTF8.self)
        #expect(headText.contains("200 OK"))
        #expect(!headText.contains("502"))
        #expect(String(decoding: secondResponse.body, as: UTF8.self).contains("OK"))

        let flows = try await collectTerminalFlows(from: flowStream, count: 2)
        #expect(flows.last?.statusCode == 200)
        #expect(flows.last?.errorMessage == nil)
    }

    @Test func clientDisconnectDuringResponseBreakpointKeepsOriginStatusInsteadOf502() async throws {
        let origin = try startOriginServer(responseBody: "{\"message\":\"ok\"}")
        defer { Darwin.close(origin.listenFD) }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PacketLensBreakpointClientGoneTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = BreakpointRuleStore(fileURL: directory.appendingPathComponent("breakpoints.json"))
        try store.update(
            BreakpointConfiguration(
                isEnabled: true,
                rules: [
                    BreakpointRule(
                        name: "response-only",
                        matchPattern: "127.0.0.1",
                        breakOnRequest: false,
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

        let request = "GET http://127.0.0.1:\(origin.port)/gone HTTP/1.1\r\nHost: 127.0.0.1:\(origin.port)\r\nConnection: close\r\n\r\n"
        try SocketSupport.sendAll(fd: clientFD, data: Data(request.utf8))

        let pending = await waitForPending(controller, count: 1)
        #expect(pending.count == 1)
        #expect(pending.first?.phase == .response)

        // Simulate the phone giving up while paused (client closes the socket).
        Darwin.close(clientFD)

        // The pending breakpoint must be withdrawn automatically once the disconnect is seen.
        let deadline = Date().addingTimeInterval(3)
        while !controller.pendingItems().isEmpty, Date() < deadline {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(controller.pendingItems().isEmpty)

        let flow = try await firstTerminalFlow(from: flowStream)
        #expect(flow.statusCode == 200)
        #expect(flow.errorMessage == nil)
        #expect(flow.note?.contains("客户端已断开") == true)
    }

    @Test func clientDisconnectDuringRequestBreakpointWithdrawsPendingItem() async throws {
        let origin = try startOriginServer(responseBody: "{\"message\":\"ok\"}")
        defer { Darwin.close(origin.listenFD) }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PacketLensBreakpointClientGoneReqTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = BreakpointRuleStore(fileURL: directory.appendingPathComponent("breakpoints.json"))
        try store.update(
            BreakpointConfiguration(
                isEnabled: true,
                rules: [
                    BreakpointRule(
                        name: "request-only",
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
        let request = "GET http://127.0.0.1:\(origin.port)/going HTTP/1.1\r\nHost: 127.0.0.1:\(origin.port)\r\nConnection: close\r\n\r\n"
        try SocketSupport.sendAll(fd: clientFD, data: Data(request.utf8))

        let pending = await waitForPending(controller, count: 1)
        #expect(pending.count == 1)
        #expect(pending.first?.phase == .request)

        Darwin.close(clientFD)

        let deadline = Date().addingTimeInterval(3)
        while controller.pendingItems().count > 0, Date() < deadline {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(controller.pendingItems().isEmpty)

        let flow = try await firstTerminalFlow(from: flowStream)
        #expect(flow.statusCode == nil)
        #expect(flow.errorMessage == nil)
        #expect(flow.note?.contains("客户端已断开") == true)
    }

    @Test func largeMockResponseIsCapturedIntactForJSONDisplay() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PacketLensLargeMockTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        // A JSON response larger than the 64 KB capture limit used by the test config.
        // Capturing only the first N bytes would produce unparseable JSON in the UI.
        let item = String(repeating: "x", count: 40_000)
        let bigBody = "{\"items\":[\"\(item)\",\"\(item)\"]}"
        #expect(bigBody.utf8.count > 64 * 1024)

        let mockStore = MockRuleStore(fileURL: root.appendingPathComponent("mocks.json"))
        let mockCase = MockResponseCase(
            name: "large",
            contentType: "application/json; charset=utf-8",
            body: bigBody
        )
        let endpoint = MockEndpoint(
            name: "large-mock",
            matchPattern: "127.0.0.1",
            includeSubpaths: true,
            defaultCaseID: mockCase.id,
            cases: [mockCase]
        )
        try mockStore.update(MockConfiguration(isEnabled: true, endpoints: [endpoint]))

        let (flowStream, flowContinuation) = AsyncStream<CaptureFlow>.makeStream()
        defer { flowContinuation.finish() }
        let engine = ProxyEngine(
            configuration: makeBreakpointConfiguration(),
            mockStore: mockStore,
            annotator: PluginManager()
        ) { flow in
            flowContinuation.yield(flow)
        }
        let proxyPort = try engine.start()
        defer { engine.stop() }

        let clientFD = try SocketSupport.connect(host: "127.0.0.1", port: proxyPort, timeout: 2)
        SocketSupport.configureTimeouts(fd: clientFD, receive: 5, send: 5)
        defer { Darwin.close(clientFD) }

        let request = "GET http://127.0.0.1:45998/large HTTP/1.1\r\nHost: 127.0.0.1:45998\r\nConnection: close\r\n\r\n"
        try SocketSupport.sendAll(fd: clientFD, data: Data(request.utf8))

        let responseText = String(decoding: try readUntilEOF(fd: clientFD), as: UTF8.self)
        #expect(responseText.contains("HTTP/1.1 200 OK"))

        let flow = try await firstTerminalFlow(from: flowStream)
        let captured = try #require(flow.response?.body.utf8Text)
        #expect(flow.mappingKind == .mock)
        #expect(captured == bigBody)
        #expect(flow.response?.body.isTruncated == false)
        #expect((try? JSONSerialization.jsonObject(with: Data(captured.utf8))) != nil)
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

    @Test func cancellingPendingBreakpointsReleasesClientWithBadGateway() async throws {
        let origin = try startOriginServer(responseBody: "{\"message\":\"ok\"}")
        defer { Darwin.close(origin.listenFD) }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PacketLensBreakpointCloseTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = BreakpointRuleStore(fileURL: directory.appendingPathComponent("breakpoints.json"))
        try store.update(
            BreakpointConfiguration(
                isEnabled: true,
                rules: [
                    BreakpointRule(
                        name: "close-abort",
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

        let request = "GET http://127.0.0.1:\(origin.port)/close HTTP/1.1\r\nHost: 127.0.0.1:\(origin.port)\r\nConnection: close\r\n\r\n"
        try SocketSupport.sendAll(fd: clientFD, data: Data(request.utf8))

        let pending = await waitForPending(controller, count: 1)
        #expect(pending.count == 1)

        // Simulates the user closing the breakpoint window (⌘W / red close button).
        controller.cancelAll()
        #expect(controller.pendingItems().isEmpty)

        let responseText = String(decoding: try readUntilEOF(fd: clientFD), as: UTF8.self)
        #expect(responseText.contains("HTTP/1.1 502 Bad Gateway"))
        let flow = try await firstTerminalFlow(from: flowStream)
        #expect(flow.state == .failed)
        #expect(flow.errorMessage?.contains("断点") == true)

        // The proxy is still usable: a new connection still goes through.
        let clientFD2 = try SocketSupport.connect(host: "127.0.0.1", port: proxyPort, timeout: 2)
        SocketSupport.configureTimeouts(fd: clientFD2, receive: 5, send: 5)
        defer { Darwin.close(clientFD2) }
        let request2 = "GET http://127.0.0.1:\(origin.port)/after HTTP/1.1\r\nHost: 127.0.0.1:\(origin.port)\r\nConnection: close\r\n\r\n"
        try SocketSupport.sendAll(fd: clientFD2, data: Data(request2.utf8))
        let pending2 = await waitForPending(controller, count: 1)
        #expect(pending2.count == 1)
        controller.cancelAll()
        _ = try readUntilEOF(fd: clientFD2)
    }

    private func readResponse(fd: Int32) throws -> (head: Data, body: Data) {
        let (head, initial) = try SocketSupport.readHTTPHead(
            fd: fd,
            initial: Data(),
            maxBytes: 64 * 1024
        )
        let parsed = try HTTPMessageParser.parseResponseHead(head)
        let length = HTTPMessageParser.contentLength(of: parsed.headers) ?? 0
        var body = initial
        while body.count < length {
            guard let chunk = try SocketSupport.receiveChunk(fd: fd) else { break }
            body.append(chunk)
        }
        return (head, Data(body.prefix(length)))
    }

    private func collectTerminalFlows(from stream: AsyncStream<CaptureFlow>, count: Int) async throws -> [CaptureFlow] {
        var results: [CaptureFlow] = []
        var iterator = stream.makeAsyncIterator()
        while results.count < count, let flow = await iterator.next() {
            if flow.state.isTerminal {
                results.append(flow)
            }
        }
        return results
    }

    /// Origin that keeps the first connection alive, then closes it (simulating an idle
    /// timeout) and serves the next connection independently.
    private func startKeepAliveThenCloseOriginServer() throws -> (listenFD: Int32, port: UInt16) {
        let listener = try SocketSupport.makeListenSocket(host: "127.0.0.1", port: 0)
        SocketSupport.setNonBlocking(fd: listener.fd, enabled: false)
        let listenFD = listener.fd

        DispatchQueue.global(qos: .userInitiated).async {
            defer { Darwin.close(listenFD) }
            // First connection: answer once, then close after a short idle period.
            do {
                let first = Darwin.accept(listenFD, nil, nil)
                guard first >= 0 else { return }
                SocketSupport.configureTimeouts(fd: first, receive: 3, send: 3)
                let (headData, _) = try SocketSupport.readHTTPHead(fd: first, initial: Data(), maxBytes: 64 * 1024)
                let head = try HTTPMessageParser.parseRequestHead(headData)
                if let length = HTTPMessageParser.contentLength(of: head.headers), length > 0 {
                    _ = try SocketSupport.readExact(fd: first, initial: Data(), count: length, maxBytes: 1_048_576)
                }
                let body = Data("OK".utf8)
                let response = "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: \(body.count)\r\nConnection: keep-alive\r\n\r\n"
                try SocketSupport.sendAll(fd: first, data: Data(response.utf8) + body)
                // Wait long enough for the proxy to receive the response and keep the
                // connection pooled, then close it like an idle timeout would.
                usleep(150_000)
                Darwin.close(first)
            } catch {
                return
            }

            // Second connection: the proxy must reconnect here after detecting the closed
            // pooled connection.
            do {
                let second = Darwin.accept(listenFD, nil, nil)
                guard second >= 0 else { return }
                SocketSupport.configureTimeouts(fd: second, receive: 3, send: 3)
                defer { Darwin.close(second) }
                let (headData, _) = try SocketSupport.readHTTPHead(fd: second, initial: Data(), maxBytes: 64 * 1024)
                let head = try HTTPMessageParser.parseRequestHead(headData)
                if let length = HTTPMessageParser.contentLength(of: head.headers), length > 0 {
                    _ = try SocketSupport.readExact(fd: second, initial: Data(), count: length, maxBytes: 1_048_576)
                }
                let body = Data("OK".utf8)
                let response = "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
                try SocketSupport.sendAll(fd: second, data: Data(response.utf8) + body)
            } catch {
                // Assertions in the test report the actual proxy failure.
            }
        }

        return (listenFD, listener.port)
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
        private var head: ParsedHTTPRequestHead?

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

        func storeHead(_ head: ParsedHTTPRequestHead) {
            lock.lock()
            self.head = head
            lock.unlock()
        }

        func loadHead() -> ParsedHTTPRequestHead? {
            lock.lock()
            defer { lock.unlock() }
            return head
        }
    }

    private func startOriginServer(
        responseBody: String
    ) throws -> (
        listenFD: Int32,
        port: UInt16,
        capturedRequestBody: @Sendable () -> String?,
        capturedHead: @Sendable () -> ParsedHTTPRequestHead?
    ) {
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
                bodyBox.storeHead(head)
                try SocketSupport.sendAll(fd: client, data: Data(responseHead.utf8) + responseData)
            } catch {
                // Assertions in the test report the actual proxy failure.
            }
        }

        return (
            listenFD,
            listener.port,
            { bodyBox.load().map { String(decoding: $0, as: UTF8.self) } },
            { bodyBox.loadHead() }
        )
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
