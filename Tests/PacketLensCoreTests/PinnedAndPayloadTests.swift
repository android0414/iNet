import Testing
@testable import PacketLensCore

@Suite("Pinned URLs and structured payloads")
struct PinnedAndPayloadTests {
    @Test func captureFlowDerivesEndpointAndPathKeys() {
        let httpsFlow = CaptureFlow(
            sequence: 1,
            kind: .https,
            scheme: "https",
            host: "api.example.com",
            port: 443,
            method: "POST",
            path: "/v1/items/container?x=1"
        )
        #expect(httpsFlow.endpointKey == "api.example.com")
        #expect(httpsFlow.pathWithoutQuery == "/v1/items/container")
        #expect(httpsFlow.pinnedURLKey == "https://api.example.com/v1/items/container")

        let customPortFlow = CaptureFlow(
            sequence: 2,
            kind: .http,
            scheme: "http",
            host: "192.0.2.10",
            port: 8080,
            method: "GET",
            path: "/v1/items?id=9"
        )
        #expect(customPortFlow.endpointKey == "192.0.2.10:8080")
        #expect(customPortFlow.pinnedURLKey == "http://192.0.2.10:8080/v1/items")
    }

    @Test func pinnedTreeBuildsCollapsiblePathHierarchy() throws {
        let flows = [
            CaptureFlow(sequence: 1, kind: .https, scheme: "https", host: "api.example.com", port: 443, method: "POST", path: "/2/items?x=1"),
            CaptureFlow(sequence: 2, kind: .https, scheme: "https", host: "api.example.com", port: 443, method: "POST", path: "/2/items/description_batch"),
            CaptureFlow(sequence: 3, kind: .https, scheme: "https", host: "api.example.com", port: 443, method: "GET", path: "/carrier")
        ]

        let sections = PinnedURLTree.build(
            flows: flows,
            pinnedHosts: ["api.example.com"],
            pinnedURLs: ["https://api.example.com/2/items"]
        )
        let section = try #require(sections.first)
        #expect(section.endpointKey == "api.example.com")
        #expect(section.isHostPinned)
        #expect(section.totalCount == 3)
        #expect(section.pathNodes.map(\.label) == ["/2", "/carrier"])

        let two = try #require(section.pathNodes.first)
        #expect(two.label == "/2")
        #expect(two.subtreeCount == 2)
        #expect(two.children.map(\.label) == ["/items"])
        let itemsNode = try #require(two.children.first)
        #expect(itemsNode.fullPath == "/2/items")
        #expect(itemsNode.subtreeCount == 2)
        #expect(itemsNode.isPinnedURL == true)
        #expect(itemsNode.children.map(\.label) == ["/description_batch"])
        #expect(itemsNode.children.first?.fullPath == "/2/items/description_batch")
        #expect(itemsNode.children.first?.isPinnedURL == false)
    }

    @Test func pinnedURLOnlyShowsOnlyThatURLPath() throws {
        let flows = [
            CaptureFlow(sequence: 1, kind: .https, scheme: "https", host: "api.example.com", port: 443, method: "GET", path: "/2/items"),
            CaptureFlow(sequence: 2, kind: .https, scheme: "https", host: "api.example.com", port: 443, method: "GET", path: "/2/other")
        ]
        let sections = PinnedURLTree.build(
            flows: flows,
            pinnedHosts: [],
            pinnedURLs: ["https://api.example.com/2/items"]
        )
        let section = try #require(sections.first)
        #expect(!section.isHostPinned)
        #expect(section.totalCount == 1)
        let leaf = try #require(section.pathNodes.first?.children.first)
        #expect(leaf.label == "/items")
        #expect(leaf.subtreeCount == 1)
        #expect(leaf.isPinnedURL)
    }

