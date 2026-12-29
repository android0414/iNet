import PacketLensCore
import SwiftUI

// MARK: - Tab bar

struct ComposeTabBar: View {
    let title: String
    let tabs: [String]
    @Binding var selection: String

    var body: some View {
        HStack(spacing: 13) {
            Text(title)
                .font(.system(size: 12.5, weight: .bold))
                .foregroundStyle(Theme.textPrimary)
            ForEach(tabs, id: \.self) { tab in
                Button {
                    selection = tab
                } label: {
                    Text(tab)
                        .font(.system(size: 11.5, weight: selection == tab ? .semibold : .regular))
                        .foregroundStyle(selection == tab ? Theme.accent : Theme.textSecondary)
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Theme.panelHeaderBackground)
    }
}

// MARK: - Key-value table

struct ComposeKeyValueTableView: View {
    let rows: [ComposeKV]
    var isEditable: Bool = true
    let onKeyChange: (UUID, String) -> Void
    let onValueChange: (UUID, String) -> Void
    let onDelete: (UUID) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("键")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("值")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(width: 22, height: 1)
            }
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Theme.panelHeaderBackground)

            Divider().opacity(0.45)

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        let isPlaceholder = row.isBlank && index == rows.count - 1
                        rowView(row: row, isPlaceholder: isPlaceholder)
                        Divider().opacity(0.22)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .defaultScrollAnchor(.top)
            .background(Theme.codeBackground)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.codeBackground)
    }

    @ViewBuilder
    private func rowView(row: ComposeKV, isPlaceholder: Bool) -> some View {
        HStack(spacing: 8) {
            if isEditable {
                TextField(
                    "",
                    text: Binding(
                        get: { row.key },
                        set: { onKeyChange(row.id, $0) }
                    ),
                    prompt: isPlaceholder ? Text("新 Key…") : nil
                )
                .textFieldStyle(.plain)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(Theme.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)

                TextField(
                    "",
                    text: Binding(
                        get: { row.value },
                        set: { onValueChange(row.id, $0) }
                    ),
                    prompt: isPlaceholder ? Text("新 Value…") : nil
                )
                .textFieldStyle(.plain)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(Theme.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)

                if isPlaceholder {
                    Color.clear.frame(width: 22, height: 1)
                } else {
                    Button {
                        onDelete(row.id)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textTertiary)
                    }
                    .buttonStyle(.plain)
                    .frame(width: 22)
                    .help("删除")
                }
            } else {
                Text(row.key)
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.keyText)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(row.value)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Theme.valueText)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(width: 22, height: 1)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5.5)
    }
}

// MARK: - Body editor

struct ComposeBodyEditorView: View {
    @ObservedObject var state: ComposeRequestState
    var isEditable: Bool = true
    var focusToken: Int = 0
    @State private var searchText = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 6, height: 6)
                Text(state.bodyStatus.label)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(statusColor)
                Spacer()
                Text("\(lineCount) 行 · \(state.bodyText.utf8.count) B")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Theme.textTertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Theme.panelHeaderBackground)
            Divider().opacity(0.35)

            if state.isJSONBody {
                JSONCodeEditorView(
                    text: Binding(
                        get: { state.bodyText },
                        set: { state.setBody($0) }
                    ),
                    isEditable: isEditable,
                    searchText: $searchText,
                    defaultCollapsedLevel: 0,
                    placeholder: "JSON 请求正文",
                    focusToken: focusToken
                )
            } else {
                LineNumberedTextEditor(
                    text: Binding(
                        get: { state.bodyText },
                        set: { state.setBody($0) }
                    ),
                    isEditable: isEditable,
                    focusToken: focusToken
                )
            }
            if let message = state.bodyValidationMessage {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text("JSON 格式错误：\(message)")
                    Spacer(minLength: 0)
                }
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.red)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Theme.red.opacity(0.08))
            }
        }
    }

    private var lineCount: Int {
        state.bodyText.isEmpty ? 0 : state.bodyText.components(separatedBy: "\n").count
    }

    private var statusColor: Color {
        switch state.bodyStatus {
        case .validJSON, .form: Theme.green
        case .invalidJSON: Theme.red
        case .empty, .text: Theme.textTertiary
        }
    }
}

// MARK: - Raw request editor

