import Foundation

public struct MockRequestContext: Sendable {
    public var method: String
    public var target: ResolvedRequestTarget
    public var headers: [HTTPHeader]
    public var body: Data

    public init(
        method: String,
        target: ResolvedRequestTarget,
        headers: [HTTPHeader] = [],
        body: Data = Data()
    ) {
        self.method = method
        self.target = target
        self.headers = headers
        self.body = body
    }
}

public final class MockRuleStore: @unchecked Sendable {
    public let fileURL: URL
    private let lock = NSLock()
    private var configuration: MockConfiguration
    private var cycleState: [UUID: Int] = [:]
    private var changeHandler: (@Sendable (MockConfiguration) -> Void)?

    public init(fileURL: URL? = nil) {
        let targetURL = fileURL ?? Self.makeDefaultFileURL()
        self.fileURL = targetURL
        if let data = try? Data(contentsOf: targetURL),
           let decoded = try? JSONDecoder().decode(MockConfiguration.self, from: data) {
            configuration = decoded
        } else {
            configuration = .empty
        }
    }

    public func snapshot() -> MockConfiguration {
        lock.lock()
        defer { lock.unlock() }
        return configuration
    }

    public func update(_ newConfiguration: MockConfiguration) throws {
        try persist(newConfiguration, resetCycles: true)
    }

    public func setChangeHandler(_ handler: (@Sendable (MockConfiguration) -> Void)?) {
        lock.lock()
        changeHandler = handler
        lock.unlock()
    }

    public func mutate(_ body: (inout MockConfiguration) throws -> Void) throws -> MockConfiguration {
        lock.lock()
        var copy = configuration
        lock.unlock()

        try body(&copy)
        try persist(copy, resetCycles: false)
        return copy
    }

    public func resetCycle(endpointID: UUID? = nil) {
        lock.lock()
        if let endpointID {
            cycleState.removeValue(forKey: endpointID)
        } else {
            cycleState.removeAll()
        }
        lock.unlock()
    }

    public func resolve(_ context: MockRequestContext) -> MockResolution? {
        lock.lock()
        defer { lock.unlock() }
        return select(context, advanceCycle: true, configuration: configuration, cycleState: &cycleState)
    }

    public func preview(_ context: MockRequestContext) -> MockResolution? {
        lock.lock()
        defer { lock.unlock() }
        var copy = cycleState
        return select(context, advanceCycle: false, configuration: configuration, cycleState: &copy)
    }

    public static var defaultFileURL: URL {
        makeDefaultFileURL()
    }

    private func persist(_ newConfiguration: MockConfiguration, resetCycles: Bool) throws {
        lock.lock()
        configuration = newConfiguration
        if resetCycles {
            cycleState.removeAll()
        }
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

    private func select(
        _ context: MockRequestContext,
        advanceCycle: Bool,
        configuration: MockConfiguration,
        cycleState: inout [UUID: Int]
    ) -> MockResolution? {
        guard configuration.isEnabled else { return nil }
        let canonical = MappingEngine.canonicalTarget(for: context.target)

        guard let endpoint = configuration.endpoints.first(where: { endpoint in
            endpoint.isEnabled
                && Self.methodMatches(endpoint.method, requestMethod: context.method)
                && MappingEngine.matches(
                    pattern: endpoint.matchPattern,
                    matchType: endpoint.matchType,
                    includeSubpaths: endpoint.includeSubpaths,
                    canonicalTarget: canonical
                )
        }) else {
            return nil
        }

        let enabledCases = endpoint.enabledCases
        guard !enabledCases.isEmpty else { return nil }

        if let activeScenarioID = configuration.activeScenarioID,
           let scenario = configuration.scenarios.first(where: { $0.id == activeScenarioID && $0.isEnabled }),
           let binding = scenario.bindings.first(where: { $0.endpointID == endpoint.id }),
           let matchedCase = enabledCases.first(where: { $0.id == binding.caseID }) {
            return MockResolution(
                endpoint: endpoint,
                responseCase: matchedCase,
                scenario: scenario,
                reason: .scenario
            )
        }

        for route in endpoint.parameterRoutes where route.isEnabled {
            guard !route.key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let extracted = MockRequestFieldExtractor.value(
                source: route.source,
                key: route.key,
                context: context
            )

            if let extracted {
                if let entry = route.entries.first(where: { $0.value == extracted }),
                   let matchedCase = enabledCases.first(where: { $0.id == entry.caseID }) {
                    return MockResolution(
                        endpoint: endpoint,
                        responseCase: matchedCase,
                        scenario: nil,
                        reason: .parameter
                    )
                }
                if let fallbackCaseID = route.fallbackCaseID,
                   let matchedCase = enabledCases.first(where: { $0.id == fallbackCaseID }) {
                    return MockResolution(
                        endpoint: endpoint,
                        responseCase: matchedCase,
                        scenario: nil,
                        reason: .parameter
                    )
                }
                continue
            }

            if let fallbackCaseID = route.fallbackCaseID,
               let matchedCase = enabledCases.first(where: { $0.id == fallbackCaseID }) {
                return MockResolution(
                    endpoint: endpoint,
                    responseCase: matchedCase,
                    scenario: nil,
                    reason: .parameter
                )
            }
        }

        switch endpoint.strategy {
        case .fixed:
            let matchedCase = enabledCases.first(where: { $0.id == endpoint.defaultCaseID }) ?? enabledCases[0]
            return MockResolution(endpoint: endpoint, responseCase: matchedCase, scenario: nil, reason: .fixed)

        case .cycle:
            let index = cycleState[endpoint.id, default: 0]
            let matchedCase = enabledCases[index % enabledCases.count]
            if advanceCycle {
                cycleState[endpoint.id] = (index + 1) % enabledCases.count
            }
            return MockResolution(endpoint: endpoint, responseCase: matchedCase, scenario: nil, reason: .cycle)

        case .random:
            let matchedCase = enabledCases.randomElement() ?? enabledCases[0]
            return MockResolution(endpoint: endpoint, responseCase: matchedCase, scenario: nil, reason: .random)

        case .conditional:
            if let matchedCase = endpoint.cases.first(where: { responseCase in
                responseCase.isEnabled
                    && !responseCase.conditions.isEmpty
                    && responseCase.conditions.allSatisfy { MockRequestFieldExtractor.matches($0, context: context) }
            }) {
                return MockResolution(
                    endpoint: endpoint,
                    responseCase: matchedCase,
                    scenario: nil,
                    reason: .conditional
                )
            }
            let matchedCase = enabledCases.first(where: { $0.id == endpoint.defaultCaseID }) ?? enabledCases[0]
            return MockResolution(endpoint: endpoint, responseCase: matchedCase, scenario: nil, reason: .fixed)
        }
    }

    private static func methodMatches(_ configured: String, requestMethod: String) -> Bool {
        let trimmed = configured.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return trimmed.isEmpty || trimmed == "ANY" || trimmed == requestMethod.uppercased()
    }

    private static func makeDefaultFileURL() -> URL {
        let fileManager = FileManager.default
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base
            .appendingPathComponent("PacketLens", isDirectory: true)
            .appendingPathComponent("Mocks", isDirectory: true)
            .appendingPathComponent("mocks.json")
    }
}

enum MockRequestFieldExtractor {
    static func matches(_ condition: MockCondition, context: MockRequestContext) -> Bool {
        let actual = value(source: condition.source, key: condition.key, context: context)
        switch condition.op {
        case .equals:
            return actual == condition.value
        case .notEquals:
            return actual != condition.value
        case .contains:
            guard let actual else { return false }
            return actual.localizedCaseInsensitiveContains(condition.value)
        case .exists:
            return actual != nil
        case .notExists:
            return actual == nil
        case .regex:
            guard let actual, let regex = try? NSRegularExpression(pattern: condition.value) else {
                return false
            }
            let range = NSRange(actual.startIndex..<actual.endIndex, in: actual)
            return regex.firstMatch(in: actual, options: [], range: range) != nil
        }
    }

