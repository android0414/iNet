import Foundation

public struct MappedLocalResponse: Sendable {
    public let statusCode: Int
    public let reason: String
    public let headers: [HTTPHeader]
    public let body: Data
    public let usedHTTPMessageFormat: Bool

    public init(
        statusCode: Int,
        reason: String,
        headers: [HTTPHeader],
        body: Data,
        usedHTTPMessageFormat: Bool
    ) {
        self.statusCode = statusCode
        self.reason = reason
        self.headers = headers
        self.body = body
        self.usedHTTPMessageFormat = usedHTTPMessageFormat
    }
}

public enum MappingResolutionError: Error, LocalizedError, Equatable {
    case fileNotFound(String)
    case pathOutsideDirectory(String)
    case invalidHTTPMessage(String)
    case unreadable(String)

    public var errorDescription: String? {
        switch self {
        case .fileNotFound(let path):
            return "映射文件不存在：\(path)"
        case .pathOutsideDirectory(let path):
            return "请求路径超出本地映射目录：\(path)"
        case .invalidHTTPMessage(let message):
            return "HTTP 消息格式无效：\(message)"
        case .unreadable(let message):
            return "无法读取映射文件：\(message)"
        }
    }
}

public enum MapLocalResponseResolver {
    public static func resolve(rule: MapLocalRule, requestPath: String) throws -> MappedLocalResponse {
        if rule.targetType == .file,
           rule.path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let inlineBody = rule.inlineBody, !inlineBody.isEmpty else {
                throw MappingResolutionError.fileNotFound("未选择文件或粘贴响应内容")
            }
            return try resolveData(Data(inlineBody.utf8), ruleName: rule.name, fileURL: nil)
        }

