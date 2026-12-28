import Foundation

public struct PinnedPathNode: Identifiable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let fullPath: String
    public let directCount: Int
    public let subtreeCount: Int
    public let isPinnedURL: Bool
    public let children: [PinnedPathNode]

    public init(
        id: String,
        label: String,
        fullPath: String,
        directCount: Int,
        subtreeCount: Int,
        isPinnedURL: Bool,
        children: [PinnedPathNode]
    ) {
        self.id = id
        self.label = label
        self.fullPath = fullPath
        self.directCount = directCount
        self.subtreeCount = subtreeCount
        self.isPinnedURL = isPinnedURL
        self.children = children
    }
}

public struct PinnedHostSection: Identifiable, Equatable, Sendable {
    public let id: String
    public let endpointKey: String
    public let isHostPinned: Bool
    public let pinnedPaths: Set<String>
    public let pathNodes: [PinnedPathNode]
    /// 固定 URL 的独立条目，每个条目展示为「host/path」并可在其下列出子路径。
    public let urlEntries: [PinnedURLEntry]
    public let totalCount: Int

    public init(
        endpointKey: String,
        isHostPinned: Bool,
        pinnedPaths: Set<String>,
        pathNodes: [PinnedPathNode],
        urlEntries: [PinnedURLEntry] = [],
        totalCount: Int
    ) {
        self.id = endpointKey
        self.endpointKey = endpointKey
        self.isHostPinned = isHostPinned
        self.pinnedPaths = pinnedPaths
        self.pathNodes = pathNodes
        self.urlEntries = urlEntries
        self.totalCount = totalCount
    }
}

/// 一条被固定的 URL。`displayTitle` 为 `host/path` 形式，
/// `children` 是在该路径前缀下的实际子路径（默认折叠展示）。
public struct PinnedURLEntry: Identifiable, Equatable, Sendable {
    public let id: String
    public let endpointKey: String
    public let fullPath: String
    public let displayTitle: String
    public let children: [PinnedPathNode]
    public let totalCount: Int

    public init(
        id: String,
        endpointKey: String,
        fullPath: String,
        displayTitle: String,
        children: [PinnedPathNode],
        totalCount: Int
    ) {
        self.id = id
        self.endpointKey = endpointKey
        self.fullPath = fullPath
        self.displayTitle = displayTitle
        self.children = children
        self.totalCount = totalCount
    }
}

public struct SidebarHostSection: Identifiable, Equatable, Sendable {
    public let id: String
    public let host: String
    public let displayHost: String
    public let totalCount: Int
    public let pathNodes: [PinnedPathNode]

    public init(
        host: String,
        displayHost: String,
        totalCount: Int,
        pathNodes: [PinnedPathNode]
    ) {
        self.id = host
        self.host = host
        self.displayHost = displayHost
        self.totalCount = totalCount
        self.pathNodes = pathNodes
    }
}

/// 固定区路径树的默认折叠策略。
///
/// 只对「首次出现」的可折叠路径做默认折叠；已经出现过的路径（尤其是用户手动展开过的）
/// 不会被重新折叠，避免抓包过程中不断出现新路径时把正在查看的接口折叠掉。
public enum PinnedCollapsePolicy {
    /// 返回本次需要新增折叠的键。
    /// - Parameters:
    ///   - foldableKeys: 当前树中所有可折叠路径的键。
    ///   - seenKeys: 已经出现过的键（会就地更新）。
    public static func defaultCollapsedKeys(
        foldableKeys: Set<String>,
        seenKeys: inout Set<String>
    ) -> Set<String> {
        let newlyDiscovered = foldableKeys.subtracting(seenKeys)
        seenKeys.formUnion(foldableKeys)
        return newlyDiscovered
    }
}

public enum PinnedURLTree {
    /// 解析固定 URL 的 endpointKey（host[:port]），供界面层按域名缓存固定树时使用。
    public static func endpointKey(forPinnedURL raw: String) -> String? {
        parsePinnedURL(raw)?.endpointKey
    }

    /// 从已聚合的「路径 → 计数」构建单个域名的侧栏路径树节点（增量域名树使用）。
    public static func buildHostSection(host: String, pathCounts: [String: Int]) -> SidebarHostSection {
        var builders: [String: BuilderNode] = [:]
        var total = 0
        for (path, count) in pathCounts where count > 0 {
            insert(path: path, directCount: count, isPinned: false, into: &builders)
            total += count
        }
        let nodes = builders.values
            .map { $0.makeNode() }
            .sorted { compareNodes($0, $1) }
        return SidebarHostSection(
            host: host,
            displayHost: displayHost(for: host),
            totalCount: total,
            pathNodes: nodes
        )
    }

