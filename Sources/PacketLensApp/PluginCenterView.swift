import PacketLensCore
import SwiftUI

struct PluginCenterView: View {
    @EnvironmentObject private var model: AppModel
    @PanelDismiss private var dismiss
    @State private var isReloading = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    mcpSection
                    pluginSection
                    if !model.pluginIssues.isEmpty {
                        issueSection
                    }
                    pluginExtensionBar
                    apiSection
                }
                .padding(20)
            }

            Divider()
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .focusEffectDisabled()
        .background(Theme.panelBackground)
        .onAppear {
            model.refreshMockState()
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Theme.badgeBackground)
                Image(systemName: "puzzlepiece.extension.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
            }
            .frame(width: 40, height: 40)

            VStack(alignment: .leading, spacing: 2) {
                Text("插件中心")
                    .font(.system(size: 18, weight: .bold))
                Text("内置插件（含 MCP 服务）与外置分析插件，统一管理流量分析、智能体抓包数据访问和 Mock 接口").font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("完成") {
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
        }
        .padding(18)
        .background(Theme.sidebarBackground)
    }

    private var pluginSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("已安装插件")
                    .font(.system(size: 13, weight: .semibold))
                Text("\(model.enabledPluginCount) 个已启用 / 共 \(model.plugins.count) 个")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Menu {
                    Button {
                        model.installPluginFromDirectory()
                    } label: {
                        Label("从文件夹安装插件…", systemImage: "folder.badge.plus")
                    }
                    Button {
                        model.installExamplePlugin()
                    } label: {
                        Label("安装示例插件 json-audit", systemImage: "shippingbox")
                    }
                    Divider()
                    Button {
                        model.createPluginTemplate()
                    } label: {
                        Label("新建插件模板（my-plugin）", systemImage: "doc.badge.plus")
                    }
                    Divider()
                    Button {
                        model.openPluginDirectory()
                    } label: {
                        Label("打开插件目录", systemImage: "folder")
                    }
                } label: {
                    Label("添加插件", systemImage: "plus.circle")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("从文件夹安装外置插件，或创建插件模板")
            }

            Text("外置插件目录：\(model.pluginDirectory.path)。将插件文件夹（含 plugin.json 与可执行入口）放入后点击「重新加载」即可启用；也可用「添加插件」直接安装。")
                .font(.system(size: 10.8))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

            if model.plugins.isEmpty {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("正在加载插件…")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity)
            } else {
                VStack(spacing: 9) {
                    ForEach(model.plugins) { descriptor in
                        PluginRowView(descriptor: descriptor) { enabled in
                            Task {
                                await model.setPluginEnabled(id: descriptor.id, enabled: enabled)
                            }
                        }
                    }
                }
            }
        }
    }

    private var issueSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("加载问题（\(model.pluginIssues.count)）", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Theme.orange)
            ForEach(model.pluginIssues) { issue in
                VStack(alignment: .leading, spacing: 3) {
                    Text(issue.message)
                        .font(.system(size: 12, weight: .medium))
                    Text(issue.path)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
        }
    }

    private var mcpSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .foregroundStyle(Theme.icon)
                Text("MCP 服务")
                    .font(.system(size: 13, weight: .semibold))
                Text(model.mcpServerRunning ? "运行中" : (model.isMCPPluginEnabled ? "未启动" : "插件未启用"))
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(model.mcpServerRunning ? Theme.green : .secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background((model.mcpServerRunning ? Theme.green : Color.secondary).opacity(0.12), in: Capsule())
                Spacer()
                Button {
                    model.restartMCPServer()
                } label: {
                    Label("重启服务", systemImage: "arrow.clockwise")
                }
                .controlSize(.small)
                .disabled(!model.isMCPPluginEnabled)
            }

            if model.isMCPPluginEnabled {
                HStack(spacing: 8) {
                    Text(model.mcpEndpointURL)
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .textSelection(.enabled)
                    Button("复制地址") {
                        model.copyToPasteboard(model.mcpEndpointURL)
                    }
                    .controlSize(.small)
                    Spacer()
                }

                HStack(spacing: 8) {
                    Text("Agent 接入命令")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text("claude mcp add --transport http packetlens \(model.mcpEndpointURL)")
                        .font(.system(size: 10.3, design: .monospaced))
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Button("复制命令") {
                        model.copyToPasteboard("claude mcp add --transport http packetlens \(model.mcpEndpointURL)")
                    }
                    .controlSize(.mini)
                }

                Divider()

                HStack(spacing: 14) {
                    Toggle("启用 Mock 响应", isOn: Binding(
                        get: { model.mockConfig.isEnabled },
                        set: { model.setMockEnabled($0) }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)

                    Text("\(model.mockConfig.endpoints.count) 个接口 · \(model.mockConfig.endpoints.reduce(0) { $0 + $1.cases.count }) 个 case · \(model.mockConfig.scenarios.count) 个场景")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                }

                if model.mockConfig.scenarios.isEmpty {
                    Text("MCP 可以让智能体按规则搜索、统计、读取抓包数据，并把请求和响应导出为双文件与 MCP Resources；同时支持创建接口规则、case 池、参数路由和组合场景。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    HStack(spacing: 8) {
                        Text("组合场景")
                            .font(.system(size: 11, weight: .semibold))
                        Picker("组合场景", selection: Binding<UUID?>(
                            get: { model.mockConfig.activeScenarioID },
                            set: { newValue in
                                if let newValue {
                                    model.activateMockScenario(id: newValue)
                                } else {
                                    model.deactivateMockScenario()
                                }
                            }
                        )) {
                            Text("未激活").tag(UUID?.none)
                            ForEach(model.mockConfig.scenarios) { scenario in
                                Text(scenario.name).tag(Optional(scenario.id))
                            }
                        }
                        .labelsHidden()
                        .frame(width: 220)
                        Spacer()
                    }
                }

                if let error = model.mcpServerError {
                    Text(error)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("在上方启用「MCP Server」插件后，iNet 会自动启动仅监听本机的 Streamable HTTP MCP 服务。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }

            mcpGuideBar
        }
        .padding(14)
        .background(Theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 0.5)
        )
    }

    private var pluginExtensionBar: some View {
        Button {
            model.openPluginExtensionGuide()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                Image(systemName: "puzzlepiece.extension")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.icon)
                Text("扩展插件：内置与外置")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text("外置 plugin.json 协议 / 内置 Swift 插件示例")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Text("打开指南")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Theme.hairline, lineWidth: 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("打开独立的扩展插件指南窗口")
    }

    private var mcpGuideBar: some View {
        Button {
            model.openMCPGuide()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                Image(systemName: "book")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.icon)
                Text("MCP 使用说明与示例")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text("智能体接入 / 抓包数据开放 / Mock 示例")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Text("打开指南")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.subtleFill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("打开独立的 MCP 使用指南窗口")
    }

    private var apiSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("外置插件协议 · API v1")
                    .font(.system(size: 13, weight: .semibold))
                Text("flow.completed")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Theme.subtleFill, in: Capsule())
                Spacer()
            }

            Text("每个插件目录包含 plugin.json 和可执行入口文件。iNet 通过 stdin 发送单条流量的 JSON 快照（包含应用、域名、远端 IP、Query、内容类型与自动解压后的正文），插件通过 stdout 返回 JSON 标注；单次运行有超时与输出大小限制。")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 5) {
                Text("stdin  →  { \"apiVersion\": 1, \"event\": \"flow.completed\", \"flow\": { ... } }")
                Text("stdout →  { \"annotations\": [ { \"title\": \"…\", \"detail\": \"…\", \"severity\": \"warning\" } ] }")
            }
            .font(.system(size: 11, design: .monospaced))
            .textSelection(.enabled)
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(Theme.hairline, lineWidth: 0.5)
            )

            Text("完整规范与示例见项目文档 docs/plugin-sdk.md 和 plugin-examples/。")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
        .padding(14)
        .background(Theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 0.5)
        )
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Image(systemName: "folder")
                .foregroundStyle(.secondary)
            Text(model.pluginDirectory.path)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Spacer()
            Button("MCP 指南") {
                model.openMCPGuide()
            }
            .help("打开 MCP 使用说明与示例窗口")
            Menu {
                Button("MCP 使用说明与示例窗口") {
                    model.openMCPGuide()
                }
                Button("扩展插件指南窗口") {
                    model.openPluginExtensionGuide()
                }
                Divider()
                Button("读取 MCP 指南（docs/mcp-mock.md）") {
                    model.openReleaseDoc("mcp-mock.md")
                }
                Button("读取插件开发规范（docs/plugin-sdk.md）") {
                    model.openReleaseDoc("plugin-sdk.md")
                }
            } label: {
                Image(systemName: "questionmark.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("查看文档")
            Button("打开目录") {
                model.openPluginDirectory()
            }
            Button {
                Task {
                    isReloading = true
                    await model.reloadPlugins()
                    isReloading = false
                }
            } label: {
                if isReloading {
                    ProgressView().controlSize(.small)
                } else {
                    Label("重新加载", systemImage: "arrow.clockwise")
                }
            }
            .disabled(isReloading)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
        .background(Theme.sidebarBackground)
    }
}

private struct PluginRowView: View {
    let descriptor: PluginDescriptor
    let onToggle: (Bool) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: iconName)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.icon)
                .frame(width: 34, height: 34)
                .background(Theme.subtleFill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(descriptor.manifest.name)
                        .font(.system(size: 13, weight: .semibold))
                    Text("v\(descriptor.manifest.version)")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Text(descriptor.origin.displayName)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Theme.subtleFill, in: Capsule())
                }
                Text(descriptor.manifest.description)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Text(descriptor.manifest.identifier)
                    if let author = descriptor.manifest.author, !author.isEmpty {
                        Text("by \(author)")
                    }
                    if let events = descriptor.manifest.events, !events.isEmpty {
                        Text(events.joined(separator: ", "))
                    }
                }
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Toggle("", isOn: Binding(get: { descriptor.isEnabled }, set: onToggle))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .padding(12)
        .background(Theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 0.5)
        )
    }

    private var iconName: String {
        descriptor.origin == .builtIn ? "swift" : "terminal"
    }
}
