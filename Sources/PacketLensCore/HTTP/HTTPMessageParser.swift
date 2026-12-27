import Foundation

public enum HTTPParseError: Error, LocalizedError, Equatable {
    case emptyMessage
    case malformedRequestLine
    case malformedStatusLine
    case malformedHeader(String)
    case invalidTarget(String)
    case invalidChunkedBody

    public var errorDescription: String? {
        switch self {
        case .emptyMessage:
            return "HTTP 报文为空"
        case .malformedRequestLine:
            return "无法解析 HTTP 请求行"
        case .malformedStatusLine:
            return "无法解析 HTTP 状态行"
        case .malformedHeader(let line):
            return "无法解析请求头：\(line)"
        case .invalidTarget(let target):
            return "无法解析请求目标：\(target)"
        case .invalidChunkedBody:
            return "分块传输编码格式无效"
        }
    }
}

public struct ParsedHTTPRequestHead: Equatable, Sendable {
    public let method: String
    public let target: String
    public let version: String
    public let headers: [HTTPHeader]

    public init(method: String, target: String, version: String, headers: [HTTPHeader]) {
        self.method = method
        self.target = target
        self.version = version
        self.headers = headers
    }
}

public struct ParsedHTTPResponseHead: Equatable, Sendable {
    public let version: String
    public let statusCode: Int
    public let reason: String
    public let headers: [HTTPHeader]

    public init(version: String, statusCode: Int, reason: String, headers: [HTTPHeader]) {
        self.version = version
        self.statusCode = statusCode
        self.reason = reason
        self.headers = headers
    }
}

public struct ResolvedRequestTarget: Equatable, Sendable {
    public let scheme: String
    public let host: String
    public let port: UInt16
    public let originFormPath: String

    public init(scheme: String, host: String, port: UInt16, originFormPath: String) {
        self.scheme = scheme
        self.host = host
        self.port = port
        self.originFormPath = originFormPath
    }
}

public enum HTTPMessageParser {
    public static let crlfcrlf = Data([13, 10, 13, 10])

    public static func headerEnd(in data: Data) -> Range<Int>? {
        guard let range = data.range(of: crlfcrlf) else { return nil }
        let lower = data.distance(from: data.startIndex, to: range.lowerBound)
        let upper = data.distance(from: data.startIndex, to: range.upperBound)
        return lower..<upper
    }

    public static func parseRequestHead(_ data: Data) throws -> ParsedHTTPRequestHead {
        let headData = stripBodyIfPresent(from: data)
        guard !headData.isEmpty else { throw HTTPParseError.emptyMessage }

        let text = String(decoding: headData, as: UTF8.self)
        let lines = text.components(separatedBy: "\r\n").filter { !$0.isEmpty }
        guard let requestLine = lines.first else { throw HTTPParseError.malformedRequestLine }

        let parts = requestLine.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true).map(String.init)
        guard parts.count == 3 else { throw HTTPParseError.malformedRequestLine }

