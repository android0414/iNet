import AppKit
import PacketLensCore
import SwiftUI

struct InspectorFilterField: View {
    @Binding var text: String
    let placeholder: String
    var matchCount: Int? = nil

    private var trimmed: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(trimmed.isEmpty ? Theme.icon : Theme.textPrimary)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5))
            if let matchCount, !trimmed.isEmpty {
                Text(matchCount > 0 ? "\(matchCount) 项" : "无匹配")
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(matchCount > 0 ? Theme.green : Theme.orange)
            }
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("清除筛选")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Theme.fieldBackground, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(trimmed.isEmpty ? Theme.hairline : Theme.strongHairline, lineWidth: 1)
        )
        .onExitCommand {
            text = ""
        }
    }
}

struct InspectorFilteredKeyValueView: View {
    let rows: [KeyValuePair]
    let emptyText: String
    let placeholder: String
    var keyHeader: String = "名称"
    @State private var filterText = ""

    private var trimmed: String {
        filterText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filteredRows: [KeyValuePair] {
        guard !trimmed.isEmpty else { return rows }
        return rows.filter { row in
            row.key.localizedCaseInsensitiveContains(trimmed)
                || row.value.localizedCaseInsensitiveContains(trimmed)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !rows.isEmpty {
                InspectorFilterField(
                    text: $filterText,
                    placeholder: placeholder,
                    matchCount: trimmed.isEmpty ? nil : filteredRows.count
                )
            }
            InspectorKeyValueTable(
                rows: filteredRows,
                emptyText: trimmed.isEmpty ? emptyText : "没有匹配的字段",
                showsHeader: true,
                keyHeader: keyHeader
            )
        }
    }
}

private enum StructuredTreeKind {
    case object
    case array
    case string
    case number
    case bool
    case null

    init(value: StructuredPayloadValue) {
        switch value {
        case .object: self = .object
        case .array: self = .array
        case .string: self = .string
        case .number: self = .number
        case .bool: self = .bool
        case .null: self = .null
        }
    }

    var color: Color {
        switch self {
        case .object, .array, .null: return .secondary
        case .string: return Theme.valueText
        case .number: return Theme.numberValue
        case .bool: return Theme.booleanValue
        }
    }

    var isContainer: Bool {
        switch self {
        case .object, .array: return true
        case .string, .number, .bool, .null: return false
        }
    }
}

private struct StructuredTreeRow: Identifiable {
    let id: String
    let key: String
    let preview: String
    let kind: StructuredTreeKind
    let depth: Int
    let hasChildren: Bool
    let childCount: Int
    let copyValue: String
}

private enum StructuredTreeRowsBuilder {
    private static let maxRows = 2_000

    static func build(
        from root: StructuredPayloadValue,
        filter: String,
        overrides: [String: Bool]
    ) -> (rows: [StructuredTreeRow], matchCount: Int, isTruncated: Bool) {
        let query = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = query.isEmpty ? root : StructuredPayloadParser.filter(root, query: query) else {
            return ([], 0, false)
        }

        var rows: [StructuredTreeRow] = []
        var matchedCount = 0
        var isTruncated = false

        func append(_ current: StructuredPayloadValue, key: String, path: String, depth: Int, isRoot: Bool) {
            guard rows.count < maxRows else {
                isTruncated = true
                return
            }
            let childCount = childCount(for: current)
            rows.append(
                StructuredTreeRow(
                    id: path,
                    key: key,
                    preview: current.summary,
                    kind: StructuredTreeKind(value: current),
                    depth: depth,
                    hasChildren: childCount > 0,
                    childCount: childCount,
                    copyValue: current.copyValueText
                )
            )
            if !isRoot, !query.isEmpty {
                matchedCount += 1
            }
            guard childCount > 0 else { return }

            let expanded: Bool
            if !query.isEmpty {
                expanded = true
            } else if let override = overrides[path] {
                expanded = override
            } else if depth == 0 {
                expanded = true
            } else if depth == 1 {
                expanded = childCount <= Self.autoExpandedChildLimit
            } else {
                expanded = false
            }
            guard expanded else { return }

            let children = childRows(for: current)
            for (index, child) in children.enumerated() {
                if isTruncated { break }
                append(
                    child.value,
                    key: child.key,
                    path: "\(path)/\(index)",
                    depth: depth + 1,
                    isRoot: false
                )
            }
        }

        append(value, key: "Root", path: "root", depth: 0, isRoot: true)
        return (rows, query.isEmpty ? 0 : matchedCount, isTruncated)
    }

