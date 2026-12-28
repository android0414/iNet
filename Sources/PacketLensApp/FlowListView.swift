import PacketLensCore
import SwiftUI

struct TrafficWorkspaceView: View {
    @ObservedObject var store: FlowStore
    @EnvironmentObject private var model: AppModel
    @State private var collapsedHosts: Set<String> = []
    @State private var groupingCache = FlowGroupingCache()

    var body: some View {
        VSplitView {
            trafficListPane
                .frame(minHeight: 220, idealHeight: 500, maxHeight: .infinity)
                .background(SplitViewDefaultRatio(ratios: [0.53]))
            SelectedRequestSummaryPane(flow: store.selectedFlow)
                .frame(minHeight: 130, idealHeight: 460, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.listBackground)
    }

    private var trafficListPane: some View {
        VStack(spacing: 0) {
            workspaceHeader
                .fixedSize(horizontal: false, vertical: true)
            Rectangle().fill(Theme.hairline).frame(height: 1)

            if store.filteredFlows.isEmpty {
                emptyContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { proxy in
                    let layout = FlowColumnLayout(width: proxy.size.width)
                    let contentWidth = max(proxy.size.width, layout.contentWidth)
                    if layout.needsHorizontalScroll {
                        ScrollView([.vertical, .horizontal]) {
                            listContent(layout: layout, contentWidth: contentWidth)
                                .frame(minHeight: proxy.size.height, alignment: .topLeading)
                        }
                        .defaultScrollAnchor(.topLeading)
                        .background(Theme.panelBackground)
                    } else {
                        ScrollView(.vertical) {
                            listContent(layout: layout, contentWidth: contentWidth)
                        }
                        .defaultScrollAnchor(.top)
                        .background(Theme.panelBackground)
                    }
                }
                .layoutPriority(1)
            }

            Rectangle().fill(Theme.hairline).frame(height: 1)
            footerBar
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.listBackground)
    }

    private var workspaceHeader: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(workspaceTitle)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("\(store.filteredFlows.count) / \(store.flows.count) 条记录" + (model.isCapturing ? " · 正在录制" : "") + (store.selectedFlowIDs.count > 1 ? " · 已选 \(store.selectedFlowIDs.count)" : ""))
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
                Spacer()
                if store.selectedFlowIDs.count > 1 {
                    Button("取消多选") {
                        store.collapseSelectionToPrimary()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
                }
                if model.hasActiveSidebarSelection {
                    Button("重置筛选") {
                        resetFilters()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
                }
                Button {
                    model.exportHAR()
                } label: {
                    Label("HAR", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(store.flows.isEmpty)
            }

            if store.selectedApp != nil
                || store.selectedDomain != nil
                || store.selectedEndpointKey != nil
                || store.selectedPathPrefix != nil {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        if let app = store.selectedApp {
                            ActiveFilterChip(icon: "app.fill", text: app) {
                                store.selectedApp = nil
                            }
                        }
                        if let domain = store.selectedDomain {
                            ActiveFilterChip(icon: "globe", text: domain) {
                                store.selectedDomain = nil
                            }
                        }
                        if let endpoint = store.selectedEndpointKey {
                            ActiveFilterChip(icon: "mappin.and.ellipse", text: endpoint) {
                                store.selectedEndpointKey = nil
                                store.selectedPathPrefix = nil
                            }
                        }
                        if let path = store.selectedPathPrefix {
                            ActiveFilterChip(icon: "link", text: path) {
                                store.selectedPathPrefix = nil
                            }
                        }
                    }
                }
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.icon)
                TextField("搜索 URL、方法、状态码…", text: $store.searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                if !store.searchText.isEmpty {
                    Button {
                        store.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Theme.fieldBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Theme.hairline, lineWidth: 1)
            )
        }
        .padding(.horizontal, 14)
        .padding(.top, 11)
        .padding(.bottom, 10)
    }

    private var workspaceTitle: String {
        if let app = store.selectedApp {
            return app
        }
        if let endpoint = store.selectedEndpointKey {
            return "\(endpoint)\(store.selectedPathPrefix ?? "")"
        }
        if let domain = store.selectedDomain {
            return domain
        }
        if store.contentFilter != .all {
            return "\(model.activeFilter.title) · \(store.contentFilter.title)"
        }
        return model.activeFilter.title
    }

    @ViewBuilder
    private var emptyContent: some View {
        if store.flows.isEmpty {
            onboardingEmptyState
        } else {
            noResultsEmptyState
        }
    }

    private var onboardingEmptyState: some View {
        ScrollView {
            VStack(spacing: 18) {
                BrandMarkView(size: 68)

                VStack(spacing: 6) {
                    Text("开始抓取 HTTP / HTTPS 流量")
                        .font(.system(size: 19, weight: .bold))
                    Text("默认已开启局域网监听，手机可直接代理到上方 IP:端口。HTTP 直接抓包，HTTPS 支持中间人解密。")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                HStack(spacing: 10) {
                    Button {
                        model.toggleCapture()
                    } label: {
                        Label(
                            model.isCapturing ? "停止抓包" : (model.isStarting ? "正在启动…" : "开始抓包"),
                            systemImage: model.isCapturing ? "stop.fill" : "record.circle"
                        )
                        .frame(minWidth: 112)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(model.isCapturing ? Theme.red : Theme.accent)
                    .controlSize(.large)
                    .disabled(model.isStarting)

                    Button {
                        model.openCertificateManager()
                    } label: {
                        Label(
                            model.certificateTrusted ? "HTTPS 证书已信任" : "安装 HTTPS 根证书",
                            systemImage: model.certificateTrusted ? "checkmark.shield.fill" : "shield.lefthalf.filled"
                        )
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }

                VStack(alignment: .leading, spacing: 10) {
                    stepRow(number: "1", title: "启动本地代理", detail: "启动应用后自动开始抓包，当前监听 \(model.listeningAddressSummary)")
                    stepRow(number: "2", title: "HTTPS 证书（可选）", detail: "HTTP 抓包无需证书；只有解密 HTTPS 才需安装并信任 PacketLens Root CA")
                    stepRow(number: "3", title: "接入流量", detail: "手机 Wi-Fi 代理填写上方 IP 和端口；Mac 客户端可启用系统代理或手动配置 HTTP 代理")
                    stepRow(number: "4", title: "检查与分析", detail: "按应用、域名和内容类型筛选，在右侧查看 Header、Query、Body 与插件结果")
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Theme.hairline, lineWidth: 0.5)
                )

                HStack(spacing: 8) {
                    Text(model.curlCommand)
                        .font(.system(size: 11.5, design: .monospaced))
                        .textSelection(.enabled)
                        .lineLimit(2)
                    Spacer(minLength: 8)
                    CopyIconButton(value: model.curlCommand)
                }
                .padding(.leading, 12)
                .padding(.trailing, 6)
                .padding(.vertical, 8)
                .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Theme.hairline, lineWidth: 0.5)
                )
            }
            .padding(.horizontal, 30)
            .padding(.vertical, 28)
            .frame(maxWidth: 660)
            .frame(maxWidth: .infinity)
        }
    }

    private var noResultsEmptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(.tertiary)
            Text("没有匹配的流量")
                .font(.system(size: 16, weight: .semibold))
            Text("尝试调整应用、域名、内容类型或搜索关键词。")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
            Button("重置筛选") {
                resetFilters()
            }
            .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(30)
    }

