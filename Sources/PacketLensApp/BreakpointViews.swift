import PacketLensCore
import SwiftUI

// MARK: - Manager

struct BreakpointManagerView: View {
    @EnvironmentObject private var model: AppModel
    @PanelDismiss private var dismiss
    @State private var selectedRuleID: UUID?

    private var rules: [BreakpointRule] {
        model.breakpointConfig.rules
    }

    private var selectedRule: BreakpointRule? {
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
        .onAppear {
            if let prefill = model.consumeBreakpointPrefill() {
                var rule = BreakpointRule.newRule()
                rule.name = prefill.suggestedName
                rule.matchPattern = prefill.matchPattern
                rule.method = prefill.method
                PanelWindowController.shared.presentBreakpointEditor(model: model, rule: rule)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Theme.badgeBackground)
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.icon)
            }
            .frame(width: 40, height: 40)

            VStack(alignment: .leading, spacing: 2) {
                Text("断点规则")
                    .font(.system(size: 18, weight: .bold))
                Text("设置断点以即时更改请求和响应")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("启用断点工具", isOn: Binding(
                get: { model.breakpointConfig.isEnabled },
                set: { model.setBreakpointToolEnabled($0) }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(Theme.accent)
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
            Image(systemName: "arrow.down.to.line")
                .foregroundStyle(.secondary)
            Text("自顶向下匹配规则")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            Spacer()
            Text("\(rules.count) 条规则 · \(rules.filter(\.isEnabled).count) 条启用")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(Theme.textTertiary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
    }

    private var tableHeader: some View {
        HStack(spacing: 10) {
            Text("启用").frame(width: 36, alignment: .center)
            Text("名称").frame(width: 110, alignment: .leading)
            Text("方法").frame(width: 60, alignment: .leading)
            Text("匹配规则").frame(maxWidth: .infinity, alignment: .leading)
            Text("Request").frame(width: 66, alignment: .center)
            Text("Response").frame(width: 70, alignment: .center)
        }
        .font(.system(size: 10.5, weight: .semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Theme.sidebarBackground.opacity(0.7))
    }

    private func ruleRow(_ rule: BreakpointRule) -> some View {
        let selected = selectedRuleID == rule.id
        return HStack(spacing: 10) {
            Toggle("", isOn: Binding(
                get: { rule.isEnabled },
                set: { model.setBreakpointRuleEnabled(id: rule.id, enabled: $0) }
            ))
            .labelsHidden()
            .toggleStyle(.checkbox)
            .frame(width: 36)

            Text(rule.name.isEmpty ? "无题" : rule.name)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .frame(width: 110, alignment: .leading)

            Text(rule.method)
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Theme.accent.opacity(0.12), in: Capsule())
                .frame(width: 60, alignment: .leading)

            Text("\(rule.matchType == .wildcard ? "Wildcard" : "Exact"): \(rule.matchPattern)")
                .font(.system(size: 11.2, design: .monospaced))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)

            Toggle("", isOn: Binding(
                get: { rule.breakOnRequest },
                set: { model.setBreakpointPhase(id: rule.id, phase: .request, enabled: $0) }
            ))
            .labelsHidden()
            .toggleStyle(.checkbox)
            .frame(width: 66)
            .help("在 Request 阶段断点")

            Toggle("", isOn: Binding(
                get: { rule.breakOnResponse },
                set: { model.setBreakpointPhase(id: rule.id, phase: .response, enabled: $0) }
            ))
            .labelsHidden()
            .toggleStyle(.checkbox)
            .frame(width: 70)
            .help("在 Response 阶段断点")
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
            PanelWindowController.shared.presentBreakpointEditor(model: model, rule: rule)
        }
        .contextMenu {
            Button("编辑") {
                selectedRuleID = rule.id
                PanelWindowController.shared.presentBreakpointEditor(model: model, rule: rule)
            }
            Button("复制") {
                model.duplicateBreakpointRule(id: rule.id)
            }
            Divider()
            Button("上移") {
                model.moveBreakpointRule(id: rule.id, by: -1)
            }
            .disabled(rules.first?.id == rule.id)
            Button("下移") {
                model.moveBreakpointRule(id: rule.id, by: 1)
            }
            .disabled(rules.last?.id == rule.id)
            Divider()
            Button(rule.isEnabled ? "禁用" : "启用") {
                model.setBreakpointRuleEnabled(id: rule.id, enabled: !rule.isEnabled)
            }
            Divider()
            Button("删除", role: .destructive) {
                model.deleteBreakpointRule(id: rule.id)
                if selectedRuleID == rule.id { selectedRuleID = nil }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.tertiary)
            Text("还没有断点规则")
                .font(.system(size: 15, weight: .semibold))
            Text("为指定 URL 设置 Request 或 Response 断点，命中后可以暂停并修改请求或响应。")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Button("新建断点规则") {
                PanelWindowController.shared.presentBreakpointEditor(model: model, rule: BreakpointRule.newRule())
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(30)
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Button {
                PanelWindowController.shared.presentBreakpointEditor(model: model, rule: BreakpointRule.newRule())
            } label: {
                Image(systemName: "plus")
            }
            .keyboardShortcut("n", modifiers: .command)
            .help("新建规则（⌘N）")

            Button {
                if let selectedRuleID {
                    model.deleteBreakpointRule(id: selectedRuleID)
                    self.selectedRuleID = nil
                }
            } label: {
                Image(systemName: "minus")
            }
            .disabled(selectedRule == nil)
            .help("删除")

            Button {
                if let selectedRuleID {
                    model.moveBreakpointRule(id: selectedRuleID, by: -1)
                }
            } label: {
                Image(systemName: "arrow.up")
            }
            .disabled(selectedRuleIndex == nil || selectedRuleIndex == 0)
            .help("上移，提高匹配优先级")

            Button {
                if let selectedRuleID {
                    model.moveBreakpointRule(id: selectedRuleID, by: 1)
                }
            } label: {
                Image(systemName: "arrow.down")
            }
            .disabled(selectedRuleIndex == nil || selectedRuleIndex == rules.count - 1)
            .help("下移，降低匹配优先级")

            Button("编辑") {
                if let selectedRule {
                    PanelWindowController.shared.presentBreakpointEditor(model: model, rule: selectedRule)
                }
            }
            .disabled(selectedRule == nil)
            .keyboardShortcut(.return, modifiers: .command)
            .help("编辑规则（⌘↩）")

            Button("复制") {
                if let selectedRuleID {
                    model.duplicateBreakpointRule(id: selectedRuleID)
                }
            }
            .disabled(selectedRule == nil)
            .keyboardShortcut("d", modifiers: .command)
            .help("复制规则（⌘D）")

            Spacer()

            Button("完成") {
                dismiss()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Theme.sidebarBackground)
    }
}

// MARK: - Rule editor

struct BreakpointRuleEditorView: View {
    @EnvironmentObject private var model: AppModel
    @PanelDismiss private var dismiss
    @State private var draft: BreakpointRule

    init(rule: BreakpointRule) {
        _draft = State(initialValue: rule)
    }

    private var trimmedPattern: String {
        draft.matchPattern.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSave: Bool {
        !trimmedPattern.isEmpty && (draft.breakOnRequest || draft.breakOnResponse)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    matchSection
                    phaseSection
                }
                .padding(18)
            }
            Divider()
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .focusEffectDisabled()
        .background(Theme.panelBackground)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 16))
                .foregroundStyle(Theme.icon)
            VStack(alignment: .leading, spacing: 2) {
                Text("断点规则")
                    .font(.system(size: 16, weight: .bold))
                Text("设置断点以即时更改请求和响应")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            Spacer()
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
                LabeledContent("匹配规则") {
                    TextField("api.example.com/v1/items", text: $draft.matchPattern)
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

                    Text("简单的通配符 * 和 ? 支持")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                Toggle("包含此 URL 的所有子路径", isOn: $draft.includeSubpaths)
                    .toggleStyle(.checkbox)
                Text("仅填写主机名时，会匹配该主机下的任意路径与端口。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var phaseSection: some View {
        SectionCard(title: "断点方式") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 16) {
                    Text("断点")
                        .font(.system(size: 12, weight: .medium))
                    Toggle("Request", isOn: $draft.breakOnRequest)
                        .toggleStyle(.checkbox)
                    Toggle("Response", isOn: $draft.breakOnResponse)
                        .toggleStyle(.checkbox)
                    Spacer()
                }
                Text("为传出请求或传入响应开始断点。开启 Request 断点后，点击 Continue 会在响应到达时继续按 Response 断点暂停；点击 Execute 会直接执行完成，不再修改响应。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !draft.breakOnRequest && !draft.breakOnResponse {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(Theme.orange)
                        Text("至少选择 Request 或 Response 其中一个断点阶段")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.orange)
                    }
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Spacer()
            Button("取消") {
                dismiss()
            }
            Button("完成 (⌘↩)") {
                model.upsertBreakpointRule(draft)
                if !model.breakpointConfig.isEnabled {
                    model.setBreakpointToolEnabled(true)
                }
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(!canSave)
            .help("保存断点规则（⌘↩）")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Theme.sidebarBackground)
    }
}

// MARK: - Breakpoint window

private struct BreakpointWindowRow: Identifiable, Equatable {
    let id: UUID
    let item: BreakpointPendingItem
    let isPending: Bool
    let action: BreakpointAction?
}

struct BreakpointWindowView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var store: FlowStore
    @State private var selectedID: UUID?
    @State private var requestState: ComposeRequestState?
    @State private var responseState: ComposeResponseState?
    @State private var requestTab: ComposeRequestTab = .header
    @State private var responseTab: ComposeResponseTab = .header

    private var rows: [BreakpointWindowRow] {
        var result: [BreakpointWindowRow] = []
        let pendingIDs = Set(model.pendingBreakpoints.map(\.id))
        let pendingSequences = Set(model.pendingBreakpoints.map(\.sequence))
        for item in model.pendingBreakpoints {
            result.append(BreakpointWindowRow(id: item.id, item: item, isPending: true, action: nil))
        }
        for record in model.resolvedBreakpoints
            where !pendingIDs.contains(record.id) && !pendingSequences.contains(record.item.sequence) {
            result.append(
                BreakpointWindowRow(
                    id: record.id,
                    item: record.item.applyingEdits(
                        requestEdit: record.editedRequest,
                        responseEdit: record.editedResponse
                    ),
                    isPending: false,
                    action: record.action
                )
            )
        }
        return result
    }

    private var selectedRow: BreakpointWindowRow? {
        guard let selectedID else { return rows.last }
        return rows.first { $0.id == selectedID } ?? rows.last
    }

    private var selectedIsPending: Bool {
        selectedRow?.isPending == true
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            listArea
            Divider()
            editorArea
            Divider()
            actionBar
        }
        .frame(minWidth: 960, minHeight: 620)
        .focusEffectDisabled()
        .background(Theme.panelBackground)
        .onAppear {
            syncSelection()
            rebuildEditorState()
        }
        .onChange(of: selectedID) { _, _ in
            rebuildEditorState()
        }
        .onChange(of: model.pendingBreakpoints) { _, _ in
            syncSelection()
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 16))
                .foregroundStyle(Theme.icon)
            VStack(alignment: .leading, spacing: 2) {
                Text("断点")
                    .font(.system(size: 16, weight: .bold))
                Text("命中断点规则后会暂停请求，可在这里编辑后继续、放弃或直接执行。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if !model.pendingBreakpoints.isEmpty {
                Text("\(model.pendingBreakpoints.count) 个待处理")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Theme.orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Theme.orange.opacity(0.14), in: Capsule())
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.sidebarBackground)
    }

    private var listArea: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("ID").frame(width: 40, alignment: .leading)
                Text("URL").frame(maxWidth: .infinity, alignment: .leading)
                Text("客户端").frame(width: 96, alignment: .leading)
                Text("方法").frame(width: 52, alignment: .leading)
                Text("状态").frame(width: 58, alignment: .leading)
                Text("响应").frame(width: 54, alignment: .leading)
                Text("时间").frame(width: 96, alignment: .leading)
                Text("持续时间").frame(width: 70, alignment: .trailing)
                Text("Request").frame(width: 64, alignment: .trailing)
                Text("Response").frame(width: 64, alignment: .trailing)
            }
            .font(.system(size: 10.2, weight: .semibold))
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Theme.panelHeaderBackground)

            Divider().opacity(0.45)

            if rows.isEmpty {
                VStack(spacing: 8) {
                    Text("当前没有断点请求")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                    Text("启用断点工具并添加匹配规则后，命中的请求会显示在这里。")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textTertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows) { row in
                            rowView(row)
                            Divider().opacity(0.22)
                        }
                    }
                }
                .defaultScrollAnchor(.top)
            }
        }
        .frame(height: 150)
        .background(Theme.codeBackground)
    }

    private func rowView(_ row: BreakpointWindowRow) -> some View {
        let flow = store.flows.first { $0.sequence == row.item.sequence }
        let selected = selectedID == row.id
        let statusText: String = {
            if row.isPending { return "等待" }
            if row.action == .abort { return "已放弃" }
            switch flow?.state {
            case .completed: return "完成"
            case .failed: return "失败"
            case .active, .pending: return "进行中"
            case nil: return row.action == .execute ? "已执行" : "完成"
            }
        }()
        let statusCode = flow?.statusCode ?? row.item.responseStatusCode
        let durationText: String = {
            guard let duration = flow?.durationMs, duration > 0 else { return "-" }
            return duration >= 1_000
                ? String(format: "%.2f s", duration / 1_000)
                : String(format: "%.0f ms", duration)
        }()
        let requestBytes = flow?.requestBytes ?? row.item.requestBytes
        let responseBytes = flow?.responseBytes ?? row.item.responseBytes

        return HStack(spacing: 8) {
            Text("\(row.item.sequence)")
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(Theme.orange)
                .frame(width: 40, alignment: .leading)
            Text(row.item.url)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(row.item.clientAddress ?? "-")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .frame(width: 96, alignment: .leading)
            Text(row.item.method)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(Theme.textPrimary)
                .frame(width: 52, alignment: .leading)
            Text(statusText)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(statusColor(row: row, flow: flow))
                .frame(width: 58, alignment: .leading)
            Text(statusCode.map(String.init) ?? "-")
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(statusCodeColor(statusCode))
                .frame(width: 54, alignment: .leading)
            Text(DisplayFormatter.dateTime(row.item.createdAt))
                .font(.system(size: 10.2, design: .monospaced))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 96, alignment: .leading)
            Text(durationText)
                .font(.system(size: 10.2, design: .monospaced))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 70, alignment: .trailing)
            Text(requestBytes > 0 ? DisplayFormatter.bytes(requestBytes) : "-")
                .font(.system(size: 10.2, design: .monospaced))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 64, alignment: .trailing)
            Text(responseBytes > 0 ? DisplayFormatter.bytes(responseBytes) : "-")
                .font(.system(size: 10.2, design: .monospaced))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 64, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(selected ? Theme.rowSelected : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture {
            selectedID = row.id
        }
    }

    @ViewBuilder
    private var editorArea: some View {
        if let row = selectedRow {
            if row.item.phase == .request {
                requestPhaseEditor(row: row)
            } else {
                responsePhaseEditor(row: row)
            }
        } else {
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(Theme.textTertiary)
                Text("没有正在等待的断点")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                Button("管理断点规则") {
                    model.openBreakpointManager()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func requestPhaseEditor(row: BreakpointWindowRow) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button("Manage Rules") {
                    model.openBreakpointManager()
                }
                .controlSize(.small)
                if !row.isPending {
                    Text(row.action == .abort ? "已放弃" : "已完成")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(row.action == .abort ? Theme.red : Theme.green)
                }
                Spacer()
                Text("规则：\(row.item.ruleName)")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Theme.textTertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Theme.sidebarBackground)

            HStack(spacing: 8) {
                Picker("方法", selection: methodBinding) {
                    ForEach(methodOptions, id: \.self) { method in
                        Text(method).tag(method)
                    }
                }
                .labelsHidden()
                .frame(width: 92)
                .disabled(!row.isPending)

                TextField("请求 URL", text: urlBinding)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5, design: .monospaced))
                    .disabled(!row.isPending)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Theme.panelBackground)

            Divider()

            if let requestState {
                ComposeRequestPanelView(
                    state: requestState,
                    tab: $requestTab,
                    isEditable: row.isPending,
                    showsTemplateMenu: row.isPending,
                    onTemplate: { applyTemplate($0, row: row) }
                )
            }
        }
    }

    private func responsePhaseEditor(row: BreakpointWindowRow) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button("Manage Rules") {
                    model.openBreakpointManager()
                }
                .controlSize(.small)
                Spacer()
                Text("规则：\(row.item.ruleName)")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Theme.textTertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Theme.sidebarBackground)

            HStack(spacing: 10) {
                Text(row.item.method)
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Theme.textPrimary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Theme.badgeBackground, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                if let responseState {
                    ComposeStatusBadge(statusCode: responseState.statusCode, reason: responseState.reason)
                }
                Text(row.item.url)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.green)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                if !row.isPending {
                    Text(row.action == .abort ? "已放弃" : "已完成")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(row.action == .abort ? Theme.red : Theme.green)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Theme.panelBackground)

            Divider()

            HSplitView {
                if let requestState {
                    ComposeRequestPanelView(
                        state: requestState,
                        tab: $requestTab,
                        isEditable: false,
                        showsTemplateMenu: false,
                        onTemplate: nil
                    )
                    .frame(minWidth: 340, idealWidth: 560, maxWidth: .infinity)
                }
                if let responseState {
                    ComposeResponsePanelView(
                        state: responseState,
                        tab: $responseTab,
                        isEditable: row.isPending
                    )
                    .frame(minWidth: 340, idealWidth: 560, maxWidth: .infinity)
                }
            }
        }
    }

    private var actionBar: some View {
        HStack(spacing: 8) {
            Button {
                perform(.proceed)
            } label: {
                HStack(spacing: 6) {
                    Text("Continue")
                    ShortcutKeyBadge(text: "⌘.")
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .disabled(!selectedIsPending)
            .keyboardShortcut(".", modifiers: .command)
            .help("继续（⌘.）：若规则开启 Response 断点，会在响应到达时继续暂停")

            Button {
                perform(.abort)
            } label: {
                HStack(spacing: 6) {
                    Text("Abort")
                    ShortcutKeyBadge(text: "⌘\\")
                }
            }
            .buttonStyle(.bordered)
            .disabled(!selectedIsPending)
            .keyboardShortcut("\\", modifiers: .command)
            .help("放弃（⌘\\）：中止该请求")

            Spacer()

            if let row = selectedRow, row.isPending {
                Text(actionHint(for: row))
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textTertiary)
            }

            Button {
                perform(.execute)
            } label: {
                HStack(spacing: 6) {
                    Text("Execute")
                    ShortcutKeyBadge(text: "⌘↩")
                }
            }
            .buttonStyle(.bordered)
            .disabled(!selectedIsPending)
            .keyboardShortcut(.return, modifiers: .command)
            .help("执行（⌘↩）：直接执行完成，不再对 Response 进行断点修改")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Theme.sidebarBackground)
    }

    private func actionHint(for row: BreakpointWindowRow) -> String {
        switch row.item.phase {
        case .request:
            return row.item.continueWillBreakResponse
                ? "Continue：响应到达时按 Response 断点暂停 · Execute：跳过 Response 断点直接完成"
                : "Continue / Execute：应用修改并直接完成"
        case .response:
            return "Continue / Execute：应用响应修改并直接完成"
        }
    }

    // MARK: - Helpers

    private var methodOptions: [String] {
        let base = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"]
        guard let current = requestState?.method else { return base }
        if base.contains(current) { return base }
        return [current] + base
    }

    private var methodBinding: Binding<String> {
        Binding(
            get: { requestState?.method ?? "GET" },
            set: { requestState?.setMethod($0) }
        )
    }

    private var urlBinding: Binding<String> {
        Binding(
            get: { requestState?.url ?? "" },
            set: { requestState?.setURL($0) }
        )
    }

    private func statusColor(row: BreakpointWindowRow, flow: CaptureFlow?) -> Color {
        if row.isPending { return Theme.orange }
        if row.action == .abort || flow?.state == .failed { return Theme.red }
        if flow?.state == .completed { return Theme.green }
        return Theme.textSecondary
    }

    private func statusCodeColor(_ code: Int?) -> Color {
        guard let code else { return Theme.textTertiary }
        switch code {
        case 100..<300: return Theme.green
        case 300..<400: return Theme.statusRedirect
        case 400..<500: return Theme.orange
        default: return Theme.red
        }
    }

    private func syncSelection() {
        let allRows = rows
        if let current = selectedID,
           let row = allRows.first(where: { $0.id == current }) {
            if !row.isPending, let firstPending = allRows.first(where: { $0.isPending }) {
                selectedID = firstPending.id
            }
            return
        }
        if let firstPending = allRows.first(where: { $0.isPending }) {
            selectedID = firstPending.id
        } else if selectedID == nil {
            selectedID = allRows.last?.id
        }
    }

    private func rebuildEditorState() {
        guard let row = selectedRow else {
            requestState = nil
            responseState = nil
            return
        }
        requestState = ComposeRequestState(
            method: row.item.method,
            url: row.item.url,
            headers: row.item.requestHeaders,
            body: row.item.requestBody
        )
        if row.item.phase == .response {
            responseState = ComposeResponseState(
                statusCode: row.item.responseStatusCode ?? 0,
                reason: row.item.responseReason ?? "",
                headers: row.item.responseHeaders,
                body: row.item.responseBody
            )
        } else {
            responseState = nil
        }
        requestTab = .header
        responseTab = .header
    }

    private func applyTemplate(_ template: ComposeTemplate, row: BreakpointWindowRow) {
        guard let requestState else { return }
        if template == .restoreOriginal {
            requestState.replaceRequest(
                method: row.item.method,
                url: row.item.url,
                headers: row.item.requestHeaders,
                body: row.item.requestBody
            )
        } else {
            requestState.applyTemplate(template)
        }
    }

    private func perform(_ action: BreakpointAction) {
        guard let row = selectedRow, row.isPending else { return }
        switch row.item.phase {
        case .request:
            let edit: BreakpointRequestEdit? = requestState.map {
                BreakpointRequestEdit(
                    method: $0.method,
                    url: $0.url,
                    headers: $0.currentHeaders,
                    body: $0.bodyData
                )
            }
            model.resolveBreakpoint(id: row.id, action: action, requestEdit: edit, responseEdit: nil)
        case .response:
            let edit: BreakpointResponseEdit? = responseState?.responseEdit
            model.resolveBreakpoint(id: row.id, action: action, requestEdit: nil, responseEdit: edit)
        }
    }
}