    @Test func domainTreeGroupsHostsAndPathsForSidebar() throws {
        let flows = [
            CaptureFlow(sequence: 1, kind: .https, scheme: "https", host: "api.example.com", port: 443, method: "GET", path: "/2/items"),
            CaptureFlow(sequence: 2, kind: .https, scheme: "https", host: "api.example.com", port: 443, method: "GET", path: "/2/notifications/count"),
            CaptureFlow(sequence: 3, kind: .http, scheme: "http", host: "192.0.2.60", port: 80, method: "GET", path: "/index.html"),
            CaptureFlow(sequence: 4, kind: .https, scheme: "https", host: "2408:8722:8800:1::36", port: 443, method: "GET", path: "/v1/ping")
        ]

        let sections = PinnedURLTree.buildDomainSections(flows: flows)
        #expect(sections.first?.host == "api.example.com")

        let api = try #require(sections.first { $0.host == "api.example.com" })
        #expect(api.totalCount == 2)
        #expect(api.displayHost == "api.example.com")
        #expect(api.pathNodes.map(\.label) == ["/2"])

        let two = try #require(api.pathNodes.first)
        #expect(two.subtreeCount == 2)
        #expect(two.children.map(\.label) == ["/items", "/notifications"])
        #expect(two.children.last?.children.first?.label == "/count")

        let ipv6 = try #require(sections.first { $0.host == "2408:8722:8800:1::36" })
        #expect(ipv6.displayHost == "[2408:8722:8800:1::36]")
        #expect(ipv6.pathNodes.map(\.label) == ["/v1"])
    }

    @Test func pinnedTreeNormalizesIPv6PinnedURLHost() throws {
        let flow = CaptureFlow(
            sequence: 1,
            kind: .https,
            scheme: "https",
            host: "::1",
            port: 8443,
            method: "GET",
            path: "/v1/ping"
        )
        #expect(flow.endpointKey == "[::1]:8443")

        let sections = PinnedURLTree.build(
            flows: [flow],
            pinnedHosts: [],
            pinnedURLs: ["https://[::1]:8443/v1/ping"]
        )
        let section = try #require(sections.first)
        #expect(section.endpointKey == "[::1]:8443")
        #expect(section.totalCount == 1)
    }

    @Test func domainAndPinnedSectionsFilterByDomainIPAndURL() {
        let flows = [
            CaptureFlow(sequence: 1, kind: .https, scheme: "https", host: "api.example.com", port: 443, method: "GET", path: "/v1/items"),
            CaptureFlow(sequence: 2, kind: .http, scheme: "http", host: "demo-host-01", port: 8080, method: "GET", path: "/v1/ping"),
            CaptureFlow(sequence: 3, kind: .https, scheme: "https", host: "2408:8722:8800:1::36", port: 443, method: "GET", path: "/v1/ping")
        ]
        let domains = PinnedURLTree.buildDomainSections(flows: flows)

        #expect(PinnedURLTree.filterDomainSections(domains, query: "EXAMPLE").map(\.host) == ["api.example.com"])
        #expect(PinnedURLTree.filterDomainSections(domains, query: "demo-host-01").map(\.host) == ["demo-host-01"])
        #expect(PinnedURLTree.filterDomainSections(domains, query: "https://api.example.com/v1/items").map(\.host) == ["api.example.com"])
        #expect(PinnedURLTree.filterDomainSections(domains, query: "2408:8722").map(\.host) == ["2408:8722:8800:1::36"])
        #expect(PinnedURLTree.filterDomainSections(domains, query: "   ").map(\.host) == domains.map(\.host))
        #expect(PinnedURLTree.filterDomainSections(domains, query: "not-found").isEmpty)

        let pinned = PinnedURLTree.build(
            flows: flows,
            pinnedHosts: ["api.example.com", "demo-host-01:8080"],
            pinnedURLs: ["https://api.example.com/2/items"]
        )
        #expect(PinnedURLTree.filterPinnedSections(pinned, query: "demo-host-01:8080").map(\.endpointKey) == ["demo-host-01:8080"])
        #expect(PinnedURLTree.filterPinnedSections(pinned, query: "http://demo-host-01:8080").map(\.endpointKey) == ["demo-host-01:8080"])
        #expect(PinnedURLTree.filterPinnedSections(pinned, query: "example").map(\.endpointKey) == ["api.example.com"])
    }

    @MainActor
    @Test func flowStoreFiltersByEndpointAndPathPrefix() {
        let store = FlowStore(maxFlows: 100)
        store.upsert(CaptureFlow(sequence: 1, kind: .https, scheme: "https", host: "api.example.com", port: 443, method: "GET", path: "/v1/items"))
        store.upsert(CaptureFlow(sequence: 2, kind: .https, scheme: "https", host: "api.example.com", port: 443, method: "GET", path: "/2/items/description_batch"))
        store.upsert(CaptureFlow(sequence: 3, kind: .http, scheme: "http", host: "192.0.2.10", port: 8080, method: "GET", path: "/2/other"))

        store.selectedEndpointKey = "api.example.com"
        #expect(store.filteredFlows.map(\.sequence) == [2, 1])

        store.selectedPathPrefix = "/v1/items"
        #expect(store.filteredFlows.map(\.sequence) == [1])

        store.selectedPathPrefix = "/2"
        #expect(store.filteredFlows.map(\.sequence) == [2])

        store.selectedEndpointKey = "192.0.2.10:8080"
        store.selectedPathPrefix = "/2"
        #expect(store.filteredFlows.map(\.sequence) == [3])

        store.selectedEndpointKey = "api.example.com"
        store.selectedPathPrefix = "/2/items/description_batch"
        #expect(store.filteredFlows.map(\.sequence) == [2])
    }

