import PacketLensCore
import SwiftUI

struct SummarySection: Identifiable {
    let id: String
    let title: String
    let icon: String
    let rows: [KeyValuePair]

    init(title: String, icon: String, rows: [KeyValuePair]) {
        self.id = title
        self.title = title
        self.icon = icon
        self.rows = rows
    }
}

enum InspectorSummaryBuilder {
    static func requestSections(for flow: CaptureFlow, masked: Bool) -> [SummarySection] {
        let url = masked ? SensitiveMasking.maskedURL(flow.url) : flow.url
        let summaryRows = [
            row("阶段", flow.phaseText),
            row("响应代码", flow.statusCode.map(String.init) ?? "—"),
            row("方法", flow.method),
            row("URL", url),
            row("内容类型", flow.contentType.isEmpty ? "—" : flow.contentType)
        ]

        var connectionRows = [
            row("主机", flow.host),
            row("端口", String(flow.port)),
            row("远端 IP", flow.remoteAddress ?? "—"),
            row("客户端", flow.clientAppName ?? "—"),
            row("协议", flow.protocolVersion ?? "—")
        ]
        if let mappingKind = flow.mappingKind {
            connectionRows.append(row("映射规则", "\(mappingKind.displayName) · \(flow.mappedRuleName ?? "未命名")"))
        }

        var dataRows = [
            row("请求大小", DisplayFormatter.bytes(flow.requestBytes)),
            row("响应大小", DisplayFormatter.bytes(flow.responseBytes)),
            row("耗时", flow.isActive ? "进行中" : flow.shortDuration),
            row("开始时间", DisplayFormatter.dateTime(flow.startedAt))
        ]
        if let note = flow.note, !note.isEmpty {
            dataRows.append(row("备注", note))
        }
        if flow.request.body.isTruncated || (flow.response?.body.isTruncated ?? false) {
            dataRows.append(row("预览", "正文超过预览上限，部分内容已截断"))
        }

        return [
            SummarySection(title: "摘要", icon: "doc.text", rows: summaryRows),
            SummarySection(title: "连接", icon: "network", rows: connectionRows),
            SummarySection(title: "数据与耗时", icon: "clock", rows: dataRows)
        ]
    }

    static func responseSections(for flow: CaptureFlow, masked: Bool) -> [SummarySection] {
        let url = masked ? SensitiveMasking.maskedURL(flow.url) : flow.url
        let response = flow.response
        let contentEncoding = response?.headers.firstValue(named: "Content-Encoding") ?? "—"
        let server = response?.headers.firstValue(named: "Server") ?? "—"
        let protocolVersion: String = {
            if let version = response?.protocolVersion, !version.isEmpty { return version }
            return flow.protocolVersion ?? "—"
        }()

        let summaryRows = [
            row("响应代码", flow.statusCode.map(String.init) ?? "—"),
            row("阶段", flow.phaseText),
            row("协议", protocolVersion),
            row("内容类型", flow.contentType.isEmpty ? "—" : flow.contentType),
            row("内容编码", contentEncoding)
        ]

        var dataRows = [
            row("响应大小", DisplayFormatter.bytes(flow.responseBytes)),
            row("耗时", flow.isActive ? "进行中" : flow.shortDuration),
            row("服务器", server),
            row("远端 IP", flow.remoteAddress ?? "—")
        ]
        if let mappingKind = flow.mappingKind {
            dataRows.append(row("映射规则", "\(mappingKind.displayName) · \(flow.mappedRuleName ?? "未命名")"))
        }
        if let note = flow.note, !note.isEmpty {
            dataRows.append(row("备注", note))
        }

        let requestRows = [
            row("方法", flow.method),
            row("URL", url)
        ]

        return [
            SummarySection(title: "摘要", icon: "arrow.down.doc", rows: summaryRows),
            SummarySection(title: "数据与耗时", icon: "chart.bar", rows: dataRows),
            SummarySection(title: "请求", icon: "arrow.up.right", rows: requestRows)
        ]
    }

    private static func row(_ key: String, _ value: String) -> KeyValuePair {
        KeyValuePair(key: key, value: value)
    }
}

private extension CaptureFlow {
    var phaseText: String {
        if isActive { return "进行中" }
        return errorMessage == nil ? "已完成" : "异常"
    }
}

struct InspectorSummaryView: View {
    let sections: [SummarySection]
    @State private var filterText = ""

    private var trimmed: String {
        filterText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filteredSections: [SummarySection] {
        guard !trimmed.isEmpty else { return sections }
        return sections.compactMap { section in
            let rows = section.rows.filter { row in
                row.key.localizedCaseInsensitiveContains(trimmed)
                    || row.value.localizedCaseInsensitiveContains(trimmed)
            }
            return rows.isEmpty ? nil : SummarySection(title: section.title, icon: section.icon, rows: rows)
        }
    }

    private var matchCount: Int {
        filteredSections.reduce(0) { $0 + $1.rows.count }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            InspectorFilterField(
                text: $filterText,
                placeholder: "筛选摘要字段或值",
                matchCount: trimmed.isEmpty ? nil : matchCount
            )
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if filteredSections.isEmpty {
                        Text("没有匹配的摘要字段")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 90, alignment: .center)
                            .background(Theme.subtleFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    } else {
                        ForEach(filteredSections) { section in
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 5) {
                                    Image(systemName: section.icon)
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(Theme.icon)
                                    Text(section.title)
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(Theme.textSecondary)
                                }
                                InspectorKeyValueTable(rows: section.rows, emptyText: "")
                            }
                        }
                    }
                }
                .padding(.bottom, 4)
            }
        }
    }
}
