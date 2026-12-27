import PacketLensCore
import SwiftUI

struct NetworkConditionsManagerView: View {
    @EnvironmentObject private var model: AppModel
    @PanelDismiss private var dismiss
    @State private var selectedRuleID: UUID?

    private var rules: [NetworkConditionRule] {
        model.networkConditionsConfig.rules
    }

    private var selectedRule: NetworkConditionRule? {
        guard let selectedRuleID else { return nil }
        return rules.first { $0.id == selectedRuleID }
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
                            Divider().opacity(0.3)
                        }
                    }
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
            model.refreshNetworkConditionsState()
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Theme.badgeBackground)
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.icon)
            }
            .frame(width: 40, height: 40)

            VStack(alignment: .leading, spacing: 2) {
                Text("网络条件")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(Theme.textPrimary)
                Text("使用各种预设配置文件模拟网络条件")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer()

            Toggle("启用网络条件", isOn: Binding(
                get: { model.networkConditionsConfig.isEnabled },
                set: { model.setNetworkConditionsEnabled($0) }
            ))
            .toggleStyle(.checkbox)
            .font(.system(size: 12.5, weight: .medium))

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
            Image(systemName: "exclamationmark.circle")
                .foregroundStyle(Theme.warning)
            Text("一次只能激活 1 个规则")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Theme.warning)
            Spacer()
            Text("仅支持主机和端口匹配")
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.textTertiary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
    }

    private var tableHeader: some View {
        HStack(spacing: 12) {
            Text("启用").frame(width: 44, alignment: .center)
            Text("名称").frame(width: 160, alignment: .leading)
            Text("状态").frame(width: 80, alignment: .leading)
            Text("主机").frame(width: 190, alignment: .leading)
            Text("网络配置文件").frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(Theme.textSecondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Theme.panelHeaderBackground)
    }

    private func ruleRow(_ rule: NetworkConditionRule) -> some View {
        let selected = selectedRuleID == rule.id
        let isActive = model.networkConditionsConfig.isEnabled && rule.id == model.networkConditionsConfig.activeRuleID && rule.isEnabled

        return HStack(spacing: 12) {
            Toggle("", isOn: Binding(
                get: { rule.isEnabled },
                set: { model.setNetworkConditionRuleEnabled(id: rule.id, enabled: $0) }
            ))
            .labelsHidden()
            .toggleStyle(.checkbox)
            .frame(width: 44)

            Text(rule.displayName)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .frame(width: 160, alignment: .leading)

            HStack(spacing: 5) {
                Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 11.5))
                    .foregroundStyle(isActive ? Theme.green : Theme.textTertiary)
                Text(isActive ? "活跃" : (rule.isEnabled ? "已启用" : "未激活"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(isActive ? Theme.textPrimary : Theme.textSecondary)
            }
            .frame(width: 80, alignment: .leading)

            Text(rule.hostSummary)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(Theme.valueText)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: 190, alignment: .leading)

            Text(rule.profileSummary)
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(selected ? Theme.rowSelected : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture {
            selectedRuleID = rule.id
        }
        .onTapGesture(count: 2) {
            selectedRuleID = rule.id
            PanelWindowController.shared.presentNetworkConditionEditor(model: model, rule: rule)
        }
        .contextMenu {
            Button("编辑") {
                selectedRuleID = rule.id
                PanelWindowController.shared.presentNetworkConditionEditor(model: model, rule: rule)
            }
            Button("复制") {
                model.duplicateNetworkConditionRule(id: rule.id)
            }
            Divider()
            Button(rule.isEnabled ? "禁用" : "启用") {
                model.setNetworkConditionRuleEnabled(id: rule.id, enabled: !rule.isEnabled)
            }
            Divider()
            Button("删除", role: .destructive) {
                model.deleteNetworkConditionRule(id: rule.id)
                if selectedRuleID == rule.id { selectedRuleID = nil }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(Theme.textTertiary)
            Text("还没有网络条件规则")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
            Text("新建规则后选择 2G、3G、4G、Wi-Fi 等预设，或使用自定义带宽、延迟和丢包参数。")
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
            Button("新建规则") {
                PanelWindowController.shared.presentNetworkConditionEditor(model: model, rule: NetworkConditionRule.newRule())
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(30)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button {
                PanelWindowController.shared.presentNetworkConditionEditor(model: model, rule: NetworkConditionRule.newRule())
            } label: {
                Image(systemName: "plus")
            }
            .keyboardShortcut("n", modifiers: .command)
            .help("新建规则（⌘N）")

            Button {
                if let selectedRuleID {
                    model.deleteNetworkConditionRule(id: selectedRuleID)
                    self.selectedRuleID = nil
                }
            } label: {
                Image(systemName: "minus")
            }
            .disabled(selectedRule == nil)
            .help("删除规则")

            Button {
                if let selectedRule {
                    PanelWindowController.shared.presentNetworkConditionEditor(model: model, rule: selectedRule)
                }
            } label: {
                Image(systemName: "pencil")
            }
            .disabled(selectedRule == nil)
            .keyboardShortcut(.return, modifiers: .command)
            .help("编辑规则（⌘↩）")

            Button {
                if let selectedRuleID {
                    model.duplicateNetworkConditionRule(id: selectedRuleID)
                }
            } label: {
                Image(systemName: "plus.square.on.square")
            }
            .disabled(selectedRule == nil)
            .keyboardShortcut("d", modifiers: .command)
            .help("复制规则（⌘D）")

            Spacer()

            if let active = model.activeNetworkConditionRule {
                Text("当前生效：\(active.displayName)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textSecondary)
            } else {
                Text("当前没有活跃规则")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.sidebarBackground)
    }
}

struct NetworkConditionEditorView: View {
    @EnvironmentObject private var model: AppModel
    @PanelDismiss private var dismiss
    @State private var draft: NetworkConditionRule

    private let labelWidth: CGFloat = 112

    init(rule: NetworkConditionRule) {
        _draft = State(initialValue: rule)
    }

    private var isHostValid: Bool {
        draft.applyGlobally || NetworkConditionStore.parseHostPort(draft.host) != nil
    }

    private var isCustom: Bool {
        draft.preset == .custom
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("网络条件")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Theme.sidebarBackground)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    formRow("名称") {
                        textField("无题", text: $draft.name)
                    }

                    formRow("主机") {
                        VStack(alignment: .leading, spacing: 5) {
                            textField("api.example.com 或 api.example.com:443", text: $draft.host)
                                .disabled(draft.applyGlobally)
                                .opacity(draft.applyGlobally ? 0.45 : 1)
                            Text("仅支持主机和端口。没有通配符或正则表达式")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Theme.textTertiary)
                        }
                    }

                    HStack(alignment: .top, spacing: 12) {
                        Color.clear.frame(width: labelWidth, height: 1)
                        VStack(alignment: .leading, spacing: 5) {
                            Toggle("在系统范围内应用", isOn: $draft.applyGlobally)
                                .toggleStyle(.checkbox)
                                .font(.system(size: 12.5))
                            Text("通过 iNet 代理的所有流量都将受到网络节流的影响")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Theme.textTertiary)
                        }
                    }

                    formRow("预设配置文件") {
                        Picker("预设配置文件", selection: $draft.preset) {
                            ForEach(NetworkConditionPreset.editorPresets) { preset in
                                Text(preset.title).tag(preset)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 260)
                        .onChange(of: draft.preset) { _, newValue in
                            if newValue != .custom {
                                draft.profile = newValue.profile
                            }
                        }
                    }

                    HStack(alignment: .top, spacing: 16) {
                        rateCard(
                            title: "下载",
                            kbps: Binding(
                                get: { draft.profile.downloadKbps },
                                set: { draft.profile.downloadKbps = min(1_000_000, max(0, $0)) }
                            ),
                            loss: Binding(
                                get: { draft.profile.downloadPacketLossPercent },
                                set: { draft.profile.downloadPacketLossPercent = min(100, max(0, $0)) }
                            ),
                            latency: Binding(
                                get: { draft.profile.downloadLatencyMs },
                                set: { draft.profile.downloadLatencyMs = min(60_000, max(0, $0)) }
                            )
                        )
                        rateCard(
                            title: "上传",
                            kbps: Binding(
                                get: { draft.profile.uploadKbps },
                                set: { draft.profile.uploadKbps = min(1_000_000, max(0, $0)) }
                            ),
                            loss: Binding(
                                get: { draft.profile.uploadPacketLossPercent },
                                set: { draft.profile.uploadPacketLossPercent = min(100, max(0, $0)) }
                            ),
                            latency: Binding(
                                get: { draft.profile.uploadLatencyMs },
                                set: { draft.profile.uploadLatencyMs = min(60_000, max(0, $0)) }
                            )
                        )
                    }
                    .padding(.leading, labelWidth + 12)

                    HStack(alignment: .center, spacing: 10) {
                        Text("为了模拟现实生活中的网络状况，带宽是在给定范围内随机生成的")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textSecondary)
                        Spacer()
                        Toggle("随机带宽波动", isOn: $draft.profile.randomizeBandwidth)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 11))
                    }
                    .padding(.leading, labelWidth + 12)

                    if !isHostValid {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle")
                                .foregroundStyle(Theme.warning)
                            Text("请输入主机名或主机:端口，或者勾选在系统范围内应用")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.warning)
                        }
                        .padding(.leading, labelWidth + 12)
                    }
                }
                .padding(24)
            }

            Divider()
            HStack(spacing: 10) {
                Spacer()
                Button("取消") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("完成 (⌘↩)") {
                    model.upsertNetworkConditionRule(draft)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!isHostValid)
            }
            .padding(16)
            .background(Theme.sidebarBackground)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .focusEffectDisabled()
        .background(Theme.panelBackground)
    }

    private func formRow<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
                .frame(width: labelWidth, alignment: .leading)
                .padding(.top, 6)
            content()
        }
    }

    private func textField(_ placeholder: String, text: Binding<String>) -> some View {
        TextField(placeholder, text: text)
            .textFieldStyle(.plain)
            .font(.system(size: 12.5))
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(Theme.fieldBackground, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Theme.hairline, lineWidth: 1)
            )
    }

    private func rateCard(
        title: String,
        kbps: Binding<Int>,
        loss: Binding<Double>,
        latency: Binding<Int>
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)

            VStack(alignment: .leading, spacing: 10) {
                if isCustom {
                    customRateRow(label: "带宽:", value: kbps, unit: "kbps")
                    customLossRow(label: "丢弃的数据包:", value: loss)
                    customRateRow(label: "延迟:", value: latency, unit: "ms")
                } else {
                    readOnlyRateRow(label: "带宽:", value: "< \(kbps.wrappedValue) kbps")
                    readOnlyRateRow(label: "丢弃的数据包:", value: String(format: "%.1f%%", loss.wrappedValue))
                    readOnlyRateRow(label: "延迟:", value: String(format: "%.1f ms", Double(latency.wrappedValue)))
                }
            }
            .font(.system(size: 12, design: .monospaced))
            .foregroundStyle(Theme.textSecondary)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.fieldBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Theme.hairline, lineWidth: 1)
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func readOnlyRateRow(label: String, value: String) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .foregroundStyle(Theme.textSecondary)
            Spacer()
            Text(value)
                .foregroundStyle(Theme.textPrimary)
        }
    }

    private func customRateRow(label: String, value: Binding<Int>, unit: String) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .foregroundStyle(Theme.textSecondary)
            Spacer()
            TextField("", value: value, format: .number)
                .textFieldStyle(.plain)
                .multilineTextAlignment(.trailing)
                .foregroundStyle(Theme.textPrimary)
                .frame(width: 76)
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(Theme.panelBackground, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(Theme.hairline, lineWidth: 1)
                )
            Text(unit)
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 36, alignment: .leading)
        }
    }

    private func customLossRow(label: String, value: Binding<Double>) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .foregroundStyle(Theme.textSecondary)
            Spacer()
            TextField("", value: value, format: .number.precision(.fractionLength(0...1)))
                .textFieldStyle(.plain)
                .multilineTextAlignment(.trailing)
                .foregroundStyle(Theme.textPrimary)
                .frame(width: 76)
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(Theme.panelBackground, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(Theme.hairline, lineWidth: 1)
                )
            Text("%")
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 36, alignment: .leading)
        }
    }
}
