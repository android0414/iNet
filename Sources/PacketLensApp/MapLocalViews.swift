import AppKit
import PacketLensCore
import SwiftUI

struct MapLocalManagerView: View {
    @EnvironmentObject private var model: AppModel
    @PanelDismiss private var dismiss
    @State private var selectedRuleID: UUID?

    private var rules: [MapLocalRule] {
        model.mappingConfig.localRules
    }

    private var selectedRule: MapLocalRule? {
        guard let selectedRuleID else { return nil }
        return rules.first { $0.id == selectedRuleID }
    }

    private var selectedRuleIndex: Int? {
        guard let selectedRuleID else { return nil }
        return rules.firstIndex { $0.id == selectedRuleID }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            infoBar
            tableHeader
            Divider()

            if rules.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rules) { rule in
                            ruleRow(rule)
                            Divider().opacity(0.35)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .top)
                }
                .defaultScrollAnchor(.top)
            }

            Divider()
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .focusEffectDisabled()
        .background(Theme.panelBackground)
    }

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(LinearGradient(colors: [Theme.orange, Color(red: 0.95, green: 0.35, blue: 0.18)], startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "arrow.down.doc.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 40, height: 40)

            VStack(alignment: .leading, spacing: 2) {
                Text("本地映射")
                    .font(.system(size: 18, weight: .bold))
                Text("映射本地文件或目录作为匹配请求的响应")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("启用本地映射工具", isOn: Binding(
                get: { model.mappingConfig.mapLocalEnabled },
                set: { model.setMapLocalEnabled($0) }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(Theme.orange)
            Button("完成") {
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
        }
        .padding(16)
        .background(Theme.sidebarBackground)
    }

    private var infoBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle")
                .foregroundStyle(.secondary)
            Text("自上向下匹配规则。使用列表下方的上下按钮调整优先级。命中第一条启用规则后，代理直接返回本地内容，不再请求上游。")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
    }

    private var tableHeader: some View {
        HStack(spacing: 10) {
            Text("启用").frame(width: 36, alignment: .center)
            Text("名称").frame(width: 118, alignment: .leading)
            Text("方法").frame(width: 66, alignment: .leading)
            Text("匹配规则").frame(maxWidth: .infinity, alignment: .leading)
            Text("映射到").frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 10.5, weight: .semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Theme.sidebarBackground.opacity(0.7))
    }

    private func ruleRow(_ rule: MapLocalRule) -> some View {
        let selected = selectedRuleID == rule.id
        return HStack(spacing: 10) {
            Toggle("", isOn: Binding(
                get: { rule.isEnabled },
                set: { model.setLocalRuleEnabled(id: rule.id, enabled: $0) }
            ))
            .labelsHidden()
            .toggleStyle(.checkbox)
            .frame(width: 36)

            Text(rule.name.isEmpty ? "无题" : rule.name)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .frame(width: 118, alignment: .leading)

            Text(rule.method)
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Theme.accent.opacity(0.12), in: Capsule())
                .frame(width: 66, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                Text("\(rule.matchType == .wildcard ? "Wildcard" : "Exact"): \(rule.matchPattern)")
                    .font(.system(size: 11.2, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if rule.includeSubpaths {
                    Text("包含所有子路径")
                        .font(.system(size: 9.2))
                        .foregroundStyle(Theme.teal)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Label(
                rule.pathSummary,
                systemImage: rule.targetType == .directory
                    ? "folder"
                    : (rule.path.isEmpty ? "doc.text" : "doc")
            )
                .font(.system(size: 10.8, design: .monospaced))
                .foregroundStyle(rule.hasConfiguredContent ? Theme.textSecondary : Theme.orange)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(rule.pathSummary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(selected ? Theme.selection : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture {
            selectedRuleID = rule.id
        }
        .onTapGesture(count: 2) {
            selectedRuleID = rule.id
            PanelWindowController.shared.presentMapLocalEditor(model: model, rule: rule)
        }
        .contextMenu {
            Button("编辑") {
                selectedRuleID = rule.id
                PanelWindowController.shared.presentMapLocalEditor(model: model, rule: rule)
            }
            Button("复制") {
                model.duplicateLocalRule(id: rule.id)
            }
            Divider()
            Button("上移") {
                model.moveLocalRule(id: rule.id, by: -1)
            }
            .disabled(rules.first?.id == rule.id)
            Button("下移") {
                model.moveLocalRule(id: rule.id, by: 1)
            }
            .disabled(rules.last?.id == rule.id)
            Divider()
            Button(rule.isEnabled ? "禁用" : "启用") {
                model.setLocalRuleEnabled(id: rule.id, enabled: !rule.isEnabled)
            }
            Divider()
            Button("删除", role: .destructive) {
                model.deleteLocalRule(id: rule.id)
                if selectedRuleID == rule.id { selectedRuleID = nil }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "arrow.down.doc")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.tertiary)
            Text("还没有本地映射规则")
                .font(.system(size: 15, weight: .semibold))
            Text("把请求映射到本地 JSON、HTML、图片或目录，适合离线联调和固定响应。")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Button("新建规则") {
                PanelWindowController.shared.presentMapLocalEditor(model: model, rule: MapLocalRule.newRule())
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.orange)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(30)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button {
                PanelWindowController.shared.presentMapLocalEditor(model: model, rule: MapLocalRule.newRule())
            } label: {
                Image(systemName: "plus")
            }
            .keyboardShortcut("n", modifiers: .command)
            .help("新建规则（⌘N）")

            Button {
                if let selectedRuleID {
                    model.deleteLocalRule(id: selectedRuleID)
                    self.selectedRuleID = nil
                }
            } label: {
                Image(systemName: "minus")
            }
            .disabled(selectedRule == nil)
            .help("删除（⌫）")

            Button {
                if let selectedRuleID {
                    model.moveLocalRule(id: selectedRuleID, by: -1)
                }
            } label: {
                Image(systemName: "arrow.up")
            }
            .disabled(selectedRuleIndex == nil || selectedRuleIndex == 0)
            .help("上移，提高匹配优先级")

            Button {
                if let selectedRuleID {
                    model.moveLocalRule(id: selectedRuleID, by: 1)
                }
            } label: {
                Image(systemName: "arrow.down")
            }
            .disabled(selectedRuleIndex == nil || selectedRuleIndex == rules.count - 1)
            .help("下移，降低匹配优先级")

            Button("编辑") {
                if let selectedRule {
                    PanelWindowController.shared.presentMapLocalEditor(model: model, rule: selectedRule)
                }
            }
            .disabled(selectedRule == nil)
            .keyboardShortcut(.return, modifiers: .command)

            Button("复制") {
                if let selectedRuleID {
                    model.duplicateLocalRule(id: selectedRuleID)
                }
            }
            .disabled(selectedRule == nil)
            .keyboardShortcut("d", modifiers: .command)

            Spacer()
            Text("\(rules.count) 条规则 · \(rules.filter(\.isEnabled).count) 条启用")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
            Button("完成") {
                dismiss()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Theme.sidebarBackground)
    }
}

struct MapLocalEditorView: View {
    @EnvironmentObject private var model: AppModel
    @PanelDismiss private var dismiss
    @State private var draft: MapLocalRule
    @State private var responseText = ""
    @State private var responseSearchText =
        ProcessInfo.processInfo.environment["PACKETLENS_SNAPSHOT_BODY_FILTER"] ?? ""
    @State private var usesJSONEditor = false
    @State private var editorController = JSONCodeEditorController()
    @State private var autoFormatJSON = true
    @State private var bodyLineCount = 0
    @State private var bodyByteCount = 0
    @State private var hasResponseContent = false
    @State private var jsonValidationError: String?
    @State private var validationTask: Task<Void, Never>?
    @State private var directoryPreviewText = ""
    @State private var previewIsHTTPMessage = false
    @State private var previewFileExists = false
    @State private var loadedFilePath = ""
    @State private var originalLoadedText = ""
    @State private var saveError: String?

    init(rule: MapLocalRule) {
        _draft = State(initialValue: rule)
    }

    private var trimmedPath: String {
        draft.path.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedPattern: String {
        draft.matchPattern.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var hasResponseText: Bool { hasResponseContent }

    private var canSave: Bool {
        guard !trimmedPattern.isEmpty else { return false }
        if draft.targetType == .directory {
            return previewFileExists
        }
        if trimmedPath.isEmpty {
            return hasResponseText
        }
        return previewFileExists || hasResponseText
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    matchSection
                    mappingSection
                    responseSection
                }
                .padding(18)
            }
            Divider()
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .focusEffectDisabled()
        .background(Theme.panelBackground)
        .onAppear { loadInitialContent() }
        .onChange(of: draft.targetType) { _, _ in handleTargetTypeChange() }
        .onChange(of: draft.path) { _, _ in handlePathChange() }
        .onChange(of: responseText) { _, newValue in
            handleResponseTextChange(newValue)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.doc.fill")
                .font(.system(size: 17))
                .foregroundStyle(Theme.icon)
            VStack(alignment: .leading, spacing: 2) {
                Text("Map Local Editor · \(draft.name.isEmpty ? "无题" : draft.name)")
                    .font(.system(size: 16, weight: .bold))
                Text("把匹配请求映射到本地文件、目录或内联响应")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            // 顶部保存按钮：底部保存按钮的快捷入口，按钮内标注 ⌘S 便于发现。
            Button {
                saveDraft()
            } label: {
                HStack(spacing: 6) {
                    Text("保存")
                    ShortcutKeyBadge(text: "⌘S")
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .controlSize(.small)
            .disabled(!canSave)
            .help("保存映射（⌘S）")
        }
        .padding(16)
        .background(Theme.sidebarBackground)
    }

    private var matchSection: some View {
        SectionCard(title: "匹配规则") {
            VStack(alignment: .leading, spacing: 10) {
                LabeledContent("名称") {
                    TextField("无题", text: $draft.name)
                        .textFieldStyle(.roundedBorder)
                }
                LabeledContent("网址") {
                    TextField("api.example.com 或 *.example.com/api/*", text: $draft.matchPattern)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5, design: .monospaced))
                }
                HStack(spacing: 14) {
                    Picker("方法", selection: $draft.method) {
                        ForEach(MappingEngine.methods, id: \.self) { method in
                            Text(method).tag(method)
                        }
                    }
                    .frame(width: 150)

                    Picker("匹配方式", selection: $draft.matchType) {
                        ForEach(MappingMatchType.allCases) { type in
                            Text(type.title).tag(type)
                        }
                    }
                    .frame(width: 210)

                    Toggle("包含此 URL 的所有子路径", isOn: $draft.includeSubpaths)
                        .toggleStyle(.checkbox)
                    Spacer()
                }
                Text("通配符支持 * 和 ?。仅填写主机名时，会匹配该主机下的任意路径与端口。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var mappingSection: some View {
        SectionCard(title: "映射到") {
            VStack(alignment: .leading, spacing: 10) {
                Picker("映射类型", selection: $draft.targetType) {
                    ForEach(MapLocalTargetType.allCases) { type in
                        Text(type.title).tag(type)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 240)

                HStack {
                    Toggle("启用此映射", isOn: $draft.isEnabled)
                        .toggleStyle(.checkbox)
                    Spacer()
                }

                HStack(spacing: 8) {
                    Text(draft.targetType == .file ? "文件或响应" : "本地目录")
                        .font(.system(size: 11.5, weight: .semibold))
                        .frame(width: 72, alignment: .leading)
                    TextField(
                        draft.targetType == .file
                            ? "选择文件路径，或留空直接粘贴响应内容"
                            : "选择本地目录路径",
                        text: $draft.path
                    )
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
                    .onSubmit { handlePathChange(force: true) }
                    if draft.targetType == .file, !trimmedPath.isEmpty {
                        Button("清空") {
                            draft.path = ""
                            loadedFilePath = ""
                            previewFileExists = false
                        }
                        .controlSize(.small)
                        .help("清空路径后可将粘贴内容作为内联响应保存")
                    }
                    Button(draft.targetType == .file ? "选择文件…" : "选择目录…") {
                        choosePath()
                    }
                }

                HStack(spacing: 7) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 7, height: 7)
                    Text(statusText)
                        .font(.system(size: 11))
                        .foregroundStyle(statusColor)
                    Spacer()
                }

                Text("可直接在下方编辑响应。选择文件时保存会写回文件；文件路径留空时，可粘贴 JSON 或完整 HTTP 消息并以内联内容保存。目录映射按请求路径查找相对文件，根路径使用 index.html。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var responseSection: some View {
        SectionCard(title: "响应内容") {
            if draft.targetType == .directory {
                directoryPreview
            } else {
                editableResponseEditor
            }
        }
    }

    private var editableResponseEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("可直接编辑，支持粘贴 JSON 或完整 HTTP 响应")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(lineCount) 行 · \(bodyByteCount) B")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
                Toggle("自动格式化", isOn: $autoFormatJSON)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .help("粘贴或加载 JSON 时自动格式化")
                Button("格式化") {
                    formatResponseJSON()
                }
                .controlSize(.small)
                .disabled(responseText.isEmpty)
                .help("按标准缩进重新格式化 JSON，保留字段原始顺序（⌘⇧F）")
                .keyboardShortcut("f", modifiers: [.command, .shift])
                Button {
                    pasteFromPasteboard()
                } label: {
                    Label("粘贴", systemImage: "doc.on.clipboard")
                }
                .controlSize(.small)
                Button("清空") {
                    responseText = ""
                    responseSearchText = ""
                    usesJSONEditor = false
                    jsonValidationError = nil
                }
                .controlSize(.small)
                .disabled(responseText.isEmpty)
            }

            if let error = jsonValidationError {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                    Text("JSON 格式错误：\(error)")
                        .font(.system(size: 10.5, weight: .medium))
                        .lineLimit(2)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Theme.red)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Theme.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }

            if usesJSONEditor {
                JSONCodeEditorView(
                    text: $responseText,
                    isEditable: true,
                    searchText: $responseSearchText,
                    defaultCollapsedLevel: 0,
                    placeholder: "在这里粘贴 JSON，支持折叠、编辑和搜索…",
                    controller: editorController
                )
                .frame(height: 350)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Theme.hairline, lineWidth: 1)
                )
            } else {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $responseText)
                        .font(.system(size: 11.2, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .background(Color.clear)

                    if responseText.isEmpty {
                        Text("在这里粘贴 JSON，或输入完整 HTTP 响应（以 HTTP/1.1 200 OK 开头）…")
                            .font(.system(size: 11.2, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .padding(.leading, 13)
                            .padding(.top, 9)
                            .allowsHitTesting(false)
                    }
                }
                .frame(height: 350)
                .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Theme.hairline, lineWidth: 1)
                )
            }
        }
    }

    @ViewBuilder
    private var directoryPreview: some View {
        if directoryPreviewText.isEmpty {
            Text(trimmedPath.isEmpty ? "选择目录后显示目录内容" : "目录不存在或无法读取")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 180, alignment: .center)
                .background(Theme.subtleFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else {
            ScrollView([.vertical, .horizontal]) {
                Text(directoryPreviewText)
                    .font(.system(size: 10.8, design: .monospaced))
                    .lineSpacing(2)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(10)
            }
            .frame(height: 220)
            .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Theme.hairline, lineWidth: 1)
            )
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text(formatLabel)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(previewIsHTTPMessage ? Theme.green : .secondary)
            Spacer()
            if let saveError {
                Text(saveError)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.red)
                    .lineLimit(2)
            }
            Button("取消") {
                dismiss()
            }
            // 保留原有 ⌘S 快捷保存；按钮文案同步标注快捷键。
            Button("保存映射 (⌘S)") {
                saveDraft()
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .keyboardShortcut("s", modifiers: .command)
            .help("保存映射（⌘S）")
            .disabled(!canSave)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Theme.sidebarBackground)
    }

    private var formatLabel: String {
        if draft.targetType == .directory {
            return "目录映射"
        }
        if previewIsHTTPMessage {
            return "HTTP 消息格式"
        }
        if usesJSONEditor {
            return "JSON 响应正文"
        }
        return "原始响应正文"
    }

    private var lineCount: Int {
        bodyLineCount
    }

    private var statusText: String {
        switch draft.targetType {
        case .directory:
            if trimmedPath.isEmpty { return "尚未选择目录" }
            return previewFileExists ? "目录映射已就绪" : "路径不存在"
        case .file:
            if trimmedPath.isEmpty {
                return hasResponseText ? "内联响应已就绪，保存后生效" : "选择文件，或直接粘贴 JSON / HTTP 响应"
            }
            if previewFileExists {
                return previewIsHTTPMessage
                    ? "已加载文件，可直接编辑并写回（HTTP 消息格式）"
                    : "已加载文件，可直接编辑并写回"
            }
            return hasResponseText ? "路径不存在，保存时将尝试创建文件" : "路径不存在"
        }
    }

    private var statusColor: Color {
        switch draft.targetType {
        case .directory:
            return previewFileExists ? Theme.green : Theme.orange
        case .file:
            if trimmedPath.isEmpty {
                return hasResponseText ? Theme.green : Theme.orange
            }
            return previewFileExists ? Theme.green : Theme.orange
        }
    }

    private func choosePath() {
        let panel = NSOpenPanel()
        panel.title = draft.targetType == .file ? "选择本地映射文件" : "选择本地映射目录"
        panel.canChooseFiles = draft.targetType == .file
        panel.canChooseDirectories = draft.targetType == .directory
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            draft.path = url.path
            handlePathChange(force: true)
        }
    }

    private func pasteFromPasteboard() {
        guard let text = NSPasteboard.general.string(forType: .string) else { return }
        applyLoadedResponseText(text)
        saveError = nil
    }

    private func formatResponseJSON() {
        // Always format what the user currently sees in the editor: the AppKit text view
        // can be ahead of the SwiftUI binding while typing or composing with an IME.
        let source = editorController.commitAndReadText() ?? responseText
        if source != responseText {
            responseText = source
        }
        switch JSONCodeFormatter.validate(source) {
        case .success(let formatted):
            responseText = formatted
            usesJSONEditor = true
            jsonValidationError = nil
            saveError = nil
        case .failure(let error):
            let message = draft.targetType == .file
                ? "当前内容不是合法的 JSON：\(error)"
                : "当前内容不是合法的 JSON 对象或数组"
            saveError = message
            jsonValidationError = error.description
        }
    }

    private func loadInitialContent() {
        saveError = nil
        if draft.targetType == .directory {
            loadDirectoryPreview()
            return
        }
        if !trimmedPath.isEmpty {
            handlePathChange(force: true)
        } else {
            previewFileExists = false
            let inlineBody = draft.inlineBody ?? ""
            originalLoadedText = inlineBody
            applyLoadedResponseText(inlineBody)
        }
    }

    private func handleTargetTypeChange() {
        saveError = nil
        if draft.targetType == .directory {
            loadDirectoryPreview()
        } else {
            handlePathChange(force: false)
            if responseText.isEmpty, let inlineBody = draft.inlineBody {
                originalLoadedText = inlineBody
                applyLoadedResponseText(inlineBody)
            }
        }
    }

    private func handlePathChange(force: Bool = false) {
        saveError = nil
        if draft.targetType == .directory {
            loadDirectoryPreview()
            return
        }
        if trimmedPath.isEmpty {
            previewFileExists = false
            loadedFilePath = ""
            previewIsHTTPMessage = responseText.hasPrefix("HTTP/")
            return
        }

        let expanded = (trimmedPath as NSString).expandingTildeInPath
        let exists = FileManager.default.fileExists(atPath: expanded)
        previewFileExists = exists

        guard exists else {
            previewIsHTTPMessage = responseText.hasPrefix("HTTP/")
            return
        }

        if force || loadedFilePath != expanded {
            do {
                let data = try Data(contentsOf: URL(fileURLWithPath: expanded))
                let rawText = decodeText(data)
                originalLoadedText = rawText
                applyLoadedResponseText(rawText)
                loadedFilePath = expanded
            } catch {
                responseText = ""
                usesJSONEditor = false
                previewIsHTTPMessage = false
                saveError = "读取文件失败：\(error.localizedDescription)"
            }
        } else {
            previewIsHTTPMessage = responseText.hasPrefix("HTTP/")
        }
    }

    private func applyLoadedResponseText(_ rawText: String) {
        previewIsHTTPMessage = MapLocalResponseResolver.looksLikeHTTPMessageText(rawText)
        let prefix = rawText.prefix(64)
        let looksJSON = !previewIsHTTPMessage
            && prefix.drop(while: { $0.isWhitespace }).first.map { $0 == "{" || $0 == "[" } == true
        usesJSONEditor = looksJSON
        if looksJSON, autoFormatJSON {
            switch JSONCodeFormatter.validate(rawText) {
            case .success(let formatted):
                responseText = formatted
                jsonValidationError = nil
            case .failure(let error):
                responseText = rawText
                jsonValidationError = error.description
            }
            usesJSONEditor = true
        } else {
            responseText = rawText
            if !looksJSON { jsonValidationError = nil }
        }
    }

    private func handleResponseTextChange(_ newValue: String) {
        // Keep per-keystroke work O(1): line/byte counts are recomputed in the debounced
        // validation pass instead of scanning a multi-megabyte body on every keystroke.
        guard !newValue.isEmpty else {
            hasResponseContent = false
            bodyLineCount = 0
            bodyByteCount = 0
            previewIsHTTPMessage = false
            usesJSONEditor = false
            jsonValidationError = nil
            validationTask?.cancel()
            return
        }
        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
        hasResponseContent = !trimmed.isEmpty
        let prefix = newValue.prefix(64)
        previewIsHTTPMessage = draft.targetType == .file && prefix.hasPrefix("HTTP/")
        let looksJSON = !previewIsHTTPMessage && prefix.drop(while: { $0.isWhitespace }).first.map { $0 == "{" || $0 == "[" } == true
        let wasUsingJSONEditor = usesJSONEditor
        if looksJSON, !usesJSONEditor {
            usesJSONEditor = true
        }
        if !looksJSON, !previewIsHTTPMessage {
            usesJSONEditor = false
            jsonValidationError = nil
        }
        saveError = nil
        // Auto-format newly pasted / loaded JSON (not on every keystroke, which would
        // move the caret and make editing laggy).
        if looksJSON, autoFormatJSON, !wasUsingJSONEditor,
           case .success(let formatted) = JSONCodeFormatter.validate(newValue),
           formatted != newValue {
            responseText = formatted
            jsonValidationError = nil
            return
        }
        scheduleValidation(for: newValue, looksJSON: looksJSON)
    }

    private func scheduleValidation(for text: String, looksJSON: Bool) {
        validationTask?.cancel()
        guard looksJSON else {
            jsonValidationError = nil
            return
        }
        validationTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 320_000_000)
            guard !Task.isCancelled, responseText == text else { return }
            bodyLineCount = text.isEmpty ? 0 : text.utf8.reduce(1) { count, byte in
                count + (byte == 10 ? 1 : 0)
            }
            bodyByteCount = text.utf8.count
            switch JSONCodeFormatter.validate(text) {
            case .success:
                jsonValidationError = nil
            case .failure(let error):
                jsonValidationError = error.description
            }
        }
    }

    private func loadDirectoryPreview() {
        guard !trimmedPath.isEmpty else {
            previewFileExists = false
            directoryPreviewText = ""
            previewIsHTTPMessage = false
            return
        }
        let expanded = (trimmedPath as NSString).expandingTildeInPath
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        previewFileExists = fileManager.fileExists(atPath: expanded, isDirectory: &isDirectory) && isDirectory.boolValue
        previewIsHTTPMessage = false
        guard previewFileExists else {
            directoryPreviewText = ""
            return
        }
        let entries = (try? fileManager.contentsOfDirectory(atPath: expanded))?.sorted().prefix(40) ?? []
        directoryPreviewText = "目录映射\n请求路径将映射到该目录下的相对文件。\n请求 / 时使用 index.html。\n\n" + entries.joined(separator: "\n")
    }

    private func decodeText(_ data: Data) -> String {
        String(data: data, encoding: .utf8)
            ?? data.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    private func saveDraft() {
        saveError = nil
        guard !trimmedPattern.isEmpty else {
            saveError = "请填写匹配网址"
            return
        }

        if draft.targetType == .file {
            if trimmedPath.isEmpty {
                guard hasResponseText else {
                    saveError = "请选择文件或粘贴响应内容"
                    return
                }
                draft.path = ""
                draft.inlineBody = responseText
                originalLoadedText = responseText
            } else {
                let expanded = (trimmedPath as NSString).expandingTildeInPath
                let url = URL(fileURLWithPath: expanded)
                var isDirectory: ObjCBool = false
                if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
                    saveError = "映射目标是一个目录，请选择文件路径或改为目录映射"
                    return
                }
                let parent = url.deletingLastPathComponent()
                guard FileManager.default.fileExists(atPath: parent.path) else {
                    saveError = "目标文件所在目录不存在"
                    return
                }
                do {
                    let needsWrite = !previewFileExists || loadedFilePath != url.path || responseText != originalLoadedText
                    if needsWrite {
                        try Data(responseText.utf8).write(to: url, options: .atomic)
                    }
                    draft.path = url.path
                    draft.inlineBody = nil
                    previewFileExists = true
                    originalLoadedText = responseText
                } catch {
                    saveError = "写入文件失败：\(error.localizedDescription)"
                    return
                }
            }
        } else {
            let expanded = (trimmedPath as NSString).expandingTildeInPath
            var isDirectory: ObjCBool = false
            guard !trimmedPath.isEmpty,
                  FileManager.default.fileExists(atPath: expanded, isDirectory: &isDirectory),
                  isDirectory.boolValue else {
                saveError = "请选择存在的本地目录"
                return
            }
        }

        model.upsertLocalRule(draft)
        dismiss()
    }
}
