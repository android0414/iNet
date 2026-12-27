import Testing
@testable import PacketLensCore

@Suite("Mapping rules")
struct MappingTests {
    @Test func wildcardHostRuleMatchesAnyPath() {
        let configuration = MappingConfiguration(
            mapLocalEnabled: true,
            localRules: [
                MapLocalRule(
                    name: "items",
                    method: "GET",
                    matchPattern: "api.example.com",
                    includeSubpaths: true,
                    path: "/tmp/items.json"
                )
            ]
        )
        let request = ParsedHTTPRequestHead(method: "GET", target: "/2/push/info", version: "HTTP/1.1", headers: [])
        let target = ResolvedRequestTarget(
            scheme: "https",
            host: "api.example.com",
            port: 443,
            originFormPath: "/2/push/info?x=1"
        )

        let decision = MappingEngine.decision(for: request, target: target, configuration: configuration)
        guard case .local(let rule) = decision else {
            Issue.record("Expected local mapping match")
            return
        }
        #expect(rule.name == "items")
    }

    @Test func methodAndPathPrefixControlMatching() {
        let rule = MapLocalRule(
            name: "search",
            method: "POST",
            matchPattern: "api.example.com/v1/search",
            matchType: .exact,
            includeSubpaths: true
        )
        let configuration = MappingConfiguration(mapLocalEnabled: true, localRules: [rule])

        let matchingHead = ParsedHTTPRequestHead(method: "POST", target: "/v1/search/container", version: "HTTP/1.1", headers: [])
        let target = ResolvedRequestTarget(
            scheme: "https",
            host: "api.example.com",
            port: 443,
            originFormPath: "/v1/search/container?q=1"
        )
        if case .local = MappingEngine.decision(for: matchingHead, target: target, configuration: configuration) {
            // Expected.
        } else {
            Issue.record("Expected subtree match")
        }

        let wrongMethod = ParsedHTTPRequestHead(method: "GET", target: "/v1/search/container", version: "HTTP/1.1", headers: [])
        #expect(MappingEngine.decision(for: wrongMethod, target: target, configuration: configuration) == .none)

        let noSubpaths = MappingConfiguration(
            mapLocalEnabled: true,
            localRules: [MapLocalRule(method: "POST", matchPattern: "api.example.com/v1/search", matchType: .exact, includeSubpaths: false)]
        )
        #expect(MappingEngine.decision(for: matchingHead, target: target, configuration: noSubpaths) == .none)
    }

    @Test func remoteMappingAppliesOverridesAndPreservesOriginalParts() {
        let original = ResolvedRequestTarget(
            scheme: "http",
            host: "api.example.com",
            port: 80,
            originFormPath: "/v1/search?q=hello"
        )
        let rule = MapRemoteRule(
            name: "redirect",
            scheme: "https",
            host: "api.target.example.com",
            port: 443,
            path: "/v2/api",
            query: "id=123",
            preserveHostHeader: false
        )
        let mapped = MappingEngine.applyRemote(rule, to: original, originalHostHeader: "api.example.com")
        #expect(mapped.target.scheme == "https")
        #expect(mapped.target.host == "api.target.example.com")
        #expect(mapped.target.port == 443)
        #expect(mapped.target.originFormPath == "/v2/api?id=123")
        #expect(mapped.hostHeaderOverride == "api.target.example.com")

        let preserveRule = MapRemoteRule(
            name: "preserve",
            scheme: "http",
            host: "127.0.0.1",
            port: 8080,
            path: nil,
            query: nil,
            preserveHostHeader: true
        )
        let preserved = MappingEngine.applyRemote(preserveRule, to: original, originalHostHeader: "api.example.com")
        #expect(preserved.target.originFormPath == "/v1/search?q=hello")
        #expect(preserved.hostHeaderOverride == "api.example.com")
    }

    @Test func localFileSupportsRawAndHTTPMessageFormats() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PacketLensMappingTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let jsonURL = root.appendingPathComponent("message.json")
        try Data("{\"status\":\"ok\"}".utf8).write(to: jsonURL)
        let rawRule = MapLocalRule(name: "raw", targetType: .file, path: jsonURL.path)
        let rawResponse = try MapLocalResponseResolver.resolve(rule: rawRule, requestPath: "/ignored")
        #expect(rawResponse.statusCode == 200)
        #expect(rawResponse.headers.firstValue(named: "Content-Type")?.contains("application/json") == true)
        #expect(rawResponse.headers.firstValue(named: "X-PacketLens-Map-Local") == "raw")
        #expect(String(decoding: rawResponse.body, as: UTF8.self) == "{\"status\":\"ok\"}")

