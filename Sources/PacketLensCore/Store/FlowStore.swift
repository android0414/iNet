import Combine
import Foundation

public enum FlowFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case http
    case https
    case websocket
    case tunnel
    case favorites
    case errors

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: "全部请求"
        case .http: "HTTP"
        case .https: "HTTPS"
        case .websocket: "WebSocket"
        case .tunnel: "CONNECT 隧道"
        case .favorites: "收藏"
        case .errors: "错误请求"
        }
    }

    public var systemImage: String {
        switch self {
        case .all: "arrow.left.arrow.right"
        case .http: "globe"
        case .https: "lock.fill"
        case .websocket: "bolt.horizontal.circle"
        case .tunnel: "lock.shield"
        case .favorites: "star"
        case .errors: "exclamationmark.triangle"
        }
    }

    public func matches(_ flow: CaptureFlow) -> Bool {
        switch self {
        case .all: return true
        case .http: return flow.kind == .http
        case .https: return flow.kind == .https
        case .websocket: return flow.isWebSocket
        case .tunnel: return flow.kind == .tunnel
        case .favorites: return flow.isFavorite
        case .errors: return flow.isError
        }
    }
}

public enum ContentFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case http
    case https
    case websocket
    case json
    case form
    case xml
    case js
    case css
    case graphql
    case document
    case media
    case other

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: "全部"
        case .http: "HTTP"
        case .https: "HTTPS"
        case .websocket: "WebSocket"
        case .json: "JSON"
        case .form: "Form"
        case .xml: "XML"
        case .js: "JS"
        case .css: "CSS"
        case .graphql: "GraphQL"
        case .document: "文档"
        case .media: "媒体"
        case .other: "其他"
        }
    }

    public func matches(_ flow: CaptureFlow) -> Bool {
        switch self {
        case .all: return true
        case .http: return flow.kind == .http
        case .https: return flow.kind == .https
        case .websocket: return flow.isWebSocket
        case .json: return flow.contentCategory == .json
        case .form: return flow.contentCategory == .form
        case .xml: return flow.contentCategory == .xml
        case .js: return flow.contentCategory == .javascript
        case .css: return flow.contentCategory == .css
        case .graphql: return flow.contentCategory == .graphql
        case .document: return flow.contentCategory == .document
        case .media: return flow.contentCategory == .media
        case .other: return flow.contentCategory == .other
        }
    }
}

/// 请求列表的可排序列。
public enum FlowSortColumn: String, CaseIterable, Identifiable, Sendable {
    case sequence
    case path
    case client
    case method
    case status
    case responseStatus
    case time
    case duration
    case requestSize
    case responseSize

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .sequence: "ID"
        case .path: "路径"
        case .client: "客户端"
        case .method: "方法"
        case .status: "状态"
        case .responseStatus: "响应"
        case .time: "时间"
        case .duration: "持续时间"
        case .requestSize: "Request"
        case .responseSize: "Response"
        }
    }
}

public struct FlowSortOrder: Equatable, Sendable {
    public var column: FlowSortColumn
    public var ascending: Bool

    public init(column: FlowSortColumn, ascending: Bool) {
        self.column = column
        self.ascending = ascending
    }

    /// 默认保持「最新请求在最前」，即 ID 降序。
    public static let `default` = FlowSortOrder(column: .sequence, ascending: false)

    public func areInIncreasingOrder(_ lhs: CaptureFlow, _ rhs: CaptureFlow) -> Bool {
        let result = compare(lhs, rhs)
        if result != .orderedSame {
            return ascending ? result == .orderedAscending : result == .orderedDescending
        }
        // 同值时按 ID 倒序，保证列表顺序稳定。
        return lhs.sequence > rhs.sequence
    }

    private func compare(_ lhs: CaptureFlow, _ rhs: CaptureFlow) -> ComparisonResult {
        switch column {
        case .sequence:
            return lhs.sequence == rhs.sequence ? .orderedSame : (lhs.sequence < rhs.sequence ? .orderedAscending : .orderedDescending)
        case .path:
            return lhs.pathWithoutQuery.localizedStandardCompare(rhs.pathWithoutQuery)
        case .client:
            let lhsClient = lhs.clientAddress ?? lhs.clientAppName ?? ""
            let rhsClient = rhs.clientAddress ?? rhs.clientAppName ?? ""
            return lhsClient.localizedStandardCompare(rhsClient)
        case .method:
            return lhs.method.localizedStandardCompare(rhs.method)
        case .status:
            return lhs.stateDisplayText.localizedStandardCompare(rhs.stateDisplayText)
        case .responseStatus:
            let lhsCode = lhs.statusCode ?? -1
            let rhsCode = rhs.statusCode ?? -1
            return lhsCode == rhsCode ? .orderedSame : (lhsCode < rhsCode ? .orderedAscending : .orderedDescending)
        case .time:
            if lhs.startedAt == rhs.startedAt { return .orderedSame }
            return lhs.startedAt < rhs.startedAt ? .orderedAscending : .orderedDescending
        case .duration:
            if lhs.durationMs == rhs.durationMs { return .orderedSame }
            return lhs.durationMs < rhs.durationMs ? .orderedAscending : .orderedDescending
        case .requestSize:
            if lhs.requestBytes == rhs.requestBytes { return .orderedSame }
            return lhs.requestBytes < rhs.requestBytes ? .orderedAscending : .orderedDescending
        case .responseSize:
            if lhs.responseBytes == rhs.responseBytes { return .orderedSame }
            return lhs.responseBytes < rhs.responseBytes ? .orderedAscending : .orderedDescending
        }
    }
}

