import PacketLensCore
import SwiftUI

struct MapRemoteManagerView: View {
    @EnvironmentObject private var model: AppModel
    @PanelDismiss private var dismiss
    @State private var selectedRuleID: UUID?

    private var rules: [MapRemoteRule] {
        model.mappingConfig.remoteRules
    }

    private var selectedRule: MapRemoteRule? {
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
                    .fill(LinearGradient(colors: [Theme.purple, Theme.accent], startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "arrow.triangle.swap")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 40, height: 40)

            VStack(alignment: .leading, spacing: 2) {
                Text("远程映射")
                    .font(.system(size: 18, weight: .bold))
                Text("将匹配请求重定向到新的主机、端口、路径或协议")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("启用远程映射工具", isOn: Binding(
                get: { model.mappingConfig.mapRemoteEnabled },
                set: { model.setMapRemoteEnabled($0) }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(Theme.purple)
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
            Text("自上向下匹配规则。使用列表下方的上下按钮调整优先级。远程映射在建立上游连接前执行，可用于本地联调、灰度环境切换或反向代理。")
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
            Text("到").frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 10.5, weight: .semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Theme.sidebarBackground.opacity(0.7))
    }

    private func ruleRow(_ rule: MapRemoteRule) -> some View {
        let selected = selectedRuleID == rule.id
        return HStack(spacing: 10) {
            Toggle("", isOn: Binding(
                get: { rule.isEnabled },
                set: { model.setRemoteRuleEnabled(id: rule.id, enabled: $0) }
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

            Text(rule.destinationSummary)
                .font(.system(size: 10.8, design: .monospaced))
                .foregroundStyle(Theme.purple)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(rule.destinationSummary)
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
            PanelWindowController.shared.presentMapRemoteEditor(model: model, rule: rule)
        }
        .contextMenu {
            Button("编辑") {
                selectedRuleID = rule.id
                PanelWindowController.shared.presentMapRemoteEditor(model: model, rule: rule)
            }
            Button("复制") {
                model.duplicateRemoteRule(id: rule.id)
            }
            Divider()
            Button("上移") {
                model.moveRemoteRule(id: rule.id, by: -1)
            }
            .disabled(rules.first?.id == rule.id)
            Button("下移") {
                model.moveRemoteRule(id: rule.id, by: 1)
            }
            .disabled(rules.last?.id == rule.id)
            Divider()
            Button(rule.isEnabled ? "禁用" : "启用") {
                model.setRemoteRuleEnabled(id: rule.id, enabled: !rule.isEnabled)
            }
            Divider()
            Button("删除", role: .destructive) {
                model.deleteRemoteRule(id: rule.id)
                if selectedRuleID == rule.id { selectedRuleID = nil }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "arrow.triangle.swap")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.tertiary)
            Text("还没有远程映射规则")
                .font(.system(size: 15, weight: .semibold))
            Text("将线上或测试环境请求转发到另一台主机，适合多环境接口联调。")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Button("新建规则") {
                PanelWindowController.shared.presentMapRemoteEditor(model: model, rule: MapRemoteRule.newRule())
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.purple)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(30)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button {
                PanelWindowController.shared.presentMapRemoteEditor(model: model, rule: MapRemoteRule.newRule())
            } label: {
                Image(systemName: "plus")
            }
            .keyboardShortcut("n", modifiers: .command)
            .help("新建规则（⌘N）")

            Button {
                if let selectedRuleID {
                    model.deleteRemoteRule(id: selectedRuleID)
                    self.selectedRuleID = nil
                }
            } label: {
                Image(systemName: "minus")
            }
            .disabled(selectedRule == nil)

            Button {
                if let selectedRuleID {
                    model.moveRemoteRule(id: selectedRuleID, by: -1)
                }
            } label: {
                Image(systemName: "arrow.up")
            }
            .disabled(selectedRuleIndex == nil || selectedRuleIndex == 0)
            .help("上移，提高匹配优先级")

            Button {
                if let selectedRuleID {
                    model.moveRemoteRule(id: selectedRuleID, by: 1)
                }
            } label: {
                Image(systemName: "arrow.down")
            }
            .disabled(selectedRuleIndex == nil || selectedRuleIndex == rules.count - 1)
            .help("下移，降低匹配优先级")

            Button("编辑") {
                if let selectedRule {
                    PanelWindowController.shared.presentMapRemoteEditor(model: model, rule: selectedRule)
                }
            }
            .disabled(selectedRule == nil)
            .keyboardShortcut(.return, modifiers: .command)

            Button("复制") {
                if let selectedRuleID {
                    model.duplicateRemoteRule(id: selectedRuleID)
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

struct MapRemoteEditorView: View {
    @EnvironmentObject private var model: AppModel
    @PanelDismiss private var dismiss
    @State private var draft: MapRemoteRule

    init(rule: MapRemoteRule) {
        _draft = State(initialValue: rule)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    matchSection
                    destinationSection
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
            Image(systemName: "arrow.triangle.swap")
                .font(.system(size: 17))
                .foregroundStyle(Theme.purple)
            VStack(alignment: .leading, spacing: 2) {
                Text("Map Remote Editor · \(draft.name.isEmpty ? "无题" : draft.name)")
                    .font(.system(size: 16, weight: .bold))
                Text("把匹配请求转发到新的协议、主机、端口或路径")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            // 顶部保存按钮：底部保存按钮的快捷入口，按钮内标注 ⌘S 便于发现。
            Button {
                model.upsertRemoteRule(draft)
                dismiss()
            } label: {
                HStack(spacing: 6) {
                    Text("保存")
                    ShortcutKeyBadge(text: "⌘S")
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.purple)
            .controlSize(.small)
            .disabled(draft.matchPattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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
                LabeledContent("规则") {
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
            }
        }
    }

    private var destinationSection: some View {
        SectionCard(title: "映射到") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("协议")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Picker("协议", selection: schemeBinding) {
                            Text("保持不变").tag("")
                            Text("http").tag("http")
                            Text("https").tag("https")
                        }
                        .labelsHidden()
                        .frame(width: 120)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("主机")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        TextField("留空保持原主机", text: optionalStringBinding($draft.host))
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                    }
                }

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("端口")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        TextField("留空保持原端口", text: portBinding)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                            .frame(width: 140)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("路径")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        TextField("留空保持原路径", text: optionalStringBinding($draft.path))
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("查询")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    TextField("留空保持原查询，例如 id=123", text: optionalStringBinding($draft.query))
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5, design: .monospaced))
                }

                Text("留空字段保持匹配请求的对应部分不变。端口在填写后才替换原端口。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)

                Divider().opacity(0.5)

                Toggle("在 Host 头中保留原始主机", isOn: $draft.preserveHostHeader)
                    .toggleStyle(.checkbox)
                Text(draft.preserveHostHeader
                     ? "转发到新目标时，Host 头继续使用匹配请求的原主机名，适合需要通过虚拟主机路由的联调场景。"
                     : "转发到新目标时，Host 头会自动改写为新目标主机。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 6) {
                    Image(systemName: "arrow.right.circle.fill")
                        .foregroundStyle(Theme.purple)
                    Text("目标位置  \(draft.destinationSummary)")
                        .font(.system(size: 10.8, design: .monospaced))
                        .lineLimit(2)
                    Spacer()
                }
                .padding(8)
                .background(Theme.purple.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Spacer()
            Button("取消") {
                dismiss()
            }
            // 保留原有 ⌘S 快捷保存；按钮文案同步标注快捷键。
            Button("保存映射 (⌘S)") {
                model.upsertRemoteRule(draft)
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.purple)
            .keyboardShortcut("s", modifiers: .command)
            .help("保存映射（⌘S）")
            .disabled(draft.matchPattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Theme.sidebarBackground)
    }

    private var schemeBinding: Binding<String> {
        Binding(
            get: { draft.scheme ?? "" },
            set: { value in draft.scheme = value.isEmpty ? nil : value }
        )
    }

    private var portBinding: Binding<String> {
        Binding(
            get: { draft.port.map(String.init) ?? "" },
            set: { value in
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                draft.port = trimmed.isEmpty ? nil : UInt16(trimmed)
            }
        )
    }

    private func optionalStringBinding(_ binding: Binding<String?>) -> Binding<String> {
        Binding(
            get: { binding.wrappedValue ?? "" },
            set: { value in
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                binding.wrappedValue = trimmed.isEmpty ? nil : value
            }
        )
    }
}
