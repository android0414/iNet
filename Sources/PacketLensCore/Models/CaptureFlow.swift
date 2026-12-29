import Foundation

public enum CaptureKind: String, Codable, Sendable {
    case http
    case https
    case tunnel
    case websocket

    public var displayName: String {
        switch self {
        case .http: "HTTP"
        case .https: "HTTPS"
        case .tunnel: "CONNECT 隧道"
        case .websocket: "WebSocket"
        }
    }
}

public enum FlowState: String, Codable, Sendable {
    case pending
    case active
    case completed
    case failed

    public var isTerminal: Bool {
        self == .completed || self == .failed
    }
}

public struct HTTPQueryParameter: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public let name: String
    public let value: String

    public init(id: UUID = UUID(), name: String, value: String) {
        self.id = id
        self.name = name
        self.value = value
    }
}

public enum ContentCategory: String, Codable, Sendable {
    case json
    case form
    case xml
    case javascript
    case css
    case graphql
    case document
    case media
    case other

    public var displayName: String {
        switch self {
        case .json: "JSON"
        case .form: "Form"
        case .xml: "XML"
        case .javascript: "JS"
        case .css: "CSS"
        case .graphql: "GraphQL"
        case .document: "文档"
        case .media: "媒体"
        case .other: "其他"
        }
    }
}