    private static func childCount(for value: StructuredPayloadValue) -> Int {
        switch value {
        case .object(let members): return members.count
        case .array(let items): return items.count
        case .string, .number, .bool, .null: return 0
        }
    }

    static let autoExpandedChildLimit = 40

    private static func childRows(for value: StructuredPayloadValue) -> [(key: String, value: StructuredPayloadValue)] {
        switch value {
        case .object(let members):
            return members.map { (key: $0.key, value: $0.value) }
        case .array(let items):
            return items.enumerated().map { (key: "[\($0.offset)]", value: $0.element) }
        case .string, .number, .bool, .null:
            return []
        }
    }

}

struct InspectorTreeView: View {
    let rawBody: HTTPBody
    let contentType: String?
    let contentEncoding: String?
    let cacheKey: String
    let emptyText: String
    @Binding var filterText: String
    @State private var presentation: PayloadPresentation?
    @State private var loadedKey: String?
    @State private var expansionOverrides: [String: Bool] = [:]
    @State private var selectedRowID: String?

    init(
        rawBody: HTTPBody,
        contentType: String?,
        contentEncoding: String?,
        cacheKey: String,
        emptyText: String,
        filterText: Binding<String>
    ) {
        self.rawBody = rawBody
        self.contentType = contentType
        self.contentEncoding = contentEncoding
        self.cacheKey = cacheKey
        self.emptyText = emptyText
        _filterText = filterText
        let cached = PayloadPresentationCache.shared.cached(for: cacheKey)
        _presentation = State(initialValue: cached)
        _loadedKey = State(initialValue: cached == nil ? nil : cacheKey)
    }

