import Darwin
import Testing
@testable import PacketLensCore

@Suite("MCP mock engine and server")
struct MCPMockTests {
    @Test func parameterSwitchSelectsNewAndOldCases() throws {
        let store = try makeStore()
        defer { try? FileManager.default.removeItem(at: store.fileURL.deletingLastPathComponent()) }

        let newCase = MockResponseCase(name: "new-style", body: "{\"style\":\"new\"}")
        let oldCase = MockResponseCase(name: "old-style", body: "{\"style\":\"old\"}")
        let endpoint = MockEndpoint(
            name: "items_list",
            method: "GET",
            matchPattern: "api.example.com/v1/items",
            defaultCaseID: oldCase.id,
            parameterRoutes: [
                MockParameterRoute(
                    source: .query,
                    key: "view_style",
                    entries: [
                        MockParameterRouteEntry(value: "1", caseID: newCase.id),
                        MockParameterRouteEntry(value: "0", caseID: oldCase.id)
                    ],
                    fallbackCaseID: oldCase.id
                )
            ],
            cases: [newCase, oldCase]
        )
        try store.update(MockConfiguration(isEnabled: true, endpoints: [endpoint]))

        var target = ResolvedRequestTarget(
            scheme: "https",
            host: "api.example.com",
            port: 443,
            originFormPath: "/v1/items?view_style=1"
        )
        var resolution = store.resolve(MockRequestContext(method: "GET", target: target))
        #expect(resolution?.responseCase.id == newCase.id)
        #expect(resolution?.reason == .parameter)

        target = ResolvedRequestTarget(
            scheme: "https",
            host: "api.example.com",
            port: 443,
            originFormPath: "/v1/items?view_style=0"
        )
        resolution = store.resolve(MockRequestContext(method: "GET", target: target))
        #expect(resolution?.responseCase.id == oldCase.id)

        target = ResolvedRequestTarget(
            scheme: "https",
            host: "api.example.com",
            port: 443,
            originFormPath: "/v1/items?view_style=unknown"
        )
        resolution = store.resolve(MockRequestContext(method: "GET", target: target))
        #expect(resolution?.responseCase.id == oldCase.id)
    }

    @Test func cycleStrategyRotatesAndPreviewDoesNotAdvance() throws {
        let store = try makeStore()
        defer { try? FileManager.default.removeItem(at: store.fileURL.deletingLastPathComponent()) }

        let first = MockResponseCase(name: "A", body: "{\"case\":\"A\"}")
        let second = MockResponseCase(name: "B", body: "{\"case\":\"B\"}")
        let endpoint = MockEndpoint(
            name: "server-cases",
            matchPattern: "api.example.com/v1/items",
            strategy: .cycle,
            cases: [first, second]
        )
        try store.update(MockConfiguration(isEnabled: true, endpoints: [endpoint]))
        let context = MockRequestContext(
            method: "GET",
            target: ResolvedRequestTarget(scheme: "https", host: "api.example.com", port: 443, originFormPath: "/v1/items")
        )

        #expect(store.preview(context)?.responseCase.id == first.id)
        #expect(store.preview(context)?.responseCase.id == first.id)
        #expect(store.resolve(context)?.responseCase.id == first.id)
        #expect(store.resolve(context)?.responseCase.id == second.id)
        #expect(store.resolve(context)?.responseCase.id == first.id)

        store.resetCycle(endpointID: endpoint.id)
        #expect(store.resolve(context)?.responseCase.id == first.id)
    }

