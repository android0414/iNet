import Foundation

public enum AnnotationSeverity: String, Codable, CaseIterable, Sendable {
    case info
    case success
    case warning
    case error

    public var displayName: String {
        switch self {
        case .info: "提示"
        case .success: "通过"
        case .warning: "注意"
        case .error: "异常"
        }
    }
}

public struct PluginAnnotation: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public var pluginID: String
    public var pluginName: String
    public var title: String
    public var detail: String
    public var severity: AnnotationSeverity
    public var category: String
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        pluginID: String,
        pluginName: String,
        title: String,
        detail: String,
        severity: AnnotationSeverity = .info,
        category: String = "general",
        createdAt: Date = Date()
    ) {
        self.id = id
        self.pluginID = pluginID
        self.pluginName = pluginName
        self.title = title
        self.detail = detail
        self.severity = severity
        self.category = category
        self.createdAt = createdAt
    }
}

public struct PluginManifest: Codable, Hashable, Sendable {
    public static let currentAPIVersion = 1

    public let apiVersion: Int
    public let identifier: String
    public let name: String
    public let version: String
    public let description: String
    public let author: String?
    public let entrypoint: String
    public let events: [String]?
    public let capabilities: [String]?

    public init(
        apiVersion: Int = PluginManifest.currentAPIVersion,
        identifier: String,
        name: String,
        version: String,
        description: String,
        author: String? = nil,
        entrypoint: String,
        events: [String]? = ["flow.completed"],
        capabilities: [String]? = nil
    ) {
        self.apiVersion = apiVersion
        self.identifier = identifier
        self.name = name
        self.version = version
        self.description = description
        self.author = author
        self.entrypoint = entrypoint
        self.events = events
        self.capabilities = capabilities
    }
}

public enum PluginOrigin: String, Codable, Sendable {
    case builtIn
    case external

    public var displayName: String {
        switch self {
        case .builtIn: "内置"
        case .external: "外置"
        }
    }
}

public struct PluginDescriptor: Codable, Hashable, Identifiable, Sendable {
    public var id: String { manifest.identifier }
    public let manifest: PluginManifest
    public var origin: PluginOrigin
    public var isEnabled: Bool

    public init(manifest: PluginManifest, origin: PluginOrigin, isEnabled: Bool) {
        self.manifest = manifest
        self.origin = origin
        self.isEnabled = isEnabled
    }
}

public struct PluginLoadIssue: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public let path: String
    public let message: String

    public init(id: UUID = UUID(), path: String, message: String) {
        self.id = id
        self.path = path
        self.message = message
    }
}

public protocol PacketLensPlugin: Sendable {
    var manifest: PluginManifest { get }
    func analyze(flow: CaptureFlow) async -> [PluginAnnotation]
}

public protocol FlowAnnotating: Sendable {
    func process(flow: CaptureFlow) async -> CaptureFlow
}

public struct PluginFlowSnapshot: Codable, Sendable {
    public let id: UUID
    public let method: String
    public let url: String
    public let scheme: String
    public let host: String
    public let path: String
    public let statusCode: Int?
    public let durationMs: Double
    public let kind: String
    public let state: String
    public let errorMessage: String?
    public let clientAppName: String?
    public let clientPID: Int32?
    public let remoteAddress: String?
    public let contentType: String
    public let contentCategory: String
    public let mappedRuleName: String?
    public let mappedRuleKind: String?
    public let queryParameters: [String: String]
    public let requestHeaders: [String: String]
    public let responseHeaders: [String: String]
    public let requestBodyText: String?
    public let responseBodyText: String?
    public let requestBodyBase64: String?
    public let responseBodyBase64: String?
    public let requestBodyByteCount: Int
    public let responseBodyByteCount: Int
    public let requestBodyTruncated: Bool
    public let responseBodyTruncated: Bool

    public init(flow: CaptureFlow) {
        let requestBody = flow.decodedRequestBody
        let responseBody = flow.decodedResponseBody
        var query: [String: String] = [:]
        for item in flow.queryParameters {
            query[item.name] = item.value
        }

        id = flow.id
        method = flow.method
        url = flow.url
        scheme = flow.scheme
        host = flow.host
        path = flow.path
        statusCode = flow.statusCode
        durationMs = flow.durationMs
        kind = flow.kind.rawValue
        state = flow.state.rawValue
        errorMessage = flow.errorMessage
        clientAppName = flow.clientAppName
        clientPID = flow.clientPID
        remoteAddress = flow.remoteAddress
        contentType = flow.contentType
        contentCategory = flow.contentCategory.rawValue
        mappedRuleName = flow.mappedRuleName
        mappedRuleKind = flow.mappingKind?.rawValue
        queryParameters = query
        requestHeaders = flow.request.headers.asDictionary()
        responseHeaders = flow.response?.headers.asDictionary() ?? [:]
        requestBodyText = requestBody.utf8Text
        responseBodyText = responseBody?.utf8Text
        requestBodyBase64 = requestBody.utf8Text == nil && !requestBody.data.isEmpty ? requestBody.base64 : nil
        responseBodyBase64 = responseBody?.utf8Text == nil && !(responseBody?.data.isEmpty ?? true) ? responseBody?.base64 : nil
        requestBodyByteCount = requestBody.byteCount
        responseBodyByteCount = responseBody?.byteCount ?? 0
        requestBodyTruncated = requestBody.isTruncated
        responseBodyTruncated = responseBody?.isTruncated ?? false
    }
}

public struct ExternalPluginRequest: Codable, Sendable {
    public let apiVersion: Int
    public let pluginID: String
    public let event: String
    public let flow: PluginFlowSnapshot

    public init(pluginID: String, flow: CaptureFlow) {
        apiVersion = PluginManifest.currentAPIVersion
        self.pluginID = pluginID
        event = "flow.completed"
        self.flow = PluginFlowSnapshot(flow: flow)
    }
}

public struct ExternalPluginResponse: Codable, Sendable {
    public let annotations: [ExternalPluginAnnotation]

    public init(annotations: [ExternalPluginAnnotation] = []) {
        self.annotations = annotations
    }
}

public struct ExternalPluginAnnotation: Codable, Sendable {
    public let title: String
    public let detail: String
    public let severity: String?
    public let category: String?

    public init(title: String, detail: String, severity: String? = "info", category: String? = "general") {
        self.title = title
        self.detail = detail
        self.severity = severity
        self.category = category
    }
}
