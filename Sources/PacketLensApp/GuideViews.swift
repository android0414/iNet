import PacketLensCore
import SwiftUI

/// 指南内容文案（插件中心折叠条与独立指南窗口共用）。
enum GuideContent {
    static let mcpConnectExample = """
    # Claude Code
    claude mcp add --transport http inet \(MCPMetadata.endpointURL())

    # 通用 MCP 客户端（.mcp.json / config.json）
    {
      "mcpServers": {
        "inet": { "type": "http", "url": "http://127.0.0.1:9100/mcp" }
      }
    }
    """

    static let mcpCaptureExample = """
    // 1) 检索接口
    capture_search { "hosts": ["api.example.com"], "pathPatterns": ["/v1/items/*"], "limit": 20 }

    // 2) 读取完整请求/响应（含解码正文）
    capture_get { "sequences": [26], "includeBodies": true }

    // 3) 导出 request.txt + response.txt（多条按接口路径分组）
    capture_export {
      "hosts": ["api.example.com"], "pathPatterns": ["/v1/items"],
      "outputDirectory": "/tmp/inet-agent", "folderName": "items"
    }
    """

    static let mcpMockExample = """
    // 1) 建接口规则
    mock_upsert_endpoint {
      "name": "items_list", "method": "POST",
      "matchPattern": "api.example.com/v1/items"
    }
    // 2) 建两个 case：new-style / old-style
    mock_upsert_case { "endpointId": "<id>", "name": "new-style", "body": { "style": "new" } }
    mock_upsert_case { "endpointId": "<id>", "name": "old-style", "body": { "style": "old" } }
    // 3) 参数开关：query 字段 view_style=1 → 新版，0 → 旧版
    mock_upsert_parameter_route {
      "endpointId": "<id>", "source": "body_json", "key": "view_style",
      "routes": { "1": "<new-case>", "0": "<old-case>" }, "fallbackCaseId": "<old-case>"
    }
    // 4) 组合场景：一次绑定多个接口
    mock_upsert_scenario {
      "name": "列表联调", "activate": true,
      "bindings": [ { "endpointId": "<ep1>", "caseId": "<case1>" },
                    { "endpointId": "<ep2>", "caseId": "<case2>" } ]
    }
    """

    static let mcpUsageText = """
    iNet 内置 MCP 服务使用说明

    一、启用与接入
    1. 打开「工具 → 插件中心」，确认 MCP Server 插件已启用；
    2. 插件中心会显示地址：http://127.0.0.1:9100/mcp（仅监听本机）；
    3. Claude Code: claude mcp add --transport http inet http://127.0.0.1:9100/mcp
    4. 其它 MCP 客户端：配置 mcpServers 中 type=http, url=http://127.0.0.1:9100/mcp
    5. 可用 PACKETLENS_MCP_PORT=9200 修改端口。

    二、抓包数据开放工具
    - capture_search：按域名/路径/方法/状态/正文/耗时等规则搜索，返回摘要与总数
    - capture_stats：按域名、路径、方法、状态、内容类型聚合统计
    - capture_get：读取指定序号请求的完整 Header、Query、正文与响应
    - capture_export：每条记录生成 request.txt + response.txt，按「序号_日期/接口路径」分目录，并注册 MCP Resources

    三、Mock 配置工具（mock_*）
    - mock_set_enabled / mock_status / mock_get_config / mock_import_config
    - mock_upsert_endpoint / mock_delete_endpoint / mock_set_endpoint_enabled
    - mock_upsert_case / mock_delete_case / mock_set_selection
    - mock_upsert_parameter_route / mock_delete_parameter_route
    - mock_upsert_scenario / mock_activate_scenario / mock_delete_scenario
    - mock_reset_cycle / mock_preview_match

    四、三种典型 Mock 用法
    1. 参数开关新旧样式：mock_upsert_parameter_route（source 支持 query / header / body_json / path），view_style=1 返回新版，0 返回旧版；
    2. 多 case 切换：mock_set_selection 支持 fixed（固定）、cycle（每次刷新自动循环）、random（随机）、conditional（按条件匹配）；
    3. 组合场景：mock_upsert_scenario 绑定多个接口到各自 case，激活后一起生效，切换场景即可整组切换数据。

    五、常见问题
    - 请求未命中：用 mock_preview_match 检查总开关、接口启用、方法/路径匹配、场景覆盖与 HTTPS 解密；
    - 响应标记：命中后会带 X-PacketLens-Mock / X-PacketLens-Mock-Case / X-PacketLens-Mock-Mode 响应头；
    - 循环游标：用 mock_reset_cycle 重置，预览匹配不消费游标。
    """