    @Test func compositeScenarioOverridesMultipleEndpoints() throws {
        let store = try makeStore()
        defer { try? FileManager.default.removeItem(at: store.fileURL.deletingLastPathComponent()) }

        let itemsDefault = MockResponseCase(name: "items-default", body: "{\"items\":\"default\"}")
        let itemsScenario = MockResponseCase(name: "items-scene", body: "{\"items\":\"scene\"}")
        let accountDefault = MockResponseCase(name: "account-default", body: "{\"account\":\"default\"}")
        let accountScenario = MockResponseCase(name: "account-empty", body: "{\"account\":\"scene\"}")
        let itemsEndpoint = MockEndpoint(
            name: "items",
            matchPattern: "api.example.com/v1/items",
            defaultCaseID: itemsDefault.id,
            cases: [itemsDefault, itemsScenario]
        )
        let accountEndpoint = MockEndpoint(
            name: "account",
            matchPattern: "api.example.com/v1/account",
            defaultCaseID: accountDefault.id,
            cases: [accountDefault, accountScenario]
        )
        let scenario = MockScenario(
            name: "空态联调场景",
            description: "列表与账户同时返回空态",
            bindings: [
                MockScenarioBinding(endpointID: itemsEndpoint.id, caseID: itemsScenario.id),
                MockScenarioBinding(endpointID: accountEndpoint.id, caseID: accountScenario.id)
            ]
        )
        try store.update(
            MockConfiguration(
                isEnabled: true,
                activeScenarioID: scenario.id,
                endpoints: [itemsEndpoint, accountEndpoint],
                scenarios: [scenario]
            )
        )

        let itemsContext = MockRequestContext(
            method: "GET",
            target: ResolvedRequestTarget(scheme: "https", host: "api.example.com", port: 443, originFormPath: "/v1/items")
        )
        let accountContext = MockRequestContext(
            method: "GET",
            target: ResolvedRequestTarget(scheme: "https", host: "api.example.com", port: 443, originFormPath: "/v1/account")
        )
        let itemsResolution = store.resolve(itemsContext)
        let accountResolution = store.resolve(accountContext)
        #expect(itemsResolution?.responseCase.id == itemsScenario.id)
        #expect(itemsResolution?.reason == .scenario)
        #expect(itemsResolution?.scenario?.id == scenario.id)
        #expect(accountResolution?.responseCase.id == accountScenario.id)

        _ = try store.mutate { $0.activeScenarioID = nil }
        #expect(store.resolve(itemsContext)?.responseCase.id == itemsDefault.id)
        #expect(store.resolve(accountContext)?.responseCase.id == accountDefault.id)
    }

    @Test func conditionalCaseMatchesNestedBodyJSON() throws {
        let store = try makeStore()
        defer { try? FileManager.default.removeItem(at: store.fileURL.deletingLastPathComponent()) }

        let fallback = MockResponseCase(name: "fallback", body: "{\"matched\":false}")
        let conditional = MockResponseCase(
            name: "feature-on",
            body: "{\"matched\":true}",
            conditions: [
                MockCondition(source: .bodyJSON, key: "feature.enabled", op: .equals, value: "1"),
                MockCondition(source: .header, key: "X-Debug", op: .exists)
            ]
        )
        let endpoint = MockEndpoint(
            name: "conditional",
            method: "POST",
            matchPattern: "api.example.com/v1/items",
            strategy: .conditional,
            defaultCaseID: fallback.id,
            cases: [fallback, conditional]
        )
        try store.update(MockConfiguration(isEnabled: true, endpoints: [endpoint]))

        let target = ResolvedRequestTarget(scheme: "https", host: "api.example.com", port: 443, originFormPath: "/v1/items")
        let matching = store.resolve(MockRequestContext(
            method: "POST",
            target: target,
            headers: [HTTPHeader(name: "X-Debug", value: "1")],
            body: Data("{\"feature\":{\"enabled\":1}}".utf8)
        ))
        #expect(matching?.responseCase.id == conditional.id)
        #expect(matching?.reason == .conditional)

        let nonMatching = store.resolve(MockRequestContext(
            method: "POST",
            target: target,
            body: Data("{\"feature\":{\"enabled\":0}}".utf8)
        ))
        #expect(nonMatching?.responseCase.id == fallback.id)
    }

