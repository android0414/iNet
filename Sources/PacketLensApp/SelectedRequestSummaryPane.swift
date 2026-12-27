import PacketLensCore
import SwiftUI

/// 中间栏底部的「选中请求摘要」面板。
/// 右侧详情区顶部原有的方法、状态、主机、URL、操作按钮、元信息 chips 与备注已合并到这里，
/// 这样右侧详情区可以直接从 Request / Response 页签开始展示，减少重复信息占用的纵向空间。
struct SelectedRequestSummaryPane: View {
    let flow: CaptureFlow?
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let flow {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        detailHeader(for: flow)
                        Divider()
                        summaryGrid(for: flow)
                            .padding(12)
                    }
                }
            } else {
                emptyState
            }
        }
        .background(Theme.panelBackground)
    }

    private var header: some View {
        HStack(spacing: 7) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.icon)
            Text("选中请求摘要")
                .font(.system(size: 11.2, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
            if model.store.selectedFlowIDs.count > 1 {
                Text("已选 \(model.store.selectedFlowIDs.count)")
                    .font(.system(size: 9.8, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Theme.subtleFill, in: Capsule())
            }
            Spacer(minLength: 4)
            if let flow {
                if flow.kind != .tunnel {
                    actionButton(icon: "arrow.clockwise", help: "重复请求") {
                        Task { await model.replay(flow) }
                    }
                }
                actionButton(
                    icon: flow.note == nil ? "note.text" : "note.text.badge.plus",
                    color: flow.note == nil ? Theme.icon : Theme.iconSelected,
                    help: flow.note == nil ? "添加备注" : "编辑备注"
                ) {
                    model.beginNoteEditing(for: flow)
                }
                actionButton(
                    icon: flow.isFavorite ? "star.fill" : "star",
                    color: flow.isFavorite ? Theme.warning : Theme.icon,
                    help: flow.isFavorite ? "取消收藏" : "收藏"
                ) {
                    model.toggleFavorite(for: flow.id)
                }
                if flow.kind != .tunnel {
                    actionButton(
                        icon: model.isURLPinned(flow) ? "pin.fill" : "pin",
                        color: model.isURLPinned(flow) ? Theme.iconSelected : Theme.icon,
                        help: model.isURLPinned(flow) ? "取消固定 URL" : "固定 URL"
                    ) {
                        model.togglePinnedURL(for: flow)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Theme.panelHeaderBackground)
    }

    private func actionButton(icon: String, color: Color = Theme.icon, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(color)
                .frame(width: 21, height: 21)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func detailHeader(for flow: CaptureFlow) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                MethodBadge(method: flow.method, kind: flow.kind)
                StatusBadge(flow: flow, prominent: true)
                SchemePill(flow: flow)
                Spacer(minLength: 0)
            }

            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(flow.host)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if flow.kind != .tunnel {
                    Text(":\(flow.port)")
                        .font(.system(size: 10.2, design: .monospaced))
                        .foregroundStyle(Theme.textTertiary)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(flow.host)

            urlRow(for: flow)
            metaChips(for: flow)

            if let note = flow.note, !note.isEmpty {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "note.text")
                        .foregroundStyle(Theme.warning)
                    Text(note)
                        .font(.system(size: 11.2))
                        .foregroundStyle(Theme.textSecondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Theme.subtleFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Theme.detailHeaderBackground)
        .clipped()
    }

    private func urlRow(for flow: CaptureFlow) -> some View {
        let url = displayURL(for: flow)
        return HStack(alignment: .top, spacing: 6) {
            Text(url)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Theme.urlText)
                .lineLimit(2)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .help(url)
            CopyIconButton(value: url)
        }
    }

    private func metaChips(for flow: CaptureFlow) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                metaChip(
                    icon: "clock",
                    text: flow.isActive ? "进行中" : flow.shortDuration,
                    color: flow.durationMs >= 1_000 ? Theme.orange : Theme.textSecondary
                )
                metaChip(icon: "arrow.down.left", text: DisplayFormatter.bytes(flow.responseBytes), color: Theme.textSecondary)
                if let app = flow.clientAppName, !app.isEmpty {
                    metaChip(icon: "app.fill", text: app, color: Theme.textSecondary)
                }
                if let ip = flow.remoteAddress {
                    metaChip(icon: "network", text: ip, color: Theme.textSecondary)
                }
                if !flow.contentType.isEmpty {
                    metaChip(icon: "doc.text", text: flow.contentType, color: Theme.textSecondary)
                }
                if let mappingKind = flow.mappingKind {
                    metaChip(
                        icon: mappingKindIcon(mappingKind),
                        text: "\(mappingKind.displayName)·\(flow.mappedRuleName ?? "未命名")",
                        color: Theme.textSecondary
                    )
                }
                metaChip(icon: "clock.arrow.circlepath", text: DisplayFormatter.dateTime(flow.startedAt), color: Theme.textSecondary)
            }
        }
    }

    private func metaChip(icon: String, text: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 9))
            Text(text)
                .font(.system(size: 9.8, weight: .medium, design: .monospaced))
                .lineLimit(1)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(Theme.subtleFill, in: Capsule())
    }

    private func mappingKindIcon(_ kind: MappingKind) -> String {
        switch kind {
        case .mapLocal: "doc.on.doc.fill"
        case .mapRemote: "arrow.triangle.swap"
        case .mock: "flask.fill"
        }
    }

    private func summaryGrid(for flow: CaptureFlow) -> some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 130), spacing: 10)],
            alignment: .leading,
            spacing: 8
        ) {
            summaryItem("阶段", flow.isActive ? "进行中" : (flow.errorMessage == nil ? "已完成" : "异常"))
            summaryItem("响应代码", flow.statusCode.map(String.init) ?? "—", color: responseCodeColor(for: flow))
            summaryItem("方法", flow.method)
            summaryItem("协议", flow.protocolVersion ?? "—")
            summaryItem("耗时", flow.isActive ? "进行中" : flow.shortDuration)
            summaryItem("总大小", DisplayFormatter.bytes(flow.totalBytes))
            summaryItem("请求 / 响应", "\(DisplayFormatter.bytes(flow.requestBytes)) / \(DisplayFormatter.bytes(flow.responseBytes))")
            summaryItem("远端 IP", flow.remoteAddress ?? "—")
            summaryItem("客户端", flow.clientAppName ?? "—")
            summaryItem("内容类型", flow.contentType.isEmpty ? "—" : flow.contentType)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(.tertiary)
            Text("选择中间列表中的请求查看摘要")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func summaryItem(_ title: String, _ value: String, color: Color? = nil) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.system(size: 9.3))
                .foregroundStyle(Theme.textTertiary)
            Text(value)
                .font(.system(size: 10.3, design: .monospaced))
                .foregroundStyle(color ?? Theme.valueText)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
    }

    private func displayURL(for flow: CaptureFlow) -> String {
        model.maskSensitiveData ? SensitiveMasking.maskedURL(flow.url) : flow.url
    }

    private func responseCodeColor(for flow: CaptureFlow) -> Color {
        if flow.isError { return Theme.red }
        guard let status = flow.statusCode else { return Theme.textSecondary }
        switch status {
        case 100..<300: return Theme.green
        case 300..<400: return Theme.statusRedirect
        case 400..<500: return Theme.orange
        default: return Theme.red
        }
    }
}
