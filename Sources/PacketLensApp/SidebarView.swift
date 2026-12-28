import PacketLensCore
import SwiftUI

struct SidebarView: View {
    @ObservedObject var store: FlowStore
    @EnvironmentObject private var model: AppModel

    private let trafficFilters: [FlowFilter] = [.all, .http, .https, .websocket, .tunnel, .favorites, .errors]
    @State private var collapsedPinnedHosts: Set<String> = []
    @State private var collapsedPinnedPaths: Set<String> = []
    @State private var expandedPinnedURLs: Set<String> = []
    @State private var expandedDomainHosts: Set<String> = []
    @State private var collapsedDomainPaths: Set<String> = []
    /// 固定区已出现过的可折叠路径：只有首次出现的路径才默认折叠，
    /// 用户手动展开后不会被再次折叠。
    @State private var seenPinnedPathKeys: Set<String> = []
    @State private var domainFilterText =
        ProcessInfo.processInfo.environment["PACKETLENS_SNAPSHOT_DOMAIN_FILTER"] ?? ""
    /// 固定树与域名树的渲染缓存：只在流量或固定项变化时重建（5000 条时单次约 30 ms）。
    @State private var pinnedCache = SidebarTreeCache()

    var body: some View {
        let allDomains = allDomainSections
        let pinned = pinnedSections
        let filtering = isDomainFiltering
        let matchedDomains = filtering
            ? PinnedURLTree.filterDomainSections(allDomains, query: domainFilterText)
            : []
        let matchedPinned = filtering
            ? PinnedURLTree.filterPinnedSections(pinned, query: domainFilterText)
            : []
        let matchCount = matchedPinned.count + matchedDomains.count

        return VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if filtering {
                        filteredDomainContent(
                            pinned: matchedPinned,
                            domains: matchedDomains
                        )
                    } else {
                        pinnedSectionContent(pinned, showsEmptyPlaceholder: true)
                        filterSection
                        appSection
                        domainSectionContent(
                            Array(allDomains.prefix(30)),
                            title: "域名",
                            showsEmptyPlaceholder: true
                        )
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 12)
            }
            Divider().opacity(0.5)
            domainFilterBar(matchCount: matchCount)
            Divider().opacity(0.35)
            footerStatus
        }
        .background(Theme.sidebarBackground)
        .onAppear {
            if ProcessInfo.processInfo.environment["PACKETLENS_SNAPSHOT_EXPAND_DOMAINS"] == "1" {
                expandedDomainHosts.formUnion(store.domainSections.map(\.host))
            }
        }
        .onChange(of: pinnedCollapseSignature) { _, _ in
            syncDefaultCollapsedPinnedPaths()
        }
        .onAppear {
            syncDefaultCollapsedPinnedPaths()
        }
    }

    /// 固定区内的路径节点默认折叠，用户点击行或箭头后再展开；
    /// 只有首次出现的新路径会加入折叠集合，已经出现过的路径保持用户当前状态，
    /// 避免抓包过程中新接口不断出现时把正在查看的路径折叠掉。
    /// 可折叠节点列表在固定树重建时一次算出并缓存，避免每次 body 求值都递归遍历整棵树。
    private var pinnedCollapseSignature: String {
        _ = pinnedSections
        return pinnedCache.foldableKeys.joined(separator: "|")
    }

    private func collectFoldablePaths(_ node: PinnedPathNode, endpointKey: String) -> [String] {
        guard !node.children.isEmpty else { return [] }
        var result = ["\(endpointKey)|\(node.id)"]
        for child in node.children {
            result.append(contentsOf: collectFoldablePaths(child, endpointKey: endpointKey))
        }
        return result
    }

    private func syncDefaultCollapsedPinnedPaths() {
        _ = pinnedSections
        let foldable = Set(pinnedCache.foldableKeys)
        let newlyDiscovered = PinnedCollapsePolicy.defaultCollapsedKeys(
            foldableKeys: foldable,
            seenKeys: &seenPinnedPathKeys
        )
        guard !newlyDiscovered.isEmpty else { return }
        collapsedPinnedPaths.formUnion(newlyDiscovered)
    }

    private var pinnedSections: [PinnedHostSection] {
        // 固定区树直接读取 FlowStore 的增量 endpoint 路径计数，不再遍历全部流量；
        // 只有流量条数/固定项变化才重建，且重建代价与固定域名数相关，与总流量无关。
        let key = [
            String(store.flowsRevision),
            model.pinnedHosts.joined(separator: "\u{1F}"),
            model.pinnedURLs.joined(separator: "\u{1F}")
        ].joined(separator: "\u{1E}")
        if pinnedCache.pinnedKey == key {
            return pinnedCache.pinnedSections
        }
        let sections = PinnedURLTree.build(
            pinnedHosts: model.pinnedHosts,
            pinnedURLs: model.pinnedURLs
        ) { endpointKey in
            store.pathCounts(forEndpointKey: endpointKey)
        }
        pinnedCache.pinnedKey = key
        pinnedCache.pinnedSections = sections
        pinnedCache.foldableKeys = sections.flatMap { section in
            section.pathNodes.flatMap { collectFoldablePaths($0, endpointKey: section.endpointKey) }
        }
        pinnedCache.representativeFlows.removeAll(keepingCapacity: true)
        pinnedCache.representativeMisses.removeAll(keepingCapacity: true)
        return sections
    }

    private func pinnedSectionContent(
        _ sections: [PinnedHostSection],
        showsEmptyPlaceholder: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                sectionHeader("固定")
                Spacer()
                if !sections.isEmpty {
                    Text("\(sections.count)")
                        .font(.system(size: 9.8, weight: .medium, design: .monospaced))
                        .foregroundStyle(.tertiary)
                    Button {
                        model.clearPinnedItems()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .help("清除全部固定")
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 2)

            if sections.isEmpty {
                if showsEmptyPlaceholder {
                    Text("右键请求可固定 IP 或 URL")
                        .font(.system(size: 10.2))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                }
            } else {
                PinnedURLTreeRowsView(
                    sections: sections,
                    selectedEndpointKey: store.selectedEndpointKey,
                    selectedPathPrefix: store.selectedPathPrefix,
                    representativeFlow: { endpointKey, pathPrefix in
                        representativeFlow(forEndpointKey: endpointKey, pathPrefix: pathPrefix)
                    },
                    onSelectHost: { section in
                        store.selectedApp = nil
                        store.selectedDomain = nil
                        store.selectedEndpointKey = section.endpointKey
                        store.selectedPathPrefix = nil
                    },
                    onSelectPath: { section, node in
                        store.selectedApp = nil
                        store.selectedDomain = nil
                        store.selectedEndpointKey = section.endpointKey
                        store.selectedPathPrefix = node.fullPath
                    },
                    collapsedHosts: $collapsedPinnedHosts,
                    collapsedPaths: $collapsedPinnedPaths,
                    expandedPinnedURLs: $expandedPinnedURLs
                )
            }
        }
    }

    private var filterSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                sectionHeader("抓包流量")
                Spacer()
                if model.hasActiveSidebarSelection {
                    Button("重置") {
                        store.selectedApp = nil
                        store.selectedDomain = nil
                        store.selectedEndpointKey = nil
                        store.selectedPathPrefix = nil
                        store.contentFilter = .all
                        store.searchText = ""
                        model.selectedFilter = .all
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 3)

            ForEach(trafficFilters) { filter in
                SidebarSelectableRow(
                    icon: filter.systemImage,
                    title: filter.title,
                    count: count(for: filter),
                    isSelected: store.filter == filter
                        && store.selectedApp == nil
                        && store.selectedDomain == nil
                        && store.selectedEndpointKey == nil
                        && store.selectedPathPrefix == nil
                ) {
                    store.selectedApp = nil
                    store.selectedDomain = nil
                    store.selectedEndpointKey = nil
                    store.selectedPathPrefix = nil
                    model.selectedFilter = filter
                }
            }
        }
    }

    private var appSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                sectionHeader("应用程序")
                Spacer()
                if store.selectedApp != nil {
                    Button("全部") {
                        store.selectedApp = nil
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 3)

            if store.appGroups.isEmpty {
                Text("等待本地应用发起请求")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
            } else {
                ForEach(store.appGroups.prefix(12)) { group in
                    SidebarSelectableRow(
                        icon: "app",
                        title: group.name,
                        count: group.count,
                        isSelected: store.selectedApp == group.name
                    ) {
                        store.selectedApp = store.selectedApp == group.name ? nil : group.name
                        if store.selectedApp != nil {
                            store.selectedEndpointKey = nil
                            store.selectedPathPrefix = nil
                        }
                    }
                }
            }
        }
    }

    private func domainSectionContent(
        _ sections: [SidebarHostSection],
        title: String,
        showsEmptyPlaceholder: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                sectionHeader(title)
                if !sections.isEmpty {
                    Text("\(sections.count)")
                        .font(.system(size: 9.8, weight: .medium, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                if store.selectedDomain != nil {
                    Button("全部") {
                        store.selectedDomain = nil
                        store.selectedPathPrefix = nil
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 3)

            if sections.isEmpty {
                if showsEmptyPlaceholder {
                    Text(isDomainFiltering ? "没有匹配的域名或 IP" : "抓包后按域名分组")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                }
            } else {
                SidebarDomainTreeRowsView(
                    sections: sections,
                    selectedDomain: store.selectedDomain,
                    selectedPathPrefix: store.selectedPathPrefix,
                    representativeFlow: { host, pathPrefix in
                        representativeFlow(forHost: host, pathPrefix: pathPrefix)
                    },
                    expandedHosts: $expandedDomainHosts,
                    collapsedPaths: $collapsedDomainPaths,
                    onSelectHost: { section in
                        store.selectedApp = nil
                        store.selectedEndpointKey = nil
                        if store.selectedDomain == section.host && store.selectedPathPrefix == nil {
                            store.selectedDomain = nil
                        } else {
                            store.selectedDomain = section.host
                            store.selectedPathPrefix = nil
                        }
                    },
                    onSelectPath: { section, node in
                        store.selectedApp = nil
                        store.selectedEndpointKey = nil
                        store.selectedDomain = section.host
                        store.selectedPathPrefix = node.fullPath
                    }
                )
            }
        }
    }

    @ViewBuilder
    private func filteredDomainContent(
        pinned: [PinnedHostSection],
        domains: [SidebarHostSection]
    ) -> some View {
        let total = pinned.count + domains.count

        HStack(spacing: 7) {
            sectionHeader("筛选结果")
            Text("\(total)")
                .font(.system(size: 9.8, weight: .medium, design: .monospaced))
                .foregroundStyle(total > 0 ? Theme.textSecondary : Theme.orange)
            Spacer()
            Text("域名 / IP")
                .font(.system(size: 9.8))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 8)

        if total == 0 {
            domainFilterEmptyState
        } else {
            if !pinned.isEmpty {
                pinnedSectionContent(pinned, showsEmptyPlaceholder: false)
            }
            if !domains.isEmpty {
                domainSectionContent(
                    domains,
                    title: "域名 / IP",
                    showsEmptyPlaceholder: false
                )
            }
        }
    }

    private var domainFilterEmptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(.tertiary)
            Text("没有匹配的域名或 IP")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
            Text("试试输入更短的域名、IP 或端口")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
            Button("清除筛选") {
                domainFilterText = ""
            }
            .buttonStyle(.plain)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 12)
        .padding(.vertical, 24)
    }

    private func domainFilterBar(matchCount: Int) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isDomainFiltering ? Theme.textPrimary : Theme.icon)
            TextField("筛选域名或 IP", text: $domainFilterText)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5))
                .onExitCommand {
                    domainFilterText = ""
                }
            if isDomainFiltering {
                Text("\(matchCount)")
                    .font(.system(size: 9.8, weight: .medium, design: .monospaced))
                    .foregroundStyle(matchCount > 0 ? Theme.textSecondary : Theme.orange)
                    .help("匹配的域名/IP 数量")
                Button {
                    domainFilterText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textTertiary)
                }
                .buttonStyle(.plain)
                .help("清除域名/IP 筛选")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Theme.fieldBackground, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(
                    isDomainFiltering ? Theme.strongHairline : Theme.hairline,
                    lineWidth: 1
                )
        )
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Theme.sidebarBackground)
    }

    private var footerStatus: some View {
        HStack(spacing: 9) {
            ZStack {
                Circle()
                    .fill(model.isCapturing ? Theme.green.opacity(0.16) : Color.secondary.opacity(0.1))
                    .frame(width: 26, height: 26)
                Circle()
                    .fill(model.isCapturing ? Theme.green : Color.secondary.opacity(0.55))
                    .frame(width: 8, height: 8)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(model.isCapturing ? "代理运行中" : "代理未启动")
                    .font(.system(size: 11.5, weight: .semibold))
                Text(model.statusProxyAddress)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                Text(model.isCapturing && model.systemProxyEnabled ? "系统代理开" : "系统代理关")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(model.isCapturing && model.systemProxyEnabled ? Theme.green : .secondary)
                Text(PacketLensMetadata.displayVersion)
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Theme.textSecondary)
            .textCase(.uppercase)
    }

    private var isDomainFiltering: Bool {
        !domainFilterText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var allDomainSections: [SidebarHostSection] {
        store.domainSections
    }

    /// 侧栏每行在右键菜单与固定状态里都会查询代表请求；
    /// 直接倒序扫描并按 (key, prefix) 缓存结果，避免每次菜单弹出都遍历 5000 条。
    private func representativeFlow(forHost host: String, pathPrefix: String?) -> CaptureFlow? {
        representativeFlow(matching: .host(host), cacheKey: "h|\(host)|\(pathPrefix ?? "*")", pathPrefix: pathPrefix)
    }

    private func representativeFlow(forEndpointKey endpointKey: String, pathPrefix: String?) -> CaptureFlow? {
        representativeFlow(matching: .endpoint(endpointKey), cacheKey: "e|\(endpointKey)|\(pathPrefix ?? "*")", pathPrefix: pathPrefix)
    }

    private enum RepresentativeMatch {
        case host(String)
        case endpoint(String)
    }

    private func representativeFlow(
        matching target: RepresentativeMatch,
        cacheKey: String,
        pathPrefix: String?
    ) -> CaptureFlow? {
        let fullKey = "\(store.flowsRevision)|\(cacheKey)"
        if let cached = pinnedCache.representativeFlows[fullKey] {
            return cached
        }
        if pinnedCache.representativeMisses.contains(fullKey) {
            return nil
        }
        var found: CaptureFlow?
        for flow in store.flows.reversed() {
            switch target {
            case .host(let host):
                guard flow.host == host else { continue }
            case .endpoint(let endpointKey):
                guard flow.endpointKey == endpointKey else { continue }
            }
            if let pathPrefix {
                let path = flow.pathWithoutQuery
                guard path == pathPrefix || path.hasPrefix(pathPrefix + "/") else { continue }
            }
            found = flow
            break
        }
        if let found {
            pinnedCache.representativeFlows[fullKey] = found
        } else {
            pinnedCache.representativeMisses.insert(fullKey)
        }
        return found
    }

    private func count(for filter: FlowFilter) -> Int {
        let stats = store.stats
        switch filter {
        case .all: return stats.total
        case .http: return stats.http
        case .https: return stats.https
        case .websocket: return stats.websockets
        case .tunnel: return stats.tunnels
        case .favorites: return stats.favorites
        case .errors: return stats.errors
        }
    }

}

private struct SidebarSelectableRow: View {
    let icon: String
    let title: String
    var count: Int? = nil
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(isSelected ? Theme.iconSelected : Theme.icon)
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Theme.textPrimary : Theme.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let count, count > 0 {
                    Text("\(count)")
                        .font(.system(size: 10, weight: .regular, design: .monospaced))
                        .foregroundStyle(isSelected ? Theme.textSecondary : Theme.textTertiary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Theme.subtleFill, in: Capsule())
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6.5)
            .background(
                isSelected ? Theme.rowSelected : Color.clear,
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 侧栏固定树与域名树的渲染缓存（引用类型，body 求值期间更新不会触发状态告警）。
private final class SidebarTreeCache {
    var pinnedKey: String = ""
    var pinnedSections: [PinnedHostSection] = []
    var foldableKeys: [String] = []
    var representativeFlows: [String: CaptureFlow] = [:]
    var representativeMisses: Set<String> = []
}