    @MainActor
    @Test func flowStoreSelectsFirstFlowWhenSidebarFilterChanges() {
        let store = FlowStore(maxFlows: 100)
        let first = CaptureFlow(sequence: 1, kind: .https, scheme: "https", host: "api.example.com", port: 443, method: "GET", path: "/v1/items")
        let second = CaptureFlow(sequence: 2, kind: .https, scheme: "https", host: "api.example.com", port: 443, method: "GET", path: "/2/items/description_batch")
        let other = CaptureFlow(sequence: 3, kind: .http, scheme: "http", host: "192.0.2.10", port: 8080, method: "GET", path: "/2/other")
        store.upsert(first)
        store.upsert(second)
        store.upsert(other)

        // 用户未手动选中时，自动跟随最新的请求
        #expect(store.selectedFlowID == other.id)

        // 选中左侧某条 URL 后，自动选中列表中最新一条匹配请求
        store.selectedEndpointKey = "api.example.com"
        #expect(store.selectedFlowID == second.id)

        // 切换到更细的路径时，选中项不在结果中，自动切到新结果的第一条
        store.selectedPathPrefix = "/v1/items"
        #expect(store.selectedFlowID == first.id)

        // 切到另一条路径，自动选中对应请求
        store.selectedEndpointKey = "192.0.2.10:8080"
        store.selectedPathPrefix = "/2"
        #expect(store.selectedFlowID == other.id)

        // 筛选无结果时清空选中，避免详情区残留旧请求
        store.selectedApp = "不存在的应用"
        #expect(store.filteredFlows.isEmpty)
        #expect(store.selectedFlowID == nil)

        // 清除筛选后自动选中最新一条
        store.selectedApp = nil
        store.selectedEndpointKey = nil
        store.selectedPathPrefix = nil
        #expect(store.selectedFlowID == other.id)
    }

    @MainActor
    @Test func flowStoreFollowsNewestFlowUntilUserSelectsManually() {
        let store = FlowStore(maxFlows: 100)
        let first = CaptureFlow(sequence: 1, kind: .https, scheme: "https", host: "api.example.com", port: 443, method: "GET", path: "/1")
        let second = CaptureFlow(sequence: 2, kind: .https, scheme: "https", host: "api.example.com", port: 443, method: "GET", path: "/2")
        store.upsert(first)
        #expect(store.selectedFlowID == first.id)
        #expect(!store.hasUserSelectedFlow)

        // 新请求到达 (sequence 2 更新)，用户未手动选中，继续跟随最新
        store.upsert(second)
        #expect(store.selectedFlowID == second.id)

        // 用户手动选中第一条后，新请求不再覆盖选中项
        store.selectedFlowID = first.id
        #expect(store.hasUserSelectedFlow)
        let third = CaptureFlow(sequence: 3, kind: .https, scheme: "https", host: "api.example.com", port: 443, method: "GET", path: "/3")
        store.upsert(third)
        #expect(store.selectedFlowID == first.id)

        // 清空流量后恢复自动跟随
        store.clear()
        #expect(store.selectedFlowID == nil)
        #expect(!store.hasUserSelectedFlow)
    }

