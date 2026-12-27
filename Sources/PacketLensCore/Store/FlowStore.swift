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
    @Published public private(set) var flows: [CaptureFlow] = []
    @Published public var searchText: String = "" {
        didSet { autoSelectFirstFlowIfNeeded() }
    }
    @Published public var filter: FlowFilter = .all {
        didSet { autoSelectFirstFlowIfNeeded() }
    }
    @Published public var contentFilter: ContentFilter = .all {
        didSet { autoSelectFirstFlowIfNeeded() }
    }
    @Published public var selectedDomain: String? {
        didSet { autoSelectFirstFlowIfNeeded() }
    }
    @Published public var selectedEndpointKey: String? {
        didSet { autoSelectFirstFlowIfNeeded() }
    }
    @Published public var selectedPathPrefix: String? {
        didSet { autoSelectFirstFlowIfNeeded() }
    }
    @Published public var selectedApp: String? {
        didSet { autoSelectFirstFlowIfNeeded() }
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
    @Published public var sortOrder: FlowSortOrder = .default

    public let maxFlows: Int

    public init(maxFlows: Int = 5_000) {
        self.maxFlows = max(1, maxFlows)
    }

    public var filteredFlows: [CaptureFlow] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return flows
            .filter { flow in
                guard filter.matches(flow) else { return false }
                guard contentFilter.matches(flow) else { return false }
                if let selectedDomain, flow.host != selectedDomain { return false }
                if let selectedEndpointKey, flow.endpointKey != selectedEndpointKey { return false }
                if let selectedPathPrefix {
                    let flowPath = flow.pathWithoutQuery
                    if selectedPathPrefix != "/",
                       flowPath != selectedPathPrefix,
                       !flowPath.hasPrefix(selectedPathPrefix + "/") {
                        return false
                    }
                }
                if let selectedApp, flow.clientAppName != selectedApp { return false }
                guard !query.isEmpty else { return true }
                let haystack = [
                    flow.method,
                    flow.url,
                    flow.displayTarget,
                    flow.statusText,
                    flow.clientAppName ?? "",
                    flow.remoteAddress ?? "",
                    flow.errorMessage ?? "",
                    flow.annotations.map(\.title).joined(separator: " ")
                ].joined(separator: " ").lowercased()
                return haystack.contains(query)
            }
            .sorted { sortOrder.areInIncreasingOrder($0, $1) }
    }

    public var selectedFlow: CaptureFlow? {
        guard let selectedFlowID else { return nil }
        return flows.first { $0.id == selectedFlowID }
    }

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
        let visible = filteredFlows
        let visibleIDs = Set(visible.map(\.id))
        selectedFlowIDs.formIntersection(visibleIDs)
        guard !visible.isEmpty else {
            hasUserSelectedFlow = false
            selectionAnchorID = nil
            if selectedFlowID != nil {
                applyAutoSelection(nil)
            }
            return
        }
        if hasUserSelectedFlow, let selectedFlowID, visibleIDs.contains(selectedFlowID) {
            if selectedFlowIDs.isEmpty { selectedFlowIDs = [selectedFlowID] }
            return
        }
        // 筛选把当前选中项排除后，回到跟随最新请求；自动选中不视为用户手动锁定。
        hasUserSelectedFlow = false
        if let newest = newestVisibleFlow(), selectedFlowID != newest.id {
            applyAutoSelection(newest.id)
        } else if selectedFlowID == nil {
            applyAutoSelection(newestVisibleFlow()?.id)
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
        filteredFlows.max { $0.sequence < $1.sequence }
    }

    public var stats: FlowStats {
        FlowStats(
            total: flows.count,
            http: flows.filter { $0.kind == .http }.count,
            https: flows.filter { $0.kind == .https }.count,
            websockets: flows.filter(\.isWebSocket).count,
            tunnels: flows.filter { $0.kind == .tunnel }.count,
            errors: flows.filter(\.isError).count,
            favorites: flows.filter(\.isFavorite).count
        )
    }

    public var domainGroups: [FlowGroup] {
        groupCounts { $0.host }
    }

    public var appGroups: [FlowGroup] {
        groupCounts { flow in
            guard let name = flow.clientAppName, !name.isEmpty else { return nil }
            return name
        }
    }

    public func upsert(_ flow: CaptureFlow) {
        if let index = flows.firstIndex(where: { $0.id == flow.id }) {
            flows[index] = flow
        } else {
            flows.append(flow)
        }

        if flows.count > maxFlows {
            let overflow = flows.count - maxFlows
            flows.sort { $0.sequence < $1.sequence }
            let removedIDs = Set(flows.prefix(overflow).map(\.id))
            flows.removeFirst(overflow)
            selectedFlowIDs.subtract(removedIDs)
            if let anchor = selectionAnchorID, removedIDs.contains(anchor) {
                selectionAnchorID = nil
            }
            if let selectedFlowID, removedIDs.contains(selectedFlowID) {
                // 选中项被容量淘汰后，恢复跟随最新请求。
                hasUserSelectedFlow = false
            }
        }

        // 用户没有手动选中请求时，自动跟随筛选结果里最新的一条请求。
        if !hasUserSelectedFlow, let newest = newestVisibleFlow(), selectedFlowID != newest.id {
            applyAutoSelection(newest.id)
        }
    }

    public func toggleFavorite(id: UUID) {
        guard let index = flows.firstIndex(where: { $0.id == id }) else { return }
        flows[index].isFavorite.toggle()
    }

    public func setNote(id: UUID, note: String?) {
        guard let index = flows.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        flows[index].note = (trimmed?.isEmpty ?? true) ? nil : trimmed
    }

    public func delete(id: UUID) {
        delete(ids: [id])
    }

    /// 批量删除请求；若当前主选中项被删除，则回退为跟随筛选结果里最新的请求。
    public func delete(ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        let previousSelected = selectedFlowID
        flows.removeAll { ids.contains($0.id) }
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

    private func groupCounts(_ key: (CaptureFlow) -> String?) -> [FlowGroup] {
        var counts: [String: Int] = [:]
        for flow in flows {
            guard let name = key(flow), !name.isEmpty else { continue }
            counts[name, default: 0] += 1
        }
        return counts.map { FlowGroup(name: $0.key, count: $0.value) }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
    }
}
