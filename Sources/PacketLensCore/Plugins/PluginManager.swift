import Foundation

public actor PluginManager: FlowAnnotating {
    private struct Entry {
        let plugin: any PacketLensPlugin
        var origin: PluginOrigin
        var isEnabled: Bool
    }

    private var entries: [String: Entry] = [:]
    private var order: [String] = []
    private var disabledExternalIDs: Set<String> = []

    public init() {}

    public func registerBuiltIn(_ plugin: any PacketLensPlugin) {
        let id = plugin.manifest.identifier
        entries[id] = Entry(plugin: plugin, origin: .builtIn, isEnabled: true)
        if !order.contains(id) {
            order.append(id)
        }
    }

    @discardableResult
    public func loadExternalPlugins(from directories: [URL]) -> [PluginLoadIssue] {
        let fileManager = FileManager.default

        let oldExternalIDs = entries.filter { $0.value.origin == .external }.map(\.key)
        for id in oldExternalIDs {
            entries.removeValue(forKey: id)
        }
        order.removeAll { oldExternalIDs.contains($0) }

        var issues: [PluginLoadIssue] = []
        var discovered: [(PluginManifest, URL, URL)] = []
        var seenIDs = Set(entries.keys)

        for directory in directories {
            guard fileManager.fileExists(atPath: directory.path) else { continue }

            let children: [URL]
            do {
                children = try fileManager.contentsOfDirectory(
                    at: directory,
                    includingPropertiesForKeys: [.isDirectoryKey],
                    options: [.skipsHiddenFiles]
                ).sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            } catch {
                issues.append(PluginLoadIssue(path: directory.path, message: "无法读取插件目录：\(error.localizedDescription)"))
                continue
            }

            for child in children {
                let isDirectory = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                guard isDirectory else { continue }

                let manifestURL = child.appendingPathComponent("plugin.json")
                guard fileManager.fileExists(atPath: manifestURL.path) else {
                    issues.append(PluginLoadIssue(path: child.path, message: "缺少 plugin.json"))
                    continue
                }

                do {
                    let manifestData = try Data(contentsOf: manifestURL)
                    let manifest = try JSONDecoder().decode(PluginManifest.self, from: manifestData)
                    guard manifest.apiVersion == PluginManifest.currentAPIVersion else {
                        throw ExternalPluginError.invalidEntrypoint("不支持的 API 版本 \(manifest.apiVersion)，当前为 \(PluginManifest.currentAPIVersion)")
                    }
                    guard !manifest.identifier.isEmpty else {
                        throw ExternalPluginError.invalidEntrypoint("插件 identifier 为空")
                    }
                    guard !seenIDs.contains(manifest.identifier) else {
                        issues.append(PluginLoadIssue(path: child.path, message: "插件标识冲突：\(manifest.identifier)"))
                        continue
                    }
                    guard !manifest.entrypoint.hasPrefix("/") else {
                        throw ExternalPluginError.invalidEntrypoint(manifest.entrypoint)
                    }

                    let pluginDirectory = child.standardizedFileURL
                    let executableURL = pluginDirectory.appendingPathComponent(manifest.entrypoint).standardizedFileURL
                    let rootPrefix = pluginDirectory.path.hasSuffix("/") ? pluginDirectory.path : pluginDirectory.path + "/"
                    guard executableURL.path.hasPrefix(rootPrefix),
                          fileManager.isExecutableFile(atPath: executableURL.path) else {
                        throw ExternalPluginError.invalidEntrypoint(executableURL.path)
                    }

                    seenIDs.insert(manifest.identifier)
                    discovered.append((manifest, pluginDirectory, executableURL))
                } catch {
                    issues.append(PluginLoadIssue(path: child.path, message: error.localizedDescription))
                }
            }
        }

        for (manifest, directory, executableURL) in discovered {
            let plugin = ExternalProcessPlugin(
                manifest: manifest,
                pluginDirectory: directory,
                executableURL: executableURL
            )
            entries[manifest.identifier] = Entry(
                plugin: plugin,
                origin: .external,
                isEnabled: !disabledExternalIDs.contains(manifest.identifier)
            )
            order.append(manifest.identifier)
        }

        return issues
    }

    /// 校验一个外置插件目录（含 plugin.json 与可执行入口）的清单。
    public static func validatePluginDirectory(_ directory: URL) throws -> PluginManifest {
        let manifestURL = directory.appendingPathComponent("plugin.json")
        guard FileManager.default.fileExists(atPath: manifestURL.path) else {
            throw ExternalPluginError.invalidEntrypoint("缺少 plugin.json")
        }
        let data = try Data(contentsOf: manifestURL)
        let manifest = try JSONDecoder().decode(PluginManifest.self, from: data)
        guard manifest.apiVersion == PluginManifest.currentAPIVersion else {
            throw ExternalPluginError.invalidEntrypoint("不支持的 API 版本 \(manifest.apiVersion)，当前为 \(PluginManifest.currentAPIVersion)")
        }
        guard !manifest.identifier.isEmpty else {
            throw ExternalPluginError.invalidEntrypoint("插件 identifier 为空")
        }
        guard !manifest.entrypoint.hasPrefix("/") else {
            throw ExternalPluginError.invalidEntrypoint(manifest.entrypoint)
        }
        let rootPrefix = directory.path.hasSuffix("/") ? directory.path : directory.path + "/"
        let executableURL = directory.appendingPathComponent(manifest.entrypoint).standardizedFileURL
        guard executableURL.path.hasPrefix(rootPrefix),
              FileManager.default.isExecutableFile(atPath: executableURL.path) else {
            throw ExternalPluginError.invalidEntrypoint(executableURL.path)
        }
        return manifest
    }

    public func descriptors() -> [PluginDescriptor] {
        order.compactMap { id in
            guard let entry = entries[id] else { return nil }
            return PluginDescriptor(
                manifest: entry.plugin.manifest,
                origin: entry.origin,
                isEnabled: entry.isEnabled
            )
        }
    }

    public func setEnabled(id: String, isEnabled: Bool) {
        guard var entry = entries[id] else { return }
        entry.isEnabled = isEnabled
        entries[id] = entry
        if entry.origin == .external {
            if isEnabled {
                disabledExternalIDs.remove(id)
            } else {
                disabledExternalIDs.insert(id)
            }
        }
    }

    public func process(flow: CaptureFlow) async -> CaptureFlow {
        var annotated = flow
        for id in order {
            guard let entry = entries[id], entry.isEnabled else { continue }
            let plugin = entry.plugin
            let results = await plugin.analyze(flow: annotated)
            annotated.annotations.append(contentsOf: results.map { annotation in
                var stamped = annotation
                stamped.pluginID = plugin.manifest.identifier
                stamped.pluginName = plugin.manifest.name
                return stamped
            })
        }
        return annotated
    }
}
