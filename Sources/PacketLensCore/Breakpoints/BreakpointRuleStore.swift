import Foundation

public final class BreakpointRuleStore: @unchecked Sendable {
    public let fileURL: URL
    private let lock = NSLock()
    private var configuration: BreakpointConfiguration
    private var changeHandler: (@Sendable (BreakpointConfiguration) -> Void)?

    public init(fileURL: URL? = nil) {
        let targetURL = fileURL ?? Self.makeDefaultFileURL()
        self.fileURL = targetURL
        if let data = try? Data(contentsOf: targetURL),
           let decoded = try? JSONDecoder().decode(BreakpointConfiguration.self, from: data) {
            configuration = decoded
        } else {
            configuration = .empty
        }
    }

    public func snapshot() -> BreakpointConfiguration {
        lock.lock()
        defer { lock.unlock() }
        return configuration
    }

    public func setChangeHandler(_ handler: (@Sendable (BreakpointConfiguration) -> Void)?) {
        lock.lock()
        changeHandler = handler
        lock.unlock()
    }

    public func update(_ newConfiguration: BreakpointConfiguration) throws {
        try persist(newConfiguration)
    }

    public func mutate(_ body: (inout BreakpointConfiguration) throws -> Void) throws -> BreakpointConfiguration {
        let current = snapshot()
        var copy = current
        try body(&copy)
        try persist(copy)
        return copy
    }

    private func persist(_ newConfiguration: BreakpointConfiguration) throws {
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

    public static var defaultFileURL: URL {
        makeDefaultFileURL()
    }

    private static func makeDefaultFileURL() -> URL {
        let fileManager = FileManager.default
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base
            .appendingPathComponent("PacketLens", isDirectory: true)
            .appendingPathComponent("Breakpoints", isDirectory: true)
            .appendingPathComponent("breakpoints.json")
    }
}