    static let pluginExternalExample = """
    Plugins/my-plugin/
    ├── plugin.json   # apiVersion=1, identifier, name, version, entrypoint, events
    └── run.sh        # chmod +x，stdin 读 flow.completed JSON，stdout 输出 annotations

    // run.sh 示例
    #!/bin/zsh
    INPUT="$(cat)"
    printf '%s' '{"annotations":[{"title":"检查完成","detail":"...","severity":"info"}]}'

    // stdin:  { "apiVersion":1, "event":"flow.completed", "flow":{ method,url,statusCode,responseHeaders,responseBodyText,... } }
    // stdout: { "annotations":[ { "title":"...", "detail":"...", "severity":"info|success|warning|error" } ] }
    """

    static let pluginBuiltinExample = """
    // Sources/PacketLensBuiltinPlugins/MyPlugin.swift
    import PacketLensCore

    public struct MyPlugin: PacketLensPlugin {
        public let manifest = PluginManifest(
            identifier: "builtin.my-plugin",
            name: "我的内置插件",
            version: "0.1.0",
            description: "检查特定响应头。",
            entrypoint: "builtin",
            events: ["flow.completed"]
        )
        public init() {}
        public func analyze(flow: CaptureFlow) async -> [PluginAnnotation] {
            guard flow.response?.headers.containsHeader(named: "X-Custom") == true else { return [] }
            return [PluginAnnotation(pluginID: manifest.identifier, pluginName: manifest.name,
                                     title: "命中自定义头", detail: "X-Custom 已返回。", severity: .info)]
        }
    }
    // 在 BuiltinPluginCatalog.makePlugins() 数组中追加 MyPlugin() 即可
    """

    static let pluginExtensionText = """
    iNet 扩展插件说明

    一、外置插件（无需重新编译，推荐）
    1. 目录结构：~/Library/Application Support/PacketLens/Plugins/<插件名>/，必须包含 plugin.json 与可执行入口（如 run.sh）。
    2. plugin.json 必填：apiVersion=1、identifier、name、version、description、entrypoint；可选 author、events(["flow.completed"])、capabilities。
    3. 运行协议：iNet 对每条已完成流量启动一次入口进程，工作目录为该插件目录；stdin 写入 flow.completed JSON 并关闭；stdout 必须只输出一个 JSON 对象；stderr 用于报错；超时 5s、输出上限 1MB。
    4. 输入 flow 字段：method、url、scheme、host、path、statusCode、durationMs、kind、state、clientAppName、remoteAddress、contentType、contentCategory、mappedRuleName、mappedRuleKind、queryParameters、requestHeaders、responseHeaders、requestBodyText/Base64、responseBodyText/Base64、请求与响应字节数、是否截断。
    5. 输出：{"annotations":[{"title":"...","detail":"...","severity":"info|success|warning|error","category":"..."}]}。
    6. 安装：插件中心点「添加插件 → 从文件夹安装插件…」，或把目录放进 Plugins 后点「重新加载」；可用插件中心「新建插件模板」一键生成 my-plugin，或「安装示例插件 json-audit」。

    二、内置 Swift 插件（随应用编译）
    1. 在 Sources/PacketLensBuiltinPlugins 新建 struct，实现 PacketLensPlugin 协议（manifest + analyze(flow:) async -> [PluginAnnotation]）。
    2. 在 BuiltinPluginCatalog.makePlugins() 中注册。
    3. 适用于高性能、需要访问核心能力或内置 MCP 的官方能力；内置 MCP Server 插件即为此方式（com.packetlens.mcp-mock）。

    三、示例与调试
    - 完整规范：docs/plugin-sdk.md；示例：plugin-examples/json-audit/（JXA 解析 JSON、返回标注）。
    - 手动试运行：printf '%s' '{"apiVersion":1,"event":"flow.completed","flow":{"method":"GET","statusCode":200}}' | plugin-examples/json-audit/run.sh
    - 排错：插件未出现→检查 plugin.json 与可执行权限；执行失败→手动运行入口看 stderr 与 stdout 是否为单个 JSON；修改后→插件中心「重新加载」。
    """
}

// MARK: - Reusable code block

struct GuideCodeBlock: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.system(size: 11.2, design: .monospaced))
            .textSelection(.enabled)
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Theme.hairline, lineWidth: 0.5)
            )
    }
}

// MARK: - MCP 使用指南窗口

