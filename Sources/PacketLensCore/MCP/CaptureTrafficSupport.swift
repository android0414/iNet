import Darwin
import Foundation

public final class CaptureFlowSnapshotStore: @unchecked Sendable {
    private let lock = NSLock()
    private var flows: [CaptureFlow]
    /// 增量索引：id → 数组下标。写路径只更新受影响的条目，
    /// 同时让 `snapshot()` 返回的数组与原数组共享存储（写时复制），避免每次新请求都整表拷贝。
    private var indexByID: [UUID: Int] = [:]

    public init(flows: [CaptureFlow] = []) {
        self.flows = flows
        for (index, flow) in flows.enumerated() {
            indexByID[flow.id] = index
        }
    }

    public func update(_ flows: [CaptureFlow]) {
        lock.lock()
        self.flows = flows
        indexByID.removeAll(keepingCapacity: true)
        indexByID.reserveCapacity(flows.count)
        for (index, flow) in flows.enumerated() {
            indexByID[flow.id] = index
        }
        lock.unlock()
    }

    /// 增量写入：只替换或追加一条记录，不做整表重建。
    public func upsert(_ flow: CaptureFlow) {
        lock.lock()
        if let index = indexByID[flow.id] {
            flows[index] = flow
        } else {
            indexByID[flow.id] = flows.count
            flows.append(flow)
        }
        lock.unlock()
    }

    /// 批量移除指定 ID 的记录；若数量很少，优先原地删除以保留共享存储。
    public func remove(ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        lock.lock()
        if ids.count <= 32 {
            var removed = 0
            for (index, flow) in flows.enumerated().reversed() where ids.contains(flow.id) {
                flows.remove(at: index)
                removed += 1
            }
            if removed > 0 {
                indexByID.removeAll(keepingCapacity: true)
                indexByID.reserveCapacity(flows.count)
                for (index, flow) in flows.enumerated() {
                    indexByID[flow.id] = index
                }
            }
        } else {
            flows.removeAll { ids.contains($0.id) }
            indexByID.removeAll(keepingCapacity: true)
            indexByID.reserveCapacity(flows.count)
            for (index, flow) in flows.enumerated() {
                indexByID[flow.id] = index
            }
        }
        lock.unlock()
    }

    public func removeAll() {
        lock.lock()
        flows.removeAll()
        indexByID.removeAll()
        lock.unlock()
    }

    public func snapshot() -> [CaptureFlow] {
        lock.lock()
        defer { lock.unlock() }
        return flows
    }
}

public enum CaptureQueryError: Error, LocalizedError {
    case invalidArgument(String)

    public var errorDescription: String? {
        switch self {
        case .invalidArgument(let message):
            return message
        }
    }
}

public enum CaptureFlowOrder: String, Sendable {
    case newest
    case oldest
}

public struct CaptureFlowQuery: Sendable {
    public var sequences: [Int] = []
    public var hosts: [String] = []
    public var hostContains: [String] = []
    public var ips: [String] = []
    public var pathPatterns: [String] = []
    public var pathContains: [String] = []
    public var urlContains: [String] = []
    public var methods: [String] = []
    public var kinds: [String] = []
    public var statusCodes: [Int] = []
    public var statusMin: Int?
    public var statusMax: Int?
    public var startedAfter: Date?
    public var startedBefore: Date?
    public var contentTypes: [String] = []
    public var clientApps: [String] = []
    public var queryContains: [String] = []
    public var requestHeaderContains: [String] = []
    public var responseHeaderContains: [String] = []
    public var keywords: [String] = []
    public var matchAllKeywords: Bool = true
    public var requestBodyContains: [String] = []
    public var responseBodyContains: [String] = []
    public var minDurationMs: Double?
    public var maxDurationMs: Double?
    public var minRequestBytes: Int?
    public var maxRequestBytes: Int?
    public var minResponseBytes: Int?
    public var maxResponseBytes: Int?
    public var onlyErrors: Bool = false
    public var onlyFavorites: Bool = false
    public var onlyMapped: Bool = false
    public var includeActive: Bool = true
    public var limit: Int = 100
    public var offset: Int = 0
    public var order: CaptureFlowOrder = .newest

