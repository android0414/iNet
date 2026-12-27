import PacketLensCore

public enum BuiltinPluginCatalog {
    public static func makePlugins() -> [any PacketLensPlugin] {
        [
            MCPMockPlugin(),
            PerformanceAuditPlugin(),
            SensitiveDataAuditPlugin(),
            SecurityHeaderAuditPlugin()
        ]
    }
}
