import Foundation

public enum HARImportError: Error, LocalizedError {
    case invalidJSON(String)
    case missingLog
    case noEntries

    public var errorDescription: String? {
        switch self {
        case .invalidJSON(let message): "HAR 文件不是合法的 JSON：\(message)"
        case .missingLog: "HAR 文件缺少 log 字段"
        case .noEntries: "HAR 文件中没有可导入的请求记录"
        }
    }
}

/// 把 HAR 1.2 文件解析为 iNet 的 CaptureFlow 列表。
/// 兼容 iNet 自身导出的 _packetLens 扩展字段，也兼容 Chrome / Safari / Charles 等常见 HAR。
public enum HARImporter {
    public static func flows(from data: Data, startingSequence: Int = 1) throws -> [CaptureFlow] {
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data, options: [])
        } catch {
            throw HARImportError.invalidJSON(error.localizedDescription)
        }
        guard let root = object as? [String: Any] else {
            throw HARImportError.invalidJSON("根节点不是对象")
        }
        guard let log = root["log"] as? [String: Any] else {
            throw HARImportError.missingLog
        }
        guard let entries = log["entries"] as? [[String: Any]] else {
            throw HARImportError.noEntries
        }
        guard !entries.isEmpty else {
            throw HARImportError.noEntries
        }

        return entries.enumerated().map { index, entry in
            makeFlow(entry, fallbackSequence: startingSequence + index)
        }
    }

    public static func flows(from url: URL, startingSequence: Int = 1) throws -> [CaptureFlow] {
        let data = try Data(contentsOf: url)
        return try flows(from: data, startingSequence: startingSequence)
    }

    // MARK: - Entry conversion

    private static func makeFlow(_ entry: [String: Any], fallbackSequence: Int) -> CaptureFlow {
        let metadata = entry["_packetLens"] as? [String: Any] ?? [:]
        let requestObject = entry["request"] as? [String: Any] ?? [:]
        let responseObject = entry["response"] as? [String: Any] ?? [:]

        let urlString = requestObject["url"] as? String ?? ""
        let parsedURL = parseURL(urlString)

        let method = (requestObject["method"] as? String)?.uppercased() ?? "GET"
        let protocolVersion = requestObject["httpVersion"] as? String
        let requestHeaders = parseHeaders(requestObject["headers"])
        let requestBody = parseRequestBody(requestObject)
        let requestBytes = integerValue(requestObject["bodySize"])
            ?? requestObject["postData"].flatMap { ($0 as? [String: Any])?["text"] as? String }.map { $0.utf8.count }
            ?? requestBody.data.count

        let kind = parseKind(metadata["kind"] as? String, scheme: parsedURL.scheme)
        let scheme = parsedURL.scheme.isEmpty ? "http" : parsedURL.scheme

        let rawStatus = integerValue(responseObject["status"])
        let reason = (responseObject["statusText"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let respHeaders = parseHeaders(responseObject["headers"])
        let hasResponseContent = !responseObject.isEmpty
            && (rawStatus != nil || !respHeaders.isEmpty || responseObject["content"] != nil)
        let statusCode: Int?
        if let rawStatus, rawStatus > 0 {
            statusCode = rawStatus
        } else if !reason.isEmpty, let parsed = Int(reason) {
            statusCode = parsed
        } else {
            statusCode = nil
        }

        var response: HTTPResponseSnapshot?
        if hasResponseContent {
            let body = parseResponseBody(responseObject)
            response = HTTPResponseSnapshot(
                protocolVersion: responseObject["httpVersion"] as? String ?? protocolVersion ?? "HTTP/1.1",
                headers: respHeaders,
                body: body
            )
        }

        let durationMs = doubleValue(entry["time"]) ?? 0
        let startedAt = parseDate(entry["startedDateTime"] as? String) ?? Date()

        let errorMessage: String?
        if let rawError = entry["_error"] as? String, !rawError.isEmpty {
            errorMessage = rawError
        } else if statusCode == nil, response == nil, !reason.isEmpty {
            errorMessage = reason
        } else {
            errorMessage = nil
        }

        var isFavorite = false
        var note: String?
        var annotations: [PluginAnnotation] = []
        if let metadataAnnotations = metadata["annotations"] as? [[String: Any]] {
            annotations = metadataAnnotations.compactMap { item in
                guard let title = item["title"] as? String else { return nil }
                let severity = AnnotationSeverity(rawValue: item["severity"] as? String ?? "info") ?? .info
                return PluginAnnotation(
                    pluginID: item["plugin"] as? String ?? "har.import",
                    pluginName: item["plugin"] as? String ?? "HAR 导入",
                    title: title,
                    detail: item["detail"] as? String ?? "",
                    severity: severity,
                    category: item["category"] as? String ?? "har"
                )
            }
        }
        if let favorite = metadata["isFavorite"] as? Bool { isFavorite = favorite }
        if let metadataNote = metadata["note"] as? String { note = metadataNote }

        let mappedRuleName = metadata["mappedRuleName"] as? String
        let mappingKind = (metadata["mappingKind"] as? String).flatMap { MappingKind(rawValue: $0) }

        let sequence = integerValue(metadata["sequence"]) ?? fallbackSequence
        let hostValue = parsedURL.host.isEmpty ? "unknown" : parsedURL.host
        let portValue = parsedURL.port ?? defaultPort(for: scheme)
        let pathValue = parsedURL.path.isEmpty ? "/" : parsedURL.path

        return CaptureFlow(
            sequence: sequence,
            startedAt: startedAt,
            durationMs: durationMs,
            kind: kind,
            scheme: scheme,
            host: hostValue,
            port: portValue,
            method: method,
            path: pathValue,
            statusCode: statusCode,
            protocolVersion: protocolVersion,
            request: HTTPRequestSnapshot(
                protocolVersion: protocolVersion ?? "HTTP/1.1",
                headers: requestHeaders,
                body: requestBody
            ),
            response: response,
            requestBytes: max(0, requestBytes),
            responseBytes: max(0, integerValue(responseObject["bodySize"]) ?? response?.body.byteCount ?? 0),
            errorMessage: errorMessage,
            isFavorite: isFavorite,
            annotations: annotations,
            state: errorMessage == nil ? .completed : .failed,
            clientAppName: metadata["clientApp"] as? String,
            clientPID: nil,
            clientAddress: nil,
            remoteAddress: parseRemoteAddress(responseObject, metadata: metadata),
            note: note,
            connectionID: nil,
            mappedRuleName: mappedRuleName,
            mappingKind: mappingKind
        )
    }

    private static func parseRemoteAddress(_ responseObject: [String: Any], metadata: [String: Any]) -> String? {
        if let value = metadata["remoteAddress"] as? String, !value.isEmpty { return value }
        if let ip = responseObject["_ipAddress"] as? String, !ip.isEmpty { return ip }
        return nil
    }

    // MARK: - Field parsers

    private static func parseHeaders(_ raw: Any?) -> [HTTPHeader] {
        guard let list = raw as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let name = item["name"] as? String else { return nil }
            let value = item["value"] as? String ?? ""
            return HTTPHeader(name: name, value: value)
        }
    }

    private static func parseRequestBody(_ requestObject: [String: Any]) -> HTTPBody {
        guard let postData = requestObject["postData"] as? [String: Any] else {
            return HTTPBody(data: Data())
        }
        if let text = postData["text"] as? String {
            if (postData["encoding"] as? String)?.lowercased() == "base64",
               let decoded = Data(base64Encoded: text, options: [.ignoreUnknownCharacters]) {
                return HTTPBody(data: decoded, byteCount: decoded.count)
            }
            let data = Data(text.utf8)
            return HTTPBody(data: data, byteCount: data.count)
        }
        if let params = postData["params"] as? [[String: Any]], !params.isEmpty {
            let pairs = params.compactMap { item -> String? in
                guard let name = item["name"] as? String else { return nil }
                let value = item["value"] as? String ?? ""
                return "\(name)=\(value)"
            }
            let text = pairs.joined(separator: "&")
            let data = Data(text.utf8)
            return HTTPBody(data: data, byteCount: data.count)
        }
        return HTTPBody(data: Data())
    }

    private static func parseResponseBody(_ responseObject: [String: Any]) -> HTTPBody {
        guard let content = responseObject["content"] as? [String: Any] else {
            return HTTPBody(data: Data())
        }
        let reportedSize = integerValue(content["size"]) ?? integerValue(responseObject["bodySize"]) ?? 0
        let text = content["text"] as? String ?? ""
        let encoding = (content["encoding"] as? String)?.lowercased()
        if encoding == "base64" {
            if let decoded = Data(base64Encoded: text, options: [.ignoreUnknownCharacters]) {
                return HTTPBody(data: decoded, byteCount: max(decoded.count, reportedSize))
            }
            return HTTPBody(data: Data(), byteCount: max(0, reportedSize))
        }
        let data = Data(text.utf8)
        return HTTPBody(data: data, byteCount: max(data.count, reportedSize))
    }

    private static func parseKind(_ rawKind: String?, scheme: String) -> CaptureKind {
        if let rawKind, let kind = CaptureKind(rawValue: rawKind) { return kind }
        switch scheme.lowercased() {
        case "https", "wss": return .https
        case "ws": return .websocket
        default: return .http
        }
    }

    private struct ParsedURL {
        let scheme: String
        let host: String
        let port: UInt16?
        let path: String
    }

    private static func parseURL(_ raw: String) -> ParsedURL {
        guard let components = URLComponents(string: raw) else {
            return ParsedURL(scheme: "http", host: "", port: nil, path: "/")
        }
        let scheme = components.scheme ?? "http"
        let host = components.host ?? ""
        let port = components.port.map { UInt16(clamping: $0) }
        var path = components.percentEncodedPath
        if let query = components.percentEncodedQuery, !query.isEmpty {
            path += "?" + query
        }
        if path.isEmpty { path = "/" }
        return ParsedURL(scheme: scheme, host: host, port: port, path: path)
    }

    private static func defaultPort(for scheme: String) -> UInt16 {
        switch scheme.lowercased() {
        case "https", "wss": return 443
        default: return 80
        }
    }

    private static func parseDate(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: raw) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: raw) { return date }
        return nil
    }

    private static func integerValue(_ raw: Any?) -> Int? {
        if let number = raw as? NSNumber { return number.intValue }
        if let text = raw as? String { return Int(text) }
        return nil
    }

    private static func doubleValue(_ raw: Any?) -> Double? {
        if let number = raw as? NSNumber { return number.doubleValue }
        if let text = raw as? String { return Double(text) }
        return nil
    }
}