struct ComposeRawRequestView: View {
    @ObservedObject var state: ComposeRequestState
    var isEditable: Bool = true
    var showsTemplateMenu: Bool = true
    var onTemplate: ((ComposeTemplate) -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Circle()
                    .fill(state.rawIsValid ? Theme.green : Theme.red)
                    .frame(width: 6, height: 6)
                Text(state.rawIsValid ? "Valid Request HTTP Message" : "Invalid Request HTTP Message")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(state.rawIsValid ? Theme.green : Theme.red)
                Spacer()
                if showsTemplateMenu, let onTemplate {
                    ComposeTemplateMenuButton(onSelect: onTemplate)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Theme.panelHeaderBackground)
            Divider().opacity(0.35)

            LineNumberedTextEditor(
                text: Binding(
                    get: { state.rawText },
                    set: {
                        state.rawText = $0
                        state.applyRaw()
                    }
                ),
                isEditable: isEditable
            )
        }
    }
}

// MARK: - Request panel

struct ComposeRequestPanelView: View {
    @ObservedObject var state: ComposeRequestState
    @Binding var tab: ComposeRequestTab
    var isEditable: Bool = true
    var showsTemplateMenu: Bool = true
    var onTemplate: ((ComposeTemplate) -> Void)?
    @State private var bodyFocusToken = 0