    public static func buildDomainSections(flows: [CaptureFlow]) -> [SidebarHostSection] {
        // 按 host 聚合后先对路径去重计数，再插入前缀树：
        // 同一接口被反复请求时，节点插入次数从「流量条数」降到「不同路径数」。
        var order: [String] = []
        var grouped: [String: [String: Int]] = [:]
        for flow in flows where !flow.host.isEmpty {
            let path = normalizedPath(flow.path)
            if grouped[flow.host] == nil {
                order.append(flow.host)
                grouped[flow.host] = [path: 1]
            } else {
                grouped[flow.host]?[path, default: 0] += 1
            }
        }

        var sections: [SidebarHostSection] = []
        sections.reserveCapacity(order.count)
        for host in order {
            guard let pathCounts = grouped[host] else { continue }
            var builders: [String: BuilderNode] = [:]
            var total = 0
            for (path, count) in pathCounts {
                insert(path: path, directCount: count, isPinned: false, into: &builders)
                total += count
            }
            let nodes = builders.values
                .map { $0.makeNode() }
                .sorted { compareNodes($0, $1) }
            sections.append(
                SidebarHostSection(
                    host: host,
                    displayHost: displayHost(for: host),
                    totalCount: total,
                    pathNodes: nodes
                )
            )
        }
        return sections.sorted { lhs, rhs in
            if lhs.totalCount != rhs.totalCount { return lhs.totalCount > rhs.totalCount }
            return lhs.displayHost.localizedStandardCompare(rhs.displayHost) == .orderedAscending
        }
    }

    public static func build(
        flows: [CaptureFlow],
        pinnedHosts: [String],
        pinnedURLs: [String]
    ) -> [PinnedHostSection] {
        var endpointOrder: [String] = []
        var seenEndpoints = Set<String>()
        for host in pinnedHosts where !host.isEmpty && seenEndpoints.insert(host).inserted {
            endpointOrder.append(host)
        }

        var pinnedByEndpoint: [String: [PinnedURLParts]] = [:]
        for rawURL in pinnedURLs {
            guard let parts = parsePinnedURL(rawURL) else { continue }
            pinnedByEndpoint[parts.endpointKey, default: []].append(parts)
            if seenEndpoints.insert(parts.endpointKey).inserted {
                endpointOrder.append(parts.endpointKey)
            }
        }

        let pinnedHostSet = Set(pinnedHosts)
        let pinnedURLSet = Set(pinnedURLs)

        return endpointOrder.map { endpointKey in
            let parts = pinnedByEndpoint[endpointKey] ?? []
            let pinnedPaths = Set(parts.map(\.path))
            let hostPinned = pinnedHostSet.contains(endpointKey)
            let endpointFlows = flows.filter { $0.endpointKey == endpointKey }
            let includedFlows = hostPinned
                ? endpointFlows
                : endpointFlows.filter { flow in
                    if pinnedURLSet.contains(flow.pinnedURLKey) { return true }
                    // 固定了某个 URL 时，把它下面的子路径也纳入，便于在固定 URL 下展开查看子路径。
                    let path = flow.pathWithoutQuery
                    return pinnedPaths.contains { pinnedPath in
                        path == pinnedPath || path.hasPrefix(pinnedPath + "/")
                    }
                }

            let rootBuilders: [String: BuilderNode]
            if includedFlows.isEmpty && pinnedPaths.isEmpty {
                rootBuilders = [:]
            } else {
                var builders: [String: BuilderNode] = [:]
                for flow in includedFlows {
                    insert(path: flow.pathWithoutQuery, directCount: 1, isPinned: false, into: &builders)
                }
                for path in pinnedPaths {
                    insert(path: path, directCount: 0, isPinned: true, into: &builders)
                }
                rootBuilders = builders
            }

            let nodes = rootBuilders.values
                .map { $0.makeNode() }
                .sorted { compareNodes($0, $1) }
            let urlEntries = parts.map { part -> PinnedURLEntry in
                let node = findNode(path: part.path, in: rootBuilders)
                let built = node?.makeNode()
                let children = built?.children ?? []
                let count = built?.subtreeCount ?? 0
                return PinnedURLEntry(
                    id: "\(endpointKey)|\(part.path)",
                    endpointKey: endpointKey,
                    fullPath: part.path,
                    displayTitle: "\(endpointKey)\(part.path)",
                    children: children,
                    totalCount: count
                )
            }
            return PinnedHostSection(
                endpointKey: endpointKey,
                isHostPinned: hostPinned,
                pinnedPaths: pinnedPaths,
                pathNodes: nodes,
                urlEntries: urlEntries,
                totalCount: includedFlows.count
            )
        }
    }