public struct CaptureFlow: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public var sequence: Int
    public var startedAt: Date
    public var durationMs: Double
    public var kind: CaptureKind
    public var scheme: String
    public var host: String
    public var port: UInt16
    public var method: String
    public var path: String
    public var statusCode: Int?
    public var protocolVersion: String?
    public var request: HTTPRequestSnapshot
    public var response: HTTPResponseSnapshot?
    public var requestBytes: Int
    public var responseBytes: Int
    public var errorMessage: String?
    public var isFavorite: Bool
    public var annotations: [PluginAnnotation]
    public var state: FlowState
    public var clientAppName: String?
    public var clientPID: Int32?
    public var clientAddress: String?
    public var remoteAddress: String?
    public var note: String?
    public var connectionID: UUID?
    public var mappedRuleName: String?
    public var mappingKind: MappingKind?

    public init(
        id: UUID = UUID(),
        sequence: Int,
        startedAt: Date = Date(),
        durationMs: Double = 0,
        kind: CaptureKind = .http,
        scheme: String = "http",
        host: String,
        port: UInt16,
        method: String,
        path: String = "/",
        statusCode: Int? = nil,
        protocolVersion: String? = "HTTP/1.1",
        request: HTTPRequestSnapshot = HTTPRequestSnapshot(),
        response: HTTPResponseSnapshot? = nil,
        requestBytes: Int = 0,
        responseBytes: Int = 0,
        errorMessage: String? = nil,
        isFavorite: Bool = false,
        annotations: [PluginAnnotation] = [],
        state: FlowState = .completed,
        clientAppName: String? = nil,
        clientPID: Int32? = nil,
        clientAddress: String? = nil,
        remoteAddress: String? = nil,
        note: String? = nil,
        connectionID: UUID? = nil,
        mappedRuleName: String? = nil,
        mappingKind: MappingKind? = nil
    ) {
        self.id = id
        self.sequence = sequence
        self.startedAt = startedAt
        self.durationMs = durationMs
        self.kind = kind
        self.scheme = scheme
        self.host = host
        self.port = port
        self.method = method
        self.path = path
        self.statusCode = statusCode
        self.protocolVersion = protocolVersion
        self.request = request
        self.response = response
        self.requestBytes = requestBytes
        self.responseBytes = responseBytes
        self.errorMessage = errorMessage
        self.isFavorite = isFavorite
        self.annotations = annotations
        self.state = state
        self.clientAppName = clientAppName
        self.clientPID = clientPID
        self.clientAddress = clientAddress
        self.remoteAddress = remoteAddress
        self.note = note
        self.connectionID = connectionID
        self.mappedRuleName = mappedRuleName
        self.mappingKind = mappingKind
    }

    public var url: String {
        let displayHost = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        if kind == .tunnel {
            return "\(displayHost):\(port)"
        }
        let normalizedScheme = scheme.lowercased()
        let defaultPort: Int
        switch normalizedScheme {
        case "https", "wss": defaultPort = 443
        case "http", "ws": defaultPort = 80
        default: defaultPort = Int(port)
        }
        let authority = Int(port) == defaultPort ? displayHost : "\(displayHost):\(port)"
        let normalizedPath = path.isEmpty ? "/" : (path.hasPrefix("/") ? path : "/" + path)
        return "\(scheme)://\(authority)\(normalizedPath)"
    }

    public var pathWithoutQuery: String {
        let raw = path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? "/"
        if raw.isEmpty { return "/" }
        return raw.hasPrefix("/") ? raw : "/" + raw
    }

    public var endpointKey: String {
        let displayHost = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        if kind == .tunnel {
            return "\(displayHost):\(port)"
        }
        let normalizedScheme = scheme.lowercased()
        let defaultPort: UInt16
        switch normalizedScheme {
        case "https", "wss": defaultPort = 443
        case "http", "ws": defaultPort = 80
        default: defaultPort = port
        }
        return port == defaultPort ? displayHost : "\(displayHost):\(port)"
    }

    public var pinnedURLKey: String {
        "\(scheme.lowercased())://\(endpointKey)\(pathWithoutQuery)"
    }

    public var displayTarget: String {
        if kind == .tunnel {
            return "\(host):\(port)"
        }
        return host + (path.isEmpty ? "/" : path)
    }

    public var totalBytes: Int {
        requestBytes + responseBytes
    }

    public var isHTTPS: Bool {
        kind == .https || scheme.lowercased() == "https" || scheme.lowercased() == "wss"
    }

    public var isWebSocket: Bool {
        if kind == .websocket { return true }
        return request.headers.firstValue(named: "Upgrade")?.lowercased().contains("websocket") == true
    }

    public var contentType: String {
        response?.headers.firstValue(named: "Content-Type")
            ?? request.headers.firstValue(named: "Content-Type")
            ?? ""
    }

    public var contentEncoding: String? {
        response?.headers.firstValue(named: "Content-Encoding")
            ?? request.headers.firstValue(named: "Content-Encoding")
    }

    public var decodedRequestBody: HTTPBody {
        HTTPContentDecoder.decodedBody(
            request.body,
            contentEncoding: request.headers.firstValue(named: "Content-Encoding")
        )
    }

    public var decodedResponseBody: HTTPBody? {
        guard let response else { return nil }
        return HTTPContentDecoder.decodedBody(
            response.body,
            contentEncoding: response.headers.firstValue(named: "Content-Encoding")
        )
    }

    public var queryParameters: [HTTPQueryParameter] {
        guard kind != .tunnel else { return [] }
        // Parse the query string ourselves with the same non-double-encoding rules used by
        // the request editor. Foundation's `URLComponents` re-encodes existing `%XX` escapes
        // when the URL also contains a raw `|`, space or non-ASCII character, which would show
        // corrupted values (e.g. `%257B...`) in Query / HAR / MCP output.
        guard let rawQuery = ComposeRequestCodec.queryString(from: url), !rawQuery.isEmpty else {
            return []
        }
        return ComposeRequestCodec.queryPairs(from: url).map { pair in
            HTTPQueryParameter(
                name: pair.key.removingPercentEncoding ?? pair.key,
                value: pair.value.removingPercentEncoding ?? pair.value
            )
        }
    }

    public var contentCategory: ContentCategory {
        let type = contentType.lowercased()
        let pathLower = path.lowercased()
        if pathLower.contains("graphql") {
            return .graphql
        }
        if type.contains("json") {
            return .json
        }
        if type.contains("x-www-form-urlencoded") || type.contains("multipart/form-data") {
            return .form
        }
        if type.contains("xml") {
            return .xml
        }
        if type.contains("javascript") || type.contains("ecmascript") || pathLower.hasSuffix(".js") {
            return .javascript
        }
        if type.contains("text/css") || pathLower.hasSuffix(".css") {
            return .css
        }
        if type.contains("text/html") || type.contains("text/plain") || type.contains("pdf")
            || pathLower.hasSuffix(".html") || pathLower.hasSuffix(".txt") {
            return .document
        }
        if type.hasPrefix("image/") || type.hasPrefix("audio/") || type.hasPrefix("video/")
            || type.hasPrefix("font/") || type.contains("octet-stream") {
            return .media
        }
        return .other
    }

    public var isError: Bool {
        if state == .failed || errorMessage != nil {
            return true
        }
        if let statusCode {
            return statusCode >= 400
        }
        return false
    }

    public var statusText: String {
        if let statusCode {
            return String(statusCode)
        }
        if state == .pending { return "…" }
        if state == .active { return "ACTIVE" }
        return errorMessage == nil ? "—" : "ERR"
    }

    public var isActive: Bool {
        state == .pending || state == .active
    }

    public var shortDuration: String {
        if durationMs >= 1000 {
            return String(format: "%.2fs", durationMs / 1000)
        }
        return String(format: "%.0fms", durationMs)
    }

    /// 时间列格式：`15:42:08.540`。
    ///
    /// 列表每行都会读取该属性，之前每次调用都新建 `DateFormatter`（5000 行约 150 ms）；
    /// 现在改用一个加锁共享的格式化器（单次约 1–2 µs）。
    public var startedTimeText: String {
        FlowTimestampFormatter.string(from: startedAt)
    }

    /// 「状态」列文案：进行中 / 已完成 / 异常。
    public var stateDisplayText: String {
        if isActive { return "进行中" }
        if errorMessage != nil || state == .failed { return "异常" }
        return "已完成"
    }

    /// 请求列表「路径」列只展示 path，不带域名与查询参数。
    public var listPathText: String {
        if kind == .tunnel {
            return ":\(port)  CONNECT 隧道"
        }
        let path = pathWithoutQuery
        return path.isEmpty ? "/" : path
    }

    /// 请求列表「客户端」列：优先展示客户端 IP，其次应用名。
    public var clientColumnText: String {
        if let clientAddress, !clientAddress.isEmpty { return clientAddress }
        if let clientAppName, !clientAppName.isEmpty { return clientAppName }
        return "—"
    }
}

/// 线程安全的固定格式时间格式化器，供请求列表的「时间」列复用。
private enum FlowTimestampFormatter {
    private static let lock = NSLock()
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    static func string(from date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return formatter.string(from: date)
    }
}
