import Testing
@testable import PacketLensCore

@MainActor
@Suite("FlowStore and HARExporter")
struct FlowStoreAndHARExporterTests {
    @Test func filteringSearchAndFavorites() {
        let store = FlowStore(maxFlows: 10)
        let get = makeFlow(sequence: 1, method: "GET", host: "example.com", path: "/hello", status: 200)
        let tunnel = makeFlow(sequence: 2, kind: .tunnel, method: "CONNECT", host: "api.example.com", port: 443, path: "", status: 200)
        let error = makeFlow(sequence: 3, method: "POST", host: "broken.local", path: "/submit", status: 500)

        store.upsert(get)
        store.upsert(tunnel)
        store.upsert(error)

        #expect(store.filteredFlows.map(\.sequence) == [3, 2, 1])

        store.filter = .tunnel
        #expect(store.filteredFlows.map(\.id) == [tunnel.id])

        store.filter = .all
        store.searchText = "hello"
        #expect(store.filteredFlows.map(\.id) == [get.id])

        store.searchText = ""
        store.toggleFavorite(id: get.id)
        store.filter = .favorites
        #expect(store.filteredFlows.map(\.id) == [get.id])
        #expect(store.stats.total == 3)
        #expect(store.stats.errors == 1)

        // 缓存结果需在收藏、排序与新增流量后立即失效，不能返回陈旧快照
        #expect(store.filteredFlows.map(\.id) == [get.id])
        store.toggleFavorite(id: get.id)
        #expect(store.filteredFlows.isEmpty)
        #expect(store.stats.favorites == 0)
        store.filter = .all
        store.sortOrder = FlowSortOrder(column: .sequence, ascending: true)
        #expect(store.filteredFlows.map(\.sequence) == [1, 2, 3])
        let fourth = makeFlow(sequence: 4, method: "GET", host: "new.example.com", path: "/new", status: 200)
        store.upsert(fourth)
        #expect(store.filteredFlows.map(\.sequence) == [1, 2, 3, 4])
        #expect(store.stats.total == 4)
        #expect(store.domainSections.contains(where: { $0.host == "new.example.com" }))
    }

    @Test func storeEnforcesCapacity() {
        let store = FlowStore(maxFlows: 2)
        let first = makeFlow(sequence: 1, host: "one.local")
        let second = makeFlow(sequence: 2, host: "two.local")
        let third = makeFlow(sequence: 3, host: "three.local")

        store.upsert(first)
        store.upsert(second)
        store.upsert(third)

        #expect(store.flows.map(\.sequence) == [2, 3])
        #expect(store.stats.total == 2)
    }

    @Test func combinesContentAppAndDomainFilters() {
        let store = FlowStore(maxFlows: 10)
        var jsonFlow = makeFlow(sequence: 1, host: "api.example.com", path: "/items", status: 200)
        jsonFlow.kind = .https
        jsonFlow.scheme = "https"
        jsonFlow.port = 443
        jsonFlow.clientAppName = "Google Chrome Helper"
        jsonFlow.response = HTTPResponseSnapshot(
            headers: [HTTPHeader(name: "Content-Type", value: "application/json")],
            body: HTTPBody(data: Data("{\"ok\":true}".utf8))
        )

        var scriptFlow = makeFlow(sequence: 2, host: "cdn.example.com", path: "/app.js", status: 200)
        scriptFlow.clientAppName = "Safari"
        scriptFlow.response = HTTPResponseSnapshot(
            headers: [HTTPHeader(name: "Content-Type", value: "application/javascript")],
            body: HTTPBody(data: Data("console.log(1)".utf8))
        )
        store.upsert(jsonFlow)
        store.upsert(scriptFlow)

        store.contentFilter = .json
        #expect(store.filteredFlows.map(\.id) == [jsonFlow.id])

        store.contentFilter = .all
        store.selectedDomain = "cdn.example.com"
        #expect(store.filteredFlows.map(\.id) == [scriptFlow.id])

        store.selectedDomain = nil
        store.selectedApp = "Google Chrome Helper"
        #expect(store.filteredFlows.map(\.id) == [jsonFlow.id])
        #expect(store.appGroups.map(\.name).contains("Safari"))
        #expect(store.domainGroups.map(\.name).contains("api.example.com"))
    }

    @Test func proxyConfigurationMatchesSSLProxyBypassPatterns() {
        let configuration = ProxyConfiguration(
            mitmEnabled: true,
            mitmBypassHosts: ["*.example.com", "pinned.example.com", "*.internal.test"]
        )
        #expect(!configuration.shouldInterceptHTTPS(host: "api.example.com"))
        #expect(configuration.shouldInterceptHTTPS(host: "example.com"))
        #expect(!configuration.shouldInterceptHTTPS(host: "pinned.example.com"))
        #expect(!configuration.shouldInterceptHTTPS(host: "service.internal.test"))
        #expect(configuration.shouldInterceptHTTPS(host: "example.com"))

        let disabled = ProxyConfiguration(mitmEnabled: false)
        #expect(!disabled.shouldInterceptHTTPS(host: "example.com"))
    }