    static func value(
        source: MockConditionSource,
        key: String,
        context: MockRequestContext
    ) -> String? {
        switch source {
        case .query:
            return queryValue(named: key, target: context.target)
        case .header:
            return context.headers.firstValue(named: key)
        case .path:
            let path = context.target.originFormPath.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? "/"
            return path
        case .bodyJSON:
            return bodyJSONValue(path: key, body: context.body)
        }
    }

    private static func queryValue(named name: String, target: ResolvedRequestTarget) -> String? {
        let path = target.originFormPath.isEmpty ? "/" : target.originFormPath
        let normalizedPath = path.hasPrefix("/") ? path : "/" + path
        guard let components = URLComponents(string: "http://mock.local" + normalizedPath) else {
            return nil
        }
        return components.queryItems?.last(where: { $0.name == name })?.value ?? nil
    }

    private static func bodyJSONValue(path rawPath: String, body: Data) -> String? {
        guard !body.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: body) else {
            return nil
        }
        let tokens = parsePath(rawPath)
        guard !tokens.isEmpty else { return nil }
        var current: Any = root
        for token in tokens {
            switch token {
            case .key(let key):
                guard let object = current as? [String: Any], let next = object[key] else { return nil }
                current = next
            case .index(let index):
                guard let array = current as? [Any], index >= 0, index < array.count else { return nil }
                current = array[index]
            }
        }
        return stringValue(current)
    }

    private enum PathToken {
        case key(String)
        case index(Int)
    }

    private static func parsePath(_ raw: String) -> [PathToken] {
        var path = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if path.hasPrefix("$.") {
            path.removeFirst(2)
        } else if path.hasPrefix("$") {
            path.removeFirst()
        }
        path = path.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard !path.isEmpty else { return [] }

        var tokens: [PathToken] = []
        var current = ""
        var index = path.startIndex
        while index < path.endIndex {
            let character = path[index]
            if character == "." {
                if !current.isEmpty {
                    tokens.append(.key(current))
                    current = ""
                }
            } else if character == "[" {
                if !current.isEmpty {
                    tokens.append(.key(current))
                    current = ""
                }
                if let closing = path[index...].firstIndex(of: "]") {
                    let numberStart = path.index(after: index)
                    let numberText = String(path[numberStart..<closing])
                    if let number = Int(numberText) {
                        tokens.append(.index(number))
                    }
                    index = closing
                }
            } else {
                current.append(character)
            }
            index = path.index(after: index)
        }
        if !current.isEmpty {
            tokens.append(.key(current))
        }
        return tokens
    }

    private static func stringValue(_ value: Any) -> String? {
        if value is NSNull {
            return nil
        }
        if let string = value as? String {
            return string
        }
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return number.boolValue ? "true" : "false"
            }
            let doubleValue = number.doubleValue
            if doubleValue.rounded() == doubleValue {
                return String(number.int64Value)
            }
            return String(doubleValue)
        }
        return String(describing: value)
    }
}
