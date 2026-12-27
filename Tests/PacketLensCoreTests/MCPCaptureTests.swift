import Testing
@testable import PacketLensCore

@Suite("MCP capture data access")
struct MCPCaptureTests {
    @Test func captureQueryFiltersByDomainIPMethodPathBodyAndTime() throws {
        let flows = sampleFlows()

        let postExample = CaptureFlowMatcher.apply(
            to: flows,
            query: try CaptureFlowQuery(arguments: [
                "hosts": ["*.example.com"],
                "methods": ["POST"]
            ])
        )
        #expect(postExample.flows.map(\.sequence) == [271])

        let ipMatch = CaptureFlowMatcher.apply(
            to: flows,
            query: try CaptureFlowQuery(arguments: ["ips": ["192.0.2.10"]])
        )
        #expect(ipMatch.flows.map(\.sequence) == [273])

        let pathMatch = CaptureFlowMatcher.apply(
            to: flows,
            query: try CaptureFlowQuery(arguments: ["pathPatterns": ["/v1/items"]])
        )
        #expect(pathMatch.flows.map(\.sequence) == [272, 271])

        let requestBodyMatch = CaptureFlowMatcher.apply(
            to: flows,
            query: try CaptureFlowQuery(arguments: [
                "requestBodyContains": ["loadMode=clear"]
            ])
        )
        #expect(requestBodyMatch.flows.map(\.sequence) == [271])

        let responseBodyMatch = CaptureFlowMatcher.apply(
            to: flows,
            query: try CaptureFlowQuery(arguments: [
                "responseBodyContains": ["\"ok\":true"]
            ])
        )
        #expect(responseBodyMatch.flows.map(\.sequence) == [272, 271])

        let queryMatch = CaptureFlowMatcher.apply(
            to: flows,
            query: try CaptureFlowQuery(arguments: [
                "queryContains": ["itemId=2048"]
            ])
        )
        #expect(queryMatch.flows.map(\.sequence) == [271])

        let requestHeaderMatch = CaptureFlowMatcher.apply(
            to: flows,
            query: try CaptureFlowQuery(arguments: [
                "requestHeaderContains": ["content-type: application/x-www-form-urlencoded"]
            ])
        )
        #expect(requestHeaderMatch.flows.map(\.sequence) == [271])

        let responseHeaderMatch = CaptureFlowMatcher.apply(
            to: flows,
            query: try CaptureFlowQuery(arguments: [
                "responseHeaderContains": ["application/json"]
            ])
        )
        #expect(responseHeaderMatch.flows.map(\.sequence) == [272, 271])

        let errorMatch = CaptureFlowMatcher.apply(
            to: flows,
            query: try CaptureFlowQuery(arguments: [
                "onlyErrors": true,
                "keywords": ["health", "500"],
                "matchAllKeywords": true
            ])
        )
        #expect(errorMatch.flows.map(\.sequence) == [273])

        let nestedFilter = CaptureFlowMatcher.apply(
            to: flows,
            query: try CaptureFlowQuery(arguments: [
                "filter": ["hosts": ["cdn.example.com"]]
            ])
        )
        #expect(nestedFilter.flows.map(\.sequence) == [274])

        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let start = base.addingTimeInterval(30)
        let end = base.addingTimeInterval(150)
        let iso = ISO8601DateFormatter().string(from: start)
        let timeMatch = CaptureFlowMatcher.apply(
            to: flows,
            query: try CaptureFlowQuery(arguments: [
                "startedAfter": iso,
                "startedBefore": end.timeIntervalSince1970
            ])
        )
        #expect(timeMatch.flows.map(\.sequence) == [273, 272])

        let paged = CaptureFlowMatcher.apply(
            to: flows,
            query: try CaptureFlowQuery(arguments: [
                "order": "oldest",
                "offset": 1,
                "limit": 2
            ])
        )
        #expect(paged.totalMatched == 4)
        #expect(paged.flows.map(\.sequence) == [272, 273])
    }

