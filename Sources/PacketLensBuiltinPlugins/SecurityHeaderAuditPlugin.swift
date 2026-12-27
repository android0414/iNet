import Foundation
import PacketLensCore

public struct SecurityHeaderAuditPlugin: PacketLensPlugin {
    public let manifest = PluginManifest(
        identifier: "builtin.security-headers",
        name: "安全响应头审计",
        version: "0.1.0",
        description: "检查常见安全响应头、服务器信息泄露与缓存策略。",
        author: "PacketLens",
        entrypoint: "builtin",
        events: ["flow.completed"]
    )

    public init() {}

    public func analyze(flow: CaptureFlow) async -> [PluginAnnotation] {
        guard flow.kind != .tunnel, let response = flow.response else { return [] }
        let headers = response.headers
        let contentType = headers.firstValue(named: "Content-Type")?.lowercased() ?? ""
        let isHTML = contentType.contains("text/html")

        var warnings: [String] = []
        var infos: [String] = []

        if !headers.containsHeader(named: "X-Content-Type-Options") {
            warnings.append("缺少 X-Content-Type-Options")
        }
        if isHTML, !headers.containsHeader(named: "Content-Security-Policy") {
            infos.append("HTML 响应缺少 Content-Security-Policy")
        }
        if isHTML, !headers.containsHeader(named: "Referrer-Policy") {
            infos.append("HTML 响应缺少 Referrer-Policy")
        }
        if let server = headers.firstValue(named: "Server") {
            infos.append("暴露 Server：\(server)")
        }
        if let poweredBy = headers.firstValue(named: "X-Powered-By") {
            warnings.append("暴露技术栈：X-Powered-By: \(poweredBy)")
        }

        let details = warnings + infos
        guard !details.isEmpty else {
            guard isHTML else { return [] }
            return [
                PluginAnnotation(
                    pluginID: manifest.identifier,
                    pluginName: manifest.name,
                    title: "基础安全响应头完整",
                    detail: "已包含 X-Content-Type-Options、CSP 与 Referrer-Policy。",
                    severity: .success,
                    category: "security"
                )
            ]
        }

        return [
            PluginAnnotation(
                pluginID: manifest.identifier,
                pluginName: manifest.name,
                title: warnings.isEmpty ? "可补充安全响应头" : "发现 \(warnings.count) 项安全头风险",
                detail: details.joined(separator: "\n"),
                severity: warnings.isEmpty ? .info : .warning,
                category: "security"
            )
        ]
    }
}
