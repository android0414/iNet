import Foundation

public final class MappingRuleStore: @unchecked Sendable {
    public let fileURL: URL
    private let lock = NSLock()
    private var configuration: MappingConfiguration

    public init(fileURL: URL? = nil) {
        let targetURL = fileURL ?? Self.makeDefaultFileURL()
        self.fileURL = targetURL
        if let data = try? Data(contentsOf: targetURL),
           let decoded = try? JSONDecoder().decode(MappingConfiguration.self, from: data) {
            configuration = decoded
        } else {
            configuration = .empty
        }
    }

    public func snapshot() -> MappingConfiguration {
        lock.lock()
        defer { lock.unlock() }
        return configuration
    }

    public func update(_ newConfiguration: MappingConfiguration) throws {
        lock.lock()
        configuration = newConfiguration
        let snapshot = configuration
        lock.unlock()

        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(snapshot)
        try data.write(to: fileURL, options: .atomic)
    }

    public static var defaultFileURL: URL {
        makeDefaultFileURL()
    }

    private static func makeDefaultFileURL() -> URL {
        let fileManager = FileManager.default
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base
            .appendingPathComponent("PacketLens", isDirectory: true)
            .appendingPathComponent("Mappings", isDirectory: true)
            .appendingPathComponent("mappings.json")
    }
}