    @Test func captureExportWritesTwoFilesInSequenceDateAndPathFolders() throws {
        let flows = sampleFlows()
        let exportRoot = temporaryDirectory("ExportLayout")
        defer { try? FileManager.default.removeItem(at: exportRoot) }

        let report = try CaptureTrafficExporter.export(
            flows: [flows[0], flows[1], flows[2]],
            to: exportRoot,
            groupByPath: true
        )

        #expect(report.items.count == 3)
        let postItem = try #require(report.items.first { $0.flow.sequence == 271 })
        let getItem = try #require(report.items.first { $0.flow.sequence == 272 })
        let failedItem = try #require(report.items.first { $0.flow.sequence == 273 })

        #expect(postItem.relativeFolder.hasPrefix("v1_items/000271_"))
        #expect(getItem.relativeFolder.hasPrefix("v1_items/000272_"))
        #expect(failedItem.relativeFolder.hasPrefix("health/000273_"))
        #expect(
            postItem.folderURL.deletingLastPathComponent()
                == getItem.folderURL.deletingLastPathComponent()
        )

        for item in report.items {
            let files = try FileManager.default.contentsOfDirectory(atPath: item.folderURL.path).sorted()
            #expect(files == ["request.txt", "response.txt"])
        }

        let requestText = try #require(String(data: Data(contentsOf: postItem.requestFileURL), encoding: .utf8))
        #expect(requestText.contains("POST /v1/items?itemId=2048 HTTP/1.1"))
        #expect(requestText.contains("Host: api.example.com"))
        #expect(requestText.contains("Content-Type: application/x-www-form-urlencoded"))
        #expect(requestText.contains("X-PacketLens-Capture-Sequence: 271"))
        #expect(requestText.contains("page=1&loadMode=clear"))

        let responseText = try #require(String(data: Data(contentsOf: postItem.responseFileURL), encoding: .utf8))
        #expect(responseText.contains("HTTP/1.1 200 OK"))
        #expect(responseText.contains("Content-Type: application/json"))
        #expect(responseText.contains("X-PacketLens-Capture-Sequence: 271"))
        #expect(responseText.contains("{\"items\":[{\"id\":1}],\"ok\":true}"))

        let failedResponse = try #require(String(data: Data(contentsOf: failedItem.responseFileURL), encoding: .utf8))
        #expect(failedResponse.contains("HTTP/1.1 0 No Response Captured"))
        #expect(failedResponse.contains("X-PacketLens-Capture-Error: connection refused"))

