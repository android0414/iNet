import PacketLensCore
import SwiftUI

private enum InspectorTopTab: String, CaseIterable, Identifiable {
    case exchange
    case summary
    case plugins

    var id: String { rawValue }

    var title: String {
        switch self {
        case .exchange: "Request / Response"
        case .summary: "总览"
        case .plugins: "插件"
        }
    }

    var icon: String {
        switch self {
        case .exchange: "rectangle.split.2x1"
        case .summary: "rectangle.grid.2x2"
        case .plugins: "puzzlepiece.extension"
        }
    }
}

private enum RequestPanelTab: String, CaseIterable, Identifiable {
    case header
    case query
    case body
    case form
    case raw
    case tree
    case summary
    case comment

    var id: String { rawValue }

    var title: String {
        switch self {
        case .header: "Header"
        case .query: "Query"
        case .body: "Body"
        case .form: "Form"
        case .raw: "Raw"
        case .tree: "TreeView"
        case .summary: "Summary"
        case .comment: "Comment"
        }
    }

    /// 逻辑分组：基础信息 / 原始内容 / 汇总与备注。
    static var primary: [RequestPanelTab] { [.header, .query, .body, .form, .raw] }
    static var secondary: [RequestPanelTab] { [.tree, .summary, .comment] }
}

private enum ResponsePanelTab: String, CaseIterable, Identifiable {
    case header
    case body
    case raw
    case tree
    case summary

    var id: String { rawValue }

    var title: String {
        switch self {
        case .header: "Header"
        case .body: "Body"
        case .raw: "Raw"
        case .tree: "TreeView"
        case .summary: "Summary"
        }
    }

    static var primary: [ResponsePanelTab] { [.header, .body, .raw] }
    static var secondary: [ResponsePanelTab] { [.tree, .summary] }
}

struct FlowDetailWorkspaceView: View {
    @ObservedObject var store: FlowStore

    var body: some View {
        Group {
            if let flow = store.selectedFlow {
                FlowInspectorView(flow: flow)
            } else {
                InspectorEmptyState(flowCount: store.flows.count)
            }
        }
        .background(Theme.panelBackground)
    }
}

private struct InspectorEmptyState: View {
    @EnvironmentObject private var model: AppModel
    let flowCount: Int

    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Theme.subtleFill)
                    .frame(width: 84, height: 84)
                Image(systemName: "sidebar.right")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(.tertiary)
            }
            VStack(spacing: 5) {
                Text("选择一条流量查看详情")
                    .font(.system(size: 17, weight: .semibold))
                Text(flowCount == 0 ? "抓包开始后，请求与响应会显示在这里。" : "从中间列表选择一条记录，查看 Header、Query、Body 与插件分析。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            if flowCount == 0 {
                VStack(spacing: 8) {
                    infoLine(icon: model.isCapturing ? "dot.radiowaves.left.and.right" : "power", color: model.isCapturing ? Theme.green : Theme.textSecondary, text: model.isCapturing ? "代理正在监听 \(model.statusProxyAddress)" : "等待启动本地代理")
                    Divider().opacity(0.4)
                    infoLine(
                        icon: model.certificateTrusted ? "checkmark.shield.fill" : "exclamationmark.shield.fill",
                        color: model.certificateTrusted ? Theme.green : Theme.orange,
                        text: model.certificateTrusted ? "HTTP 可直接抓包；HTTPS 根证书已信任" : "HTTP 抓包无需证书；HTTPS 解密需安装并信任根证书"
                    )
                }
                .padding(12)
                .frame(maxWidth: 360)
                .background(Theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Theme.hairline, lineWidth: 0.5)
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
        .background(Theme.panelBackground)
    }

    private func infoLine(icon: String, color: Color, text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(color)
                .frame(width: 18)
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            Spacer()
        }
    }
}