    @MainActor
    @Test func flowStoreManualTapOnAutoSelectedFlowLocksSelection() {
        let store = FlowStore(maxFlows: 100)
        let first = CaptureFlow(sequence: 1, kind: .https, scheme: "https", host: "api.example.com", port: 443, method: "GET", path: "/1")
        let second = CaptureFlow(sequence: 2, kind: .https, scheme: "https", host: "api.example.com", port: 443, method: "GET", path: "/2")
        let other = CaptureFlow(sequence: 3, kind: .https, scheme: "https", host: "other.example.com", port: 443, method: "GET", path: "/other")
        store.upsert(first)
        store.upsert(second)
        store.upsert(other)
        #expect(store.selectedFlowID == other.id)
        #expect(!store.hasUserSelectedFlow)

        // 点击当前自动选中的那条，也视为手动选中并锁定
        store.selectFlowManually(other.id)
        #expect(store.hasUserSelectedFlow)
        let fourth = CaptureFlow(sequence: 4, kind: .https, scheme: "https", host: "api.example.com", port: 443, method: "GET", path: "/4")
        store.upsert(fourth)
        #expect(store.selectedFlowID == other.id)

        // 手动选中另一条后，新请求同样不覆盖
        store.selectFlowManually(second.id)
        store.upsert(CaptureFlow(sequence: 5, kind: .https, scheme: "https", host: "api.example.com", port: 443, method: "GET", path: "/5"))
        #expect(store.selectedFlowID == second.id)

        // 当前选中项仍在筛选结果中时保持选中
        store.searchText = "/"
        #expect(store.selectedFlowID == second.id)
        #expect(store.hasUserSelectedFlow)

        // 筛选把当前选中项排除后，自动切到结果里最新的请求并恢复跟随
        store.searchText = ""
        store.selectedDomain = "other.example.com"
        #expect(store.selectedFlowID == other.id)
        #expect(!store.hasUserSelectedFlow)

        // 恢复跟随后，新请求到达自动选中最新
        let newestOther = CaptureFlow(sequence: 6, kind: .https, scheme: "https", host: "other.example.com", port: 443, method: "GET", path: "/newest")
        store.upsert(newestOther)
        #expect(store.selectedFlowID == newestOther.id)
    }

    @MainActor
    @Test func flowStoreSelectsNewestVisibleFlowWhenSortedByColumn() {
        let store = FlowStore(maxFlows: 100)
        let a = CaptureFlow(sequence: 1, kind: .https, scheme: "https", host: "api.example.com", port: 443, method: "GET", path: "/b")
        let b = CaptureFlow(sequence: 5, kind: .https, scheme: "https", host: "api.example.com", port: 443, method: "GET", path: "/a")
        store.upsert(a)
        store.upsert(b)
        // 按路径升序排序后，列表首行不是最新请求，但自动选中仍应选最新（sequence 最大）
        store.sortOrder = FlowSortOrder(column: .path, ascending: true)
        store.searchText = "api"
        #expect(store.selectedFlowID == b.id)
    }

    @MainActor
    @Test func flowStoreDeletingSelectedFlowFallsBackToNewest() {
        let store = FlowStore(maxFlows: 100)
        let first = CaptureFlow(sequence: 1, kind: .https, scheme: "https", host: "api.example.com", port: 443, method: "GET", path: "/1")
        let second = CaptureFlow(sequence: 2, kind: .https, scheme: "https", host: "api.example.com", port: 443, method: "GET", path: "/2")
        store.upsert(first)
        store.upsert(second)
        store.selectFlowManually(second.id)
        store.delete(id: second.id)
        #expect(store.selectedFlowID == first.id)
        #expect(!store.hasUserSelectedFlow)
    }

    @MainActor
    @Test func flowStoreSupportsMultiSelectionAndBatchDelete() {
        let store = FlowStore(maxFlows: 100)
        let first = CaptureFlow(sequence: 1, kind: .https, scheme: "https", host: "api.example.com", port: 443, method: "GET", path: "/1")
        let second = CaptureFlow(sequence: 2, kind: .https, scheme: "https", host: "api.example.com", port: 443, method: "GET", path: "/2")
        let third = CaptureFlow(sequence: 3, kind: .https, scheme: "https", host: "api.example.com", port: 443, method: "GET", path: "/3")
        store.upsert(first)
        store.upsert(second)
        store.upsert(third)

        // 自动选中最新一条
        store.selectFlowManually(third.id)
        #expect(store.selectedFlowIDs == [third.id])

        // ⌘A 全选当前可见请求
        store.selectAllVisibleFlows()
        #expect(store.selectedFlowIDs == [first.id, second.id, third.id])
        #expect(store.selectedFlows.count == 3)

        // Shift 连选
        store.selectFlowManually(first.id)
        store.extendFlowSelection(to: second.id)
        #expect(store.selectedFlowIDs == [first.id, second.id])

        // ⌘+点击切换
        store.toggleFlowSelection(third.id)
        #expect(store.selectedFlowIDs == [first.id, second.id, third.id])
        store.toggleFlowSelection(third.id)
        #expect(store.selectedFlowIDs == [first.id, second.id])

        // 批量删除后主选中项自动回退到剩下的请求
        store.delete(ids: [first.id, second.id])
        #expect(store.flows.map(\.sequence) == [3])
        #expect(store.selectedFlowID == third.id)
        #expect(store.selectedFlowIDs == [third.id])
    }