public struct FlowGroup: Hashable, Identifiable, Sendable {
    public var id: String { name }
    public let name: String
    public let count: Int

    public init(name: String, count: Int) {
        self.name = name
        self.count = count
    }
}

public struct FlowStats: Equatable, Sendable {
    public let total: Int
    public let http: Int
    public let https: Int
    public let websockets: Int
    public let tunnels: Int
    public let errors: Int
    public let favorites: Int

    public init(total: Int, http: Int, https: Int, websockets: Int, tunnels: Int, errors: Int, favorites: Int) {
        self.total = total
        self.http = http
        self.https = https
        self.websockets = websockets
        self.tunnels = tunnels
        self.errors = errors
        self.favorites = favorites
    }
}

@MainActor
public final class FlowStore: ObservableObject {
    @Published public private(set) var flows: [CaptureFlow] = [] {
        didSet { invalidateDerivedCaches() }
    }
    @Published public var searchText: String = "" {
        didSet {
            guard searchText != oldValue else { return }
            invalidateFilteredCache()
            autoSelectFirstFlowIfNeeded()
        }
    }
    @Published public var filter: FlowFilter = .all {
        didSet {
            guard filter != oldValue else { return }
            invalidateFilteredCache()
            autoSelectFirstFlowIfNeeded()
        }
    }
    @Published public var contentFilter: ContentFilter = .all {
        didSet {
            guard contentFilter != oldValue else { return }
            invalidateFilteredCache()
            autoSelectFirstFlowIfNeeded()
        }
    }
    @Published public var selectedDomain: String? {
        didSet {
            guard selectedDomain != oldValue else { return }
            invalidateFilteredCache()
            autoSelectFirstFlowIfNeeded()
        }
    }
    @Published public var selectedEndpointKey: String? {
        didSet {
            guard selectedEndpointKey != oldValue else { return }
            invalidateFilteredCache()
            autoSelectFirstFlowIfNeeded()
        }
    }
    @Published public var selectedPathPrefix: String? {
        didSet {
            guard selectedPathPrefix != oldValue else { return }
            invalidateFilteredCache()
            autoSelectFirstFlowIfNeeded()
        }
    }
    @Published public var selectedApp: String? {
        didSet {
            guard selectedApp != oldValue else { return }
            invalidateFilteredCache()
            autoSelectFirstFlowIfNeeded()
        }
    }
    @Published public var selectedFlowID: UUID? {
        didSet {
            guard selectedFlowID != oldValue else { return }
            if !isApplyingAutoSelection {
                hasUserSelectedFlow = true
                // 外部直接设置主选中项时，同步多选集合，避免两者不一致。
                selectedFlowIDs = selectedFlowID.map { [$0] } ?? []
                selectionAnchorID = selectedFlowID
            }
        }
    }
    /// 列表中多选中的请求集合（包含主选中项 `selectedFlowID`）。
    @Published public private(set) var selectedFlowIDs: Set<UUID> = []
    /// Shift 连选时的锚点，普通点选 / 自动选中时更新。
    @Published public private(set) var selectionAnchorID: UUID?
    /// 用户是否手动选中过某条请求。只有用户主动点选/通过外部显式设置时置为 true；
    /// 自动选中的结果不会置位，因此新请求到达时可以继续跟随最新请求。
    @Published public private(set) var hasUserSelectedFlow = false
    private var isApplyingAutoSelection = false
    @Published public var sortOrder: FlowSortOrder = .default {
        didSet {
            guard sortOrder != oldValue else { return }
            invalidateFilteredCache()
        }
    }

    public let maxFlows: Int

    /// 流量集合的增量变更通知，供 MCP 快照等外部消费者做增量同步，
    /// 避免每条新请求都整表重建快照。
    public enum FlowMutation: Sendable {
        case upsert(CaptureFlow)
        case remove(ids: Set<UUID>)
        case reset
    }
    public var onMutation: ((FlowMutation) -> Void)?

    /// 数据版本号：只在流量集合变化时递增，供界面层缓存派生结果（域名树等）。
    public private(set) var flowsRevision: Int = 0

    private var filteredCache: [CaptureFlow]?
    /// 当前 filteredCache 对应的筛选签名；签名一致时才做增量更新。
    private var filteredSignature: FilterSignature = .init()
    private var searchHaystackCache: [UUID: String]?
    /// 无筛选时的最新请求缓存：避免每条新请求都扫描全量流量（5000 条约 1.5 ms）。
    private var newestUnfilteredFlow: CaptureFlow?

    // MARK: Incremental indexes

    /// 域名 → (路径 → 计数)。每次 upsert/delete 只调整受影响的 1–2 个条目，
    /// 侧栏域名树与固定树直接读取该索引，不再遍历全量流量。
    private var hostPathCounts: [String: [String: Int]] = [:]
    /// endpointKey（host[:port]）→ (路径 → 计数)，供固定区树增量构建。
    private var endpointPathCounts: [String: [String: Int]] = [:]
    /// 域名树的逐域名缓存：只重建发生变化的域名节点。
    private var hostSectionCache: [String: SidebarHostSection] = [:]
    private var dirtyDomainHosts: Set<String> = []
    /// 客户端应用 → 计数，按增量维护。
    private var appCounts: [String: Int] = [:]
    /// 全局统计的增量值，随 upsert/delete/收藏开关同步更新。
    private var incrementalStats = FlowStats(total: 0, http: 0, https: 0, websockets: 0, tunnels: 0, errors: 0, favorites: 0)
    private var statsValid = false

