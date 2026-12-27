import Foundation

public final class NetworkConditionStore: @unchecked Sendable {
    public let fileURL: URL
    private let lock = NSLock()
    private var configuration: NetworkConditionsConfiguration
    private var changeHandler: (@Sendable (NetworkConditionsConfiguration) -> Void)?

    public init(fileURL: URL? = nil) {
        let targetURL = fileURL ?? Self.makeDefaultFileURL()
        self.fileURL = targetURL
        if let data = try? Data(contentsOf: targetURL),
           let decoded = try? JSONDecoder().decode(NetworkConditionsConfiguration.self, from: data) {
            configuration = decoded
        } else {
            configuration = .empty
        }
    }

    public func snapshot() -> NetworkConditionsConfiguration {
        lock.lock()
        defer { lock.unlock() }
        return configuration
    }

    public func setChangeHandler(_ handler: (@Sendable (NetworkConditionsConfiguration) -> Void)?) {
        lock.lock()
        changeHandler = handler
        lock.unlock()
    }

    public func update(_ newConfiguration: NetworkConditionsConfiguration) throws {
        try persist(newConfiguration)
    }

    public func mutate(_ body: (inout NetworkConditionsConfiguration) throws -> Void) throws -> NetworkConditionsConfiguration {
        lock.lock()
        var copy = configuration
        lock.unlock()
        try body(&copy)
        try persist(copy)
        return copy
    }

    public func resolve(host: String, port: UInt16) -> NetworkConditionProfile? {
        let config = snapshot()
        guard config.isEnabled else { return nil }
        guard let rule = config.rules.first(where: { $0.id == config.activeRuleID && $0.isEnabled })
            ?? config.rules.first(where: \.isEnabled) else {
            return nil
        }
        if rule.applyGlobally { return rule.profile }
        guard let (ruleHost, rulePort) = Self.parseHostPort(rule.host) else { return nil }
        guard ruleHost.caseInsensitiveCompare(host) == .orderedSame else { return nil }
        if let rulePort, rulePort != port { return nil }
        return rule.profile
    }

    public static func parseHostPort(_ raw: String) -> (host: String, port: UInt16?)? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        guard !value.contains("*"), !value.contains("?"), !value.contains("/"), !value.contains(" ") else {
            return nil
        }

        if value.hasPrefix("[") {
            guard let closing = value.firstIndex(of: "]") else { return nil }
            let host = String(value[value.index(after: value.startIndex)..<closing])
            let rest = value[value.index(after: closing)...]
            if rest.hasPrefix(":") {
                let portText = String(rest.dropFirst())
                guard let port = UInt16(portText) else { return nil }
                return (host, port)
            }
            return (host, nil)
        }

        let colonCount = value.filter { $0 == ":" }.count
        if colonCount == 1, let colon = value.lastIndex(of: ":") {
            let host = String(value[..<colon])
            let portText = String(value[value.index(after: colon)...])
            guard let port = UInt16(portText), !host.isEmpty else { return nil }
            return (host, port)
        }
        return (value, nil)
    }

    private func persist(_ newConfiguration: NetworkConditionsConfiguration) throws {
        lock.lock()
        configuration = newConfiguration
        let snapshot = configuration
        let handler = changeHandler
        lock.unlock()

        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(snapshot)
        try data.write(to: fileURL, options: .atomic)
        handler?(snapshot)
    }

    private static func makeDefaultFileURL() -> URL {
        let fileManager = FileManager.default
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base
            .appendingPathComponent("PacketLens", isDirectory: true)
            .appendingPathComponent("NetworkConditions", isDirectory: true)
            .appendingPathComponent("network-conditions.json")
    }
}
