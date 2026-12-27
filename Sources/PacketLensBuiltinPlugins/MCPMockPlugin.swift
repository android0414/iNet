import PacketLensCore

public struct MCPMockPlugin: PacketLensPlugin {
    public var manifest: PluginManifest {
        PluginManifest(
            identifier: MCPMetadata.pluginIdentifier,
            name: "MCP Server",
            version: "1.1.0",
            description: "以本地 Streamable HTTP MCP 服务向智能体开放抓包数据查询、请求响应读取、双文件导出和 MCP Resources，同时支持 Mock 接口、case 池、参数路由与组合场景配置。默认监听 127.0.0.1:9100/mcp。",
            author: "PacketLens",
            entrypoint: "builtin",
            events: ["mcp.tools"],
            capabilities: ["mcp", "capture", "mock"]
        )
    }

    public init() {}

    public func analyze(flow: CaptureFlow) async -> [PluginAnnotation] {
        []
    }
}