    /// 列表按 host 分组的缓存：只在筛选结果或排序变化时重算，
    /// 避免每次 body 求值都重新分组（展开/折叠、选中、悬停都会触发 body）。
    private func groupedFlows() -> [(host: String, flows: [CaptureFlow])] {
        let visible = store.filteredFlows
        let lastID = visible.first?.id
        let cacheKey = [
            String(store.flowsRevision), store.searchText, store.filter.rawValue, store.contentFilter.rawValue,
            store.selectedDomain ?? "", store.selectedEndpointKey ?? "", store.selectedPathPrefix ?? "",
            store.selectedApp ?? "", store.sortOrder.column.rawValue, store.sortOrder.ascending ? "1" : "0",
            String(visible.count), lastID?.uuidString ?? ""
        ].joined(separator: "|")
        if groupingCache.key == cacheKey {
            return groupingCache.groups
        }
        var order: [String] = []
        var map: [String: [CaptureFlow]] = [:]
        for flow in visible {
            if map[flow.host] == nil {
                order.append(flow.host)
            }
            map[flow.host, default: []].append(flow)
        }
        let grouped = order.map { ($0, map[$0] ?? []) }
        groupingCache.key = cacheKey
        groupingCache.groups = grouped
        return grouped
    }

    @ViewBuilder
    private func listContent(layout: FlowColumnLayout, contentWidth: CGFloat) -> some View {
        LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
            Section {
                ForEach(groupedFlows(), id: \.host) { group in
                    groupHeader(host: group.host, flows: group.flows, isCompact: layout.needsHorizontalScroll)
                        .frame(width: contentWidth, alignment: .leading)
                    if !collapsedHosts.contains(group.host) {
                        ForEach(group.flows) { flow in
                            let isMultiSelected = store.selectedFlowIDs.contains(flow.id)
                            let isPrimary = store.selectedFlowID == flow.id
                            FlowRowView(
                                flow: flow,
                                isSelected: isMultiSelected,
                                isPinned: model.isHostPinned(flow) || model.isURLPinned(flow),
                                layout: layout
                            )
                                .frame(width: contentWidth, alignment: .leading)
                                .background(
                                    isPrimary
                                        ? Theme.rowSelected
                                        : (isMultiSelected ? Theme.rowSelected.opacity(0.55) : Theme.rowBackground)
                                )
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    let flags = NSEvent.modifierFlags
                                    if flags.contains(.command) {
                                        store.toggleFlowSelection(flow.id)
                                    } else if flags.contains(.shift) {
                                        store.extendFlowSelection(to: flow.id)
                                    } else {
                                        store.selectFlowManually(flow.id)
                                    }
                                }
                                .contextMenu {
                                    rowContextMenu(for: flow)
                                }
                            Rectangle().fill(Theme.listBackground.opacity(0.7))
                                .frame(width: contentWidth, height: 1)
                        }
                    }
                }
            } header: {
                VStack(spacing: 0) {
                    FlowColumnHeader(layout: layout, store: store)
                        .frame(width: contentWidth, alignment: .leading)
                    Rectangle().fill(Theme.hairline).frame(width: contentWidth, height: 1)
                }
                .background(Theme.toolbarBackground)
            }
        }
        .frame(width: contentWidth, alignment: .topLeading)
    }

    private func groupHeader(host: String, flows: [CaptureFlow], isCompact: Bool) -> some View {
        Button {
            if collapsedHosts.contains(host) {
                collapsedHosts.remove(host)
            } else {
                collapsedHosts.insert(host)
            }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: collapsedHosts.contains(host) ? "chevron.right" : "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 12)
                Image(systemName: flows.contains(where: \.isHTTPS) ? "lock.fill" : "globe")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.icon)
                Text(host)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Text("\(flows.count)")
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Theme.subtleFill, in: Capsule())
                Spacer()
                if !isCompact, let ip = flows.compactMap(\.remoteAddress).first {
                    Text(ip)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Theme.listBackground)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func rowContextMenu(for flow: CaptureFlow) -> some View {
        if store.selectedFlowIDs.count > 1 {
            multiSelectionContextMenu(for: flow)
        } else {
            singleRowContextMenu(for: flow)
        }
    }

    @ViewBuilder
    private func multiSelectionContextMenu(for flow: CaptureFlow) -> some View {
        let count = store.selectedFlowIDs.count
        Button("导出所选 \(count) 条为 HAR…") {
            model.exportSelectedFlows()
        }
        Button("删除所选 \(count) 条请求", role: .destructive) {
            model.deleteSelectedFlows()
        }
        Divider()
        Button("仅选中此请求") {
            store.selectFlowManually(flow.id)
        }
        Button("取消多选") {
            store.collapseSelectionToPrimary()
        }
    }

    @ViewBuilder
    private func singleRowContextMenu(for flow: CaptureFlow) -> some View {
        Button("复制网址") {
            model.copyURL(for: flow)
        }
        Button("复制 cURL") {
            model.copyCurl(for: flow)
        }
        if flow.kind != .tunnel {
            Divider()
            Button("重复") {
                Task { await model.replay(flow) }
            }
            Button("编辑并重复…") {
                model.beginReplayEditor(for: flow)
            }
            Button("设置断点…") {
                model.beginBreakpoint(from: flow)
            }
        }
        Divider()
        Button(flow.isFavorite ? "取消收藏" : "收藏") {
            model.toggleFavorite(for: flow.id)
        }
        Button(model.isHostPinned(flow) ? "取消固定域名/IP" : "固定域名/IP") {
            model.togglePinnedHost(for: flow)
        }
        if flow.kind != .tunnel {
            Button(model.isURLPinned(flow) ? "取消固定 URL" : "固定 URL") {
                model.togglePinnedURL(for: flow)
            }
        }
        Button("添加备注…") {
            model.beginNoteEditing(for: flow)
        }
        Divider()
        Button(model.isSSLProxyingDisabled(for: flow.host) ? "启用 SSL 代理" : "禁用 SSL 代理") {
            model.toggleSSLProxying(for: flow.host)
        }
        Divider()
        Button("删除", role: .destructive) {
            model.deleteFlow(flow)
        }
    }

    private var footerBar: some View {
        let stats = store.stats
        return HStack(spacing: 12) {
            Text("共 \(stats.total)")
            Text("HTTP \(stats.http)")
            Text("HTTPS \(stats.https)")
            Text("隧道 \(stats.tunnels)")
            if stats.errors > 0 {
                Text("错误 \(stats.errors)")
                    .foregroundStyle(Theme.red)
            }
            if let networkCondition = model.activeNetworkConditionRule {
                Text("网络条件 \(networkCondition.displayName)")
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            if model.isCapturing {
                HStack(spacing: 5) {
                    Circle().fill(Theme.green).frame(width: 6, height: 6)
                    Text("录制中")
                }
                .foregroundStyle(Theme.textSecondary)
            }
        }
        .font(.system(size: 10.2, design: .monospaced))
        .foregroundStyle(Theme.textSecondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Theme.sidebarBackground)
    }

    private func resetFilters() {
        store.selectedApp = nil
        store.selectedDomain = nil
        store.selectedEndpointKey = nil
        store.selectedPathPrefix = nil
        store.contentFilter = .all
        store.searchText = ""
        model.selectedFilter = .all
    }

    private func stepRow(number: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(number)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 22, height: 22)
                .background(Theme.subtleFill, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// 请求列表按 host 分组的渲染缓存容器。用引用类型存放，
/// 在 body 求值期间更新不会触发 SwiftUI 的“修改状态”告警。
private final class FlowGroupingCache {
    var key: String = ""
    var groups: [(host: String, flows: [CaptureFlow])] = []
}

private struct ActiveFilterChip: View {
    let icon: String
    let text: String
    let clear: () -> Void

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 9.5, weight: .semibold))
            Text(text)
                .font(.system(size: 10.5, weight: .medium))
                .lineLimit(1)
            Button(action: clear) {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .bold))
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(Theme.textSecondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Theme.subtleFill, in: Capsule())
    }
}