        let httpURL = root.appendingPathComponent("http-message.txt")
        let httpMessage = "HTTP/1.1 201 Created\r\nContent-Type: application/json\r\nX-Custom: yes\r\nContent-Length: 999\r\n\r\n{\"ok\":true}"
        try Data(httpMessage.utf8).write(to: httpURL)
        let httpRule = MapLocalRule(name: "http-format", targetType: .file, path: httpURL.path)
        let parsed = try MapLocalResponseResolver.resolve(rule: httpRule, requestPath: "/ignored")
        #expect(parsed.statusCode == 201)
        #expect(parsed.reason == "Created")
        #expect(parsed.usedHTTPMessageFormat)
        #expect(parsed.headers.firstValue(named: "Content-Length") == "11")
        #expect(parsed.headers.firstValue(named: "X-Custom") == "yes")
        #expect(parsed.headers.firstValue(named: "X-PacketLens-Map-Local") == "http-format")
        #expect(String(decoding: parsed.body, as: UTF8.self) == "{\"ok\":true}")
    }

    @Test func directoryMappingResolvesRelativeFilesAndRejectsTraversal() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PacketLensDirectoryTests-\(UUID().uuidString)", isDirectory: true)
        let nested = root.appendingPathComponent("v2", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("{\"mapped\":true}".utf8).write(to: nested.appendingPathComponent("data.json"))

        let rule = MapLocalRule(name: "dir", targetType: .directory, path: root.path)
        let response = try MapLocalResponseResolver.resolve(rule: rule, requestPath: "/v2/data.json?x=1")
        #expect(String(decoding: response.body, as: UTF8.self) == "{\"mapped\":true}")

        #expect(throws: MappingResolutionError.self) {
            try MapLocalResponseResolver.resolve(rule: rule, requestPath: "/../secret.txt")
        }
    }

    @Test func subpathMatchingHandlesTrailingSlashCaseAndBoundaries() {
        let request = ParsedHTTPRequestHead(
            method: "GET",
            target: "/v1/items/42?x=1",
            version: "HTTP/1.1",
            headers: []
        )
        let target = ResolvedRequestTarget(
            scheme: "https",
            host: "API.Example.COM",
            port: 443,
            originFormPath: "/v1/items/42?x=1"
        )

        let trailingExact = MapLocalRule(
            name: "trailing-exact",
            method: "GET",
            matchPattern: "https://api.example.com/v1/",
            matchType: .exact,
            includeSubpaths: true
        )
        let exactConfig = MappingConfiguration(mapLocalEnabled: true, localRules: [trailingExact])
        #expect(MappingEngine.decision(for: request, target: target, configuration: exactConfig) == .local(trailingExact))

        let queryTarget = ResolvedRequestTarget(
            scheme: "https",
            host: "api.example.com",
            port: 443,
            originFormPath: "/v1?x=1"
        )
        let queryRequest = ParsedHTTPRequestHead(method: "GET", target: "/v1?x=1", version: "HTTP/1.1", headers: [])
        let queryRule = MapLocalRule(
            name: "query-exact",
            method: "GET",
            matchPattern: "api.example.com/v1",
            matchType: .exact,
            includeSubpaths: true
        )
        let queryConfig = MappingConfiguration(mapLocalEnabled: true, localRules: [queryRule])
        #expect(MappingEngine.decision(for: queryRequest, target: queryTarget, configuration: queryConfig) == .local(queryRule))

        let boundaryTarget = ResolvedRequestTarget(
            scheme: "https",
            host: "api.example.com",
            port: 443,
            originFormPath: "/v10/items"
        )
        let boundaryRequest = ParsedHTTPRequestHead(method: "GET", target: "/v10/items", version: "HTTP/1.1", headers: [])
        #expect(MappingEngine.decision(for: boundaryRequest, target: boundaryTarget, configuration: queryConfig) == .none)

        let wildcard = MapLocalRule(
            name: "wildcard",
            method: "ANY",
            matchPattern: "api.example.com/v1/*",
            includeSubpaths: false
        )
        let wildcardConfig = MappingConfiguration(mapLocalEnabled: true, localRules: [wildcard])
        #expect(MappingEngine.decision(for: request, target: target, configuration: wildcardConfig) == .local(wildcard))

        let nonDefaultPortTarget = ResolvedRequestTarget(
            scheme: "https",
            host: "api.example.com",
            port: 8443,
            originFormPath: "/anything"
        )
        let nonDefaultPortRequest = ParsedHTTPRequestHead(method: "GET", target: "/anything", version: "HTTP/1.1", headers: [])
        let hostOnly = MapLocalRule(name: "host", matchPattern: "API.EXAMPLE.COM")
        let hostOnlyConfig = MappingConfiguration(mapLocalEnabled: true, localRules: [hostOnly])
        #expect(MappingEngine.decision(for: nonDefaultPortRequest, target: nonDefaultPortTarget, configuration: hostOnlyConfig) == .local(hostOnly))

        let explicitPort = MapLocalRule(name: "port", matchPattern: "api.example.com:9443")
        let explicitPortConfig = MappingConfiguration(mapLocalEnabled: true, localRules: [explicitPort])
        #expect(MappingEngine.decision(for: nonDefaultPortRequest, target: nonDefaultPortTarget, configuration: explicitPortConfig) == .none)
    }

    @Test func mapLocalTakesPriorityAndToolGatesAreRespected() {
        let request = ParsedHTTPRequestHead(method: "GET", target: "/api/data", version: "HTTP/1.1", headers: [])
        let target = ResolvedRequestTarget(
            scheme: "https",
            host: "api.example.com",
            port: 443,
            originFormPath: "/api/data"
        )
        let local = MapLocalRule(name: "local", matchPattern: "api.example.com")
        let remote = MapRemoteRule(name: "remote", matchPattern: "api.example.com", host: "new.example.com")

        let bothEnabled = MappingConfiguration(
            mapLocalEnabled: true,
            mapRemoteEnabled: true,
            localRules: [local],
            remoteRules: [remote]
        )
        #expect(MappingEngine.decision(for: request, target: target, configuration: bothEnabled) == .local(local))

        var disabledLocal = local
        disabledLocal.isEnabled = false
        let localRuleDisabled = MappingConfiguration(
            mapLocalEnabled: true,
            mapRemoteEnabled: true,
            localRules: [disabledLocal],
            remoteRules: [remote]
        )
        #expect(MappingEngine.decision(for: request, target: target, configuration: localRuleDisabled) == .remote(remote))

        let localToolDisabled = MappingConfiguration(
            mapLocalEnabled: false,
            mapRemoteEnabled: true,
            localRules: [local],
            remoteRules: [remote]
        )
        #expect(MappingEngine.decision(for: request, target: target, configuration: localToolDisabled) == .remote(remote))

        let remoteToolDisabled = MappingConfiguration(
            mapLocalEnabled: true,
            mapRemoteEnabled: false,
            localRules: [local],
            remoteRules: [remote]
        )
        #expect(MappingEngine.decision(for: request, target: target, configuration: remoteToolDisabled) == .local(local))

        let allDisabled = MappingConfiguration(
            mapLocalEnabled: false,
            mapRemoteEnabled: false,
            localRules: [local],
            remoteRules: [remote]
        )
        #expect(MappingEngine.decision(for: request, target: target, configuration: allDisabled) == .none)
    }

    @Test func remoteMappingKeepsUnspecifiedSchemePortAndQuery() {
        let original = ResolvedRequestTarget(
            scheme: "https",
            host: "api.example.com",
            port: 8443,
            originFormPath: "/v1/items?q=1"
        )
        let hostOnly = MapRemoteRule(name: "host-only", host: "new.example.com")
        let mapped = MappingEngine.applyRemote(hostOnly, to: original, originalHostHeader: "api.example.com:8443")
        #expect(mapped.target.scheme == "https")
        #expect(mapped.target.host == "new.example.com")
        #expect(mapped.target.port == 8443)
        #expect(mapped.target.originFormPath == "/v1/items?q=1")
        #expect(mapped.hostHeaderOverride == "new.example.com:8443")

        let queryOverride = MapRemoteRule(name: "query", query: "?id=9")
        let mappedQuery = MappingEngine.applyRemote(queryOverride, to: original, originalHostHeader: nil)
        #expect(mappedQuery.target.originFormPath == "/v1/items?id=9")
        #expect(mappedQuery.hostHeaderOverride == "api.example.com:8443")
    }

    @Test func httpMessageMappingSupportsChunkedLFHeadersAndRejectsInvalidChunks() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PacketLensHTTPMessageTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let chunkedURL = root.appendingPathComponent("chunked.txt")
        let chunkedMessage = "HTTP/1.1 202 Accepted\r\nTransfer-Encoding: chunked\r\nContent-Type: text/plain\r\nX-Mode: chunked\r\n\r\n5\r\nhello\r\n0\r\n\r\n"
        try Data(chunkedMessage.utf8).write(to: chunkedURL)
        let chunkedResponse = try MapLocalResponseResolver.resolve(
            rule: MapLocalRule(name: "chunked", path: chunkedURL.path),
            requestPath: "/"
        )
        #expect(chunkedResponse.statusCode == 202)
        #expect(String(decoding: chunkedResponse.body, as: UTF8.self) == "hello")
        #expect(chunkedResponse.headers.firstValue(named: "Transfer-Encoding") == nil)
        #expect(chunkedResponse.headers.firstValue(named: "Content-Length") == "5")
        #expect(chunkedResponse.headers.firstValue(named: "X-Mode") == "chunked")

        let lfChunkedURL = root.appendingPathComponent("lf-chunked.txt")
        let lfChunkedMessage = "HTTP/1.1 200 OK\nTransfer-Encoding: chunked\n\n5\nhello\n0\n\n"
        try Data(lfChunkedMessage.utf8).write(to: lfChunkedURL)
        let lfChunkedResponse = try MapLocalResponseResolver.resolve(
            rule: MapLocalRule(name: "lf-chunked", path: lfChunkedURL.path),
            requestPath: "/"
        )
        #expect(String(decoding: lfChunkedResponse.body, as: UTF8.self) == "hello")
        #expect(lfChunkedResponse.headers.firstValue(named: "Transfer-Encoding") == nil)
        #expect(lfChunkedResponse.headers.firstValue(named: "Content-Length") == "5")

        let incompleteURL = root.appendingPathComponent("incomplete.txt")
        let incompleteMessage = "HTTP/1.1 200 OK\nTransfer-Encoding: chunked\n\n5\nhello\n0\n"
        try Data(incompleteMessage.utf8).write(to: incompleteURL)
        #expect(throws: MappingResolutionError.self) {
            try MapLocalResponseResolver.resolve(
                rule: MapLocalRule(name: "incomplete", path: incompleteURL.path),
                requestPath: "/"
            )
        }

        let lfURL = root.appendingPathComponent("lf.txt")
        let lfMessage = "HTTP/1.1 203 Non-Authoritative\nContent-Type: text/plain\nX-Mode: lf\n\nline"
        try Data(lfMessage.utf8).write(to: lfURL)
        let lfResponse = try MapLocalResponseResolver.resolve(
            rule: MapLocalRule(name: "lf", path: lfURL.path),
            requestPath: "/"
        )
        #expect(lfResponse.statusCode == 203)
        #expect(String(decoding: lfResponse.body, as: UTF8.self) == "line")
        #expect(lfResponse.headers.firstValue(named: "X-Mode") == "lf")

        let invalidURL = root.appendingPathComponent("invalid.txt")
        let invalidMessage = "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\nXYZ\r\n"
        try Data(invalidMessage.utf8).write(to: invalidURL)
        #expect(throws: MappingResolutionError.self) {
            try MapLocalResponseResolver.resolve(
                rule: MapLocalRule(name: "invalid", path: invalidURL.path),
                requestPath: "/"
            )
        }
    }

    @Test func directoryMappingUsesIndexAndBlocksEncodedOrSymlinkEscapes() throws {
        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("PacketLensDirectoryEscapeTests-\(UUID().uuidString)", isDirectory: true)
        let root = sandbox.appendingPathComponent("mapped", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }

        try Data("<html>root</html>".utf8).write(to: root.appendingPathComponent("index.html"))
        let outsideURL = sandbox.appendingPathComponent("outside.txt")
        try Data("outside".utf8).write(to: outsideURL)
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("escape.txt"),
            withDestinationURL: outsideURL
        )

        let rule = MapLocalRule(name: "dir", targetType: .directory, path: root.path)
        let indexResponse = try MapLocalResponseResolver.resolve(rule: rule, requestPath: "/")
        #expect(String(decoding: indexResponse.body, as: UTF8.self) == "<html>root</html>")

        #expect(throws: MappingResolutionError.self) {
            try MapLocalResponseResolver.resolve(rule: rule, requestPath: "/%2e%2e/outside.txt")
        }
        #expect(throws: MappingResolutionError.self) {
            try MapLocalResponseResolver.resolve(rule: rule, requestPath: "/escape.txt")
        }
    }

    @Test func pluginSnapshotIncludesMappingMetadata() throws {
        let flow = CaptureFlow(
            sequence: 1,
            host: "api.example.com",
            port: 443,
            method: "GET",
            path: "/api/data",
            statusCode: 200,
            mappedRuleName: "mock-data",
            mappingKind: .mapLocal
        )
        let snapshot = PluginFlowSnapshot(flow: flow)
        #expect(snapshot.mappedRuleName == "mock-data")
        #expect(snapshot.mappedRuleKind == "map_local")

        let data = try JSONEncoder().encode(snapshot)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["mappedRuleName"] as? String == "mock-data")
        #expect(object["mappedRuleKind"] as? String == "map_local")
    }

    @Test func storePersistsConfiguration() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PacketLensMappingStoreTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent("mappings.json")

        let store = MappingRuleStore(fileURL: fileURL)
        let configuration = MappingConfiguration(
            mapLocalEnabled: true,
            mapRemoteEnabled: true,
            localRules: [MapLocalRule(name: "local", matchPattern: "api.example.com")],
            remoteRules: [MapRemoteRule(name: "remote", matchPattern: "old.example.com", host: "new.example.com")]
        )
        try store.update(configuration)

        let reloaded = MappingRuleStore(fileURL: fileURL)
        #expect(reloaded.snapshot() == configuration)
    }

    @Test func inlineJSONBodyResolvesWithoutFile() throws {
        let rule = MapLocalRule(
            name: "inline-json",
            matchPattern: "api.example.com/items",
            targetType: .file,
            path: "",
            inlineBody: "{\"status\":\"ok\",\"items\":[1,2]}"
        )
        let response = try MapLocalResponseResolver.resolve(rule: rule, requestPath: "/items")
        #expect(response.statusCode == 200)
        #expect(response.headers.firstValue(named: "Content-Type") == "application/json; charset=utf-8")
        #expect(response.headers.firstValue(named: "X-PacketLens-Map-Local") == "inline-json")
        #expect(String(decoding: response.body, as: UTF8.self) == "{\"status\":\"ok\",\"items\":[1,2]}")
        #expect(!response.usedHTTPMessageFormat)
        #expect(rule.pathSummary.contains("内联响应"))
        #expect(rule.hasConfiguredContent)
        let decoded = try JSONDecoder().decode(MapLocalRule.self, from: JSONEncoder().encode(rule))
        #expect(decoded.inlineBody == rule.inlineBody)

        #expect(throws: MappingResolutionError.self) {
            try MapLocalResponseResolver.resolve(
                rule: MapLocalRule(name: "empty-inline", path: ""),
                requestPath: "/items"
            )
        }
    }

    @Test func inlineHTTPMessageResolvesStatusHeadersAndBody() throws {
        let message = "HTTP/1.1 201 Created\nContent-Type: application/json; charset=utf-8\nX-Inline: yes\n\n{\"created\":true}"
        let rule = MapLocalRule(
            name: "inline-http",
            matchPattern: "api.example.com/create",
            targetType: .file,
            path: "",
            inlineBody: message
        )
        let response = try MapLocalResponseResolver.resolve(rule: rule, requestPath: "/create")
        #expect(response.statusCode == 201)
        #expect(response.reason == "Created")
        #expect(response.headers.firstValue(named: "X-Inline") == "yes")
        #expect(response.headers.firstValue(named: "Content-Length") == "16")
        #expect(String(decoding: response.body, as: UTF8.self) == "{\"created\":true}")
        #expect(response.usedHTTPMessageFormat)
        #expect(MapLocalResponseResolver.looksLikeHTTPMessageText(message))
    }
}