    /// 正文总内存预算：默认 64 MB。超出后自动收缩最老记录的正文，
    /// 防止长时间抓包把几百 MB 的视频/图片留在内存里拖慢界面。
    public let maxBodyMemoryBytes: Int
    private var retainedBodyBytes = 0

    private struct FilterSignature: Equatable {
        var filter: FlowFilter = .all
        var contentFilter: ContentFilter = .all
        var selectedDomain: String?
        var selectedEndpointKey: String?
        var selectedPathPrefix: String?
        var selectedApp: String?
        var searchText: String = ""
        var sortColumn: FlowSortColumn = .sequence
        var sortAscending: Bool = false

        init() {}

        @MainActor
        init(store: FlowStore) {
            filter = store.filter
            contentFilter = store.contentFilter
            selectedDomain = store.selectedDomain
            selectedEndpointKey = store.selectedEndpointKey
            selectedPathPrefix = store.selectedPathPrefix
            selectedApp = store.selectedApp
            searchText = store.searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            sortColumn = store.sortOrder.column
            sortAscending = store.sortOrder.ascending
        }
    }

    public init(maxFlows: Int = 5_000, maxBodyMemoryBytes: Int = 64 * 1024 * 1024) {
        self.maxFlows = max(1, maxFlows)
        self.maxBodyMemoryBytes = max(1_024 * 1_024, maxBodyMemoryBytes)
    }

    private func invalidateDerivedCaches() {
        // filteredCache 由 upsert/delete 增量维护；筛选条件变化才整体失效。
        flowsRevision &+= 1
    }

    // MARK: - Body memory budget

    private static func flowBodyBytes(_ flow: CaptureFlow) -> Int {
        flow.request.body.data.count + (flow.response?.body.data.count ?? 0)
    }

    /// 超过正文内存预算时，从最旧的记录开始收缩正文预览（只保留前 32 KB），
    /// 直到回到预算内。记录本身与 Header 保留，仍可查看请求列表与摘要。
    private func enforceBodyBudget() {
        guard retainedBodyBytes > maxBodyMemoryBytes else { return }
        let previewLimit = 32 * 1024
        // 从最旧的记录开始（flows 按到达顺序追加，最旧记录在数组前部）。
        var index = 0
        var scanned = 0
        while retainedBodyBytes > maxBodyMemoryBytes, index < flows.count, scanned < 512 {
            let requestBytes = flows[index].request.body.data.count
            let responseBytes = flows[index].response?.body.data.count ?? 0
            if requestBytes > previewLimit || responseBytes > previewLimit {
                if requestBytes > previewLimit, let body = flows[index].request.body.shrunk(to: previewLimit) {
                    retainedBodyBytes -= requestBytes - body.data.count
                    flows[index].request.body = body
                }
                if responseBytes > previewLimit,
                   let response = flows[index].response,
                   let body = response.body.shrunk(to: previewLimit) {
                    retainedBodyBytes -= responseBytes - body.data.count
                    flows[index].response?.body = body
                }
            }
            index += 1
            scanned += 1
        }
    }

    // MARK: - Incremental indexes

    private static func statTokens(for flow: CaptureFlow) -> (http: Int, https: Int, ws: Int, tunnel: Int, error: Int, favorite: Int) {
        var http = 0, https = 0, tunnel = 0
        switch flow.kind {
        case .http: http = 1
        case .https: https = 1
        case .tunnel: tunnel = 1
        case .websocket: break
        }
        return (http, https, flow.isWebSocket ? 1 : 0, tunnel, flow.isError ? 1 : 0, flow.isFavorite ? 1 : 0)
    }

    private func applyStats(_ flow: CaptureFlow, delta: Int) {
        let tokens = Self.statTokens(for: flow)
        incrementalStats = FlowStats(
            total: max(0, incrementalStats.total + delta),
            http: max(0, incrementalStats.http + delta * tokens.http),
            https: max(0, incrementalStats.https + delta * tokens.https),
            websockets: max(0, incrementalStats.websockets + delta * tokens.ws),
            tunnels: max(0, incrementalStats.tunnels + delta * tokens.tunnel),
            errors: max(0, incrementalStats.errors + delta * tokens.error),
            favorites: max(0, incrementalStats.favorites + delta * tokens.favorite)
        )
    }

    private func addToHostIndex(_ flow: CaptureFlow) {
        let host = flow.host
        guard !host.isEmpty else { return }
        let path = flow.pathWithoutQuery
        var counts = hostPathCounts[host] ?? [:]
        counts[path, default: 0] += 1
        hostPathCounts[host] = counts
        let endpoint = flow.endpointKey
        var endpointCounts = endpointPathCounts[endpoint] ?? [:]
        endpointCounts[path, default: 0] += 1
        endpointPathCounts[endpoint] = endpointCounts
        dirtyDomainHosts.insert(host)
        if let app = flow.clientAppName, !app.isEmpty {
            appCounts[app, default: 0] += 1
        }
    }