    var body: some View {
        Group {
            if rawBody.isEmpty {
                Text(emptyText)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 90, alignment: .center)
                    .padding(12)
                    .background(Theme.subtleFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else if let presentation, loadedKey == cacheKey {
                let type = (contentType ?? "").lowercased()
                let isFormBody = type.contains("application/x-www-form-urlencoded")
                    || type.contains("multipart/form-data")
                if isFormBody, let text = presentation.decodedBody.utf8Text {
                    // 表单类型（urlencoded / multipart）按 Form 键值表格展示，而不是树。
                    let rows = HTTPDisplayFormatter.formRows(text: text, contentType: contentType, masked: false)
                    VStack(alignment: .leading, spacing: 6) {
                        bodyTags(decodedBody: presentation.decodedBody)
                        if rows.isEmpty {
                            Text("没有解析到表单字段")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, minHeight: 90, alignment: .center)
                                .background(Theme.subtleFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        } else {
                            InspectorFilteredKeyValueView(
                                rows: rows,
                                emptyText: "没有表单字段",
                                placeholder: "筛选表单字段",
                                keyHeader: "键"
                            )
                        }
                    }
                } else if presentation.isBinary {
                    VStack(alignment: .leading, spacing: 8) {
                        bodyTags(decodedBody: presentation.decodedBody)
                        HStack(spacing: 7) {
                            Image(systemName: "info.circle")
                                .foregroundStyle(Theme.orange)
                            Text("\(presentation.mediaKind ?? "二进制")正文不支持 TreeView，可在 Body 页签查看十六进制预览。")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer()
                        }
                    }
                    .padding(8)
                    .background(Theme.subtleFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                } else if let structuredValue = presentation.structuredValue {
                    let result = StructuredTreeRowsBuilder.build(
                        from: structuredValue,
                        filter: filterText,
                        overrides: expansionOverrides
                    )
                    VStack(alignment: .leading, spacing: 6) {
                        bodyTags(decodedBody: presentation.decodedBody)
                        InspectorFilterField(
                            text: $filterText,
                            placeholder: "筛选字段或值",
                            matchCount: filterText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : result.matchCount
                        )
                        if result.rows.isEmpty {
                            Text("没有匹配的字段")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, minHeight: 90, alignment: .center)
                                .background(Theme.subtleFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        } else {
                            treeTable(result.rows, isTruncated: result.isTruncated)
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 7) {
                            Image(systemName: "info.circle")
                                .foregroundStyle(Theme.orange)
                            Text(
                                rawBody.isTruncated
                                    ? "正文预览已按「正文预览上限」截断，JSON 不完整无法解析 TreeView。可在设置里调大预览上限，或到 Body 页签查看已捕获部分。"
                                    : "TreeView 目前支持 JSON 和 Form 正文。当前内容可在 Body 页签查看格式化文本。"
                            )
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer()
                        }
                        InspectorTextView(
                            text: presentation.formattedText,
                            placeholder: emptyText
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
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
        .onChange(of: cacheKey) { _, _ in
            expansionOverrides = [:]
            selectedRowID = nil
        }
    }

    private var loadingPlaceholder: some View {
        VStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("正在解析正文…")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 120, alignment: .center)
        .background(Theme.subtleFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func bodyTags(decodedBody: HTTPBody) -> some View {
        HStack(spacing: 6) {
            if let contentType, !contentType.isEmpty {
                tag(contentType, color: Theme.textSecondary)
            }
            if let contentEncoding, !contentEncoding.isEmpty, decodedBody.data != rawBody.data {
                tag("\(contentEncoding) 已解压", color: Theme.green)
            }
            if rawBody.isTruncated {
                tag("预览已截断", color: Theme.orange)
            }
            Spacer()
            Text(DisplayFormatter.bytes(rawBody.byteCount))
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(.secondary)
        }
    }

    private func treeTable(_ rows: [StructuredTreeRow], isTruncated: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text("键")
                    .frame(width: 160, alignment: .leading)
                Text("值")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Theme.panelHeaderBackground)
            Divider()
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { row in
                        StructuredTreeRowView(
                            row: row,
                            isExpanded: isExpanded(row),
                            isSelected: selectedRowID == row.id,
                            onToggle: { toggle(row) },
                            onSelect: { selectedRowID = row.id }
                        )
                        Divider().opacity(0.25)
                    }
                }
            }
            if isTruncated {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(Theme.orange)
                    Text("正文较大，仅显示前 \(rows.count) 项，可使用上方筛选缩小范围")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Theme.orange.opacity(0.08))
            }
        }
        .background(Theme.panelBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 0.5)
        )
    }

    private func isExpanded(_ row: StructuredTreeRow) -> Bool {
        if !filterText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        if let override = expansionOverrides[row.id] {
            return override
        }
        if row.depth == 0 { return true }
        if row.depth == 1 { return row.childCount <= StructuredTreeRowsBuilder.autoExpandedChildLimit }
        return false
    }

    private func toggle(_ row: StructuredTreeRow) {
        guard row.hasChildren else { return }
        expansionOverrides[row.id] = !isExpanded(row)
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

private struct StructuredTreeRowView: View {
    let row: StructuredTreeRow
    let isExpanded: Bool
    let isSelected: Bool
    let onToggle: () -> Void
    let onSelect: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            HStack(alignment: .center, spacing: 6) {
                HStack(spacing: 3) {
                    Spacer().frame(width: CGFloat(row.depth) * 14)
                    if row.hasChildren {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 14, height: 20)
                    } else {
                        Color.clear.frame(width: 14, height: 20)
                    }
                    Text(row.key)
                        .font(.system(size: 10.5, weight: row.depth == 0 ? .semibold : .regular, design: .monospaced))
                        .foregroundStyle(Theme.keyText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                }
                .frame(width: 160, alignment: .leading)

                Text(row.preview)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(row.kind.color)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(selectionBackground)
        .contentShape(Rectangle())
        .onTapGesture {
            onSelect()
            if row.hasChildren {
                onToggle()
            }
        }
        .contextMenu {
            Button("复制 Key") {
                onSelect()
                copyToPasteboard(row.key)
            }
            Button(row.kind.isContainer ? "复制 Value（JSON）" : "复制 Value") {
                onSelect()
                copyToPasteboard(row.copyValue)
            }
        }
    }

    private var selectionBackground: Color {
        if isSelected {
            return Theme.rowSelected
        }
        return row.depth == 0 ? Theme.subtleFill : Color.clear
    }

    private func copyToPasteboard(_ value: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(value, forType: .string)
    }
}