    /// 基于增量维护的「路径 → 计数」构建固定区树，无需每次遍历全量流量。
    public static func build(
        pinnedHosts: [String],
        pinnedURLs: [String],
        pathCountsProvider: (String) -> [String: Int]
    ) -> [PinnedHostSection] {
        var endpointOrder: [String] = []
        var seenEndpoints = Set<String>()
        for host in pinnedHosts where !host.isEmpty && seenEndpoints.insert(host).inserted {
            endpointOrder.append(host)
        }

        var pinnedByEndpoint: [String: [PinnedURLParts]] = [:]
        for rawURL in pinnedURLs {
            guard let parts = parsePinnedURL(rawURL) else { continue }
            pinnedByEndpoint[parts.endpointKey, default: []].append(parts)
            if seenEndpoints.insert(parts.endpointKey).inserted {
                endpointOrder.append(parts.endpointKey)
            }
        }

        let pinnedHostSet = Set(pinnedHosts)

        return endpointOrder.map { endpointKey in
            let parts = pinnedByEndpoint[endpointKey] ?? []
            let pinnedPaths = Set(parts.map(\.path))
            let hostPinned = pinnedHostSet.contains(endpointKey)
            let allCounts = pathCountsProvider(endpointKey)
            let includedCounts: [String: Int]
            if hostPinned {
                includedCounts = allCounts
            } else {
                var filtered: [String: Int] = [:]
                for (path, count) in allCounts {
                    let normalized = normalizedPath(path)
                    if pinnedPaths.contains(where: { pinnedPath in
                        normalized == pinnedPath || normalized.hasPrefix(pinnedPath == "/" ? "/" : pinnedPath + "/")
                    }) {
                        filtered[normalized, default: 0] += count
                    }
                }
                includedCounts = filtered
            }

            var builders: [String: BuilderNode] = [:]
            var totalCount = 0
            for (path, count) in includedCounts where count > 0 {
                insert(path: path, directCount: count, isPinned: false, into: &builders)
                totalCount += count
            }
            for path in pinnedPaths {
                insert(path: path, directCount: 0, isPinned: true, into: &builders)
            }

            let nodes = builders.values
                .map { $0.makeNode() }
                .sorted { compareNodes($0, $1) }
            let urlEntries = parts.map { part -> PinnedURLEntry in
                let node = findNode(path: part.path, in: builders)
                let built = node?.makeNode()
                let children = built?.children ?? []
                let count = built?.subtreeCount ?? 0
                return PinnedURLEntry(
                    id: "\(endpointKey)|\(part.path)",
                    endpointKey: endpointKey,
                    fullPath: part.path,
                    displayTitle: "\(endpointKey)\(part.path)",
                    children: children,
                    totalCount: count
                )
            }
            return PinnedHostSection(
                endpointKey: endpointKey,
                isHostPinned: hostPinned,
                pinnedPaths: pinnedPaths,
                pathNodes: nodes,
                urlEntries: urlEntries,
                totalCount: totalCount
            )
        }
    }

    private static func findNode(path rawPath: String, in roots: [String: BuilderNode]) -> BuilderNode? {
        let path = normalizedPath(rawPath)
        let segments = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard let first = segments.first else { return roots["/"] }
        guard var node = roots["/\(first)"] else { return nil }
        for segment in segments.dropFirst() {
            guard let next = node.children[segment] else { return nil }
            node = next
        }
        return node
    }