        let headers = try parseHeaderLines(Array(lines.dropFirst()))
        return ParsedHTTPRequestHead(method: parts[0], target: parts[1], version: parts[2], headers: headers)
    }

    public static func parseResponseHead(_ data: Data) throws -> ParsedHTTPResponseHead {
        let headData = stripBodyIfPresent(from: data)
        guard !headData.isEmpty else { throw HTTPParseError.emptyMessage }

        let text = String(decoding: headData, as: UTF8.self)
        let lines = text.components(separatedBy: "\r\n").filter { !$0.isEmpty }
        guard let statusLine = lines.first else { throw HTTPParseError.malformedStatusLine }

        let parts = statusLine.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true).map(String.init)
        guard parts.count >= 2, let code = Int(parts[1]) else {
            throw HTTPParseError.malformedStatusLine
        }

        let reason = parts.count >= 3 ? parts[2] : ""
        let headers = try parseHeaderLines(Array(lines.dropFirst()))
        return ParsedHTTPResponseHead(version: parts[0], statusCode: code, reason: reason, headers: headers)
    }

    public static func resolveRequestTarget(_ head: ParsedHTTPRequestHead) throws -> ResolvedRequestTarget {
        let lowerTarget = head.target.lowercased()

        if lowerTarget.hasPrefix("http://") || lowerTarget.hasPrefix("https://") {
            guard let components = URLComponents(string: head.target),
                  let scheme = components.scheme?.lowercased(),
                  let host = components.host,
                  !host.isEmpty else {
                throw HTTPParseError.invalidTarget(head.target)
            }
            let defaultPort: UInt16 = scheme == "https" ? 443 : 80
            let port = UInt16(components.port ?? Int(defaultPort))
            var originPath = components.percentEncodedPath
            if originPath.isEmpty { originPath = "/" }
            if let query = components.percentEncodedQuery {
                originPath += "?" + query
            }
            return ResolvedRequestTarget(scheme: scheme, host: host, port: port, originFormPath: originPath)
        }

        guard let hostHeader = head.headers.firstValue(named: "Host") else {
            throw HTTPParseError.invalidTarget(head.target)
        }
        let (host, port) = try splitHostAndPort(hostHeader, defaultPort: 80)
        let originPath = head.target.isEmpty ? "/" : head.target
        return ResolvedRequestTarget(scheme: "http", host: host, port: port, originFormPath: originPath)
    }

    public static func splitHostAndPort(_ authority: String, defaultPort: UInt16) throws -> (String, UInt16) {
        let trimmed = authority.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw HTTPParseError.invalidTarget(authority) }

        if trimmed.hasPrefix("[") {
            guard let closing = trimmed.firstIndex(of: "]") else {
                throw HTTPParseError.invalidTarget(authority)
            }
            let host = String(trimmed[trimmed.index(after: trimmed.startIndex)..<closing])
            let remainder = trimmed[trimmed.index(after: closing)...]
            if remainder.isEmpty {
                return (host, defaultPort)
            }
            guard remainder.hasPrefix(":"), let port = UInt16(remainder.dropFirst()) else {
                throw HTTPParseError.invalidTarget(authority)
            }
            return (host, port)
        }

        let colonCount = trimmed.filter { $0 == ":" }.count
        if colonCount == 1, let colon = trimmed.lastIndex(of: ":") {
            let host = String(trimmed[..<colon])
            let portText = String(trimmed[trimmed.index(after: colon)...])
            guard !host.isEmpty, let port = UInt16(portText) else {
                throw HTTPParseError.invalidTarget(authority)
            }
            return (host, port)
        }

        return (trimmed, defaultPort)
    }

    public static func decodeChunkedBody(
        _ data: Data,
        allowLFLineEndings: Bool = false
    ) throws -> Data? {
        let bytes = [UInt8](data)
        var cursor = 0
        var output = Data()

        while true {
            guard let lineEnding = findChunkLineEnding(
                in: bytes,
                from: cursor,
                allowLFLineEndings: allowLFLineEndings
            ) else {
                return nil
            }
            let lineBytes = bytes[cursor..<lineEnding.lineEnd]
            let line = String(decoding: lineBytes, as: UTF8.self)
            let sizeToken = line.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
            let cleaned = sizeToken.trimmingCharacters(in: .whitespaces)
            guard let chunkSize = Int(cleaned, radix: 16), chunkSize >= 0 else {
                throw HTTPParseError.invalidChunkedBody
            }
            cursor = lineEnding.next

            if chunkSize == 0 {
                if cursor >= bytes.count {
                    return nil
                }
                if allowLFLineEndings {
                    if bytes[cursor] == 10 {
                        return output
                    }
                    if cursor + 1 < bytes.count, bytes[cursor] == 13, bytes[cursor + 1] == 10 {
                        return output
                    }
                    let tail = Data(bytes[cursor...])
                    if tail.range(of: Data([13, 10, 13, 10])) != nil || tail.range(of: Data([10, 10])) != nil {
                        return output
                    }
                    return nil
                }
                if cursor + 2 <= bytes.count, bytes[cursor] == 13, bytes[cursor + 1] == 10 {
                    return output
                }
                guard let trailerEnd = findCRLFCRLF(in: bytes, from: cursor) else { return nil }
                _ = trailerEnd
                return output
            }

            if allowLFLineEndings {
                guard cursor + chunkSize <= bytes.count else { return nil }
                output.append(contentsOf: bytes[cursor..<(cursor + chunkSize)])
                cursor += chunkSize
                if cursor + 1 < bytes.count, bytes[cursor] == 13, bytes[cursor + 1] == 10 {
                    cursor += 2
                } else if cursor < bytes.count, bytes[cursor] == 10 {
                    cursor += 1
                } else {
                    throw HTTPParseError.invalidChunkedBody
                }
            } else {
                guard cursor + chunkSize + 2 <= bytes.count else { return nil }
                output.append(contentsOf: bytes[cursor..<(cursor + chunkSize)])
                cursor += chunkSize
                guard bytes[cursor] == 13, bytes[cursor + 1] == 10 else {
                    throw HTTPParseError.invalidChunkedBody
                }
                cursor += 2
            }
        }
    }

    public static func responseBody(from rawBody: Data, headers: [HTTPHeader], limit: Int) -> HTTPBody {
        let transferEncoding = headers.firstValue(named: "Transfer-Encoding")?.lowercased() ?? ""
        if transferEncoding.contains("chunked") {
            do {
                if let decoded = try decodeChunkedBody(rawBody) {
                    return HTTPBody.captured(from: decoded, byteCount: decoded.count, limit: limit)
                }
            } catch {
                // Malformed or truncated captures fall back to the raw bytes for inspection.
            }
            return HTTPBody.captured(from: rawBody, limit: limit)
        }

        if let lengthText = headers.firstValue(named: "Content-Length"), let length = Int(lengthText), length >= 0 {
            let payload = rawBody.count > length ? Data(rawBody.prefix(length)) : rawBody
            return HTTPBody.captured(from: payload, byteCount: length, limit: limit)
        }

        return HTTPBody.captured(from: rawBody, limit: limit)
    }

    public static func buildOriginRequestData(
        head: ParsedHTTPRequestHead,
        target: ResolvedRequestTarget,
        rawBody: Data,
        keepAlive: Bool = false,
        preferSimpleContentEncoding: Bool = false,
        hostHeaderOverride: String? = nil
    ) -> Data {
        let connectionTokens = Set(
            head.headers.values(named: "Connection")
                .joined(separator: ",")
                .lowercased()
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        )
        let isUpgrade = head.headers.containsHeader(named: "Upgrade") || connectionTokens.contains("upgrade")
        var headers: [HTTPHeader] = []
        for header in head.headers {
            let lowerName = header.name.lowercased()
            if ["proxy-connection", "proxy-authorization", "connection", "keep-alive", "expect"].contains(lowerName) {
                continue
            }
            if lowerName == "host", hostHeaderOverride != nil {
                continue
            }
            if preferSimpleContentEncoding && lowerName == "accept-encoding" {
                headers.append(HTTPHeader(name: header.name, value: "gzip, deflate"))
                continue
            }
            headers.append(header)
        }
        if let hostHeaderOverride {
            headers.append(HTTPHeader(name: "Host", value: hostHeaderOverride))
        } else if !headers.containsHeader(named: "Host") {
            headers.append(HTTPHeader(name: "Host", value: hostHeaderValue(for: target)))
        }
        headers.append(
            HTTPHeader(
                name: "Connection",
                value: isUpgrade ? "Upgrade" : (keepAlive ? "keep-alive" : "close")
            )
        )

        var lines = ["\(head.method) \(target.originFormPath) \(head.version)"]
        lines.append(contentsOf: headers.map { "\($0.name): \($0.value)" })
        let headData = Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        return headData + rawBody
    }

    public static func hostHeaderValue(for target: ResolvedRequestTarget) -> String {
        let displayHost = target.host.contains(":") && !target.host.hasPrefix("[")
            ? "[\(target.host)]"
            : target.host
        let scheme = target.scheme.lowercased()
        let isDefaultPort = (scheme == "http" && target.port == 80)
            || (scheme == "https" && target.port == 443)
            || (scheme == "ws" && target.port == 80)
            || (scheme == "wss" && target.port == 443)
        return isDefaultPort ? displayHost : "\(displayHost):\(target.port)"
    }

    public static func contentLength(of headers: [HTTPHeader]) -> Int? {
        guard let value = headers.firstValue(named: "Content-Length") else { return nil }
        return Int(value.trimmingCharacters(in: .whitespaces))
    }

    public static func usesChunkedTransferEncoding(_ headers: [HTTPHeader]) -> Bool {
        headers.values(named: "Transfer-Encoding").joined(separator: ",").lowercased().contains("chunked")
    }

    private static func stripBodyIfPresent(from data: Data) -> Data {
        if let range = headerEnd(in: data) {
            return Data(data.prefix(range.lowerBound))
        }
        return data
    }

    private static func parseHeaderLines(_ lines: [String]) throws -> [HTTPHeader] {
        var headers: [HTTPHeader] = []
        for line in lines where !line.isEmpty {
            guard let colon = line.firstIndex(of: ":") else {
                throw HTTPParseError.malformedHeader(line)
            }
            let name = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { throw HTTPParseError.malformedHeader(line) }
            headers.append(HTTPHeader(name: name, value: value))
        }
        return headers
    }

    private static func findChunkLineEnding(
        in bytes: [UInt8],
        from start: Int,
        allowLFLineEndings: Bool
    ) -> (lineEnd: Int, next: Int)? {
        if !allowLFLineEndings {
            guard let lineEnd = findCRLF(in: bytes, from: start) else { return nil }
            return (lineEnd, lineEnd + 2)
        }

        var index = start
        while index < bytes.count {
            if bytes[index] == 10 {
                if index > start, bytes[index - 1] == 13 {
                    return (index - 1, index + 1)
                }
                return (index, index + 1)
            }
            index += 1
        }
        return nil
    }

    private static func findCRLF(in bytes: [UInt8], from start: Int) -> Int? {
        guard start < bytes.count else { return nil }
        var index = start
        while index + 1 < bytes.count {
            if bytes[index] == 13, bytes[index + 1] == 10 {
                return index
            }
            index += 1
        }
        return nil
    }

    private static func findCRLFCRLF(in bytes: [UInt8], from start: Int) -> Int? {
        guard start + 3 < bytes.count else { return nil }
        var index = start
        while index + 3 < bytes.count {
            if bytes[index] == 13, bytes[index + 1] == 10, bytes[index + 2] == 13, bytes[index + 3] == 10 {
                return index + 4
            }
            index += 1
        }
        return nil
    }
}