    /// multipart/form-data 的 Form 页签没有意义（无法映射为键值表），直接隐藏，
    /// 让用户只在 Body 里改请求参数。
    private var visibleTabs: [ComposeRequestTab] {
        ComposeRequestTab.allCases.filter { tab in
            if tab == .form, state.isMultipartBody { return false }
            return true
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ComposeTabBar(
                title: "Request",
                tabs: visibleTabs.map(\.rawValue),
                selection: tabStringBinding
            )
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.panelBackground)
        .onChange(of: tab) { _, newTab in
            if newTab == .body { bodyFocusToken += 1 }
        }
        .onChange(of: state.isMultipartBody) { _, multipart in
            if multipart, tab == .form {
                tab = .body
            }
        }
        .onAppear {
            if state.isMultipartBody, tab == .form {
                tab = .body
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch tab {
        case .header:
            ComposeKeyValueTableView(
                rows: state.headerRows,
                isEditable: isEditable,
                onKeyChange: { state.updateRowKey(kind: .header, id: $0, value: $1) },
                onValueChange: { state.updateRowValue(kind: .header, id: $0, value: $1) },
                onDelete: { state.deleteRow(kind: .header, id: $0) }
            )
        case .query:
            ComposeKeyValueTableView(
                rows: state.queryRows,
                isEditable: isEditable,
                onKeyChange: { state.updateRowKey(kind: .query, id: $0, value: $1) },
                onValueChange: { state.updateRowValue(kind: .query, id: $0, value: $1) },
                onDelete: { state.deleteRow(kind: .query, id: $0) }
            )
        case .body:
            ComposeBodyEditorView(state: state, isEditable: isEditable, focusToken: bodyFocusToken)
        case .form:
            if state.canEditForm || !isEditable {
                ComposeKeyValueTableView(
                    rows: state.canEditForm ? state.formRows : [ComposeKV()],
                    isEditable: isEditable && state.canEditForm,
                    onKeyChange: { state.updateRowKey(kind: .form, id: $0, value: $1) },
                    onValueChange: { state.updateRowValue(kind: .form, id: $0, value: $1) },
                    onDelete: { state.deleteRow(kind: .form, id: $0) }
                )
            } else {
                formConversionHint
            }
        case .raw:
            ComposeRawRequestView(
                state: state,
                isEditable: isEditable,
                showsTemplateMenu: showsTemplateMenu && isEditable,
                onTemplate: onTemplate
            )
        }
    }

    private var formConversionHint: some View {
        VStack(spacing: 10) {
            Image(systemName: "list.bullet.rectangle")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(Theme.textTertiary)
            Text("当前 Body 不是 application/x-www-form-urlencoded 表单")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
            Text("可以在 Header 中添加对应 Content-Type，或把当前 Body 转为空表单后编辑。")
                .font(.system(size: 11))
                .foregroundStyle(Theme.textTertiary)
                .multilineTextAlignment(.center)
            if isEditable {
                Button("转换为表单") {
                    state.convertBodyToForm()
                }
                .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(20)
        .background(Theme.codeBackground)
    }

    private var tabStringBinding: Binding<String> {
        Binding(
            get: { tab.rawValue },
            set: { raw in
                if let parsed = ComposeRequestTab(rawValue: raw) {
                    tab = parsed
                    if parsed == .raw {
                        state.refreshRawText()
                    }
                }
            }
        )
    }
}

// MARK: - Response panel

struct ComposeResponsePanelView: View {
    @ObservedObject var state: ComposeResponseState
    @Binding var tab: ComposeResponseTab
    var isEditable: Bool = true
    var subtitle: String?
    @State private var bodyFocusToken = 0
    @State private var bodySearchText = ""
    @State private var editorController = JSONCodeEditorController()

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.panelBackground)
        .onChange(of: tab) { _, newTab in
            if newTab == .body { bodyFocusToken += 1 }
        }
    }

    private var header: some View {
        HStack(spacing: 13) {
            Text("Response")
                .font(.system(size: 12.5, weight: .bold))
                .foregroundStyle(Theme.textPrimary)
            ForEach(ComposeResponseTab.allCases) { item in
                Button {
                    tab = item
                    if item == .raw {
                        state.refreshRawText()
                    }
                } label: {
                    Text(item.rawValue)
                        .font(.system(size: 11.5, weight: tab == item ? .semibold : .regular))
                        .foregroundStyle(tab == item ? Theme.accent : Theme.textSecondary)
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 4)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Theme.textTertiary)
            }
            ComposeStatusBadge(statusCode: state.statusCode, reason: state.reason)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6.5)
        .background(Theme.panelHeaderBackground)
    }

    @ViewBuilder
    private var content: some View {
        switch tab {
        case .header:
            ComposeKeyValueTableView(
                rows: state.headerRows,
                isEditable: isEditable,
                onKeyChange: { state.updateRowKey(id: $0, value: $1) },
                onValueChange: { state.updateRowValue(id: $0, value: $1) },
                onDelete: { state.deleteRow(id: $0) }
            )
        case .body:
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(bodyStatusColor)
                        .frame(width: 6, height: 6)
                    Text(state.bodyStatus.label)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(bodyStatusColor)
                    Spacer()
                    Text("\(lineCount) 行 · \(state.bodyText.utf8.count) B")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Theme.textTertiary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Theme.panelHeaderBackground)
                Divider().opacity(0.35)
                if state.isJSONBody {
                    JSONCodeEditorView(
                        text: Binding(
                            get: { state.bodyText },
                            set: { state.setBody($0) }
                        ),
                        isEditable: isEditable,
                        searchText: $bodySearchText,
                        defaultCollapsedLevel: 0,
                        placeholder: "JSON 响应正文",
                        focusToken: bodyFocusToken,
                        controller: editorController
                    )
                } else {
                    LineNumberedTextEditor(
                        text: Binding(
                            get: { state.bodyText },
                            set: { state.setBody($0) }
                        ),
                        isEditable: isEditable,
                        focusToken: bodyFocusToken
                    )
                }
                if let message = state.bodyValidationMessage {
                    HStack(spacing: 5) {
                        Image(systemName: "exclamationmark.triangle.fill")
                        Text("JSON 格式错误：\(message)")
                        Spacer(minLength: 0)
                    }
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.red)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Theme.red.opacity(0.08))
                }
            }
        case .raw:
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(state.rawIsValid ? Theme.green : Theme.red)
                        .frame(width: 6, height: 6)
                    Text(state.rawIsValid ? "Valid Response HTTP Message" : "Invalid Response HTTP Message")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(state.rawIsValid ? Theme.green : Theme.red)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Theme.panelHeaderBackground)
                Divider().opacity(0.35)
                LineNumberedTextEditor(
                    text: Binding(
                        get: { state.rawText },
                        set: {
                            state.rawText = $0
                            state.applyRaw()
                        }
                    ),
                    isEditable: isEditable
                )
            }
        }
    }

    private var lineCount: Int {
        state.bodyText.isEmpty ? 0 : state.bodyText.components(separatedBy: "\n").count
    }

    private var bodyStatusColor: Color {
        switch state.bodyStatus {
        case .validJSON: Theme.green
        case .invalidJSON: Theme.red
        case .empty, .form, .text: Theme.textTertiary
        }
    }
}

// MARK: - Shared small views

struct ComposeStatusBadge: View {
    let statusCode: Int
    let reason: String

    var body: some View {
        Text(label)
            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color, in: Capsule())
    }

    private var label: String {
        let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return "\(statusCode)"
        }
        return "\(statusCode) \(trimmed)"
    }

    private var color: Color {
        switch statusCode {
        case 100..<300: Theme.green
        case 300..<400: Theme.statusRedirect
        case 400..<500: Theme.orange
        default: Theme.red
        }
    }
}

struct ComposeTemplateMenuButton: View {
    let onSelect: (ComposeTemplate) -> Void

    var body: some View {
        Menu {
            ForEach(ComposeTemplate.allCases) { template in
                Button(template.rawValue) {
                    onSelect(template)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text("模板")
                    .font(.system(size: 10.5, weight: .medium))
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("套用请求模板")
    }
}