    private func removeFromHostIndex(_ flow: CaptureFlow) {
        let host = flow.host
        guard !host.isEmpty else { return }
        let path = flow.pathWithoutQuery
        if var counts = hostPathCounts[host] {
            if let count = counts[path] {
                if count <= 1 {
                    counts.removeValue(forKey: path)
                } else {
                    counts[path] = count - 1
                }
            }
            if counts.isEmpty {
                hostPathCounts.removeValue(forKey: host)
            } else {
                hostPathCounts[host] = counts
            }
        }
        let endpoint = flow.endpointKey
        if var endpointCounts = endpointPathCounts[endpoint] {
            if let count = endpointCounts[path] {
                if count <= 1 {
                    endpointCounts.removeValue(forKey: path)
                } else {
                    endpointCounts[path] = count - 1
                }
            }
            if endpointCounts.isEmpty {
                endpointPathCounts.removeValue(forKey: endpoint)
            } else {
                endpointPathCounts[endpoint] = endpointCounts
            }
        }
        dirtyDomainHosts.insert(host)
        if let app = flow.clientAppName, !app.isEmpty {
            let count = appCounts[app] ?? 0
            if count <= 1 {
                appCounts.removeValue(forKey: app)
            } else {
                appCounts[app] = count - 1
            }
        }
    }

    private func rebuildIndexesFromScratch() {
        hostPathCounts.removeAll(keepingCapacity: true)
        endpointPathCounts.removeAll(keepingCapacity: true)
        hostSectionCache.removeAll(keepingCapacity: true)
        dirtyDomainHosts.removeAll(keepingCapacity: true)
        appCounts.removeAll(keepingCapacity: true)
        var stats = FlowStats(total: 0, http: 0, https: 0, websockets: 0, tunnels: 0, errors: 0, favorites: 0)
        var totalBody = 0
        for flow in flows {
            if !flow.host.isEmpty {
                var counts = hostPathCounts[flow.host] ?? [:]
                counts[flow.pathWithoutQuery, default: 0] += 1
                hostPathCounts[flow.host] = counts
                var endpointCounts = endpointPathCounts[flow.endpointKey] ?? [:]
                endpointCounts[flow.pathWithoutQuery, default: 0] += 1
                endpointPathCounts[flow.endpointKey] = endpointCounts
            }
            if let app = flow.clientAppName, !app.isEmpty {
                appCounts[app, default: 0] += 1
            }
            let tokens = Self.statTokens(for: flow)
            stats = FlowStats(
                total: stats.total + 1,
                http: stats.http + tokens.http,
                https: stats.https + tokens.https,
                websockets: stats.websockets + tokens.ws,
                tunnels: stats.tunnels + tokens.tunnel,
                errors: stats.errors + tokens.error,
                favorites: stats.favorites + tokens.favorite
            )
            totalBody += Self.flowBodyBytes(flow)
        }
        incrementalStats = stats
        retainedBodyBytes = totalBody
    }

    /// 当前是否存在任何列表筛选（不含排序）。
    private var hasActiveFilters: Bool {
        filter != .all
            || contentFilter != .all
            || selectedDomain != nil
            || selectedEndpointKey != nil
            || selectedPathPrefix != nil
            || selectedApp != nil
            || !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func invalidateFilteredCache() {
        filteredCache = nil
    }

    /// 当前筛选 + 排序结果。结果按流量/筛选条件版本缓存，避免多个视图在同一次刷新里
    /// 反复对全量流量做过滤与排序（5000 条时单次约 2–4 ms）。
    public var filteredFlows: [CaptureFlow] {
        if let cached = filteredCache { return cached }
        let result = computeFilteredFlows()
        filteredCache = result
        filteredSignature = FilterSignature(store: self)
        return result
    }

    /// 只返回筛选结果数量（供视图读取计数；结果数组已由 filteredFlows 缓存）。
    public var filteredFlowCount: Int {
        filteredFlows.count
    }

    private func computeFilteredFlows() -> [CaptureFlow] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let haystacks: [UUID: String]? = query.isEmpty ? nil : ensureSearchHaystackCache()
        var result: [CaptureFlow] = []
        result.reserveCapacity(flows.count)
        for flow in flows {
            if matchesCurrentFilter(flow, lowercasedQuery: query, haystack: haystacks?[flow.id]) {
                result.append(flow)
            }
        }
        return sortedForDisplay(result)
    }

    /// 增量更新 filteredCache：当筛选/排序条件未变化时，
    /// 只把新插入或更新的单条流量合并进已有列表，避免每条请求都全表重算。
    private func updateFilteredCacheIncrementally(for flow: CaptureFlow, wasPresent: Bool) {
        guard let cached = filteredCache else { return }
        guard FilterSignature(store: self) == filteredSignature else {
            filteredCache = nil
            return
        }
        let query = filteredSignature.searchText
        let matches = matchesCurrentFilter(flow, lowercasedQuery: query, haystack: query.isEmpty ? nil : searchHaystackCache?[flow.id])

        // 先移除旧条目（如果存在）。
        var updated = cached
        if wasPresent, let existingIndex = updated.firstIndex(where: { $0.id == flow.id }) {
            updated.remove(at: existingIndex)
        } else if let existingIndex = updated.firstIndex(where: { $0.id == flow.id }) {
            updated.remove(at: existingIndex)
        }

        guard matches else {
            guard updated.count != cached.count else { return }
            filteredCache = updated
            return
        }

        // 按当前排序插入新条目（默认 ID 降序时插到最前，避免整体重排）。
        let order = sortOrder
        if order.column == .sequence {
            if order.ascending {
                updated.append(flow)
                // 保持单调：通常新请求序号最大，直接追加；若不是则回退到排序。
                if updated.count >= 2, updated[updated.count - 2].sequence > flow.sequence {
                    updated = sortedForDisplay(updated)
                }
            } else {
                updated.insert(flow, at: 0)
                if updated.count >= 2, updated[1].sequence > flow.sequence {
                    updated = sortedForDisplay(updated)
                }
            }
        } else {
            // 非 ID 排序：二分查找插入位置。
            var low = 0
            var high = updated.count
            while low < high {
                let mid = (low + high) / 2
                if order.areInIncreasingOrder(updated[mid], flow) {
                    low = mid + 1
                } else {
                    high = mid
                }
            }
            updated.insert(flow, at: low)
        }
        filteredCache = updated

        // 若当前选中项因内容变化被筛选排除，自动回退。
        if let selectedFlowID, !hasUserSelectedFlow,
           !updated.contains(where: { $0.id == selectedFlowID }) {
            autoSelectFirstFlowIfNeeded()
        }
    }