    @MainActor
    @Test func flowStoreFindsAndDeletesFlowsByHostAndPathPrefix() {
        let store = FlowStore(maxFlows: 100)
        let a = CaptureFlow(sequence: 1, kind: .https, scheme: "https", host: "api.example.com", port: 443, method: "GET", path: "/2/items/hot")
        let b = CaptureFlow(sequence: 2, kind: .https, scheme: "https", host: "api.example.com", port: 443, method: "GET", path: "/2/items/sub")
        let c = CaptureFlow(sequence: 3, kind: .https, scheme: "https", host: "api.example.com", port: 443, method: "GET", path: "/2/video")
        let d = CaptureFlow(sequence: 4, kind: .https, scheme: "https", host: "other.example.com", port: 443, method: "GET", path: "/v1/items/hot")
        store.upsert(a)
        store.upsert(b)
        store.upsert(c)
        store.upsert(d)

        #expect(store.flows(host: "api.example.com").count == 3)
        #expect(store.flows(endpointKey: "api.example.com", pathPrefix: "/2/items").count == 2)
        #expect(store.flows(endpointKey: "api.example.com", pathPrefix: "/2").count == 3)

        // 删除某个路径下的全部请求，其它路径与其它域名不受影响
        let targets = store.flows(endpointKey: "api.example.com", pathPrefix: "/2/items")
        store.delete(ids: Set(targets.map(\.id)))
        #expect(store.flows.map(\.sequence) == [3, 4])
    }

    @Test func structuredPayloadParsesFiltersAndReadsForm() throws {
        let json = """
        {"status":"ok","pageData":{"title":"itemList","items":[{"id":1},{"id":2}]},"count":3}
        """
        let jsonBody = HTTPBody(data: Data(json.utf8))
        let parsed = try #require(StructuredPayloadParser.parse(body: jsonBody, contentType: "application/json"))
        guard case .object(let members) = parsed else {
            Issue.record("Expected root object")
            return
        }
        #expect(members.map(\.key) == ["count", "pageData", "status"])

        let filtered = try #require(StructuredPayloadParser.filter(parsed, query: "title"))
        guard case .object(let filteredMembers) = filtered else {
            Issue.record("Expected filtered object")
            return
        }
        #expect(filteredMembers.map(\.key) == ["pageData"])
        guard case .object(let pageMembers) = filteredMembers.first?.value else {
            Issue.record("Expected filtered pageData object")
            return
        }
        #expect(pageMembers.map(\.key) == ["title"])

        #expect(StructuredPayloadParser.filter(parsed, query: "does-not-exist") == nil)

        let formBody = HTTPBody(data: Data("a=1&b=hello+world&c=%E4%B8%AD%E6%96%87".utf8))
        let form = try #require(StructuredPayloadParser.parse(body: formBody, contentType: "application/x-www-form-urlencoded"))
        guard case .object(let formMembers) = form else {
            Issue.record("Expected form object")
            return
        }
        #expect(formMembers.map(\.key) == ["a", "b", "c"])
        #expect(formMembers.map(\.value.summary) == ["1", "hello world", "中文"])
    }

    @Test func structuredPayloadCopiesValuesAndSubtreeJSON() throws {
        let json = "{\"pageData\":{\"items\":[{\"id\":1},{\"id\":2}],\"title\":\"itemList\"},\"status\":\"ok\"}"
        let parsed = try #require(StructuredPayloadParser.parse(text: json, contentType: "application/json"))
        guard case .object(let members) = parsed,
              let pageData = members.first(where: { $0.key == "pageData" })?.value,
              case .object(let pageMembers) = pageData,
              let items = pageMembers.first(where: { $0.key == "items" })?.value else {
            Issue.record("Expected pageData object with items array")
            return
        }

        #expect(pageData.copyValueText.contains("\"title\": \"itemList\""))
        #expect(pageData.copyValueText.contains("\"id\": 1"))
        #expect(items.copyValueText.hasPrefix("[\n"))
        #expect(StructuredPayloadValue.string("hello \"PL\"\n").copyValueText == "hello \"PL\"\n")
        #expect(StructuredPayloadValue.string("hello").jsonText == "\"hello\"")
        #expect(StructuredPayloadValue.number("42").copyValueText == "42")
        #expect(StructuredPayloadValue.bool(false).jsonText == "false")
        #expect(StructuredPayloadValue.null.copyValueText == "null")
        #expect(StructuredPayloadValue.object([]).jsonText == "{}")
        #expect(StructuredPayloadValue.array([]).jsonText == "[]")
    }
}