    @Test func proxyEngineReturnsMockWithoutUpstream() async throws {
        let store = try makeStore()
        defer { try? FileManager.default.removeItem(at: store.fileURL.deletingLastPathComponent()) }

        let newCase = MockResponseCase(
            name: "new-style",
            statusCode: 201,
            reason: "Created",
            headers: [HTTPHeader(name: "X-Case", value: "new")],
            body: "{\"items\":[1,2,3]}"
        )
        let oldCase = MockResponseCase(name: "old-style", body: "{\"items\":[1]}")
        let endpoint = MockEndpoint(
            name: "items_list",
            matchPattern: "api.example.com/v1/items",
            defaultCaseID: oldCase.id,
            parameterRoutes: [
                MockParameterRoute(
                    key: "view_style",
                    entries: [MockParameterRouteEntry(value: "1", caseID: newCase.id)],
                    fallbackCaseID: oldCase.id
                )
            ],
            cases: [newCase, oldCase]
        )
        try store.update(MockConfiguration(isEnabled: true, endpoints: [endpoint]))

        let (flowStream, continuation) = AsyncStream<CaptureFlow>.makeStream()
        defer { continuation.finish() }
        var configuration = ProxyConfiguration()
        configuration.port = 0
        configuration.allowLANConnections = false
        configuration.mitmEnabled = false
        let engine = ProxyEngine(
            configuration: configuration,
            mockStore: store,
            annotator: PluginManager()
        ) { flow in
            continuation.yield(flow)
        }
        let proxyPort = try engine.start()
        defer { engine.stop() }

        let fd = try SocketSupport.connect(host: "127.0.0.1", port: proxyPort, timeout: 2)
        SocketSupport.configureTimeouts(fd: fd, receive: 3, send: 3)
        defer { Darwin.close(fd) }
        let request = "GET http://api.example.com/v1/items?view_style=1 HTTP/1.1\r\nHost: api.example.com\r\nConnection: close\r\n\r\n"
        try SocketSupport.sendAll(fd: fd, data: Data(request.utf8))
        let rawResponse = try readUntilEOF(fd: fd)
        let responseText = String(decoding: rawResponse, as: UTF8.self)
        #expect(responseText.contains("HTTP/1.1 201 Created"))
        #expect(responseText.contains("X-Case: new"))
        #expect(responseText.contains("X-PacketLens-Mock: items_list"))
        #expect(responseText.contains("{\"items\":[1,2,3]}"))

        let flow = try await firstFlow(from: flowStream)
        #expect(flow.mappingKind == .mock)
        #expect(flow.mappedRuleName?.contains("new-style") == true)
        #expect(flow.statusCode == 201)
        #expect(flow.response?.body.utf8Text == "{\"items\":[1,2,3]}")
    }

    @Test func mcpToolServiceConfiguresParameterSwitchAndScenario() throws {
        let store = try makeStore()
        defer { try? FileManager.default.removeItem(at: store.fileURL.deletingLastPathComponent()) }
        let service = MCPMockToolService(store: store)

        try callOK(service, "mock_set_enabled", ["enabled": true])
        let endpointResult = try callObject(service, "mock_upsert_endpoint", [
            "name": "items_list",
            "matchPattern": "api.example.com/v1/items",
            "method": "GET",
            "strategy": "fixed"
        ])
        let endpointID = try #require((endpointResult["endpoint"] as? [String: Any])?["id"] as? String)

        let newCase = try callObject(service, "mock_upsert_case", [
            "endpointId": endpointID,
            "name": "new-style",
            "body": ["style": "new", "items": [1, 2, 3]]
        ])
        let newCaseID = try #require((newCase["case"] as? [String: Any])?["id"] as? String)
        let oldCase = try callObject(service, "mock_upsert_case", [
            "endpointId": endpointID,
            "name": "old-style",
            "body": ["style": "old", "items": [1]]
        ])
        let oldCaseID = try #require((oldCase["case"] as? [String: Any])?["id"] as? String)

        try callOK(service, "mock_upsert_parameter_route", [
            "endpointId": endpointID,
            "source": "query",
            "key": "view_style",
            "routes": ["1": newCaseID, "0": oldCaseID],
            "fallbackCaseId": oldCaseID
        ])

        let previewNew = try callObject(service, "mock_preview_match", [
            "method": "GET",
            "url": "https://api.example.com/v1/items?view_style=1"
        ])
        #expect(previewNew["matched"] as? Bool == true)
        #expect(previewNew["caseName"] as? String == "new-style")
        #expect(previewNew["reason"] as? String == "parameter")

        let accountEndpoint = try callObject(service, "mock_upsert_endpoint", [
            "name": "account",
            "matchPattern": "api.example.com/v1/account"
        ])
        let accountID = try #require((accountEndpoint["endpoint"] as? [String: Any])?["id"] as? String)
        let accountCase = try callObject(service, "mock_upsert_case", [
            "endpointId": accountID,
            "name": "empty-account",
            "body": ["empty": true]
        ])
        let accountCaseID = try #require((accountCase["case"] as? [String: Any])?["id"] as? String)

        let scenario = try callObject(service, "mock_upsert_scenario", [
            "name": "空态联调",
            "activate": true,
            "bindings": [
                ["endpointId": endpointID, "caseId": newCaseID],
                ["endpointId": accountID, "caseId": accountCaseID]
            ]
        ])
        #expect((scenario["scenario"] as? [String: Any])?["name"] as? String == "空态联调")

        let previewScenario = try callObject(service, "mock_preview_match", [
            "method": "GET",
            "url": "https://api.example.com/v1/items?view_style=0"
        ])
        #expect(previewScenario["caseName"] as? String == "new-style")
        #expect(previewScenario["reason"] as? String == "scenario")
        #expect(previewScenario["scenarioName"] as? String == "空态联调")
    }