    /// 单条流量是否满足当前筛选条件（用于增量更新 filteredCache）。
    private func matchesCurrentFilter(_ flow: CaptureFlow, lowercasedQuery query: String, haystack: String?) -> Bool {
        guard filter.matches(flow) else { return false }
        guard contentFilter.matches(flow) else { return false }
        if let selectedDomain, flow.host != selectedDomain { return false }
        if let selectedEndpointKey, flow.endpointKey != selectedEndpointKey { return false }
        if let selectedPathPrefix {
            let flowPath = flow.pathWithoutQuery
            if selectedPathPrefix != "/",
               flowPath != selectedPathPrefix,
               !flowPath.hasPrefix(selectedPathPrefix + "/") { return false }
        }
        if let selectedApp, flow.clientAppName != selectedApp { return false }
        if !query.isEmpty {
            let text = haystack ?? searchHaystackCache?[flow.id] ?? Self.makeSearchHaystack(flow)
            if !UTF8Search.contains(text, query) { return false }
        }
        return true
    }

    /// 每条流量的搜索文本（小写拼接）按流量版本缓存；
    /// 否则每次输入搜索词都要为 5000 条流量重新拼接 URL、目标、状态等字符串（约 35 ms）。
    private func ensureSearchHaystackCache() -> [UUID: String] {
        if let cached = searchHaystackCache { return cached }
        var cache: [UUID: String] = [:]
        cache.reserveCapacity(flows.count)
        for flow in flows {
            cache[flow.id] = Self.makeSearchHaystack(flow)
        }
        searchHaystackCache = cache
        return cache
    }

    private static func makeSearchHaystack(_ flow: CaptureFlow) -> String {
        let annotations = flow.annotations.isEmpty ? "" : flow.annotations.map(\.title).joined(separator: " ")
        return (flow.method + " " + flow.url + " " + flow.displayTarget + " " + flow.statusText + " "
            + (flow.clientAppName ?? "") + " " + (flow.remoteAddress ?? "") + " "
            + (flow.errorMessage ?? "") + " " + annotations).lowercased()
    }

    /// 排序；默认按 ID 降序时，若数据已严格单调则直接复用/反转，避免每次 O(n log n) 排序。
    private func sortedForDisplay(_ input: [CaptureFlow]) -> [CaptureFlow] {
        guard input.count > 1 else { return input }
        let order = sortOrder
        if order.column == .sequence {
            var isAscending = true
            var isDescending = true
            var previous = input[0].sequence
            for flow in input.dropFirst() {
                if flow.sequence < previous { isAscending = false }
                if flow.sequence > previous { isDescending = false }
                if !isAscending && !isDescending { break }
                previous = flow.sequence
            }
            if order.ascending {
                if isAscending { return input }
                if isDescending { return Array(input.reversed()) }
            } else {
                if isDescending { return input }
                if isAscending { return Array(input.reversed()) }
            }
        }
        return input.sorted { order.areInIncreasingOrder($0, $1) }
    }

    public private(set) var selectedFlowRevision = 0

    public var selectedFlow: CaptureFlow? {
        guard let selectedFlowID else { return nil }
        if let cached = selectedFlowCache, cached.id == selectedFlowID { return cached }
        guard let found = flows.first(where: { $0.id == selectedFlowID }) else { return nil }
        selectedFlowCache = found
        return found
    }

    private var selectedFlowCache: CaptureFlow?

    /// 当前多选中的请求（按当前列表顺序排列）。
    public var selectedFlows: [CaptureFlow] {
        filteredFlows.filter { selectedFlowIDs.contains($0.id) }
    }

    /// 按 host / endpointKey / 路径前缀匹配请求，用于侧栏路径整体删除或导出。
    public func flows(
        host: String? = nil,
        endpointKey: String? = nil,
        pathPrefix: String? = nil
    ) -> [CaptureFlow] {
        flows.filter { flow in
            if let host, flow.host != host { return false }
            if let endpointKey, flow.endpointKey != endpointKey { return false }
            if let pathPrefix {
                let flowPath = flow.pathWithoutQuery
                if pathPrefix != "/",
                   flowPath != pathPrefix,
                   !flowPath.hasPrefix(pathPrefix + "/") {
                    return false
                }
            }
            return true
        }
    }