/// 请求列表的列布局：始终保留完整列集，
/// 「路径」列吃掉剩余宽度；当中间栏宽度不足以容纳最小宽度时，通过横向滚动查看全部列。
struct FlowColumnLayout: Equatable {
    let width: CGFloat

    static let horizontalPadding: CGFloat = 20
    static let spacing: CGFloat = 5
    static let minimumPathWidth: CGFloat = 200

    // 固定列宽（路径列之外的列）
    static let dotWidth: CGFloat = 8
    static let idWidth: CGFloat = 32
    static let clientWidth: CGFloat = 88
    static let methodWidth: CGFloat = 44
    static let statusWidth: CGFloat = 48
    static let responseStatusWidth: CGFloat = 52
    static let timeWidth: CGFloat = 80
    static let durationWidth: CGFloat = 58
    static let requestSizeWidth: CGFloat = 60
    static let responseSizeWidth: CGFloat = 60

    static let fixedColumnWidths: [CGFloat] = [
        dotWidth, idWidth, clientWidth, methodWidth, statusWidth,
        responseStatusWidth, timeWidth, durationWidth, requestSizeWidth, responseSizeWidth
    ]

    private static var fixedTotalWidth: CGFloat {
        fixedColumnWidths.reduce(0, +)
    }

    /// 固定列 + 间距 + 内边距（不含路径列）。
    private static var nonPathWidth: CGFloat {
        fixedTotalWidth + CGFloat(fixedColumnWidths.count) * spacing + horizontalPadding
    }