    public static func filterDomainSections(
        _ sections: [SidebarHostSection],
        query: String
    ) -> [SidebarHostSection] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return sections }
        return sections.filter { section in
            matchesDomainQuery(
                candidates: [section.host, section.displayHost],
                query: trimmed
            )
        }
    }

    public static func filterPinnedSections(
        _ sections: [PinnedHostSection],
        query: String
    ) -> [PinnedHostSection] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return sections }
        return sections.filter { section in
            matchesDomainQuery(
                candidates: [section.endpointKey],
                query: trimmed
            )
        }
    }

    private static func matchesDomainQuery(candidates: [String], query: String) -> Bool {
        let queries = hostQueries(from: query)
        guard !queries.isEmpty else { return false }
        for candidate in candidates where !candidate.isEmpty {
            let lower = candidate.lowercased()
            if queries.contains(where: { lower.contains($0) }) {
                return true
            }
            if let host = extractedHost(from: candidate)?.lowercased(),
               queries.contains(where: { host.contains($0) }) {
                return true
            }
        }
        return false
    }

    private static func hostQueries(from query: String) -> [String] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return [] }
        var queries = [trimmed]
        let inputs = trimmed.contains("://")
            ? [trimmed]
            : ["http://\(trimmed)", "http://[\(trimmed)]"]
        for input in inputs {
            guard let host = URLComponents(string: input)?.host?.lowercased(),
                  !host.isEmpty,
                  !queries.contains(host) else {
                continue
            }
            queries.append(host)
        }
        return queries
    }

    private static func extractedHost(from value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let inputs = trimmed.contains("://")
            ? [trimmed]
            : ["http://\(trimmed)", "http://[\(trimmed)]"]
        for input in inputs {
            if let host = URLComponents(string: input)?.host, !host.isEmpty {
                return host
            }
        }
        return nil
    }

    private struct PinnedURLParts {
        let endpointKey: String
        let path: String
    }

    private static func parsePinnedURL(_ raw: String) -> PinnedURLParts? {
        guard let components = URLComponents(string: raw),
              let scheme = components.scheme?.lowercased(),
              let host = components.host,
              !host.isEmpty else {
            return nil
        }
        let defaultPort: Int? = (scheme == "https" || scheme == "wss") ? 443 : (scheme == "http" || scheme == "ws" ? 80 : nil)
        let port = components.port ?? defaultPort
        let displayHost = displayHost(for: host)
        let endpointKey: String
        if let port, port != defaultPort {
            endpointKey = "\(displayHost):\(port)"
        } else {
            endpointKey = displayHost
        }
        let rawPath = components.percentEncodedPath.isEmpty ? "/" : components.percentEncodedPath
        let path = rawPath.hasPrefix("/") ? rawPath : "/" + rawPath
        return PinnedURLParts(endpointKey: endpointKey, path: path)
    }

    private static func displayHost(for host: String) -> String {
        if host.hasPrefix("[") && host.hasSuffix("]") { return host }
        return host.contains(":") ? "[\(host)]" : host
    }

    private final class BuilderNode {
        let label: String
        let fullPath: String
        var directCount: Int
        var isPinnedURL: Bool
        var children: [String: BuilderNode] = [:]

        init(label: String, fullPath: String, directCount: Int = 0, isPinnedURL: Bool = false) {
            self.label = label
            self.fullPath = fullPath
            self.directCount = directCount
            self.isPinnedURL = isPinnedURL
        }

        func makeNode() -> PinnedPathNode {
            let childNodes = children.values.map { $0.makeNode() }.sorted { compareNodes($0, $1) }
            let subtreeCount = directCount + childNodes.reduce(0) { $0 + $1.subtreeCount }
            return PinnedPathNode(
                id: fullPath,
                label: label,
                fullPath: fullPath,
                directCount: directCount,
                subtreeCount: subtreeCount,
                isPinnedURL: isPinnedURL,
                children: childNodes
            )
        }
    }

    private static func insert(
        path rawPath: String,
        directCount: Int,
        isPinned: Bool,
        into roots: inout [String: BuilderNode]
    ) {
        let path = normalizedPath(rawPath)
        let segments = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        if segments.isEmpty {
            let node = roots["/"] ?? BuilderNode(label: "/", fullPath: "/")
            node.directCount += directCount
            node.isPinnedURL = node.isPinnedURL || isPinned
            roots["/"] = node
            return
        }

        let currentRoot = roots["/\(segments[0])"] ?? BuilderNode(label: "/\(segments[0])", fullPath: "/\(segments[0])")
        roots["/\(segments[0])"] = currentRoot
        var node = currentRoot
        for index in 1..<segments.count {
            let segment = segments[index]
            let fullPath = "\(node.fullPath)/\(segment)"
            if let existing = node.children[segment] {
                node = existing
            } else {
                let child = BuilderNode(label: "/\(segment)", fullPath: fullPath)
                node.children[segment] = child
                node = child
            }
        }
        node.directCount += directCount
        node.isPinnedURL = node.isPinnedURL || isPinned
    }

    private static func normalizedPath(_ raw: String) -> String {
        var path: String
        if let questionIndex = raw.firstIndex(of: "?") {
            path = String(raw[..<questionIndex])
        } else {
            path = raw
        }
        if path.isEmpty { return "/" }
        if !path.hasPrefix("/") { path = "/" + path }
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }

    private static func compareNodes(_ lhs: PinnedPathNode, _ rhs: PinnedPathNode) -> Bool {
        if lhs.label == "/" { return rhs.label != "/" }
        if rhs.label == "/" { return false }
        let result = lhs.label.localizedStandardCompare(rhs.label)
        if result != .orderedSame { return result == .orderedAscending }
        return lhs.fullPath < rhs.fullPath
    }
}
