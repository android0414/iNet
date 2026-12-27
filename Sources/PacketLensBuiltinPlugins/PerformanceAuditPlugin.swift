import Foundation
import PacketLensCore

public struct PerformanceAuditPlugin: PacketLensPlugin {
    public let manifest = PluginManifest(
        identifier: "builtin.performance",
        name: "性能与状态检查",
        version: "0.1.0",
        description: "标记慢请求、异常状态码、连接错误与大体积响应。",
        author: "PacketLens",
        entrypoint: "builtin",
        events: ["flow.completed"]
    )

    public init() {}

    public func analyze(flow: CaptureFlow) async -> [PluginAnnotation] {
        var annotations: [PluginAnnotation] = []

        if let errorMessage = flow.errorMessage {
            annotations.append(
                PluginAnnotation(
                    pluginID: manifest.identifier,
                    pluginName: manifest.name,
                    title: "连接或解析异常",
                    detail: errorMessage,
                    severity: .error,
                    category: "performance"
                )
            )
        } else if let status = flow.statusCode {
            if status >= 500 {
                annotations.append(
                    PluginAnnotation(
                        pluginID: manifest.identifier,
                        pluginName: manifest.name,
                        title: "服务端错误 \(status)",
                        detail: "目标服务返回 \(status)，建议结合响应体与时间线排查。",
                        severity: .error,
                        category: "status"
                    )
                )
            } else if status >= 400 {
                annotations.append(
                    PluginAnnotation(
                        pluginID: manifest.identifier,
                        pluginName: manifest.name,
                        title: "客户端错误 \(status)",
                        detail: "请求返回 \(status)，请检查参数、鉴权或路由。",
                        severity: .warning,
                        category: "status"
                    )
                )
            }
        }

        if flow.durationMs >= 1_000 {
            annotations.append(
                PluginAnnotation(
                    pluginID: manifest.identifier,
                    pluginName: manifest.name,
                    title: "慢请求",
                    detail: "本次请求耗时 \(flow.shortDuration)，超过 1 秒阈值。",
                    severity: .warning,
                    category: "performance"
                )
            )
        }

        if flow.responseBytes >= 1_048_576 {
            annotations.append(
                PluginAnnotation(
                    pluginID: manifest.identifier,
                    pluginName: manifest.name,
                    title: "大体积响应",
                    detail: "响应传输约 \(flow.responseBytes / 1024) KB，仅保留预览内容。",
                    severity: .info,
                    category: "performance"
                )
            )
        }

        return annotations
    }
}