@Suite("Form body parsing")
struct FormBodyParserTests {
    @Test func parsesUrlencodedBody() {
        let fields = FormBodyParser.fields(text: "a=1&b=hello+world&c=%E4%B8%AD%E6%96%87", contentType: "application/x-www-form-urlencoded")
        #expect(fields.map(\.name) == ["a", "b", "c"])
        #expect(fields.map(\.value) == ["1", "hello world", "中文"])
        #expect(fields.allSatisfy { !$0.isFile })
    }

    @Test func parsesMultipartBodyAndFormatsBoundaries() throws {
        let boundary = "1798271627437"
        let body = """
        --\(boundary)\r
        Content-Disposition: form-data; name="previewInterval"\r
        Content-Type: text/plain; charset=utf-8\r
        Content-Length: 1\r
        \r
        0\r
        --\(boundary)\r
        Content-Disposition: form-data; name="item_id"\r
        Content-Type: text/plain; charset=utf-8\r
        \r
        1034:537997169376226\r
        --\(boundary)\r
        Content-Disposition: form-data; name="file"; filename="a.png"\r
        Content-Type: image/png\r
        \r
        \u{89}PNG\r
        --\(boundary)--\r
        """
        let contentType = "multipart/form-data; boundary=\(boundary)"
        let fields = FormBodyParser.fields(text: body, contentType: contentType)
        #expect(fields.map(\.name) == ["previewInterval", "item_id", "file"])
        #expect(fields.map(\.value) == ["0", "1034:537997169376226", "\u{89}PNG"])
        #expect(fields[0].isFile == false)
        #expect(fields[2].isFile == true)
        #expect(fields[2].filename == "a.png")

        let formatted = try #require(MultipartFormParser.formattedText(text: body, contentType: contentType))
        #expect(formatted.hasPrefix("--\(boundary)\n"))
        #expect(formatted.contains("Content-Disposition: form-data; name=\"item_id\""))
        #expect(formatted.contains("1034:537997169376226"))
        #expect(formatted.hasSuffix("--\(boundary)--"))
        #expect(formatted.contains("binary"))
        #expect(formatted.contains("Content-Length: 1"))
    }

    @Test func structuredPayloadParsesMultipartIntoMembers() throws {
        let boundary = "b"
        let body = "--b\nContent-Disposition: form-data; name=\"a\"\n\n1\n--b\nContent-Disposition: form-data; name=\"b\"\n\n2\n--b--"
        let parsed = try #require(StructuredPayloadParser.parse(text: body, contentType: "multipart/form-data; boundary=\(boundary)"))
        guard case .object(let members) = parsed else {
            Issue.record("Expected object")
            return
        }
        #expect(members.map(\.key) == ["a", "b"])
        #expect(members.map(\.value.summary) == ["1", "2"])
    }
}

@Suite("Pinned collapse policy")
struct PinnedCollapsePolicyTests {
    @Test func onlyFirstSeenPathsAreCollapsedByDefault() {
        var seen: Set<String> = []
        // 首次出现：/2 与 /2/client 默认折叠
        let first = PinnedCollapsePolicy.defaultCollapsedKeys(
            foldableKeys: ["host|/2", "host|/2/client"],
            seenKeys: &seen
        )
        #expect(first == ["host|/2", "host|/2/client"])

        // 用户手动展开 /2 后，又出现新的子路径：只有新路径折叠，/2 保持展开
        let second = PinnedCollapsePolicy.defaultCollapsedKeys(
            foldableKeys: ["host|/2", "host|/2/client", "host|/2/client/new"],
            seenKeys: &seen
        )
        #expect(second == ["host|/2/client/new"])

        // 再次刷新：没有任何新路径，不应产生折叠变更
        let third = PinnedCollapsePolicy.defaultCollapsedKeys(
            foldableKeys: ["host|/2", "host|/2/client", "host|/2/client/new"],
            seenKeys: &seen
        )
        #expect(third.isEmpty)
    }
}
