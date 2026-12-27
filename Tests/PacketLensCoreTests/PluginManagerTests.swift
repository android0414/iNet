import Testing
import PacketLensBuiltinPlugins
@testable import PacketLensCore

@Suite("PluginManager")
struct PluginManagerTests {
    @Test func builtInPluginsAnnotateFlowAndCanBeDisabled() async {
        let manager = PluginManager()
        await manager.registerBuiltIn(PerformanceAuditPlugin())
        await manager.registerBuiltIn(SensitiveDataAuditPlugin())
        await manager.registerBuiltIn(SecurityHeaderAuditPlugin())

        let flow = CaptureFlow(
            sequence: 1,
            durationMs: 1_500,
            scheme: "http",
            host: "example.com",
            port: 80,
            method: "GET",
            path: "/private?token=secret",
            statusCode: 500,
            request: HTTPRequestSnapshot(
                headers: [
                    HTTPHeader(name: "Authorization", value: "Bearer abc"),
                    HTTPHeader(name: "Host", value: "example.com")
                ]
            ),
            response: HTTPResponseSnapshot(
                headers: [
                    HTTPHeader(name: "Content-Type", value: "text/html"),
                    HTTPHeader(name: "Server", value: "DemoServer")
                ]
            )
        )

        let annotated = await manager.process(flow: flow)
        let titles = annotated.annotations.map(\.title)
        #expect(titles.contains("服务端错误 500"))
        #expect(titles.contains("慢请求"))
        #expect(titles.contains { $0.contains("敏感信息") })
        #expect(titles.contains { $0.contains("安全头") || $0.contains("安全响应头") })

        await manager.setEnabled(id: "builtin.performance", isEnabled: false)
        let second = await manager.process(flow: flow)
        #expect(!second.annotations.contains { $0.pluginID == "builtin.performance" })
    }

    @Test func validatesPluginDirectoryManifestAndEntrypoint() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PacketLensPluginValidate-\(UUID().uuidString)", isDirectory: true)
        let pluginDirectory = root.appendingPathComponent("demo", isDirectory: true)
        try FileManager.default.createDirectory(at: pluginDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        // 缺少 plugin.json
        #expect(throws: (any Error).self) {
            try PluginManager.validatePluginDirectory(pluginDirectory)
        }

        let manifest = PluginManifest(
            identifier: "com.example.validated",
            name: "Validated",
            version: "1.0.0",
            description: "测试用插件",
            entrypoint: "run.sh"
        )
        try JSONEncoder().encode(manifest).write(to: pluginDirectory.appendingPathComponent("plugin.json"))

        // plugin.json 存在但入口还不可执行
        #expect(throws: (any Error).self) {
            try PluginManager.validatePluginDirectory(pluginDirectory)
        }

        let scriptURL = pluginDirectory.appendingPathComponent("run.sh")
        try Data("#!/bin/sh\ncat >/dev/null\nprintf '{}'".utf8).write(to: scriptURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let validated = try PluginManager.validatePluginDirectory(pluginDirectory)
        #expect(validated.identifier == "com.example.validated")
        #expect(validated.entrypoint == "run.sh")
    }

    @Test func validatesStandalonePlugin() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PacketLensStandalone-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let manifest = PluginManifest(
            identifier: "com.example.standalone",
            name: "Standalone",
            version: "1.0.0",
            description: "测试用插件",
            entrypoint: "../escape.sh"
        )
        try JSONEncoder().encode(manifest).write(to: root.appendingPathComponent("plugin.json"))
        let script = root.appendingPathComponent("run.sh")
        try Data("#!/bin/sh\n".utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

        #expect(throws: (any Error).self) {
            try PluginManager.validatePluginDirectory(root)
        }
    }

    @Test func externalPluginLoadsAndRunsViaProcessProtocol() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PacketLensPluginTests-\(UUID().uuidString)", isDirectory: true)
        let pluginsDirectory = root.appendingPathComponent("Plugins", isDirectory: true)
        let pluginDirectory = pluginsDirectory.appendingPathComponent("demo-external", isDirectory: true)
        try FileManager.default.createDirectory(at: pluginDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let manifest = PluginManifest(
            identifier: "com.example.demo-external",
            name: "Demo External",
            version: "1.0.0",
            description: "Test plugin",
            author: "PacketLens Tests",
            entrypoint: "run.sh"
        )
        let manifestData = try JSONEncoder().encode(manifest)
        try manifestData.write(to: pluginDirectory.appendingPathComponent("plugin.json"))

        let script = """
        #!/bin/sh
        cat >/dev/null
        printf '{"annotations":[{"title":"外部插件命中","detail":"demo ok","severity":"warning","category":"demo"}]}'
        """
        let scriptURL = pluginDirectory.appendingPathComponent("run.sh")
        try Data(script.utf8).write(to: scriptURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let manager = PluginManager()
        let issues = await manager.loadExternalPlugins(from: [pluginsDirectory])
        #expect(issues.isEmpty, "Unexpected plugin issues: \(issues)")

        let descriptors = await manager.descriptors()
        #expect(descriptors.first?.manifest.identifier == "com.example.demo-external")
        #expect(descriptors.first?.origin == .external)

        let flow = CaptureFlow(
            sequence: 1,
            host: "example.com",
            port: 80,
            method: "GET",
            path: "/",
            statusCode: 200
        )
        let annotated = await manager.process(flow: flow)
        let annotation = try #require(annotated.annotations.first)
        #expect(annotation.title == "外部插件命中")
        #expect(annotation.severity == .warning)
        #expect(annotation.pluginName == "Demo External")
    }
}