        let flatRoot = temporaryDirectory("ExportFlat")
        defer { try? FileManager.default.removeItem(at: flatRoot) }
        let flatReport = try CaptureTrafficExporter.export(
            flows: [flows[0]],
            to: flatRoot,
            groupByPath: false
        )
        let flatItem = try #require(flatReport.items.first)
        #expect(!flatItem.relativeFolder.contains("/"))
        #expect(flatItem.relativeFolder.hasPrefix("000271_"))
    }

    @Test func captureToolServiceSearchesGetsStatsExportsAndReadsResources() throws {
        let mockDirectory = temporaryDirectory("MockStore")
        let exportDirectory = temporaryDirectory("Exports")
        defer {
            try? FileManager.default.removeItem(at: mockDirectory)
            try? FileManager.default.removeItem(at: exportDirectory)
        }
        let mockStore = MockRuleStore(fileURL: mockDirectory.appendingPathComponent("mocks.json"))
        let snapshot = CaptureFlowSnapshotStore(flows: sampleFlows())
        let service = MCPMockToolService(
            store: mockStore,
            captureFlowStore: snapshot,
            exportDirectory: exportDirectory
        )

        let toolNames = Set(service.tools().map(\.name))
        #expect(toolNames.contains("capture_search"))
        #expect(toolNames.contains("capture_stats"))
        #expect(toolNames.contains("capture_get"))
        #expect(toolNames.contains("capture_export"))

        let search = try callObject(service, "capture_search", [
            "methods": ["POST"],
            "includeBodyPreviews": true,
            "previewLength": 64
        ])
        #expect(search["totalMatched"] as? Int == 1)
        let searchFlows = try #require(search["flows"] as? [[String: Any]])
        #expect(searchFlows.first?["sequence"] as? Int == 271)
        #expect((searchFlows.first?["requestBodyPreview"] as? String)?.contains("page=1") == true)

        let stats = try callObject(service, "capture_stats", ["hosts": ["api.example.com"]])
        #expect(stats["totalMatched"] as? Int == 2)
        let byHost = try #require(stats["byHost"] as? [[String: Any]])
        #expect(byHost.first?["count"] as? Int == 2)

        let get = try callObject(service, "capture_get", ["sequences": [271]])
        let details = try #require(get["flows"] as? [[String: Any]])
        let detail = try #require(details.first)
        let request = try #require(detail["request"] as? [String: Any])
        let response = try #require(detail["response"] as? [String: Any])
        let requestBody = try #require(request["body"] as? [String: Any])
        let responseBody = try #require(response["body"] as? [String: Any])
        #expect(detail["statusCode"] as? Int == 200)
        #expect(requestBody["text"] as? String == "page=1&loadMode=clear")
        #expect(responseBody["text"] as? String == "{\"items\":[{\"id\":1}],\"ok\":true}")
        let requestHeaders = try #require(request["headers"] as? [[String: Any]])
        #expect(requestHeaders.contains { ($0["name"] as? String) == "Host" })

        let export = try callObject(service, "capture_export", [
            "hosts": ["api.example.com"],
            "folderName": "Batch 01"
        ])
        #expect(export["exportedCount"] as? Int == 2)
        #expect(export["groupByPath"] as? Bool == true)
        let exportRoot = try #require(export["exportRoot"] as? String)
        #expect(exportRoot.hasSuffix("/Batch_01"))
        let exportedItems = try #require(export["items"] as? [[String: Any]])
        let firstExported = try #require(exportedItems.first)
        #expect((firstExported["relativeFolder"] as? String)?.contains("/") == true)
        let requestFile = try #require(firstExported["requestFile"] as? String)
        let responseFile = try #require(firstExported["responseFile"] as? String)
        #expect(FileManager.default.fileExists(atPath: requestFile))
        #expect(FileManager.default.fileExists(atPath: responseFile))

        let resources = service.resourceList()
        #expect(resources.count == 4)
        let firstURI = try #require(resources.first?["uri"] as? String)
        let contents = try service.readResource(uri: firstURI)
        let text = try #require(contents.first?["text"] as? String)
        #expect(text.contains("X-PacketLens-Capture-Sequence: 271") || text.contains("X-PacketLens-Capture-Sequence: 272"))
    }

    @Test func captureExportIncludesEmbeddedResourcesWhenSmall() throws {
        let exportRoot = temporaryDirectory("Embedded")
        defer { try? FileManager.default.removeItem(at: exportRoot) }
        let service = MCPMockToolService(
            store: MockRuleStore(fileURL: nil),
            captureFlowStore: CaptureFlowSnapshotStore(flows: [sampleFlows()[0]]),
            exportDirectory: exportRoot
        )

        let result = service.call(name: "capture_export", arguments: [
            "sequences": [271],
            "groupByPath": false,
            "includeFileContents": true
        ])
        #expect(!result.isError, "capture_export failed: \(result.text)")
        #expect(result.embeddedResources.count == 2)
        let embeddedTexts = result.embeddedResources.compactMap(\.text)
        #expect(embeddedTexts.contains { $0.contains("POST /v1/items") })
        #expect(embeddedTexts.contains { $0.contains("HTTP/1.1 200 OK") })
    }

    @Test func mcpHTTPServerExposesCaptureToolsAndResources() async throws {
        let mockDirectory = temporaryDirectory("HTTPServerMock")
        let exportDirectory = temporaryDirectory("HTTPServerExport")
        defer {
            try? FileManager.default.removeItem(at: mockDirectory)
            try? FileManager.default.removeItem(at: exportDirectory)
        }
        let mockStore = MockRuleStore(fileURL: mockDirectory.appendingPathComponent("mocks.json"))
        let snapshot = CaptureFlowSnapshotStore(flows: sampleFlows())
        let server = MCPMockServer(
            mockStore: mockStore,
            captureFlowStore: snapshot,
            exportDirectory: exportDirectory,
            host: "127.0.0.1",
            port: 0
        )
        let port = try server.start()
        defer { server.stop() }

        let initialize = try await postMCP(port: port, payload: [
            "jsonrpc": "2.0",
            "id": 1,
            "method": "initialize",
            "params": [
                "protocolVersion": "2025-03-26",
                "capabilities": [:],
                "clientInfo": ["name": "Capture Agent", "version": "1.0"]
            ]
        ])
        let initializeResult = try #require(initialize["result"] as? [String: Any])
        let capabilities = try #require(initializeResult["capabilities"] as? [String: Any])
        #expect(capabilities["resources"] != nil)

        let toolsList = try await postMCP(port: port, payload: [
            "jsonrpc": "2.0",
            "id": 2,
            "method": "tools/list",
            "params": [:]
        ])
        let tools = try #require((toolsList["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        let names = Set(tools.compactMap { $0["name"] as? String })
        #expect(names.contains("capture_search"))
        #expect(names.contains("capture_get"))
        #expect(names.contains("capture_export"))

        let searchCall = try await postMCP(port: port, payload: [
            "jsonrpc": "2.0",
            "id": 3,
            "method": "tools/call",
            "params": [
                "name": "capture_search",
                "arguments": ["hosts": ["api.example.com"], "methods": ["POST"]]
            ]
        ])
        let searchContent = try #require((searchCall["result"] as? [String: Any])?["content"] as? [[String: Any]])
        let searchText = try #require(searchContent.first?["text"] as? String)
        #expect(searchText.contains("\"sequence\" : 271"))

        let exportCall = try await postMCP(port: port, payload: [
            "jsonrpc": "2.0",
            "id": 4,
            "method": "tools/call",
            "params": [
                "name": "capture_export",
                "arguments": [
                    "sequences": [271],
                    "groupByPath": false,
                    "includeFileContents": true
                ]
            ]
        ])
        let exportResult = try #require(exportCall["result"] as? [String: Any])
        let exportContent = try #require(exportResult["content"] as? [[String: Any]])
        #expect(exportContent.count == 3)
        #expect(exportContent.filter { ($0["type"] as? String) == "resource" }.count == 2)
        let exportText = try #require(exportContent.first?["text"] as? String)
        #expect(exportText.contains("\"exportedCount\" : 1"))

        let resourcesList = try await postMCP(port: port, payload: [
            "jsonrpc": "2.0",
            "id": 5,
            "method": "resources/list",
            "params": [:]
        ])
        let resources = try #require((resourcesList["result"] as? [String: Any])?["resources"] as? [[String: Any]])
        #expect(resources.count == 2)
        let uri = try #require(resources.first?["uri"] as? String)

        let resourceRead = try await postMCP(port: port, payload: [
            "jsonrpc": "2.0",
            "id": 6,
            "method": "resources/read",
            "params": ["uri": uri]
        ])
        let contents = try #require((resourceRead["result"] as? [String: Any])?["contents"] as? [[String: Any]])
        let resourceText = try #require(contents.first?["text"] as? String)
        #expect(resourceText.contains("X-PacketLens-Capture-Sequence: 271"))
    }

    private func sampleFlows() -> [CaptureFlow] {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let examplePost = makeFlow(
            sequence: 271,
            startedAt: base,
            method: "POST",
            host: "api.example.com",
            port: 443,
            path: "/v1/items?itemId=2048",
            status: 200,
            requestHeaders: [
                HTTPHeader(name: "Host", value: "api.example.com"),
                HTTPHeader(name: "Content-Type", value: "application/x-www-form-urlencoded")
            ],
            requestBody: "page=1&loadMode=clear",
            responseHeaders: [HTTPHeader(name: "Content-Type", value: "application/json")],
            responseBody: "{\"items\":[{\"id\":1}],\"ok\":true}",
            durationMs: 58,
            remoteAddress: "192.0.2.60"
        )
        let exampleGet = makeFlow(
            sequence: 272,
            startedAt: base.addingTimeInterval(60),
            method: "GET",
            host: "api.example.com",
            port: 443,
            path: "/v1/items",
            status: 200,
            requestHeaders: [HTTPHeader(name: "Host", value: "api.example.com")],
            responseHeaders: [HTTPHeader(name: "Content-Type", value: "application/json")],
            responseBody: "{\"items\":[{\"id\":2}],\"ok\":true}",
            durationMs: 44,
            remoteAddress: "192.0.2.60"
        )
        let failedIP = makeFlow(
            sequence: 273,
            startedAt: base.addingTimeInterval(120),
            method: "GET",
            scheme: "http",
            host: "192.0.2.10",
            port: 80,
            path: "/health",
            status: 500,
            responseBody: nil,
            durationMs: 120,
            remoteAddress: "192.0.2.10",
            errorMessage: "connection refused"
        )
        let cdn = makeFlow(
            sequence: 274,
            startedAt: base.addingTimeInterval(180),
            method: "GET",
            host: "cdn.example.com",
            port: 443,
            path: "/assets/app.js",
            status: 200,
            responseHeaders: [HTTPHeader(name: "Content-Type", value: "application/javascript")],
            responseBody: "console.log('ok')",
            durationMs: 20,
            remoteAddress: "203.0.113.9"
        )
        return [examplePost, exampleGet, failedIP, cdn]
    }

    private func makeFlow(
        sequence: Int,
        startedAt: Date,
        method: String,
        scheme: String = "https",
        host: String,
        port: UInt16,
        path: String,
        status: Int?,
        requestHeaders: [HTTPHeader] = [],
        requestBody: String = "",
        responseHeaders: [HTTPHeader] = [],
        responseBody: String?,
        durationMs: Double,
        remoteAddress: String?,
        errorMessage: String? = nil
    ) -> CaptureFlow {
        let response: HTTPResponseSnapshot? = responseBody.map { body in
            HTTPResponseSnapshot(
                protocolVersion: "HTTP/1.1",
                headers: responseHeaders,
                body: HTTPBody(data: Data(body.utf8))
            )
        }
        return CaptureFlow(
            sequence: sequence,
            startedAt: startedAt,
            durationMs: durationMs,
            kind: scheme == "https" ? .https : .http,
            scheme: scheme,
            host: host,
            port: port,
            method: method,
            path: path,
            statusCode: status,
            protocolVersion: "HTTP/1.1",
            request: HTTPRequestSnapshot(
                protocolVersion: "HTTP/1.1",
                headers: requestHeaders,
                body: HTTPBody(data: Data(requestBody.utf8))
            ),
            response: response,
            requestBytes: 100 + requestBody.utf8.count,
            responseBytes: responseBody?.utf8.count ?? 0,
            errorMessage: errorMessage,
            state: response == nil ? .failed : .completed,
            remoteAddress: remoteAddress
        )
    }

    private func temporaryDirectory(_ suffix: String) -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("PacketLensCaptureTests-\(suffix)-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func callObject(
        _ service: MCPMockToolService,
        _ name: String,
        _ arguments: [String: Any]
    ) throws -> [String: Any] {
        let result = service.call(name: name, arguments: arguments)
        #expect(!result.isError, "\(name) failed: \(result.text)")
        return try #require(JSONSerialization.jsonObject(with: Data(result.text.utf8)) as? [String: Any])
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
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