    @Test func harImporterRoundTripsExportedFlow() throws {
        var flow = makeFlow(sequence: 7, method: "POST", host: "api.example.com", port: 80, path: "/v1/items?count=15", status: 201)
        flow.request.headers = [
            HTTPHeader(name: "Host", value: "api.example.com"),
            HTTPHeader(name: "Content-Type", value: "application/x-www-form-urlencoded")
        ]
        flow.request.body = HTTPBody(data: Data("a=1&b=2".utf8))
        flow.response = HTTPResponseSnapshot(
            protocolVersion: "HTTP/1.1",
            headers: [HTTPHeader(name: "Content-Type", value: "application/json; charset=utf-8")],
            body: HTTPBody(data: Data("{\"ok\":true}".utf8))
        )
        flow.durationMs = 123
        flow.mappedRuleName = "mock-items"
        flow.mappingKind = .mapLocal
        flow.annotations = [
            PluginAnnotation(pluginID: "demo", pluginName: "Demo", title: "Checked", detail: "OK", severity: .warning, category: "demo")
        ]

        let data = try HARExporter.data(from: [flow])
        let imported = try HARImporter.flows(from: data)
        #expect(imported.count == 1)
        let result = try #require(imported.first)
        #expect(result.sequence == 7)
        #expect(result.method == "POST")
        #expect(result.host == "api.example.com")
        #expect(result.port == 80)
        #expect(result.path.contains("/v1/items"))
        #expect(result.path.contains("count=15"))
        #expect(result.statusCode == 201)
        #expect(result.durationMs == 123)
        #expect(result.request.headers.firstValue(named: "Content-Type") == "application/x-www-form-urlencoded")
        #expect(result.request.body.utf8Text == "a=1&b=2")
        #expect(result.response?.body.utf8Text == "{\"ok\":true}")
        #expect(result.mappedRuleName == "mock-items")
        #expect(result.mappingKind == .mapLocal)
        #expect(result.annotations.first?.title == "Checked")
        #expect(result.annotations.first?.severity == .warning)
    }

    @Test func harImporterAcceptsGenericHARWithoutPacketLensMetadata() throws {
        let har: [String: Any] = [
            "log": [
                "version": "1.2",
                "creator": ["name": "Chrome", "version": "120"],
                "entries": [
                    [
                        "startedDateTime": "2026-12-26T09:15:00.000Z",
                        "time": 56.5,
                        "request": [
                            "method": "GET",
                            "url": "https://example.com/api/items?q=1",
                            "httpVersion": "HTTP/2",
                            "headers": [["name": "Accept", "value": "application/json"]],
                            "queryString": [["name": "q", "value": "1"]],
                            "bodySize": -1
                        ],
                        "response": [
                            "status": 404,
                            "statusText": "Not Found",
                            "httpVersion": "HTTP/2",
                            "headers": [["name": "Content-Type", "value": "application/json"]],
                            "content": ["size": 15, "mimeType": "application/json", "text": "{\"error\":\"none\"}"],
                            "bodySize": 15
                        ],
                        "cache": [:],
                        "timings": ["send": 0, "wait": 50, "receive": 6]
                    ]
                ]
            ]
        ]
        let data = try JSONSerialization.data(withJSONObject: har)
        let imported = try HARImporter.flows(from: data)
        let flow = try #require(imported.first)
        #expect(flow.method == "GET")
        #expect(flow.kind == .https)
        #expect(flow.scheme == "https")
        #expect(flow.host == "example.com")
        #expect(flow.port == 443)
        #expect(flow.path == "/api/items?q=1")
        #expect(flow.statusCode == 404)
        #expect(flow.durationMs == 56.5)
        #expect(flow.request.headers.firstValue(named: "Accept") == "application/json")
        #expect(flow.response?.body.utf8Text == "{\"error\":\"none\"}")
    }