private struct FlowInspectorView: View {
    let flow: CaptureFlow
    @EnvironmentObject private var model: AppModel
    @State private var topTab: InspectorTopTab = .exchange
    @State private var requestTab: RequestPanelTab = FlowInspectorView.initialRequestTab
    @State private var responseTab: ResponsePanelTab = FlowInspectorView.initialResponseTab

    private static var initialRequestTab: RequestPanelTab {
        let environment = ProcessInfo.processInfo.environment
        switch environment["PACKETLENS_SNAPSHOT_REQUEST_TAB"] {
        case "header": return .header
        case "query": return .query
        case "body": return .body
        case "tree": return .tree
        case "raw": return .raw
        case "summary": return .summary
        case "form": return .form
        case "comment": return .comment
        default: return environment["PACKETLENS_SNAPSHOT_DETAIL"] == "1" ? .query : .header
        }
    }

    private static var initialResponseTab: ResponsePanelTab {
        let environment = ProcessInfo.processInfo.environment
        switch environment["PACKETLENS_SNAPSHOT_RESPONSE_TAB"] {
        case "header": return .header
        case "body": return .body
        case "tree": return .tree
        case "raw": return .raw
        case "summary": return .summary
        default: return environment["PACKETLENS_SNAPSHOT_DETAIL"] == "1" ? .tree : .body
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            topTabBar
            Divider()
            detailContent
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var topTabBar: some View {
        HStack(spacing: 4) {
            ForEach(InspectorTopTab.allCases) { tab in
                Button {
                    topTab = tab
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: tab.icon)
                        Text(tab.title)
                        if tab == .plugins, !flow.annotations.isEmpty {
                            Text("\(flow.annotations.count)")
                                .font(.system(size: 9, weight: .bold, design: .rounded))
                                .foregroundStyle(Theme.badgeText)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Theme.badgeBackground, in: Capsule())
                        }
                    }
                    .font(.system(size: 11.5, weight: topTab == tab ? .semibold : .regular))
                    .foregroundStyle(topTab == tab ? Theme.textPrimary : Theme.textSecondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(
                        topTab == tab ? Theme.tabSelectedFill : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Theme.panelHeaderBackground)
    }

    @ViewBuilder
    private var detailContent: some View {
        switch topTab {
        case .exchange:
            exchangeContent
        case .summary:
            ScrollView {
                summaryContent.padding(12)
            }
        case .plugins:
            ScrollView {
                pluginsContent.padding(12)
            }
        }
    }

    private var exchangeContent: some View {
        VStack(spacing: 0) {
            if flow.kind == .tunnel {
                tunnelNotice
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                Divider()
            }
            HSplitView {
                RequestMessagePanel(
                    flow: flow,
                    selectedTab: $requestTab,
                    masked: model.maskSensitiveData
                )
                .frame(minWidth: 220, idealWidth: 320, maxWidth: .infinity)
                .background(SplitViewDefaultRatio(ratios: [0.317]))
                ResponseMessagePanel(
                    flow: flow,
                    selectedTab: $responseTab,
                    masked: model.maskSensitiveData
                )
                .frame(minWidth: 220, idealWidth: 520, maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private var summaryContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                MetricCard(
                    title: "状态",
                    value: flow.isActive ? "进行中" : (flow.errorMessage == nil ? flow.statusText : "异常"),
                    systemImage: flow.isError ? "exclamationmark.triangle.fill" : (flow.isActive ? "waveform" : "checkmark.circle.fill"),
                    color: flow.isError ? Theme.red : (flow.isActive ? Theme.textSecondary : Theme.green)
                )
                MetricCard(
                    title: "耗时",
                    value: flow.isActive ? "进行中" : flow.shortDuration,
                    systemImage: "clock",
                    color: flow.durationMs >= 1_000 ? Theme.orange : Theme.icon
                )
                MetricCard(
                    title: "请求传输",
                    value: DisplayFormatter.bytes(flow.requestBytes),
                    systemImage: "arrow.up.right",
                    color: Theme.icon
                )
                MetricCard(
                    title: "响应传输",
                    value: DisplayFormatter.bytes(flow.responseBytes),
                    systemImage: "arrow.down.left",
                    color: Theme.icon
                )
            }

            if let errorMessage = flow.errorMessage {
                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: "exclamationmark.octagon.fill")
                        .foregroundStyle(Theme.red)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("请求异常")
                            .font(.system(size: 12, weight: .semibold))
                        Text(errorMessage)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    Spacer()
                }
                .padding(10)
                .background(Theme.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }

            SectionCard(title: "连接信息") {
                VStack(alignment: .leading, spacing: 7) {
                    DetailInfoRow(label: "类型", value: flow.kind.displayName)
                    DetailInfoRow(label: "方法", value: flow.method, monospaced: true)
                    DetailInfoRow(label: "URL", value: displayURL, monospaced: true)
                    DetailInfoRow(label: "主机", value: flow.host, monospaced: true)
                    DetailInfoRow(label: "端口", value: String(flow.port), monospaced: true)
                    DetailInfoRow(label: "远端 IP", value: flow.remoteAddress ?? "—", monospaced: true)
                    DetailInfoRow(label: "客户端", value: flow.clientAppName ?? "未知应用")
                    if let mappingKind = flow.mappingKind {
                        DetailInfoRow(label: "映射规则", value: "\(mappingKind.displayName) · \(flow.mappedRuleName ?? "未命名")")
                    }
                    if let pid = flow.clientPID {
                        DetailInfoRow(label: "PID", value: String(pid), monospaced: true)
                    }
                    if let version = flow.protocolVersion {
                        DetailInfoRow(label: "协议", value: version, monospaced: true)
                    }
                    DetailInfoRow(label: "开始时间", value: DisplayFormatter.dateTime(flow.startedAt), monospaced: true)
                    DetailInfoRow(label: "序列号", value: "#\(flow.sequence)", monospaced: true)
                    if flow.request.body.isTruncated || (flow.response?.body.isTruncated ?? false) {
                        DetailInfoRow(label: "预览", value: "正文超过预览上限，部分内容已截断", selectable: false)
                    }
                }
            }

            SectionCard(title: "耗时时间线", subtitle: "端到端转发") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(DisplayFormatter.dateTime(flow.startedAt))
                        Spacer()
                        Text(flow.isActive ? "进行中" : flow.shortDuration)
                            .fontWeight(.semibold)
                            .foregroundStyle(Theme.textPrimary)
                        Spacer()
                        Text(DisplayFormatter.dateTime(flow.startedAt.addingTimeInterval(flow.durationMs / 1000)))
                    }
                    .font(.system(size: 10.2, design: .monospaced))
                    .foregroundStyle(.secondary)

                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.subtleFill)
                            Capsule()
                                .fill(Theme.textSecondary.opacity(0.55))
                                .frame(width: proxy.size.width)
                        }
                    }
                    .frame(height: 6)
                }
            }

            if !flow.annotations.isEmpty {
                SectionCard(title: "插件摘要", subtitle: "\(flow.annotations.count) 项") {
                    VStack(spacing: 8) {
                        ForEach(flow.annotations.prefix(3)) { annotation in
                            AnnotationCard(annotation: annotation)
                        }
                        if flow.annotations.count > 3 {
                            Button("查看全部 \(flow.annotations.count) 项") {
                                topTab = .plugins
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                        }
                    }
                }
            }
        }
    }

    private var pluginsContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            if flow.annotations.isEmpty {
                VStack(spacing: 11) {
                    Image(systemName: "puzzlepiece.extension")
                        .font(.system(size: 34, weight: .light))
                        .foregroundStyle(.tertiary)
                    Text("暂无插件标注")
                        .font(.system(size: 15, weight: .semibold))
                    Text("启用插件后，每条完成的 HTTP/HTTPS 流量都会自动运行分析。")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("打开插件中心") {
                        model.openPluginCenter()
                    }
                    .buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 34)
            } else {
                ForEach(flow.annotations) { annotation in
                    AnnotationCard(annotation: annotation)
                }
            }

            SectionCard(title: "执行说明") {
                Text("内置插件在进程内运行，外置插件在独立子进程中运行。API v1 对 HTTP 与已解密 HTTPS 流量统一提供 Header、Query、解码后的正文、应用和域名信息。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var tunnelNotice: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.shield.fill")
                .foregroundStyle(Theme.icon)
            Text("CONNECT 隧道仅记录目标、状态和字节数。对域名右键选择“启用 SSL 代理”可开始解密 HTTPS 明文。")
                .font(.system(size: 10.8))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Theme.subtleFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private var displayURL: String {
        model.maskSensitiveData ? SensitiveMasking.maskedURL(flow.url) : flow.url
    }

}