    @Test func mcpHTTPServerHandlesInitializeListAndToolCall() async throws {
        let store = try makeStore()
        defer { try? FileManager.default.removeItem(at: store.fileURL.deletingLastPathComponent()) }
        let server = MCPMockServer(mockStore: store, host: "127.0.0.1", port: 0)
        let port = try server.start()
        defer { server.stop() }

        let initialize = try await postMCP(
            port: port,
            payload: [
                "jsonrpc": "2.0",
                "id": 1,
                "method": "initialize",
                "params": [
                    "protocolVersion": "2025-03-26",
                    "capabilities": [:],
                    "clientInfo": ["name": "Packetz", "version": "1.0"]
                ]
            ]
        )
        let initializeResult = try #require(initialize["result"] as? [String: Any])
        #expect((initializeResult["serverInfo"] as? [String: Any])?["name"] as? String == MCPMetadata.serverName)
        #expect((initializeResult["capabilities"] as? [String: Any])?["tools"] != nil)

        let toolsList = try await postMCP(
            port: port,
            payload: ["jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": [:]]
        )
        let tools = try #require((toolsList["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        let toolNames = Set(tools.compactMap { $0["name"] as? String })
        #expect(toolNames.contains("mock_upsert_endpoint"))
        #expect(toolNames.contains("mock_upsert_case"))
        #expect(toolNames.contains("mock_upsert_parameter_route"))
        #expect(toolNames.contains("mock_upsert_scenario"))
        #expect(toolNames.contains("mock_preview_match"))

        let statusCall = try await postMCP(
            port: port,
            payload: [
                "jsonrpc": "2.0",
                "id": 3,
                "method": "tools/call",
                "params": ["name": "mock_set_enabled", "arguments": ["enabled": true]]
            ]
        )
        let statusResult = try #require(statusCall["result"] as? [String: Any])
        #expect(statusResult["isError"] as? Bool == false)
        let content = try #require(statusResult["content"] as? [[String: Any]])
        let text = try #require(content.first?["text"] as? String)
        #expect(text.contains("\"mockEnabled\" : true"))
        #expect(store.snapshot().isEnabled)
    }

    private func makeStore() throws -> MockRuleStore {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PacketLensMockTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return MockRuleStore(fileURL: directory.appendingPathComponent("mocks.json"))
    }

    private func callOK(_ service: MCPMockToolService, _ name: String, _ arguments: [String: Any]) throws {
        let result = service.call(name: name, arguments: arguments)
        #expect(!result.isError, "\(name) failed: \(result.text)")
    }

    private func callObject(_ service: MCPMockToolService, _ name: String, _ arguments: [String: Any]) throws -> [String: Any] {
        let result = service.call(name: name, arguments: arguments)
        #expect(!result.isError, "\(name) failed: \(result.text)")
        let data = Data(result.text.utf8)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func postMCP(port: UInt16, payload: [String: Any]) async throws -> [String: Any] {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/mcp")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await URLSession.shared.data(for: request)
        let httpResponse = try #require(response as? HTTPURLResponse)
        #expect(httpResponse.statusCode == 200)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func firstFlow(from stream: AsyncStream<CaptureFlow>) async throws -> CaptureFlow {
        for await flow in stream where flow.state.isTerminal {
            return flow
        }
        throw TestTimeoutError()
    }

    private func readUntilEOF(fd: Int32) throws -> Data {
        var result = Data()
        while let chunk = try SocketSupport.receiveChunk(fd: fd) {
            result.append(chunk)
        }
        return result
    }
}

private struct TestTimeoutError: Error {}