    public init(
        arguments: [String: Any] = [:],
        defaultLimit: Int = 100,
        maxLimit: Int = 1_000
    ) throws {
        let nested = arguments["filter"] as? [String: Any] ?? [:]

        func value(_ keys: String...) -> Any? {
            for key in keys {
                if let item = arguments[key], !(item is NSNull) {
                    return item
                }
            }
            for key in keys {
                if let item = nested[key], !(item is NSNull) {
                    return item
                }
            }
            return nil
        }

        sequences = Self.intList(value("sequences", "sequence", "ids"))
        hosts = Self.stringList(value("hosts", "domains", "host", "domain"))
        hostContains = Self.stringList(value("hostContains", "domainContains"))
        ips = Self.stringList(value("ips", "ip"))
        pathPatterns = Self.stringList(value("pathPatterns", "paths", "path"))
        pathContains = Self.stringList(value("pathContains"))
        urlContains = Self.stringList(value("urlContains", "url"))
        methods = Self.stringList(value("methods", "method")).map { $0.uppercased() }
        kinds = Self.stringList(value("kinds", "kind", "schemes")).map { $0.lowercased() }
        statusCodes = Self.intList(value("statusCodes", "status"))
        statusMin = Self.intValue(value("statusMin", "minStatus"))
        statusMax = Self.intValue(value("statusMax", "maxStatus"))
        startedAfter = try Self.dateValue(value("startedAfter", "from", "after"))
        startedBefore = try Self.dateValue(value("startedBefore", "to", "before", "until"))
        contentTypes = Self.stringList(value("contentTypes", "contentType")).map { $0.lowercased() }
        clientApps = Self.stringList(value("clientApps", "clientApp", "apps"))
        queryContains = Self.stringList(value("queryContains", "query"))
        let sharedHeaders = Self.stringList(value("headerContains", "headersContains"))
        requestHeaderContains = Self.stringList(value("requestHeaderContains"))
        if requestHeaderContains.isEmpty {
            requestHeaderContains = sharedHeaders
        }
        responseHeaderContains = Self.stringList(value("responseHeaderContains"))
        if responseHeaderContains.isEmpty {
            responseHeaderContains = sharedHeaders
        }
        keywords = Self.stringList(value("keywords", "keyword", "contains"))
        matchAllKeywords = Self.boolValue(value("matchAllKeywords")) ?? true
        requestBodyContains = Self.stringList(value("requestBodyContains", "requestContains"))
        responseBodyContains = Self.stringList(value("responseBodyContains", "responseContains"))
        minDurationMs = Self.doubleValue(value("minDurationMs"))
        maxDurationMs = Self.doubleValue(value("maxDurationMs"))
        minRequestBytes = Self.intValue(value("minRequestBytes"))
        maxRequestBytes = Self.intValue(value("maxRequestBytes"))
        minResponseBytes = Self.intValue(value("minResponseBytes"))
        maxResponseBytes = Self.intValue(value("maxResponseBytes"))
        onlyErrors = Self.boolValue(value("onlyErrors", "errorsOnly")) ?? false
        onlyFavorites = Self.boolValue(value("onlyFavorites", "favoritesOnly")) ?? false
        onlyMapped = Self.boolValue(value("onlyMapped", "mappedOnly")) ?? false
        includeActive = Self.boolValue(value("includeActive")) ?? true

        let rawLimit = Self.intValue(value("limit")) ?? defaultLimit
        limit = min(max(1, rawLimit), max(1, maxLimit))
        offset = max(0, Self.intValue(value("offset")) ?? 0)

        let rawOrder = (Self.stringValue(value("order")) ?? "newest").lowercased()
        switch rawOrder {
        case "oldest", "oldestfirst", "asc", "ascending", "sequence":
            order = .oldest
        default:
            order = .newest
        }
    }

    public static func stringList(_ value: Any?) -> [String] {
        guard let value, !(value is NSNull) else { return [] }
        if let array = value as? [Any] {
            return array.compactMap { item in
                if let string = item as? String { return normalizeString(string) }
                if let number = item as? NSNumber { return number.stringValue }
                return nil
            }
            .filter { !$0.isEmpty }
        }
        if let string = value as? String {
            let trimmed = normalizeString(string)
            return trimmed.isEmpty ? [] : [trimmed]
        }
        if let number = value as? NSNumber {
            return [number.stringValue]
        }
        return []
    }

    public static func intList(_ value: Any?) -> [Int] {
        guard let value, !(value is NSNull) else { return [] }
        if let array = value as? [Any] {
            return array.compactMap(intValue)
        }
        return intValue(value).map { [$0] } ?? []
    }