    /// 筛选条件变化后刷新列表。用户没有手动选中某条请求时重新跟随筛选结果里最新的请求；
    /// 用户已经手动选中且该请求仍在结果中时保留选中，避免打断查看。结果为空时清空选中。
    private func autoSelectFirstFlowIfNeeded() {
        if !hasUserSelectedFlow {
            // 自动跟随状态（绝大多数场景）不需要构建完整可见列表与集合，
            // 只需线性扫描找到筛选结果里最新的请求即可。
            if let newest = newestVisibleFlow() {
                if selectedFlowID != newest.id || selectedFlowIDs != [newest.id] {
                    applyAutoSelection(newest.id)
                }
            } else if selectedFlowID != nil {
                applyAutoSelection(nil)
            }
            return
        }

        let visible = filteredFlows
        guard !visible.isEmpty else {
            selectedFlowIDs.removeAll()
            hasUserSelectedFlow = false
            selectionAnchorID = nil
            if selectedFlowID != nil {
                applyAutoSelection(nil)
            }
            return
        }
        let visibleIDs = Set(visible.map(\.id))
        selectedFlowIDs.formIntersection(visibleIDs)
        if let selectedFlowID, visibleIDs.contains(selectedFlowID) {
            if selectedFlowIDs.isEmpty { selectedFlowIDs = [selectedFlowID] }
            return
        }
        // 筛选把当前选中项排除后，回到跟随最新请求；自动选中不视为用户手动锁定。
        hasUserSelectedFlow = false
        let newest = visible.max { $0.sequence < $1.sequence }
        if let newest, selectedFlowID != newest.id {
            applyAutoSelection(newest.id)
        } else if selectedFlowID == nil {
            applyAutoSelection(newest?.id)
        }
    }

    private func applyAutoSelection(_ id: UUID?) {
        isApplyingAutoSelection = true
        selectedFlowID = id
        selectedFlowIDs = id.map { [$0] } ?? []
        selectionAnchorID = id
        isApplyingAutoSelection = false
    }

    /// 用户在列表里点选某一行时调用：即使点的就是当前自动选中的那一行，也视为手动锁定，
    /// 之后新请求到达不再自动覆盖选中项。
    public func selectFlowManually(_ id: UUID) {
        hasUserSelectedFlow = true
        selectionAnchorID = id
        isApplyingAutoSelection = true
        selectedFlowIDs = [id]
        selectedFlowID = id
        isApplyingAutoSelection = false
    }

    /// Cmd+点击：切换某条请求是否在多选集合中。
    public func toggleFlowSelection(_ id: UUID) {
        hasUserSelectedFlow = true
        if selectedFlowIDs.contains(id) {
            // 至少保留一条选中，避免详情区突然失去选中项。
            guard selectedFlowIDs.count > 1 else { return }
            selectedFlowIDs.remove(id)
            if selectedFlowID == id {
                let next = filteredFlows.first(where: { selectedFlowIDs.contains($0.id) })?.id
                    ?? selectedFlowIDs.first
                isApplyingAutoSelection = true
                selectedFlowID = next
                isApplyingAutoSelection = false
            }
        } else {
            selectedFlowIDs.insert(id)
            selectionAnchorID = id
            isApplyingAutoSelection = true
            selectedFlowID = id
            isApplyingAutoSelection = false
        }
    }

    /// Shift+点击：从锚点到当前行批量选中（按当前列表顺序）。
    public func extendFlowSelection(to id: UUID) {
        let visible = filteredFlows
        let anchor = selectionAnchorID ?? selectedFlowID
        guard let anchor,
              let anchorIndex = visible.firstIndex(where: { $0.id == anchor }),
              let targetIndex = visible.firstIndex(where: { $0.id == id }) else {
            selectFlowManually(id)
            return
        }
        hasUserSelectedFlow = true
        let lower = min(anchorIndex, targetIndex)
        let upper = max(anchorIndex, targetIndex)
        isApplyingAutoSelection = true
        selectedFlowIDs = Set(visible[lower...upper].map(\.id))
        selectedFlowID = id
        isApplyingAutoSelection = false
    }

    /// 全选当前筛选结果中的请求。
    public func selectAllVisibleFlows() {
        let visible = filteredFlows
        guard let first = visible.first else { return }
        hasUserSelectedFlow = true
        let primary = selectedFlowID.flatMap { id in
            visible.contains(where: { $0.id == id }) ? id : nil
        } ?? first.id
        selectionAnchorID = primary
        isApplyingAutoSelection = true
        selectedFlowIDs = Set(visible.map(\.id))
        selectedFlowID = primary
        isApplyingAutoSelection = false
    }

    /// 退出多选，只保留主选中项。
    public func collapseSelectionToPrimary() {
        guard selectedFlowIDs.count > 1 else { return }
        let primary = selectedFlowID ?? selectedFlowIDs.first
        selectedFlowIDs = primary.map { [$0] } ?? []
        selectionAnchorID = primary
    }

    /// 当前筛选结果中序号最大（最新）的请求，与当前列表排序方式无关。
    private func newestVisibleFlow() -> CaptureFlow? {
        if !hasActiveFilters {
            return newestUnfilteredFlowValue()
        }
        return filteredFlows.max { $0.sequence < $1.sequence }
    }

    /// 无筛选时的最新请求。
    /// `filteredFlows` 的结果本身已被缓存，筛选条件变化后调用这里也只是复用同一份缓存；
    /// 缓存失效时直接对原始数组做一次无过滤的线性扫描。
    private func newestUnfilteredFlowValue() -> CaptureFlow? {
        if let cached = newestUnfilteredFlow { return cached }
        var newest: CaptureFlow?
        flows.withUnsafeBufferPointer { buffer in
            guard !buffer.isEmpty else { return }
            var bestIndex = 0
            var bestSequence = buffer[0].sequence
            for index in 1..<buffer.count {
                let sequence = buffer[index].sequence
                if sequence > bestSequence {
                    bestSequence = sequence
                    bestIndex = index
                }
            }
            newest = buffer[bestIndex]
        }
        newestUnfilteredFlow = newest
        return newest
    }

