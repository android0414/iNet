import Foundation
import PacketLensCore

public struct SensitiveDataAuditPlugin: PacketLensPlugin {
    public let manifest = PluginManifest(
        identifier: "builtin.sensitive-data",
        name: "敏感信息检测",
        version: "0.1.0",
        description: "标记认证头、Cookie 与常见敏感查询参数，帮助在分享抓包前脱敏。",
        author: "PacketLens",
        entrypoint: "builtin",
        events: ["flow.completed"]
    )

    private let sensitiveHeaderNames: Set<String> = [
        "authorization", "proxy-authorization", "cookie", "set-cookie"
    ]

    private let sensitiveQueryTokens: [String] = [
        "token", "access_token", "session", "sessionid", "password", "passwd",
        "secret", "api_key", "apikey", "sign", "signature", "ticket", "auth"
    ]

    public init() {}

    public func analyze(flow: CaptureFlow) async -> [PluginAnnotation] {
        guard flow.kind != .tunnel else { return [] }

        var findings: [String] = []
        for header in flow.request.headers where sensitiveHeaderNames.contains(header.name.lowercased()) {
            findings.append("请求头 \(header.name)")
        }
        if let response = flow.response {
            for header in response.headers where header.name.caseInsensitiveCompare("Set-Cookie") == .orderedSame {
                findings.append("响应头 Set-Cookie")
            }
        }

        if let components = URLComponents(string: flow.url), let queryItems = components.queryItems {
            let matchedNames = queryItems.compactMap { item -> String? in
                let name = item.name.lowercased()
                return sensitiveQueryTokens.contains { name.contains($0.lowercased()) } ? item.name : nil
            }
            for name in Array(Set(matchedNames)).sorted() {
                findings.append("查询参数 \(name)")
            }
        }

        let uniqueFindings = Array(Set(findings)).sorted()
        guard !uniqueFindings.isEmpty else { return [] }

        return [
            PluginAnnotation(
                pluginID: manifest.identifier,
                pluginName: manifest.name,
                title: "检测到 \(uniqueFindings.count) 处敏感信息",
                detail: uniqueFindings.joined(separator: "、") + "。分享或导出前请确认已脱敏。",
                severity: .warning,
                category: "privacy"
            )
        ]
    }
}
