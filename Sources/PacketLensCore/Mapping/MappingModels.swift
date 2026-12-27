import Foundation

public enum MappingMatchType: String, Codable, CaseIterable, Identifiable, Sendable {
    case wildcard
    case exact

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .wildcard: "使用通配符"
        case .exact: "精确匹配"
        }
    }
}

public enum MapLocalTargetType: String, Codable, CaseIterable, Identifiable, Sendable {
    case file
    case directory

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .file: "本地文件"
        case .directory: "本地目录"
        }
    }
}

public enum MappingKind: String, Codable, Sendable {
    case mapLocal = "map_local"
    case mapRemote = "map_remote"
    case mock

    public var displayName: String {
        switch self {
        case .mapLocal: "本地映射"
        case .mapRemote: "远程映射"
        case .mock: "Mock 响应"
        }
    }
}

public struct MapLocalRule: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var isEnabled: Bool
    public var method: String
    public var matchPattern: String
    public var matchType: MappingMatchType
    public var includeSubpaths: Bool
    public var targetType: MapLocalTargetType
    public var path: String
    public var inlineBody: String?

    public init(
        id: UUID = UUID(),
        name: String = "无题",
        isEnabled: Bool = true,
        method: String = "ANY",
        matchPattern: String = "",
        matchType: MappingMatchType = .wildcard,
        includeSubpaths: Bool = true,
        targetType: MapLocalTargetType = .file,
        path: String = "",
        inlineBody: String? = nil
    ) {
        self.id = id
        self.name = name
        self.isEnabled = isEnabled
        self.method = method
        self.matchPattern = matchPattern
        self.matchType = matchType
        self.includeSubpaths = includeSubpaths
        self.targetType = targetType
        self.path = path
        self.inlineBody = inlineBody
    }

    public static func newRule() -> MapLocalRule {
        MapLocalRule()
    }

    public var pathSummary: String {
        if targetType == .directory {
            return "目录: \(path.isEmpty ? "未选择" : path)"
        }
        if !path.isEmpty {
            return "文件: \(path)"
        }
        if let inlineBody, !inlineBody.isEmpty {
            return "内联响应 · \(inlineBody.utf8.count) B"
        }
        return "文件: 未选择"
    }

    public var hasConfiguredContent: Bool {
        let trimmedPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if targetType == .directory {
            return !trimmedPath.isEmpty
        }
        return !trimmedPath.isEmpty || !(inlineBody ?? "").isEmpty
    }
}

public struct MapRemoteRule: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var isEnabled: Bool
    public var method: String
    public var matchPattern: String
    public var matchType: MappingMatchType
    public var includeSubpaths: Bool
    public var scheme: String?
    public var host: String?
    public var port: UInt16?
    public var path: String?
    public var query: String?
    public var preserveHostHeader: Bool

    public init(
        id: UUID = UUID(),
        name: String = "无题",
        isEnabled: Bool = true,
        method: String = "ANY",
        matchPattern: String = "",
        matchType: MappingMatchType = .wildcard,
        includeSubpaths: Bool = true,
        scheme: String? = nil,
        host: String? = nil,
        port: UInt16? = nil,
        path: String? = nil,
        query: String? = nil,
        preserveHostHeader: Bool = false
    ) {
        self.id = id
        self.name = name
        self.isEnabled = isEnabled
        self.method = method
        self.matchPattern = matchPattern
        self.matchType = matchType
        self.includeSubpaths = includeSubpaths
        self.scheme = scheme
        self.host = host
        self.port = port
        self.path = path
        self.query = query
        self.preserveHostHeader = preserveHostHeader
    }

    public static func newRule() -> MapRemoteRule {
        MapRemoteRule()
    }

    public var destinationSummary: String {
        let schemeText = scheme?.isEmpty == false ? scheme! : "保持协议"
        let hostText = host?.isEmpty == false ? host! : "保持主机"
        let portText = port.map { ":\($0)" } ?? ""
        let pathText = path?.isEmpty == false ? path! : ""
        let queryText = query?.isEmpty == false ? "?\(query!)" : ""
        return "\(schemeText)://\(hostText)\(portText)\(pathText)\(queryText)"
    }
}

public struct MappingConfiguration: Codable, Equatable, Sendable {
    public var mapLocalEnabled: Bool
    public var mapRemoteEnabled: Bool
    public var localRules: [MapLocalRule]
    public var remoteRules: [MapRemoteRule]

    public init(
        mapLocalEnabled: Bool = false,
        mapRemoteEnabled: Bool = false,
        localRules: [MapLocalRule] = [],
        remoteRules: [MapRemoteRule] = []
    ) {
        self.mapLocalEnabled = mapLocalEnabled
        self.mapRemoteEnabled = mapRemoteEnabled
        self.localRules = localRules
        self.remoteRules = remoteRules
    }

    public static let empty = MappingConfiguration()
}