    /// 全局统计：由 upsert/delete/收藏切换增量维护，读路径为 O(1)。
    public var stats: FlowStats {
        if !statsValid {
            // 仅当索引从未初始化（例如直接替换 flows）时才全量重建。
            rebuildIndexesFromScratch()
            statsValid = true
        }
        return incrementalStats
    }

    /// 域名列表：直接由增量索引的 key 构建，不再遍历流量。
    public var domainGroups: [FlowGroup] {
        var groups: [FlowGroup] = []
        groups.reserveCapacity(hostPathCounts.count)
        for (host, counts) in hostPathCounts {
            var total = 0
            for count in counts.values { total += count }
            if total > 0 { groups.append(FlowGroup(name: host, count: total)) }
        }
        groups.sort { lhs, rhs in
            if lhs.count != rhs.count { return lhs.count > rhs.count }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        return groups
    }

    /// 单个域名的侧栏路径树（按域名增量构建）。
    public func domainSection(for host: String) -> SidebarHostSection? {
        guard let counts = hostPathCounts[host], !counts.isEmpty else { return nil }
        return PinnedURLTree.buildHostSection(host: host, pathCounts: counts)
    }

    public func pathCounts(for host: String) -> [String: Int] {
        hostPathCounts[host] ?? [:]
    }

    public func domainPathCounts() -> [String: [String: Int]] {
        hostPathCounts
    }

    public var appGroups: [FlowGroup] {
        var groups: [FlowGroup] = []
        groups.reserveCapacity(appCounts.count)
        for (name, count) in appCounts where count > 0 {
            groups.append(FlowGroup(name: name, count: count))
        }
        groups.sort { lhs, rhs in
            if lhs.count != rhs.count { return lhs.count > rhs.count }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        return groups
    }

    /// 左侧栏域名/IP 路径树：只重建发生变化的域名节点，其余域名复用缓存。
    public var domainSections: [SidebarHostSection] {
        if !dirtyDomainHosts.isEmpty {
            for host in dirtyDomainHosts {
                if let counts = hostPathCounts[host], !counts.isEmpty {
                    hostSectionCache[host] = PinnedURLTree.buildHostSection(host: host, pathCounts: counts)
                } else {
                    hostSectionCache.removeValue(forKey: host)
                }
            }
            dirtyDomainHosts.removeAll(keepingCapacity: true)
        }
        var sections = Array(hostSectionCache.values)
        sections.sort { lhs, rhs in
            if lhs.totalCount != rhs.totalCount { return lhs.totalCount > rhs.totalCount }
            return lhs.displayHost.localizedStandardCompare(rhs.displayHost) == .orderedAscending
        }
        return sections
    }

    /// 固定区树所需的 endpointKey 路径计数。
    public func pathCounts(forEndpointKey endpointKey: String) -> [String: Int] {
        endpointPathCounts[endpointKey] ?? [:]
    }

    public func upsert(_ flow: CaptureFlow) {
        if flow.id == selectedFlowID {
            // 选中项正在更新（例如 active → completed）：让 inspector 立即拿到新状态。
            selectedFlowCache = nil; selectedFlowRevision &+= 1
        }
        let existingIndex = flows.firstIndex { $0.id == flow.id }
        if let index = existingIndex {
            let old = flows[index]
            if old != flow {
                let oldBytes = Self.flowBodyBytes(old)
                let newBytes = Self.flowBodyBytes(flow)
                retainedBodyBytes += newBytes - oldBytes
                removeFromHostIndex(old)
                addToHostIndex(flow)
                applyStats(old, delta: -1)
                applyStats(flow, delta: 1)
                flows[index] = flow
            }
        } else {
            flows.append(flow)
            retainedBodyBytes += Self.flowBodyBytes(flow)
            addToHostIndex(flow)
            applyStats(flow, delta: 1)
        }
        statsValid = true

        var evictedIDs: Set<UUID> = []
        if flows.count > maxFlows {
            let overflow = flows.count - maxFlows
            let removedIDs: Set<UUID>
            if overflow == 1 {
                // 稳态下每次只超出 1 条：移除序号最小的一条，避免每次淘汰都做全量排序。
                let minimumIndex = flows.withUnsafeBufferPointer { buffer -> Int in
                    guard let base = buffer.baseAddress, buffer.count > 1 else { return 0 }
                    var index = 0
                    var minimumSequence = base[0].sequence
                    for offset in 1..<buffer.count {
                        let sequence = base[offset].sequence
                        if sequence < minimumSequence {
                            index = offset
                            minimumSequence = sequence
                        }
                    }
                    return index
                }
                let removed = flows[minimumIndex]
                removedIDs = [removed.id]
                retainedBodyBytes -= Self.flowBodyBytes(removed)
                removeFromHostIndex(removed)
                applyStats(removed, delta: -1)
                flows.remove(at: minimumIndex)
            } else {
                flows.sort { $0.sequence < $1.sequence }
                let removed = Array(flows.prefix(overflow))
                removedIDs = Set(removed.map(\.id))
                for flow in removed {
                    retainedBodyBytes -= Self.flowBodyBytes(flow)
                    removeFromHostIndex(flow)
                    applyStats(flow, delta: -1)
                    if flow.id == selectedFlowID { selectedFlowCache = nil; selectedFlowRevision &+= 1 }
                }
                flows.removeFirst(overflow)
            }
            evictedIDs = removedIDs
            selectedFlowIDs.subtract(removedIDs)
            if let anchor = selectionAnchorID, removedIDs.contains(anchor) {
                selectionAnchorID = nil
            }
            if let selectedFlowID, removedIDs.contains(selectedFlowID) {
                // 选中项被容量淘汰后，恢复跟随最新请求。
                hasUserSelectedFlow = false
            }
        }

        enforceBodyBudget()
        newestUnfilteredFlow = nil
        if !evictedIDs.isEmpty {
            if let cached = filteredCache {
                filteredCache = cached.filter { !evictedIDs.contains($0.id) }
            }
            if let hays = searchHaystackCache {
                var updatedHays = hays
                for id in evictedIDs { updatedHays.removeValue(forKey: id) }
                searchHaystackCache = updatedHays
            }
        }
        if searchHaystackCache != nil {
            searchHaystackCache?[flow.id] = Self.makeSearchHaystack(flow)
        }
        updateFilteredCacheIncrementally(for: flow, wasPresent: existingIndex != nil)

        if !evictedIDs.isEmpty {
            onMutation?(.remove(ids: evictedIDs))
        }
        onMutation?(.upsert(flow))

        // 用户没有手动选中请求时，自动跟随筛选结果里最新的一条请求。
        if !hasUserSelectedFlow, let newest = newestVisibleFlow(), selectedFlowID != newest.id {
            applyAutoSelection(newest.id)
        }
    }

    public func toggleFavorite(id: UUID) {
        guard let index = flows.firstIndex(where: { $0.id == id }) else { return }
        let wasFavorite = flows[index].isFavorite
        flows[index].isFavorite.toggle()
        // 收藏开关只影响 favorites 计数，与 total/kind/error 无关。
        incrementalStats = FlowStats(
            total: incrementalStats.total,
            http: incrementalStats.http,
            https: incrementalStats.https,
            websockets: incrementalStats.websockets,
            tunnels: incrementalStats.tunnels,
            errors: incrementalStats.errors,
            favorites: incrementalStats.favorites + (wasFavorite ? -1 : 1)
        )
        if id == selectedFlowID { selectedFlowCache = nil; selectedFlowRevision &+= 1 }
        if filter == .favorites {
            invalidateFilteredCache()
        }
    }

    public func setNote(id: UUID, note: String?) {
        guard let index = flows.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        flows[index].note = (trimmed?.isEmpty ?? true) ? nil : trimmed
        if id == selectedFlowID {
            selectedFlowCache = nil
            selectedFlowRevision &+= 1
        }
    }

    public func delete(id: UUID) {
        delete(ids: [id])
    }

    /// 批量删除请求；若当前主选中项被删除，则回退为跟随筛选结果里最新的请求。
    public func delete(ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        let previousSelected = selectedFlowID
        var removed: [CaptureFlow] = []
        removed.reserveCapacity(min(ids.count, flows.count))
        flows.removeAll { flow in
            guard ids.contains(flow.id) else { return false }
            removed.append(flow)
            return true
        }
        for flow in removed {
            retainedBodyBytes -= Self.flowBodyBytes(flow)
            removeFromHostIndex(flow)
            applyStats(flow, delta: -1)
        }
        if let previousSelected, ids.contains(previousSelected) {
            selectedFlowCache = nil; selectedFlowRevision &+= 1
        }
        if let cached = filteredCache {
            filteredCache = cached.filter { !ids.contains($0.id) }
        }
        if let hays = searchHaystackCache {
            var updatedHays = hays
            for id in ids { updatedHays.removeValue(forKey: id) }
            searchHaystackCache = updatedHays
        }
        newestUnfilteredFlow = nil
        onMutation?(.remove(ids: ids))
        selectedFlowIDs.subtract(ids)
        if let anchor = selectionAnchorID, ids.contains(anchor) {
            selectionAnchorID = nil
        }
        if let previousSelected, ids.contains(previousSelected) {
            hasUserSelectedFlow = false
            if let next = selectedFlows.first {
                isApplyingAutoSelection = true
                selectedFlowID = next.id
                selectionAnchorID = next.id
                isApplyingAutoSelection = false
                return
            }
            applyAutoSelection(nil)
            if let newest = newestVisibleFlow() {
                applyAutoSelection(newest.id)
            }
            return
        }
        // 主选中项已不存在（例如筛选项对应的请求被删光），回退到最新可见请求或清空选中。
        if selectedFlow == nil {
            applyAutoSelection(newestVisibleFlow()?.id)
        }
    }

    public func clear() {
        flows.removeAll()
        hostPathCounts.removeAll()
        endpointPathCounts.removeAll()
        hostSectionCache.removeAll()
        dirtyDomainHosts.removeAll()
        appCounts.removeAll()
        filteredCache = nil
        searchHaystackCache = nil
        newestUnfilteredFlow = nil
        retainedBodyBytes = 0
        incrementalStats = FlowStats(total: 0, http: 0, https: 0, websockets: 0, tunnels: 0, errors: 0, favorites: 0)
        statsValid = true
        selectedFlowCache = nil; selectedFlowRevision &+= 1
        onMutation?(.reset)
        applyAutoSelection(nil)
        hasUserSelectedFlow = false
    }

    /// 删除当前多选集合中的全部请求。返回被删除的数量。
    @discardableResult
    public func deleteSelectedFlows() -> Int {
        let ids = selectedFlowIDs
        guard !ids.isEmpty else { return 0 }
        delete(ids: ids)
        return ids.count
    }

}
