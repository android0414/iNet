import Foundation

public enum MockSelectionStrategy: String, Codable, CaseIterable, Identifiable, Sendable {
    case fixed
    case cycle
    case random
    case conditional

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .fixed: "固定 Case"
        case .cycle: "循环切换"
        case .random: "随机 Case"
        case .conditional: "条件匹配"
        }
    }
}

public enum MockConditionSource: String, Codable, CaseIterable, Identifiable, Sendable {
    case query
    case header
    case bodyJSON = "body_json"
    case path

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .query: "Query 参数"
        case .header: "请求头"
        case .bodyJSON: "请求体 JSON"
        case .path: "URL 路径"
        }
    }
}

public enum MockConditionOperator: String, Codable, CaseIterable, Identifiable, Sendable {
    case equals
    case notEquals = "not_equals"
    case contains
    case exists
    case notExists = "not_exists"
    case regex

    public var id: String { rawValue }
}

public struct MockCondition: Codable, Hashable, Sendable {
    public var source: MockConditionSource
    public var key: String
    public var op: MockConditionOperator
    public var value: String

    public init(
        source: MockConditionSource = .query,
        key: String,
        op: MockConditionOperator = .equals,
        value: String = ""
    ) {
        self.source = source
        self.key = key
        self.op = op
        self.value = value
    }
}

public struct MockResponseCase: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var isEnabled: Bool
    public var statusCode: Int
    public var reason: String
    public var contentType: String
    public var headers: [HTTPHeader]
    public var body: String
    public var isBodyBase64: Bool
    public var conditions: [MockCondition]

    public init(
        id: UUID = UUID(),
        name: String,
        isEnabled: Bool = true,
        statusCode: Int = 200,
        reason: String = "OK",
        contentType: String = "application/json; charset=utf-8",
        headers: [HTTPHeader] = [],
        body: String = "{}",
        isBodyBase64: Bool = false,
        conditions: [MockCondition] = []
    ) {
        self.id = id
        self.name = name
        self.isEnabled = isEnabled
        self.statusCode = statusCode
        self.reason = reason
        self.contentType = contentType
        self.headers = headers
        self.body = body
        self.isBodyBase64 = isBodyBase64
        self.conditions = conditions
    }

    public var bodyData: Data {
        if isBodyBase64, let decoded = Data(base64Encoded: body) {
            return decoded
        }
        return Data(body.utf8)
    }
}

public struct MockParameterRouteEntry: Codable, Hashable, Sendable {
    public var value: String
    public var caseID: UUID

    public init(value: String, caseID: UUID) {
        self.value = value
        self.caseID = caseID
    }
}

public struct MockParameterRoute: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var isEnabled: Bool
    public var source: MockConditionSource
    public var key: String
    public var entries: [MockParameterRouteEntry]
    public var fallbackCaseID: UUID?

    public init(
        id: UUID = UUID(),
        isEnabled: Bool = true,
        source: MockConditionSource = .query,
        key: String,
        entries: [MockParameterRouteEntry] = [],
        fallbackCaseID: UUID? = nil
    ) {
        self.id = id
        self.isEnabled = isEnabled
        self.source = source
        self.key = key
        self.entries = entries
        self.fallbackCaseID = fallbackCaseID
    }
}

public struct MockEndpoint: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var isEnabled: Bool
    public var method: String
    public var matchPattern: String
    public var matchType: MappingMatchType
    public var includeSubpaths: Bool
    public var strategy: MockSelectionStrategy
    public var defaultCaseID: UUID?
    public var parameterRoutes: [MockParameterRoute]
    public var cases: [MockResponseCase]

    public init(
        id: UUID = UUID(),
        name: String,
        isEnabled: Bool = true,
        method: String = "ANY",
        matchPattern: String,
        matchType: MappingMatchType = .wildcard,
        includeSubpaths: Bool = true,
        strategy: MockSelectionStrategy = .fixed,
        defaultCaseID: UUID? = nil,
        parameterRoutes: [MockParameterRoute] = [],
        cases: [MockResponseCase] = []
    ) {
        self.id = id
        self.name = name
        self.isEnabled = isEnabled
        self.method = method
        self.matchPattern = matchPattern
        self.matchType = matchType
        self.includeSubpaths = includeSubpaths
        self.strategy = strategy
        self.defaultCaseID = defaultCaseID
        self.parameterRoutes = parameterRoutes
        self.cases = cases
    }

    public var enabledCases: [MockResponseCase] {
        cases.filter(\.isEnabled)
    }
}

public struct MockScenarioBinding: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var endpointID: UUID
    public var caseID: UUID

    public init(id: UUID = UUID(), endpointID: UUID, caseID: UUID) {
        self.id = id
        self.endpointID = endpointID
        self.caseID = caseID
    }
}

public struct MockScenario: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var description: String
    public var isEnabled: Bool
    public var bindings: [MockScenarioBinding]

    public init(
        id: UUID = UUID(),
        name: String,
        description: String = "",
        isEnabled: Bool = true,
        bindings: [MockScenarioBinding] = []
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.isEnabled = isEnabled
        self.bindings = bindings
    }
}

public struct MockConfiguration: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var activeScenarioID: UUID?
    public var endpoints: [MockEndpoint]
    public var scenarios: [MockScenario]

    public init(
        isEnabled: Bool = false,
        activeScenarioID: UUID? = nil,
        endpoints: [MockEndpoint] = [],
        scenarios: [MockScenario] = []
    ) {
        self.isEnabled = isEnabled
        self.activeScenarioID = activeScenarioID
        self.endpoints = endpoints
        self.scenarios = scenarios
    }

    public static let empty = MockConfiguration()
}

public enum MockSelectionReason: String, Codable, Sendable {
    case scenario
    case parameter
    case fixed
    case cycle
    case random
    case conditional
}

public struct MockResolution: Sendable {
    public let endpoint: MockEndpoint
    public let responseCase: MockResponseCase
    public let scenario: MockScenario?
    public let reason: MockSelectionReason

    public init(
        endpoint: MockEndpoint,
        responseCase: MockResponseCase,
        scenario: MockScenario?,
        reason: MockSelectionReason
    ) {
        self.endpoint = endpoint
        self.responseCase = responseCase
        self.scenario = scenario
        self.reason = reason
    }

    public var displayName: String {
        if let scenario {
            return "\(scenario.name) · \(endpoint.name) · \(responseCase.name)"
        }
        return "\(endpoint.name) · \(responseCase.name)"
    }
}