        let fileURL = try resolveFileURL(rule: rule, requestPath: requestPath)
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            throw MappingResolutionError.unreadable(error.localizedDescription)
        }
        return try resolveData(data, ruleName: rule.name, fileURL: fileURL)
    }

    public static func previewText(for path: String, maxLines: Int = 60) -> String? {
        let url = expandedFileURL(path)
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        let text = String(data: data, encoding: .utf8) ?? data.map { String(format: "%02X", $0) }.joined(separator: " ")
        let lines = text.components(separatedBy: .newlines)
        if lines.count <= maxLines {
            return text
        }
        return lines.prefix(maxLines).joined(separator: "\n") + "\n…"
    }

    public static func usesHTTPMessageFormat(path: String) -> Bool {
        guard let data = try? Data(contentsOf: expandedFileURL(path)) else { return false }
        return looksLikeHTTPMessage(data)
    }

    public static func looksLikeHTTPMessageText(_ text: String) -> Bool {
        // Fast prefix check avoids copying large JSON/body strings through Data(text.utf8).
        guard text.hasPrefix("HTTP/") else { return false }
        return looksLikeHTTPMessage(Data(text.utf8))
    }

    private static func resolveData(
        _ data: Data,
        ruleName: String,
        fileURL: URL?
    ) throws -> MappedLocalResponse {
        if looksLikeHTTPMessage(data) {
            return try parseHTTPMessage(data, ruleName: ruleName)
        }
        if let fileURL {
            return rawFileResponse(data, fileURL: fileURL, ruleName: ruleName)
        }
        return rawInlineResponse(data, ruleName: ruleName)
    }

    private static func resolveFileURL(rule: MapLocalRule, requestPath: String) throws -> URL {
        let fileManager = FileManager.default
        guard !rule.path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw MappingResolutionError.fileNotFound("未选择文件或目录")
        }

        if rule.targetType == .file {
            let url = expandedFileURL(rule.path)
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
                throw MappingResolutionError.fileNotFound(url.path)
            }
            return url
        }

        let root = expandedFileURL(rule.path).standardizedFileURL.resolvingSymlinksInPath()
        var rootIsDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: root.path, isDirectory: &rootIsDirectory), rootIsDirectory.boolValue else {
            throw MappingResolutionError.fileNotFound(root.path)
        }

        let pathOnly = requestPath.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? "/"
        let decodedPath = pathOnly.removingPercentEncoding ?? pathOnly
        var relative = decodedPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if relative.isEmpty {
            relative = "index.html"
        }
        guard !relative.split(separator: "/").contains("..") else {
            throw MappingResolutionError.pathOutsideDirectory(decodedPath)
        }

        let candidate = root.appendingPathComponent(relative).standardizedFileURL
        let rootPrefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        let resolvedCandidate = candidate.resolvingSymlinksInPath()
        guard candidate.path.hasPrefix(rootPrefix), resolvedCandidate.path.hasPrefix(rootPrefix) else {
            throw MappingResolutionError.pathOutsideDirectory(decodedPath)
        }

        var candidateIsDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: candidate.path, isDirectory: &candidateIsDirectory) {
            if candidateIsDirectory.boolValue {
                let indexURL = candidate.appendingPathComponent("index.html")
                if fileManager.fileExists(atPath: indexURL.path) {
                    return indexURL
                }
            } else {
                return candidate
            }
        }

        throw MappingResolutionError.fileNotFound(candidate.path)
    }

    private static func expandedFileURL(_ path: String) -> URL {
        URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    }

    private static func looksLikeHTTPMessage(_ data: Data) -> Bool {
        let prefix = Data("HTTP/".utf8)
        guard data.count >= prefix.count, data.prefix(prefix.count) == prefix else { return false }
        return headerSeparator(in: data) != nil
    }

    private static func parseHTTPMessage(_ data: Data, ruleName: String) throws -> MappedLocalResponse {
        guard let separator = headerSeparator(in: data) else {
            throw MappingResolutionError.invalidHTTPMessage("缺少响应头和空行")
        }
        let rawHeadData = Data(data.prefix(separator.start))
        let normalizedHeadText = String(decoding: rawHeadData, as: UTF8.self)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\n", with: "\r\n")
        let headData = Data(normalizedHeadText.utf8)
        let rawBody = Data(data.dropFirst(separator.end))
        let parsed: ParsedHTTPResponseHead
        do {
            parsed = try HTTPMessageParser.parseResponseHead(headData)
        } catch {
            throw MappingResolutionError.invalidHTTPMessage(error.localizedDescription)
        }

        var body = rawBody
        var dropTransferEncoding = false
        if HTTPMessageParser.usesChunkedTransferEncoding(parsed.headers) {
            do {
                guard let decoded = try HTTPMessageParser.decodeChunkedBody(
                    rawBody,
                    allowLFLineEndings: true
                ) else {
                    throw MappingResolutionError.invalidHTTPMessage("Chunked 响应正文不完整")
                }
                body = decoded
                dropTransferEncoding = true
            } catch let error as MappingResolutionError {
                throw error
            } catch {
                throw MappingResolutionError.invalidHTTPMessage(error.localizedDescription)
            }
        }

        var headers = parsed.headers.filter { header in
            let name = header.name.lowercased()
            if name == "content-length" || name == "connection" || name == "x-packetlens-map-local" {
                return false
            }
            if dropTransferEncoding && name == "transfer-encoding" {
                return false
            }
            return true
        }
        headers.append(HTTPHeader(name: "Content-Length", value: String(body.count)))
        headers.append(HTTPHeader(name: "X-PacketLens-Map-Local", value: ruleName))
        return MappedLocalResponse(
            statusCode: parsed.statusCode,
            reason: parsed.reason.isEmpty ? "Mapped" : parsed.reason,
            headers: headers,
            body: body,
            usedHTTPMessageFormat: true
        )
    }

    private static func headerSeparator(in data: Data) -> (start: Int, end: Int)? {
        let candidates: [Data] = [
            Data([13, 10, 13, 10]),
            Data([10, 10])
        ]
        for separator in candidates {
            if let range = data.range(of: separator) {
                let start = data.distance(from: data.startIndex, to: range.lowerBound)
                let end = data.distance(from: data.startIndex, to: range.upperBound)
                return (start, end)
            }
        }
        return nil
    }

    private static func rawFileResponse(_ data: Data, fileURL: URL, ruleName: String) -> MappedLocalResponse {
        let contentType = contentTypeForExtension(fileURL.pathExtension)
        return MappedLocalResponse(
            statusCode: 200,
            reason: "OK",
            headers: [
                HTTPHeader(name: "Content-Type", value: contentType),
                HTTPHeader(name: "Content-Length", value: String(data.count)),
                HTTPHeader(name: "X-PacketLens-Map-Local", value: ruleName)
            ],
            body: data,
            usedHTTPMessageFormat: false
        )
    }

    private static func rawInlineResponse(_ data: Data, ruleName: String) -> MappedLocalResponse {
        let contentType = inlineContentType(for: data)
        return MappedLocalResponse(
            statusCode: 200,
            reason: "OK",
            headers: [
                HTTPHeader(name: "Content-Type", value: contentType),
                HTTPHeader(name: "Content-Length", value: String(data.count)),
                HTTPHeader(name: "X-PacketLens-Map-Local", value: ruleName)
            ],
            body: data,
            usedHTTPMessageFormat: false
        )
    }

    private static func inlineContentType(for data: Data) -> String {
        let text = String(decoding: data.prefix(4_096), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "text/plain; charset=utf-8" }
        if text.hasPrefix("{") || text.hasPrefix("[") {
            if (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) != nil {
                return "application/json; charset=utf-8"
            }
        }
        let lowercased = text.lowercased()
        if lowercased.hasPrefix("<!doctype html") || lowercased.hasPrefix("<html") {
            return "text/html; charset=utf-8"
        }
        if lowercased.hasPrefix("<?xml") {
            return "application/xml; charset=utf-8"
        }
        if lowercased.hasPrefix("<svg") {
            return "image/svg+xml"
        }
        return "text/plain; charset=utf-8"
    }

    private static func contentTypeForExtension(_ pathExtension: String) -> String {
        switch pathExtension.lowercased() {
        case "json": return "application/json; charset=utf-8"
        case "html", "htm": return "text/html; charset=utf-8"
        case "js", "mjs": return "application/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "xml": return "application/xml; charset=utf-8"
        case "txt", "log": return "text/plain; charset=utf-8"
        case "md": return "text/markdown; charset=utf-8"
        case "csv": return "text/csv; charset=utf-8"
        case "svg": return "image/svg+xml"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "pdf": return "application/pdf"
        case "mp4": return "video/mp4"
        case "mp3": return "audio/mpeg"
        case "woff2": return "font/woff2"
        default: return "application/octet-stream"
        }
    }
}