    @Test func harImporterRejectsInvalidContent() {
        #expect(throws: (any Error).self) {
            try HARImporter.flows(from: Data("not json".utf8))
        }
        #expect(throws: (any Error).self) {
            try HARImporter.flows(from: Data("{\"foo\":1}".utf8))
        }
        #expect(throws: (any Error).self) {
            try HARImporter.flows(from: Data("{\"log\":{\"entries\":[]}}".utf8))
        }
    }

    @Test func harExporterContainsEntryAndBodies() throws {
        var flow = makeFlow(sequence: 7, method: "POST", host: "example.com", path: "/api?x=1", status: 201)
        flow.request.body = HTTPBody(data: Data("{\"a\":1}".utf8))
        flow.response = HTTPResponseSnapshot(
            protocolVersion: "HTTP/1.1",
            headers: [HTTPHeader(name: "Content-Type", value: "application/json")],
            body: HTTPBody(data: Data("{\"ok\":true}".utf8))
        )
        flow.annotations = [
            PluginAnnotation(pluginID: "demo", pluginName: "Demo", title: "Checked", detail: "OK", severity: .info, category: "demo")
        ]
        flow.mappedRuleName = "mock-items"
        flow.mappingKind = .mapLocal

        let data = try HARExporter.data(from: [flow])
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let log = try #require(json["log"] as? [String: Any])
        let entries = try #require(log["entries"] as? [[String: Any]])

        #expect(entries.count == 1)
        let entry = try #require(entries.first)
        let request = try #require(entry["request"] as? [String: Any])
        let response = try #require(entry["response"] as? [String: Any])
        let creator = try #require(log["creator"] as? [String: Any])
        let metadata = try #require(entry["_packetLens"] as? [String: Any])
        #expect(request["method"] as? String == "POST")
        #expect(response["status"] as? Int == 201)
        #expect((response["content"] as? [String: Any])?["text"] as? String == "{\"ok\":true}")

        #expect(creator["version"] as? String == PacketLensMetadata.version)
        #expect(metadata["mappedRuleName"] as? String == "mock-items")
        #expect(metadata["mappingKind"] as? String == "map_local")

        let snapshot = PluginFlowSnapshot(flow: flow)
        #expect(snapshot.mappedRuleName == "mock-items")
        #expect(snapshot.mappedRuleKind == "map_local")
    }

    private func makeFlow(
        sequence: Int,
        kind: CaptureKind = .http,
        method: String = "GET",
        host: String = "example.com",
        port: UInt16 = 80,
        path: String = "/",
        status: Int? = 200
    ) -> CaptureFlow {
        CaptureFlow(
            sequence: sequence,
            durationMs: 42,
            kind: kind,
            scheme: kind == .tunnel ? "tcp" : "http",
            host: host,
            port: port,
            method: method,
            path: path,
            statusCode: status,
            request: HTTPRequestSnapshot(),
            response: kind == .http
                ? HTTPResponseSnapshot(protocolVersion: "HTTP/1.1", headers: [], body: HTTPBody(data: Data()))
                : nil
        )
    }
}

@MainActor
@Suite("Flow sort order")
struct FlowSortOrderTests {
    private func makeFlow(sequence: Int, host: String, path: String, method: String = "GET", status: Int? = 200, duration: Double = 10, requestBytes: Int = 10, responseBytes: Int = 20, start: Date) -> CaptureFlow {
        CaptureFlow(
            sequence: sequence,
            startedAt: start,
            durationMs: duration,
            kind: .https,
            scheme: "https",
            host: host,
            port: 443,
            method: method,
            path: path,
            statusCode: status,
            requestBytes: requestBytes,
            responseBytes: responseBytes
        )
    }

    @Test func headerSortTogglesAndKeepsDefaultNewestFirst() {
        let store = FlowStore(maxFlows: 10)
        let base = Date(timeIntervalSince1970: 1_000)
        store.upsert(makeFlow(sequence: 1, host: "a.com", path: "/b", method: "POST", status: 500, duration: 30, requestBytes: 5, responseBytes: 9, start: base))
        store.upsert(makeFlow(sequence: 2, host: "a.com", path: "/a", method: "GET", status: 200, duration: 10, requestBytes: 50, responseBytes: 3, start: base.addingTimeInterval(10)))
        store.upsert(makeFlow(sequence: 3, host: "a.com", path: "/c", method: "GET", status: 404, duration: 20, requestBytes: 1, responseBytes: 70, start: base.addingTimeInterval(5)))

        // 默认按 ID 递减（最新在最前）
        #expect(store.filteredFlows.map(\.sequence) == [3, 2, 1])

        store.sortOrder = FlowSortOrder(column: .sequence, ascending: true)
        #expect(store.filteredFlows.map(\.sequence) == [1, 2, 3])

        store.sortOrder = FlowSortOrder(column: .path, ascending: true)
        #expect(store.filteredFlows.map(\.path) == ["/a", "/b", "/c"])

        store.sortOrder = FlowSortOrder(column: .method, ascending: true)
        #expect(store.filteredFlows.map(\.method) == ["GET", "GET", "POST"])

        store.sortOrder = FlowSortOrder(column: .responseStatus, ascending: false)
        #expect(store.filteredFlows.map(\.statusCode) == [500, 404, 200])

        store.sortOrder = FlowSortOrder(column: .duration, ascending: true)
        #expect(store.filteredFlows.map(\.sequence) == [2, 3, 1])

        store.sortOrder = FlowSortOrder(column: .requestSize, ascending: false)
        #expect(store.filteredFlows.map(\.sequence) == [2, 1, 3])

        store.sortOrder = FlowSortOrder(column: .responseSize, ascending: false)
        #expect(store.filteredFlows.map(\.sequence) == [3, 1, 2])

        store.sortOrder = FlowSortOrder(column: .time, ascending: true)
        #expect(store.filteredFlows.map(\.sequence) == [1, 3, 2])
    }
}
