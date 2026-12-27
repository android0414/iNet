import Foundation

public struct ExternalProcessPlugin: PacketLensPlugin {
    public let manifest: PluginManifest
    public let pluginDirectory: URL
    public let executableURL: URL
    public let timeout: TimeInterval

    public init(
        manifest: PluginManifest,
        pluginDirectory: URL,
        executableURL: URL,
        timeout: TimeInterval = 5
    ) {
        self.manifest = manifest
        self.pluginDirectory = pluginDirectory
        self.executableURL = executableURL
        self.timeout = timeout
    }

    public func analyze(flow: CaptureFlow) async -> [PluginAnnotation] {
        do {
            let request = ExternalPluginRequest(pluginID: manifest.identifier, flow: flow)
            let input = try JSONEncoder().encode(request)
            let output = try await runProcess(input: input)

            let response: ExternalPluginResponse
            do {
                response = try JSONDecoder().decode(ExternalPluginResponse.self, from: output)
            } catch {
                throw ExternalPluginError.invalidJSON(error.localizedDescription)
            }

            return response.annotations.map { annotation in
                PluginAnnotation(
                    pluginID: manifest.identifier,
                    pluginName: manifest.name,
                    title: annotation.title,
                    detail: annotation.detail,
                    severity: AnnotationSeverity(rawValue: (annotation.severity ?? "info").lowercased()) ?? .info,
                    category: annotation.category ?? "plugin"
                )
            }
        } catch {
            return [
                PluginAnnotation(
                    pluginID: manifest.identifier,
                    pluginName: manifest.name,
                    title: "插件执行失败",
                    detail: error.localizedDescription,
                    severity: .error,
                    category: "plugin"
                )
            ]
        }
    }

    private func runProcess(input: Data) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let data = try ExternalProcessRunner.run(
                        input: input,
                        executableURL: executableURL,
                        workingDirectory: pluginDirectory,
                        pluginID: manifest.identifier,
                        timeout: timeout
                    )
                    continuation.resume(returning: data)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