private struct RequestMessagePanel: View {
    let flow: CaptureFlow
    @Binding var selectedTab: RequestPanelTab
    let masked: Bool
    @EnvironmentObject private var model: AppModel
    @State private var bodyFilter = ProcessInfo.processInfo.environment["PACKETLENS_SNAPSHOT_BODY_FILTER"] ?? ""
    @State private var bodyFocusToken = 0
    @State private var lastFocusedFlowID: UUID?

    var body: some View {
        VStack(spacing: 0) {
            panelHeader
            Divider()
            panelContent
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: flow.id) { _, _ in
            bodyFilter = ""
            if selectedTab == .body, lastFocusedFlowID != flow.id {
                lastFocusedFlowID = flow.id
                bodyFocusToken += 1
            }
        }
        .onAppear {
            if selectedTab == .body, lastFocusedFlowID != flow.id {
                lastFocusedFlowID = flow.id
                DispatchQueue.main.async { bodyFocusToken += 1 }
            }
        }
        .onChange(of: selectedTab) { _, newTab in
            if newTab == .body { bodyFocusToken += 1 }
        }
    }

    private var panelHeader: some View {
        let queryCount = flow.queryParameters.count
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Request")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                CopyIconButton(valueProvider: {
                    HTTPDisplayFormatter.rawRequestText(for: flow, masked: masked)
                })
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(RequestPanelTab.primary) { tab in
                        requestTabButton(tab, queryCount: queryCount)
                    }
                    Rectangle()
                        .fill(Theme.hairline)
                        .frame(width: 1, height: 14)
                        .padding(.horizontal, 3)
                    ForEach(RequestPanelTab.secondary) { tab in
                        requestTabButton(tab, queryCount: queryCount)
                    }
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Theme.panelHeaderBackground)
    }

    private func requestTabButton(_ tab: RequestPanelTab, queryCount: Int) -> some View {
        Button {
            selectedTab = tab
        } label: {
            HStack(spacing: 3) {
                Text(tab.title)
                if tab == .query, queryCount > 0 {
                    Text("\(queryCount)")
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .opacity(0.75)
                }
            }
            .font(.system(size: 10.5, weight: selectedTab == tab ? .semibold : .regular))
            .foregroundStyle(selectedTab == tab ? Theme.textPrimary : Theme.textSecondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(
                selectedTab == tab ? Theme.tabSelectedFill : Color.clear,
                in: RoundedRectangle(cornerRadius: 5, style: .continuous)
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var panelContent: some View {
        switch selectedTab {
        case .header:
            ScrollView {
                InspectorKeyValueTable(
                    rows: HTTPDisplayFormatter.headerRows(flow.request.headers, masked: masked),
                    emptyText: "没有请求头",
                    showsHeader: true,
                    keyHeader: "名称"
                )
                .padding(8)
            }
        case .query:
            ScrollView {
                InspectorFilteredKeyValueView(
                    rows: HTTPDisplayFormatter.queryRows(flow, masked: masked),
                    emptyText: "没有查询参数",
                    placeholder: "筛选查询参数"
                )
                .padding(8)
            }
        case .body:
            let body = flow.request.body
            let contentType = flow.request.headers.firstValue(named: "Content-Type")
            let contentEncoding = flow.request.headers.firstValue(named: "Content-Encoding")
            InspectorBodyContentView(
                rawBody: body,
                contentType: contentType,
                contentEncoding: contentEncoding,
                cacheKey: PayloadPresentationCache.key(
                    flowID: flow.id,
                    side: "request",
                    rawBody: body,
                    contentType: contentType,
                    contentEncoding: contentEncoding
                ),
                emptyText: flow.kind == .tunnel ? "CONNECT 请求没有正文" : "没有请求正文",
                filterText: $bodyFilter,
                focusToken: bodyFocusToken
            )
            .padding(8)
        case .form:
            let rows = HTTPDisplayFormatter.formRows(flow, masked: masked)
            if rows.isEmpty {
                Text("没有表单字段（支持 application/x-www-form-urlencoded 与 multipart/form-data 请求体）")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textTertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    .padding(12)
            } else {
                ScrollView {
                    InspectorFilteredKeyValueView(
                        rows: rows,
                        emptyText: "没有表单字段",
                        placeholder: "筛选表单字段",
                        keyHeader: "键"
                    )
                    .padding(8)
                }
            }
        case .tree:
            let body = flow.request.body
            let contentType = flow.request.headers.firstValue(named: "Content-Type")
            let contentEncoding = flow.request.headers.firstValue(named: "Content-Encoding")
            InspectorTreeView(
                rawBody: body,
                contentType: contentType,
                contentEncoding: contentEncoding,
                cacheKey: PayloadPresentationCache.key(
                    flowID: flow.id,
                    side: "request",
                    rawBody: body,
                    contentType: contentType,
                    contentEncoding: contentEncoding
                ),
                emptyText: flow.kind == .tunnel ? "CONNECT 请求没有正文" : "没有请求正文",
                filterText: $bodyFilter
            )
            .padding(8)
        case .raw:
            let body = flow.request.body
            let contentType = flow.request.headers.firstValue(named: "Content-Type")
            let contentEncoding = flow.request.headers.firstValue(named: "Content-Encoding")
            InspectorRawMessageView(
                flow: flow,
                role: .request,
                rawBody: body,
                contentType: contentType,
                contentEncoding: contentEncoding,
                cacheKey: PayloadPresentationCache.key(
                    flowID: flow.id,
                    side: "request",
                    rawBody: body,
                    contentType: contentType,
                    contentEncoding: contentEncoding
                ),
                masked: masked,
                placeholder: "没有原始请求"
            )
            .padding(8)
        case .summary:
            InspectorSummaryView(
                sections: InspectorSummaryBuilder.requestSections(for: flow, masked: masked)
            )
            .id(flow.id)
            .padding(8)
        case .comment:
            commentEditor
        }
    }

    @ViewBuilder
    private var commentEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("备注")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                if flow.note != nil {
                    Button("清除") {
                        model.store.setNote(id: flow.id, note: nil)
                    }
                    .controlSize(.small)
                }
                Button("编辑备注…") {
                    model.beginNoteEditing(for: flow)
                }
                .controlSize(.small)
            }
            if let note = flow.note, !note.isEmpty {
                ScrollView {
                    Text(note)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textSecondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
            } else {
                Text("这条请求还没有备注。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textTertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
        }
        .padding(10)
    }

}

private struct ResponseMessagePanel: View {
    let flow: CaptureFlow
    @Binding var selectedTab: ResponsePanelTab
    let masked: Bool
    @State private var bodyFilter = ProcessInfo.processInfo.environment["PACKETLENS_SNAPSHOT_BODY_FILTER"] ?? ""
    @State private var bodyFocusToken = 0
    @State private var lastFocusedFlowID: UUID?

    var body: some View {
        VStack(spacing: 0) {
            panelHeader
            Divider()
            panelContent
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: flow.id) { _, _ in
            bodyFilter = ""
            if selectedTab == .body, lastFocusedFlowID != flow.id {
                lastFocusedFlowID = flow.id
                bodyFocusToken += 1
            }
        }
        .onAppear {
            if selectedTab == .body, lastFocusedFlowID != flow.id {
                lastFocusedFlowID = flow.id
                DispatchQueue.main.async { bodyFocusToken += 1 }
            }
        }
        .onChange(of: selectedTab) { _, newTab in
            if newTab == .body { bodyFocusToken += 1 }
        }
    }

    private var panelHeader: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text("Response")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.textPrimary)
                if let status = flow.statusCode {
                    Text(String(status))
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(statusColor)
                }
                Spacer()
                CopyIconButton(valueProvider: {
                    HTTPDisplayFormatter.rawResponseText(for: flow, masked: masked)
                })
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(ResponsePanelTab.primary) { tab in
                        responseTabButton(tab)
                    }
                    Rectangle()
                        .fill(Theme.hairline)
                        .frame(width: 1, height: 14)
                        .padding(.horizontal, 3)
                    ForEach(ResponsePanelTab.secondary) { tab in
                        responseTabButton(tab)
                    }
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Theme.panelHeaderBackground)
    }

    private func responseTabButton(_ tab: ResponsePanelTab) -> some View {
        Button {
            selectedTab = tab
        } label: {
            Text(tab.title)
                .font(.system(size: 10.5, weight: selectedTab == tab ? .semibold : .regular))
                .foregroundStyle(selectedTab == tab ? Theme.textPrimary : Theme.textSecondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(
                    selectedTab == tab ? Theme.tabSelectedFill : Color.clear,
                    in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var panelContent: some View {
        if let response = flow.response {
            switch selectedTab {
            case .header:
                ScrollView {
                    InspectorKeyValueTable(
                        rows: HTTPDisplayFormatter.headerRows(response.headers, masked: masked),
                        emptyText: flow.kind == .tunnel ? "CONNECT 隧道没有 HTTP 响应头" : "没有响应头",
                        showsHeader: true,
                        keyHeader: "键"
                    )
                    .padding(8)
                }
            case .body:
                let body = response.body
                let contentType = response.headers.firstValue(named: "Content-Type")
                let contentEncoding = response.headers.firstValue(named: "Content-Encoding")
                InspectorBodyContentView(
                    rawBody: body,
                    contentType: contentType,
                    contentEncoding: contentEncoding,
                    cacheKey: PayloadPresentationCache.key(
                        flowID: flow.id,
                        side: "response",
                        rawBody: body,
                        contentType: contentType,
                        contentEncoding: contentEncoding
                    ),
                    emptyText: flow.kind == .tunnel ? "HTTPS 隧道未解密，没有响应正文" : "没有响应正文",
                    filterText: $bodyFilter,
                    focusToken: bodyFocusToken
                )
                .padding(8)
            case .tree:
                let body = response.body
                let contentType = response.headers.firstValue(named: "Content-Type")
                let contentEncoding = response.headers.firstValue(named: "Content-Encoding")
                InspectorTreeView(
                    rawBody: body,
                    contentType: contentType,
                    contentEncoding: contentEncoding,
                    cacheKey: PayloadPresentationCache.key(
                        flowID: flow.id,
                        side: "response",
                        rawBody: body,
                        contentType: contentType,
                        contentEncoding: contentEncoding
                    ),
                    emptyText: flow.kind == .tunnel ? "HTTPS 隧道未解密，没有响应正文" : "没有响应正文",
                    filterText: $bodyFilter
                )
                .padding(8)
            case .raw:
                let body = response.body
                let contentType = response.headers.firstValue(named: "Content-Type")
                let contentEncoding = response.headers.firstValue(named: "Content-Encoding")
                InspectorRawMessageView(
                    flow: flow,
                    role: .response,
                    rawBody: body,
                    contentType: contentType,
                    contentEncoding: contentEncoding,
                    cacheKey: PayloadPresentationCache.key(
                        flowID: flow.id,
                        side: "response",
                        rawBody: body,
                        contentType: contentType,
                        contentEncoding: contentEncoding
                    ),
                    masked: masked,
                    placeholder: "没有原始响应"
                )
                .padding(8)
            case .summary:
                InspectorSummaryView(
                    sections: InspectorSummaryBuilder.responseSections(for: flow, masked: masked)
                )
                .id(flow.id)
                .padding(8)
            }
        } else {
            VStack(spacing: 10) {
                if flow.isActive {
                    ProgressView().controlSize(.small)
                    Text("等待上游响应…")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                } else {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(Theme.orange)
                    Text(flow.errorMessage ?? "没有响应数据")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .textSelection(.enabled)
                        .padding(.horizontal, 16)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var statusColor: Color {
        if flow.isError { return Theme.red }
        guard let status = flow.statusCode else { return .secondary }
        switch status {
        case 100..<300: return Theme.green
        case 300..<400: return Theme.statusRedirect
        case 400..<500: return Theme.orange
        default: return Theme.red
        }
    }

}

private struct InspectorBodyContentView: View {
    let rawBody: HTTPBody
    let contentType: String?
    let contentEncoding: String?
    let cacheKey: String
    let emptyText: String
    @Binding var filterText: String
    var focusToken: Int = 0
    @State private var presentation: PayloadPresentation?
    @State private var loadedKey: String?

    init(
        rawBody: HTTPBody,
        contentType: String?,
        contentEncoding: String?,
        cacheKey: String,
        emptyText: String,
        filterText: Binding<String>,
        focusToken: Int = 0
    ) {
        self.rawBody = rawBody
        self.contentType = contentType
        self.contentEncoding = contentEncoding
        self.cacheKey = cacheKey
        self.emptyText = emptyText
        _filterText = filterText
        self.focusToken = focusToken
        let cached = PayloadPresentationCache.shared.cached(for: cacheKey)
        _presentation = State(initialValue: cached)
        _loadedKey = State(initialValue: cached == nil ? nil : cacheKey)
    }

    var body: some View {
        Group {
            if rawBody.isEmpty {
                InspectorTextView(text: "", placeholder: emptyText, focusToken: focusToken)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let presentation, loadedKey == cacheKey {
                loadedContent(presentation)
            } else {
                loadingPlaceholder
            }
        }
        .task(id: cacheKey) {
            guard !rawBody.isEmpty else { return }
            if loadedKey == cacheKey, presentation != nil { return }
            let result = await PayloadPresentationCache.shared.presentation(
                key: cacheKey,
                rawBody: rawBody,
                contentEncoding: contentEncoding,
                contentType: contentType
            )
            presentation = result
            loadedKey = cacheKey
        }
    }

    private var loadingPlaceholder: some View {
        VStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("正在格式化正文…")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 120, alignment: .center)
        .background(Theme.subtleFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func loadedContent(_ presentation: PayloadPresentation) -> some View {
        let plainText = plainBodyDisplay(for: presentation)
        let copyValue = presentation.isJSON ? presentation.formattedText : plainText.text

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if let contentType, !contentType.isEmpty {
                    tag(contentType, color: Theme.textSecondary)
                }
                if presentation.isBinary {
                    tag(presentation.mediaKind ?? "二进制", color: Theme.orange)
                }
                if let contentEncoding, !contentEncoding.isEmpty, presentation.decodedBody.data != rawBody.data {
                    tag("\(contentEncoding) 已解压", color: Theme.green)
                }
                if rawBody.isTruncated {
                    tag("预览已截断", color: Theme.orange)
                }
                Spacer()
                Text(DisplayFormatter.bytes(rawBody.byteCount))
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                CopyIconButton(value: copyValue)
            }

            if presentation.isBinary {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "film.stack")
                            .foregroundStyle(Theme.orange)
                        Text("\(presentation.mediaKind ?? "二进制")正文不参与文本/JSON 解析，以下为十六进制预览（前 4 KB）。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(Theme.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                    InspectorFilterField(
                        text: $filterText,
                        placeholder: "筛选十六进制内容",
                        matchCount: plainText.matchCount
                    )
                    InspectorTextView(
                        text: plainText.text,
                        placeholder: plainText.trimmedQuery.isEmpty ? emptyText : "没有匹配的内容",
                        focusToken: focusToken
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if presentation.isJSON {
                JSONCodeEditorView(
                    text: Binding(
                        get: { presentation.formattedText },
                        set: { _ in }
                    ),
                    isEditable: false,
                    searchText: $filterText,
                    defaultCollapsedLevel: 0,
                    placeholder: emptyText,
                    focusToken: focusToken
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Theme.hairline, lineWidth: 0.5)
                )
            } else {
                InspectorFilterField(
                    text: $filterText,
                    placeholder: "筛选正文字段或值",
                    matchCount: plainText.matchCount
                )
                InspectorTextView(
                    text: plainText.text,
                    placeholder: plainText.trimmedQuery.isEmpty ? emptyText : "没有匹配的字段",
                    focusToken: focusToken
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func plainBodyDisplay(for presentation: PayloadPresentation) -> (
        text: String,
        matchCount: Int?,
        trimmedQuery: String
    ) {
        let trimmed = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return (presentation.formattedText, nil, "")
        }
        let lines = presentation.formattedText
            .components(separatedBy: "\n")
            .filter { $0.localizedCaseInsensitiveContains(trimmed) }
        return (lines.joined(separator: "\n"), lines.count, trimmed)
    }

    private func tag(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 8.8, weight: .semibold, design: .monospaced))
            .foregroundStyle(color)
            .lineLimit(1)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(color.opacity(0.11), in: Capsule())
    }
}

private enum RawMessageRole {
    case request
    case response
}

private struct InspectorRawMessageView: View {
    let flow: CaptureFlow
    let role: RawMessageRole
    let rawBody: HTTPBody
    let contentType: String?
    let contentEncoding: String?
    let cacheKey: String
    let masked: Bool
    let placeholder: String
    @State private var presentation: PayloadPresentation?
    @State private var loadedKey: String?

    init(
        flow: CaptureFlow,
        role: RawMessageRole,
        rawBody: HTTPBody,
        contentType: String?,
        contentEncoding: String?,
        cacheKey: String,
        masked: Bool,
        placeholder: String
    ) {
        self.flow = flow
        self.role = role
        self.rawBody = rawBody
        self.contentType = contentType
        self.contentEncoding = contentEncoding
        self.cacheKey = cacheKey
        self.masked = masked
        self.placeholder = placeholder
        let cached = PayloadPresentationCache.shared.cached(for: cacheKey)
        _presentation = State(initialValue: cached)
        _loadedKey = State(initialValue: cached == nil ? nil : cacheKey)
    }

    var body: some View {
        Group {
            if let presentation, loadedKey == cacheKey {
                InspectorTextView(
                    text: rawText(presentation.formattedText),
                    placeholder: placeholder
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在生成原始报文…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 120, alignment: .center)
                .background(Theme.subtleFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
        .task(id: cacheKey) {
            if loadedKey == cacheKey, presentation != nil { return }
            let result = await PayloadPresentationCache.shared.presentation(
                key: cacheKey,
                rawBody: rawBody,
                contentEncoding: contentEncoding,
                contentType: contentType
            )
            presentation = result
            loadedKey = cacheKey
        }
    }

    private func rawText(_ formattedBody: String) -> String {
        switch role {
        case .request:
            return HTTPDisplayFormatter.rawRequestText(
                for: flow,
                masked: masked,
                formattedBody: formattedBody
            )
        case .response:
            return HTTPDisplayFormatter.rawResponseText(
                for: flow,
                masked: masked,
                formattedBody: formattedBody
            )
        }
    }
}