struct MCPGuideView: View {
    @EnvironmentObject private var model: AppModel
    @PanelDismiss private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    section("1. 智能体接入", detail: "MCP 服务只监听本机 127.0.0.1，随应用启动并在插件中心启用 MCP Server 后运行。") {
                        GuideCodeBlock(GuideContent.mcpConnectExample)
                    }
                    section("2. 开放已抓到的请求（检索 → 读取 → 导出）", detail: "所有抓包工具共用同一套筛选条件，可按域名、路径、方法、状态、正文与耗时过滤。") {
                        GuideCodeBlock(GuideContent.mcpCaptureExample)
                    }
                    section("3. 让智能体按规则 Mock 接口", detail: "支持参数路由（新旧样式切换）、固定/循环/随机/条件选择与组合场景。") {
                        GuideCodeBlock(GuideContent.mcpMockExample)
                    }
                    section("4. 工具清单", detail: "4 个抓包数据工具（capture_search / capture_stats / capture_get / capture_export）与 17 个 Mock 配置工具（mock_*），完整字段说明见 docs/mcp-mock.md。") {
                        EmptyView()
                    }
                }
                .padding(20)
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
                    .fill(Theme.badgeBackground)
                Image(systemName: "book.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
            }
            .frame(width: 40, height: 40)

            VStack(alignment: .leading, spacing: 2) {
                Text("MCP 使用说明与示例")
                    .font(.system(size: 18, weight: .bold))
                Text("智能体接入、抓包数据开放与 Mock 配置的完整示例")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("复制完整指南") {
                model.copyToPasteboard(GuideContent.mcpUsageText)
            }
            Button("完成") {
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
        }
        .padding(18)
        .background(Theme.sidebarBackground)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Text("MCP 地址：\(model.mcpEndpointURL)")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            Spacer()
            Button("打开文档 docs/mcp-mock.md") {
                model.openReleaseDoc("mcp-mock.md")
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
        .background(Theme.sidebarBackground)
    }

    private func section<Content: View>(
        _ title: String,
        detail: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            Text(detail)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 0.5)
        )
    }
}

// MARK: - 插件扩展指南窗口

struct PluginExtensionGuideView: View {
    @EnvironmentObject private var model: AppModel
    @PanelDismiss private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    section("1. 外置插件（推荐，直接可装）", detail: "放在插件目录中的独立文件夹，包含 plugin.json 与可执行入口，无需重新编译应用。") {
                        GuideCodeBlock(GuideContent.pluginExternalExample)
                    }
                    section("2. 内置 Swift 插件（需要重新编译）", detail: "随应用编译，实现 PacketLensPlugin 协议并注册到 BuiltinPluginCatalog，适合高性能与需要访问核心能力的官方插件。") {
                        GuideCodeBlock(GuideContent.pluginBuiltinExample)
                    }
                    section("3. 安装与调试", detail: "插件中心「添加插件」支持从文件夹安装、安装示例 json-audit、新建插件模板 my-plugin；修改后在插件中心点「重新加载」。") {
                        HStack(spacing: 8) {
                            Button {
                                model.installPluginFromDirectory()
                            } label: {
                                Label("从文件夹安装…", systemImage: "folder.badge.plus")
                            }
                            Button {
                                model.installExamplePlugin()
                            } label: {
                                Label("安装示例 json-audit", systemImage: "shippingbox")
                            }
                            Button {
                                model.createPluginTemplate()
                            } label: {
                                Label("新建插件模板", systemImage: "doc.badge.plus")
                            }
                            Spacer()
                        }
                        .controlSize(.small)
                    }
                }
                .padding(20)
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
                    .fill(Theme.badgeBackground)
                Image(systemName: "puzzlepiece.extension.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
            }
            .frame(width: 40, height: 40)

            VStack(alignment: .leading, spacing: 2) {
                Text("扩展插件：内置与外置")
                    .font(.system(size: 18, weight: .bold))
                Text("外置 plugin.json / stdin-stdout 协议与内置 Swift 插件开发示例")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("复制扩展示例") {
                model.copyToPasteboard(GuideContent.pluginExtensionText)
            }
            Button("完成") {
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
        }
        .padding(18)
        .background(Theme.sidebarBackground)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Text("插件目录：\(model.pluginDirectory.path)")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Spacer()
            Button("打开文档 docs/plugin-sdk.md") {
                model.openReleaseDoc("plugin-sdk.md")
            }
            Button("打开插件目录") {
                model.openPluginDirectory()
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
        .background(Theme.sidebarBackground)
    }

    private func section<Content: View>(
        _ title: String,
        detail: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            Text(detail)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 0.5)
        )
    }
}