    /// 路径列宽度：优先填满可用宽度，最小 200；中间栏过窄时内容宽度会超出并可横向滚动。
    var pathWidth: CGFloat {
        max(Self.minimumPathWidth, width - Self.nonPathWidth)
    }

    /// 整行内容宽度。大于中间栏宽度时列表启用横向滚动。
    var contentWidth: CGFloat {
        Self.nonPathWidth + pathWidth
    }

    /// 内容是否超出可见宽度（需要横向滚动）。
    var needsHorizontalScroll: Bool {
        contentWidth > width + 0.5
    }
}

private struct FlowColumnHeader: View {
    let layout: FlowColumnLayout
    @ObservedObject var store: FlowStore

    var body: some View {
        HStack(spacing: FlowColumnLayout.spacing) {
            Color.clear.frame(width: FlowColumnLayout.dotWidth)
            sortableHeader(.sequence, width: FlowColumnLayout.idWidth, alignment: .leading, alwaysShowIndicator: true)
            sortableHeader(.path, width: layout.pathWidth, alignment: .leading, alwaysShowIndicator: false)
            sortableHeader(.client, width: FlowColumnLayout.clientWidth, alignment: .leading, alwaysShowIndicator: false)
            sortableHeader(.method, width: FlowColumnLayout.methodWidth, alignment: .leading, alwaysShowIndicator: false)
            sortableHeader(.status, width: FlowColumnLayout.statusWidth, alignment: .leading, alwaysShowIndicator: false)
            sortableHeader(.responseStatus, width: FlowColumnLayout.responseStatusWidth, alignment: .leading, alwaysShowIndicator: false)
            sortableHeader(.time, width: FlowColumnLayout.timeWidth, alignment: .leading, alwaysShowIndicator: false)
            sortableHeader(.duration, width: FlowColumnLayout.durationWidth, alignment: .trailing, alwaysShowIndicator: false)
            sortableHeader(.requestSize, width: FlowColumnLayout.requestSizeWidth, alignment: .trailing, alwaysShowIndicator: false)
            sortableHeader(.responseSize, width: FlowColumnLayout.responseSizeWidth, alignment: .trailing, alwaysShowIndicator: false)
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(Theme.textSecondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Theme.toolbarBackground)
    }

    private func sortableHeader(
        _ column: FlowSortColumn,
        width: CGFloat,
        alignment: Alignment,
        alwaysShowIndicator: Bool
    ) -> some View {
        let isActive = store.sortOrder.column == column
        return Button {
            if isActive {
                store.sortOrder.ascending.toggle()
            } else {
                let defaultAscending: Bool
                switch column {
                case .path, .client, .method, .time:
                    defaultAscending = true
                default:
                    defaultAscending = false
                }
                store.sortOrder = FlowSortOrder(column: column, ascending: defaultAscending)
            }
        } label: {
            HStack(spacing: 3) {
                Text(column.title)
                    .lineLimit(1)
                if alwaysShowIndicator || isActive {
                    Image(systemName: isActive ? (store.sortOrder.ascending ? "chevron.up" : "chevron.down") : "chevron.down")
                        .font(.system(size: 7.5, weight: .bold))
                        .foregroundStyle(isActive ? Theme.textPrimary : Theme.textTertiary)
                }
            }
            .frame(width: width, alignment: alignment)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("按「\(column.title)」排序")
    }
}

private struct FlowRowView: View {
    let flow: CaptureFlow
    let isSelected: Bool
    let isPinned: Bool
    let layout: FlowColumnLayout

    var body: some View {
        HStack(spacing: FlowColumnLayout.spacing) {
            Circle()
                .fill(statusDotColor)
                .frame(width: 7, height: 7)
                .frame(width: FlowColumnLayout.dotWidth)
            Text("#\(flow.sequence)")
                .font(.system(size: 10.5, weight: .regular, design: .monospaced))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: FlowColumnLayout.idWidth, alignment: .leading)

            HStack(spacing: 4) {
                Text(flow.listPathText)
                    .font(.system(size: 11.2, design: .monospaced))
                    .foregroundStyle(Theme.urlText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(1)
                    .help(flow.listPathText)
                if isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 8.2))
                        .foregroundStyle(Theme.icon)
                }
                if flow.isFavorite {
                    Image(systemName: "star.fill")
                        .font(.system(size: 8.5))
                        .foregroundStyle(Theme.warning)
                }
                if flow.note != nil {
                    Image(systemName: "note.text")
                        .font(.system(size: 9))
                        .foregroundStyle(Theme.icon)
                }
                Spacer(minLength: 0)
            }
            .frame(width: layout.pathWidth, alignment: .leading)

            Text(flow.clientColumnText)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: FlowColumnLayout.clientWidth, alignment: .leading)
            MethodBadge(method: flow.method, kind: flow.kind, showsBackground: false)
                .frame(width: FlowColumnLayout.methodWidth, alignment: .leading)
            Text(flow.stateDisplayText)
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: FlowColumnLayout.statusWidth, alignment: .leading)
            StatusBadge(flow: flow)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: FlowColumnLayout.responseStatusWidth, alignment: .leading)
            Text(flow.startedTimeText)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: FlowColumnLayout.timeWidth, alignment: .leading)
            Text(flow.isActive ? "…" : flow.shortDuration)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(flow.durationMs >= 1_000 ? Theme.orange : Theme.textSecondary)
                .frame(width: FlowColumnLayout.durationWidth, alignment: .trailing)
            Text(flow.requestBytes > 0 ? DisplayFormatter.bytes(flow.requestBytes) : "—")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: FlowColumnLayout.requestSizeWidth, alignment: .trailing)
            Text(flow.responseBytes > 0 ? DisplayFormatter.bytes(flow.responseBytes) : "—")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: FlowColumnLayout.responseSizeWidth, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private var statusDotColor: Color {
        if flow.state == .failed || flow.errorMessage != nil { return Theme.red }
        if flow.isActive { return Theme.accent }
        guard let status = flow.statusCode else { return Theme.textTertiary }
        switch status {
        case 100..<400: return Theme.green
        case 400..<500: return Theme.orange
        default: return Theme.red
        }
    }

}