    public static func intValue(_ value: Any?) -> Int? {
        guard let value, !(value is NSNull) else { return nil }
        if let int = value as? Int { return int }
        if let number = value as? NSNumber { return number.intValue }
        if let string = value as? String { return Int(string.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    public static func doubleValue(_ value: Any?) -> Double? {
        guard let value, !(value is NSNull) else { return nil }
        if let double = value as? Double { return double }
        if let number = value as? NSNumber { return number.doubleValue }
        if let string = value as? String { return Double(string.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    public static func boolValue(_ value: Any?) -> Bool? {
        guard let value, !(value is NSNull) else { return nil }
        if let bool = value as? Bool { return bool }
        if let number = value as? NSNumber { return number.boolValue }
        if let string = value as? String {
            switch string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "true", "1", "yes": return true
            case "false", "0", "no": return false
            default: return nil
            }
        }
        return nil
    }

    public static func stringValue(_ value: Any?) -> String? {
        guard let value, !(value is NSNull) else { return nil }
        if let string = value as? String { return normalizeString(string) }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    public static func dateValue(_ value: Any?) throws -> Date? {
        guard let value, !(value is NSNull) else { return nil }
        if let date = value as? Date { return date }
        if let number = value as? NSNumber {
            return dateFromEpoch(number.doubleValue)
        }
        guard let raw = value as? String else {
            throw CaptureQueryError.invalidArgument("时间参数必须是 ISO8601 字符串或 Unix 时间戳")
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let numeric = Double(trimmed) {
            return dateFromEpoch(numeric)
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: trimmed) {
            return date
        }
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: trimmed) {
            return date
        }
        let fallback = DateFormatter()
        fallback.locale = Locale(identifier: "en_US_POSIX")
        fallback.dateFormat = "yyyy-MM-dd HH:mm:ss"
        if let date = fallback.date(from: trimmed) {
            return date
        }
        throw CaptureQueryError.invalidArgument("无法解析时间：\(raw)")
    }

    private static func dateFromEpoch(_ value: Double) -> Date {
        let seconds = value >= 1_000_000_000_000 ? value / 1_000 : value
        return Date(timeIntervalSince1970: seconds)
    }

    private static func normalizeString(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public struct CaptureFlowMatchResult: Sendable {
    public let totalMatched: Int
    public let flows: [CaptureFlow]
    public let offset: Int
    public let limit: Int
}

public enum CaptureFlowMatcher {
    public static func apply(
        to flows: [CaptureFlow],
        query: CaptureFlowQuery
    ) -> CaptureFlowMatchResult {
        let all = allMatches(in: flows, query: query)
        let lower = min(query.offset, all.count)
        let upper = min(all.count, lower + query.limit)
        return CaptureFlowMatchResult(
            totalMatched: all.count,
            flows: Array(all[lower..<upper]),
            offset: query.offset,
            limit: query.limit
        )
    }

    public static func allMatches(
        in flows: [CaptureFlow],
        query: CaptureFlowQuery
    ) -> [CaptureFlow] {
        let filtered = flows.filter { matches($0, query: query) }
        return filtered.sorted { lhs, rhs in
            switch query.order {
            case .newest:
                if lhs.sequence != rhs.sequence { return lhs.sequence > rhs.sequence }
                return lhs.startedAt > rhs.startedAt
            case .oldest:
                if lhs.sequence != rhs.sequence { return lhs.sequence < rhs.sequence }
                return lhs.startedAt < rhs.startedAt
            }
        }
    }

    public static func matches(_ flow: CaptureFlow, query: CaptureFlowQuery) -> Bool {
        if !query.includeActive, flow.isActive {
            return false
        }
        if !query.sequences.isEmpty, !query.sequences.contains(flow.sequence) {
            return false
        }
        if !query.hosts.isEmpty, !matchesAnyHost(flow, patterns: query.hosts) {
            return false
        }
        if !query.hostContains.isEmpty {
            let candidates = hostCandidates(for: flow)
            let matched = query.hostContains.contains { needle in
                candidates.contains { $0.localizedCaseInsensitiveContains(needle) }
            }
            if !matched { return false }
        }
        if !query.ips.isEmpty {
            let candidates = hostCandidates(for: flow) + [flow.remoteAddress ?? ""]
            let matched = query.ips.contains { needle in
                candidates.contains { $0.localizedCaseInsensitiveContains(needle) }
            }
            if !matched { return false }
        }
        if !query.pathPatterns.isEmpty, !matchesAnyPath(flow, patterns: query.pathPatterns) {
            return false
        }
        if !query.pathContains.isEmpty,
           !query.pathContains.contains(where: { flow.path.localizedCaseInsensitiveContains($0) }) {
            return false
        }
        if !query.urlContains.isEmpty,
           !query.urlContains.contains(where: { flow.url.localizedCaseInsensitiveContains($0) }) {
            return false
        }
        if !query.methods.isEmpty,
           !query.methods.contains(flow.method.uppercased()) {
            return false
        }
        if !query.kinds.isEmpty, !matchesKind(flow, kinds: query.kinds) {
            return false
        }
        if !query.statusCodes.isEmpty {
            guard let status = flow.statusCode, query.statusCodes.contains(status) else { return false }
        }
        if let statusMin = query.statusMin {
            guard let status = flow.statusCode, status >= statusMin else { return false }
        }
        if let statusMax = query.statusMax {
            guard let status = flow.statusCode, status <= statusMax else { return false }
        }
        if let startedAfter = query.startedAfter, flow.startedAt < startedAfter {
            return false
        }
        if let startedBefore = query.startedBefore, flow.startedAt > startedBefore {
            return false
        }
        if !query.contentTypes.isEmpty {
            let type = flow.contentType.lowercased()
            guard query.contentTypes.contains(where: { type.contains($0) }) else { return false }
        }
        if !query.clientApps.isEmpty {
            let app = flow.clientAppName ?? ""
            guard query.clientApps.contains(where: { app.localizedCaseInsensitiveContains($0) }) else { return false }
        }
        if !query.queryContains.isEmpty {
            let queryHaystack = flow.queryParameters
                .map { "\($0.name)=\($0.value)" }
                .joined(separator: "&")
                .lowercased()
            guard query.queryContains.contains(where: { queryHaystack.contains($0.lowercased()) }) else {
                return false
            }
        }
        if !query.requestHeaderContains.isEmpty {
            let haystack = flow.request.headers
                .map { "\($0.name): \($0.value)" }
                .joined(separator: "\n")
                .lowercased()
            guard query.requestHeaderContains.contains(where: { haystack.contains($0.lowercased()) }) else {
                return false
            }
        }
        if !query.responseHeaderContains.isEmpty {
            let haystack = (flow.response?.headers ?? [])
                .map { "\($0.name): \($0.value)" }
                .joined(separator: "\n")
                .lowercased()
            guard query.responseHeaderContains.contains(where: { haystack.contains($0.lowercased()) }) else {
                return false
            }
        }
        if let minDurationMs = query.minDurationMs, flow.durationMs < minDurationMs {
            return false
        }
        if let maxDurationMs = query.maxDurationMs, flow.durationMs > maxDurationMs {
            return false
        }
        if let minRequestBytes = query.minRequestBytes, flow.requestBytes < minRequestBytes {
            return false
        }
        if let maxRequestBytes = query.maxRequestBytes, flow.requestBytes > maxRequestBytes {
            return false
        }
        if let minResponseBytes = query.minResponseBytes, flow.responseBytes < minResponseBytes {
            return false
        }
        if let maxResponseBytes = query.maxResponseBytes, flow.responseBytes > maxResponseBytes {
            return false
        }
        if query.onlyErrors, !flow.isError {
            return false
        }
        if query.onlyFavorites, !flow.isFavorite {
            return false
        }
        if query.onlyMapped, flow.mappingKind == nil, flow.mappedRuleName == nil {
            return false
        }

        var cachedRequestBody: String?
        var cachedResponseBody: String?

        func requestBodyText() -> String {
            if let cachedRequestBody { return cachedRequestBody }
            let text = flow.decodedRequestBody.utf8Text ?? ""
            cachedRequestBody = text
            return text
        }

        func responseBodyText() -> String {
            if let cachedResponseBody { return cachedResponseBody }
            let text = flow.decodedResponseBody?.utf8Text ?? ""
            cachedResponseBody = text
            return text
        }

        if !query.requestBodyContains.isEmpty {
            let body = requestBodyText().lowercased()
            guard query.requestBodyContains.contains(where: { body.contains($0.lowercased()) }) else {
                return false
            }
        }
        if !query.responseBodyContains.isEmpty {
            let body = responseBodyText().lowercased()
            guard query.responseBodyContains.contains(where: { body.contains($0.lowercased()) }) else {
                return false
            }
        }
        if !query.keywords.isEmpty {
            let haystack = searchableText(
                for: flow,
                requestBody: requestBodyText(),
                responseBody: responseBodyText()
            )
            let matches = query.keywords.map { haystack.contains($0.lowercased()) }
            if query.matchAllKeywords {
                guard matches.allSatisfy({ $0 }) else { return false }
            } else {
                guard matches.contains(true) else { return false }
            }
        }
        return true
    }

    private static func matchesAnyHost(_ flow: CaptureFlow, patterns: [String]) -> Bool {
        let candidates = hostCandidates(for: flow)
        for rawPattern in patterns {
            let pattern = normalizedHostPattern(rawPattern).lowercased()
            guard !pattern.isEmpty else { continue }
            if pattern.contains("*") || pattern.contains("?") {
                if candidates.contains(where: { fnmatch(pattern, $0, FNM_CASEFOLD) == 0 }) {
                    return true
                }
            } else if candidates.contains(pattern) {
                return true
            }
        }
        return false
    }

    private static func hostCandidates(for flow: CaptureFlow) -> [String] {
        let host = flow.host.trimmingCharacters(in: .whitespacesAndNewlines)
        let unbracketed = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        let displayHost = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        var values = [
            host,
            unbracketed,
            displayHost,
            flow.endpointKey,
            "\(displayHost):\(flow.port)"
        ]
        values = values.map { $0.lowercased() }
        var unique: [String] = []
        for value in values where !value.isEmpty && !unique.contains(value) {
            unique.append(value)
        }
        return unique
    }

    private static func normalizedHostPattern(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return "" }
        if value.contains("://"), let components = URLComponents(string: value), let host = components.host {
            return host
        }
        if let slash = value.firstIndex(of: "/") {
            value = String(value[..<slash])
        }
        return value
    }

    private static func matchesAnyPath(_ flow: CaptureFlow, patterns: [String]) -> Bool {
        let path = flow.pathWithoutQuery
        for rawPattern in patterns {
            var pattern = rawPattern.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !pattern.isEmpty else { continue }
            if !pattern.hasPrefix("/") && !pattern.hasPrefix("*") {
                pattern = "/" + pattern
            }
            if pattern.contains("*") || pattern.contains("?") {
                if fnmatch(pattern, path, 0) == 0 {
                    return true
                }
            } else {
                let normalized = pattern.count > 1 && pattern.hasSuffix("/")
                    ? String(pattern.dropLast())
                    : pattern
                if path == normalized || path.hasPrefix(normalized + "/") {
                    return true
                }
            }
        }
        return false
    }

    private static func matchesKind(_ flow: CaptureFlow, kinds: [String]) -> Bool {
        let kind = flow.kind.rawValue.lowercased()
        let scheme = flow.scheme.lowercased()
        return kinds.contains { item in
            if item == "websocket" {
                return flow.isWebSocket
            }
            return item == kind || item == scheme
        }
    }

    private static func searchableText(
        for flow: CaptureFlow,
        requestBody: String,
        responseBody: String
    ) -> String {
        var parts: [String] = [
            flow.method,
            flow.url,
            flow.host,
            flow.path,
            flow.statusText,
            flow.clientAppName ?? "",
            flow.remoteAddress ?? "",
            flow.mappedRuleName ?? "",
            flow.note ?? "",
            flow.errorMessage ?? ""
        ]
        parts.append(contentsOf: flow.request.headers.map { "\($0.name): \($0.value)" })
        if let response = flow.response {
            parts.append(contentsOf: response.headers.map { "\($0.name): \($0.value)" })
        }
        if !requestBody.isEmpty { parts.append(requestBody) }
        if !responseBody.isEmpty { parts.append(responseBody) }
        for annotation in flow.annotations {
            parts.append(annotation.pluginName)
            parts.append(annotation.title)
            parts.append(annotation.detail)
        }
        return parts.joined(separator: "\n").lowercased()
    }
}

public enum CaptureFlowPresentation {
    public static func summary(
        for flow: CaptureFlow,
        includeBodyPreviews: Bool = false,
        previewLength: Int = 300
    ) -> [String: Any] {
        var result: [String: Any] = [
            "sequence": flow.sequence,
            "id": flow.id.uuidString,
            "startedAt": iso8601(flow.startedAt),
            "startedAtEpochMs": Int(flow.startedAt.timeIntervalSince1970 * 1_000),
            "kind": flow.kind.rawValue,
            "scheme": flow.scheme,
            "host": flow.host,
            "port": Int(flow.port),
            "method": flow.method,
            "path": flow.pathWithoutQuery,
            "url": flow.url,
            "statusCode": orNull(flow.statusCode),
            "state": flow.state.rawValue,
            "durationMs": flow.durationMs,
            "requestBytes": flow.requestBytes,
            "responseBytes": flow.responseBytes,
            "contentType": flow.contentType,
            "clientApp": orNull(flow.clientAppName),
            "remoteAddress": orNull(flow.remoteAddress),
            "isError": flow.isError,
            "isFavorite": flow.isFavorite,
            "mappingKind": orNull(flow.mappingKind?.rawValue),
            "mappedRuleName": orNull(flow.mappedRuleName),
            "note": orNull(flow.note),
            "annotationCount": flow.annotations.count,
            "requestBodyTruncated": flow.request.body.isTruncated,
            "responseBodyTruncated": flow.response?.body.isTruncated ?? false
        ]

        if includeBodyPreviews {
            let length = max(1, previewLength)
            result["requestBodyPreview"] = bodyPreview(
                raw: flow.request.body,
                decoded: flow.decodedRequestBody,
                maxLength: length
            )
            if let response = flow.response {
                result["responseBodyPreview"] = bodyPreview(
                    raw: response.body,
                    decoded: flow.decodedResponseBody ?? response.body,
                    maxLength: length
                )
            } else {
                result["responseBodyPreview"] = NSNull()
            }
        }
        return result
    }

    public static func detail(
        for flow: CaptureFlow,
        includeBodies: Bool = true,
        includeHeaders: Bool = true,
        includeRawBody: Bool = false,
        maxBodyLength: Int? = nil
    ) -> [String: Any] {
        var result = summary(for: flow)
        let requestEncoding = flow.request.headers.firstValue(named: "Content-Encoding")
        let responseEncoding = flow.response?.headers.firstValue(named: "Content-Encoding")
        let requestDecoded = flow.decodedRequestBody
        let responseDecoded = flow.decodedResponseBody

        var requestPayload: [String: Any] = [
            "protocolVersion": flow.request.protocolVersion,
            "body": bodyDictionary(
                raw: flow.request.body,
                decoded: requestDecoded,
                contentEncoding: requestEncoding,
                includeBody: includeBodies,
                maxLength: maxBodyLength
            )
        ]
        if includeHeaders {
            requestPayload["headers"] = headerDictionaries(flow.request.headers)
        }
        if includeRawBody {
            requestPayload["rawBody"] = rawBodyDictionary(flow.request.body, maxLength: maxBodyLength)
        }
        result["request"] = requestPayload

        if let response = flow.response {
            var responsePayload: [String: Any] = [
                "protocolVersion": response.protocolVersion,
                "statusCode": orNull(flow.statusCode),
                "state": flow.state.rawValue,
                "body": bodyDictionary(
                    raw: response.body,
                    decoded: responseDecoded ?? response.body,
                    contentEncoding: responseEncoding,
                    includeBody: includeBodies,
                    maxLength: maxBodyLength
                )
            ]
            if includeHeaders {
                responsePayload["headers"] = headerDictionaries(response.headers)
            }
            if includeRawBody {
                responsePayload["rawBody"] = rawBodyDictionary(response.body, maxLength: maxBodyLength)
            }
            result["response"] = responsePayload
        } else {
            result["response"] = NSNull()
        }

        result["query"] = flow.queryParameters.map { item in
            ["name": item.name, "value": item.value]
        }
        result["errorMessage"] = orNull(flow.errorMessage)
        result["annotations"] = flow.annotations.map { annotation in
            [
                "pluginID": annotation.pluginID,
                "pluginName": annotation.pluginName,
                "title": annotation.title,
                "detail": annotation.detail,
                "severity": annotation.severity.rawValue,
                "category": annotation.category
            ]
        }
        return result
    }

    public static func headerDictionaries(_ headers: [HTTPHeader]) -> [[String: Any]] {
        headers.map { ["name": $0.name, "value": $0.value] }
    }

    public static func bodyDictionary(
        raw: HTTPBody,
        decoded: HTTPBody,
        contentEncoding: String?,
        includeBody: Bool,
        maxLength: Int?
    ) -> [String: Any] {
        var result: [String: Any] = [
            "byteCount": decoded.byteCount,
            "capturedBytes": decoded.data.count,
            "isTruncated": decoded.isTruncated,
            "decoded": decoded.data != raw.data
        ]
        if let contentEncoding, !contentEncoding.isEmpty {
            result["contentEncoding"] = contentEncoding
        }
        guard includeBody else {
            result["omitted"] = true
            return result
        }

        var truncatedByTool = false
        if !decoded.data.contains(0),
           let fullText = String(data: decoded.data, encoding: .utf8) {
            var text = fullText
            if let maxLength, maxLength > 0, text.count > maxLength {
                text = String(text.prefix(maxLength))
                truncatedByTool = true
            }
            result["encoding"] = "utf8"
            result["text"] = text
            result["truncatedByTool"] = truncatedByTool
        } else {
            let dataToEncode: Data
            if let maxLength, maxLength > 0, decoded.data.count > maxLength {
                dataToEncode = Data(decoded.data.prefix(maxLength))
                truncatedByTool = true
            } else {
                dataToEncode = decoded.data
            }
            result["encoding"] = "base64"
            result["base64"] = dataToEncode.base64EncodedString()
            result["truncatedByTool"] = truncatedByTool
        }
        return result
    }

    private static func rawBodyDictionary(_ body: HTTPBody, maxLength: Int?) -> [String: Any] {
        var result: [String: Any] = [
            "byteCount": body.byteCount,
            "capturedBytes": body.data.count,
            "isTruncated": body.isTruncated
        ]
        if !body.data.contains(0),
           let fullText = String(data: body.data, encoding: .utf8) {
            var text = fullText
            var truncatedByTool = false
            if let maxLength, maxLength > 0, text.count > maxLength {
                text = String(text.prefix(maxLength))
                truncatedByTool = true
            }
            result["encoding"] = "utf8"
            result["text"] = text
            result["truncatedByTool"] = truncatedByTool
        } else {
            let data: Data
            var truncatedByTool = false
            if let maxLength, maxLength > 0, body.data.count > maxLength {
                data = Data(body.data.prefix(maxLength))
                truncatedByTool = true
            } else {
                data = body.data
            }
            result["encoding"] = "base64"
            result["base64"] = data.base64EncodedString()
            result["truncatedByTool"] = truncatedByTool
        }
        return result
    }

    private static func bodyPreview(raw: HTTPBody, decoded: HTTPBody, maxLength: Int) -> String {
        if let text = decoded.utf8Text, !decoded.data.contains(0) {
            if text.count <= maxLength { return text }
            return String(text.prefix(maxLength)) + "…"
        }
        return "[binary \(decoded.data.count) bytes]"
    }

    private static func iso8601(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    private static func orNull(_ value: Any?) -> Any {
        if let value { return value }
        return NSNull()
    }
}

public struct CaptureExportItem: Sendable {
    public let flow: CaptureFlow
    public let relativeFolder: String
    public let folderURL: URL
    public let requestFileURL: URL
    public let responseFileURL: URL
    public let requestByteCount: Int
    public let responseByteCount: Int
}

public struct CaptureExportReport: Sendable {
    public let exportRoot: URL
    public let groupByPath: Bool
    public let items: [CaptureExportItem]
}

public enum CaptureTrafficExporter {
    public static func export(
        flows: [CaptureFlow],
        to root: URL,
        groupByPath: Bool,
        fileManager: FileManager = .default
    ) throws -> CaptureExportReport {
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)

        let distinctPaths = Array(Set(flows.map(\.pathWithoutQuery)))
        var basePathNames: [String: String] = [:]
        for path in distinctPaths {
            basePathNames[path] = sanitizedComponent(path, fallback: "root")
        }
        var groupedNames: [String: [String]] = [:]
        for (path, base) in basePathNames {
            groupedNames[base, default: []].append(path)
        }
        var finalPathNames: [String: String] = [:]
        for path in distinctPaths {
            let base = basePathNames[path] ?? "root"
            if let collisions = groupedNames[base], collisions.count > 1 {
                finalPathNames[path] = "\(base)_\(shortHash(path))"
            } else {
                finalPathNames[path] = base
            }
        }

        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.timeZone = .current
        dateFormatter.dateFormat = "yyyyMMdd-HHmmss"

        var usedRelativeFolders = Set<String>()
        var items: [CaptureExportItem] = []

        for flow in flows {
            let dateStamp = dateFormatter.string(from: flow.startedAt)
            let baseFolderName = String(format: "%06d", flow.sequence) + "_" + dateStamp
            let pathFolder = groupByPath ? (finalPathNames[flow.pathWithoutQuery] ?? "root") : nil

            var relativeFolder = pathFolder.map { "\($0)/\(baseFolderName)" } ?? baseFolderName
            if usedRelativeFolders.contains(relativeFolder) {
                let suffix = flow.id.uuidString.prefix(6)
                relativeFolder += "_\(suffix)"
            }
            usedRelativeFolders.insert(relativeFolder)

            let captureFolder = relativeFolder
                .split(separator: "/")
                .reduce(root) { partial, component in
                    partial.appendingPathComponent(String(component), isDirectory: true)
                }
            try fileManager.createDirectory(at: captureFolder, withIntermediateDirectories: true)

            let requestURL = captureFolder.appendingPathComponent("request.txt")
            let responseURL = captureFolder.appendingPathComponent("response.txt")
            let requestData = requestMessageData(for: flow)
            let responseData = responseMessageData(for: flow)
            try requestData.write(to: requestURL, options: .atomic)
            try responseData.write(to: responseURL, options: .atomic)

            items.append(
                CaptureExportItem(
                    flow: flow,
                    relativeFolder: relativeFolder,
                    folderURL: captureFolder,
                    requestFileURL: requestURL,
                    responseFileURL: responseURL,
                    requestByteCount: requestData.count,
                    responseByteCount: responseData.count
                )
            )
        }

        return CaptureExportReport(
            exportRoot: root,
            groupByPath: groupByPath,
            items: items
        )
    }

    public static func requestMessageData(for flow: CaptureFlow) -> Data {
        let method = flow.method.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "GET"
            : flow.method.uppercased()
        let target: String
        if flow.kind == .tunnel {
            let displayHost = flow.host.contains(":") && !flow.host.hasPrefix("[") ? "[\(flow.host)]" : flow.host
            target = "\(displayHost):\(flow.port)"
        } else {
            let rawPath = flow.path.isEmpty ? "/" : flow.path
            target = rawPath.hasPrefix("/") ? rawPath : "/" + rawPath
        }
        let version = flow.request.protocolVersion.isEmpty
            ? (flow.protocolVersion ?? "HTTP/1.1")
            : flow.request.protocolVersion

        let decoded = flow.decodedRequestBody
        let decodedBody = decoded.data != flow.request.body.data
        var headerLines = flow.request.headers.map { "\($0.name): \($0.value)" }
        headerLines.append("X-PacketLens-Capture-Sequence: \(flow.sequence)")
        headerLines.append("X-PacketLens-Capture-Started-At: \(iso8601(flow.startedAt))")
        headerLines.append("X-PacketLens-Capture-URL: \(flow.url)")
        if decodedBody {
            headerLines.append("X-PacketLens-Capture-Body-Decoded: true")
        }
        if flow.request.body.isTruncated {
            headerLines.append("X-PacketLens-Capture-Body-Truncated: true")
        }

        var data = Data("\(method) \(target) \(version)\r\n\(headerLines.joined(separator: "\r\n"))\r\n\r\n".utf8)
        data.append(decoded.data)
        return data
    }

    public static func responseMessageData(for flow: CaptureFlow) -> Data {
        var headerLines: [String] = []
        var bodyData = Data()
        var statusLine: String

        if let response = flow.response {
            let version = response.protocolVersion.isEmpty
                ? (flow.protocolVersion ?? "HTTP/1.1")
                : response.protocolVersion
            let status = flow.statusCode ?? 0
            statusLine = "\(version) \(status) \(statusReason(status))"
            headerLines = response.headers.map { "\($0.name): \($0.value)" }
            let decoded = flow.decodedResponseBody ?? response.body
            bodyData = decoded.data
            if decoded.data != response.body.data {
                headerLines.append("X-PacketLens-Capture-Body-Decoded: true")
            }
            if response.body.isTruncated {
                headerLines.append("X-PacketLens-Capture-Body-Truncated: true")
            }
        } else {
            statusLine = "HTTP/1.1 0 No Response Captured"
            if let error = flow.errorMessage, !error.isEmpty {
                headerLines.append("X-PacketLens-Capture-Error: \(sanitizeHeaderValue(error))")
            }
        }

        headerLines.append("X-PacketLens-Capture-Sequence: \(flow.sequence)")
        headerLines.append("X-PacketLens-Capture-Started-At: \(iso8601(flow.startedAt))")
        headerLines.append("X-PacketLens-Capture-Duration-Ms: \(Int(flow.durationMs.rounded()))")
        if flow.state != .completed {
            headerLines.append("X-PacketLens-Capture-State: \(flow.state.rawValue)")
        }

        var data = Data("\(statusLine)\r\n\(headerLines.joined(separator: "\r\n"))\r\n\r\n".utf8)
        data.append(bodyData)
        return data
    }

    public static func sanitizedComponent(_ raw: String, fallback: String) -> String {
        let decoded = raw.removingPercentEncoding ?? raw
        let trimmed = decoded.trimmingCharacters(in: CharacterSet(charactersIn: "/ \t\r\n"))
        let source = trimmed.isEmpty ? fallback : trimmed
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        var output = ""
        var previousWasUnderscore = false
        for scalar in source.unicodeScalars {
            if scalar == "/" || scalar == "\\" {
                if !previousWasUnderscore {
                    output.append("_")
                    previousWasUnderscore = true
                }
            } else if allowed.contains(scalar) {
                output.unicodeScalars.append(scalar)
                previousWasUnderscore = false
            } else if !previousWasUnderscore {
                output.append("_")
                previousWasUnderscore = true
            }
        }
        var result = output.trimmingCharacters(in: CharacterSet(charactersIn: "._- "))
        if result.isEmpty {
            result = fallback
        }
        if result.count > 100 {
            result = String(result.prefix(100)) + "_" + shortHash(source)
        }
        return result
    }

    private static func statusReason(_ code: Int) -> String {
        switch code {
        case 100: return "Continue"
        case 101: return "Switching Protocols"
        case 200: return "OK"
        case 201: return "Created"
        case 202: return "Accepted"
        case 204: return "No Content"
        case 206: return "Partial Content"
        case 301: return "Moved Permanently"
        case 302: return "Found"
        case 304: return "Not Modified"
        case 307: return "Temporary Redirect"
        case 308: return "Permanent Redirect"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 408: return "Request Timeout"
        case 409: return "Conflict"
        case 413: return "Payload Too Large"
        case 415: return "Unsupported Media Type"
        case 429: return "Too Many Requests"
        case 500: return "Internal Server Error"
        case 502: return "Bad Gateway"
        case 503: return "Service Unavailable"
        case 504: return "Gateway Timeout"
        default: return "Status"
        }
    }

    private static func sanitizeHeaderValue(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
    }

    private static func iso8601(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    private static func shortHash(_ value: String) -> String {
        var hash: UInt32 = 2_166_136_261
        for byte in value.utf8 {
            hash ^= UInt32(byte)
            hash &*= 16_777_619
        }
        return String(format: "%08x", hash)
    }
}

public struct MCPResourceDescriptor: Sendable, Equatable {
    public let uri: String
    public let name: String
    public let description: String
    public let mimeType: String
    public let fileURL: URL

    public init(
        uri: String,
        name: String,
        description: String,
        mimeType: String,
        fileURL: URL
    ) {
        self.uri = uri
        self.name = name
        self.description = description
        self.mimeType = mimeType
        self.fileURL = fileURL
    }
}

public final class MCPResourceRegistry: @unchecked Sendable {
    private let lock = NSLock()
    private let maxEntries: Int
    private var entries: [String: MCPResourceDescriptor] = [:]
    private var order: [String] = []

    public init(maxEntries: Int = 2_000) {
        self.maxEntries = max(1, maxEntries)
    }

    @discardableResult
    public func register(
        fileURL: URL,
        name: String,
        description: String,
        mimeType: String = "text/plain"
    ) -> MCPResourceDescriptor {
        let normalized = fileURL.standardizedFileURL
        let uri = normalized.absoluteString
        let descriptor = MCPResourceDescriptor(
            uri: uri,
            name: name,
            description: description,
            mimeType: mimeType,
            fileURL: normalized
        )
        lock.lock()
        entries[uri] = descriptor
        order.removeAll { $0 == uri }
        order.append(uri)
        while order.count > maxEntries, let oldest = order.first {
            order.removeFirst()
            entries.removeValue(forKey: oldest)
        }
        lock.unlock()
        return descriptor
    }

    public func list() -> [MCPResourceDescriptor] {
        lock.lock()
        defer { lock.unlock() }
        return order.reversed().compactMap { entries[$0] }
    }

    public func descriptor(for uri: String) -> MCPResourceDescriptor? {
        lock.lock()
        defer { lock.unlock() }
        return entries[uri]
    }
}
