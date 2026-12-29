import Foundation

public struct ReplayKeyValuePair: Equatable, Sendable {
    public var key: String
    public var value: String

    public init(key: String = "", value: String = "") {
        self.key = key
        self.value = value
    }
}


public struct ReplayRawResponse: Equatable, Sendable {
    public var statusCode: Int
    public var reason: String
    public var headers: [HTTPHeader]
    public var body: String

    public init(statusCode: Int, reason: String, headers: [HTTPHeader], body: String) {
        self.statusCode = statusCode
        self.reason = reason
        self.headers = headers
        self.body = body
    }
}

public struct ReplayRawRequest: Equatable, Sendable {
    public var method: String
    public var url: String
    public var headers: [HTTPHeader]
    public var body: String

    public init(method: String, url: String, headers: [HTTPHeader], body: String) {
        self.method = method
        self.url = url
        self.headers = headers
        self.body = body
    }
}

/// Parsing and serialization helpers shared by the Compose editor and breakpoint editors.
public enum ComposeRequestCodec {
    public static func absoluteURL(for target: ResolvedRequestTarget) -> String {
        let scheme = target.scheme.lowercased()
        let displayHost = target.host.contains(":") && !target.host.hasPrefix("[")
            ? "[\(target.host)]"
            : target.host
        let defaultPort: UInt16?
        switch scheme {
        case "https", "wss": defaultPort = 443
        case "http", "ws": defaultPort = 80
        default: defaultPort = nil
        }
        let authority = defaultPort == target.port ? displayHost : "\(displayHost):\(target.port)"
        let path = target.originFormPath.isEmpty ? "/" : target.originFormPath
        return "\(scheme)://\(authority)\(path.hasPrefix("/") ? path : "/" + path)"
    }

    public static func requestTarget(from urlString: String) -> String {
        guard let parsed = parseAbsoluteURL(urlString) else { return "/" }
        var path = parsed.path
        if path.isEmpty { path = "/" }
        if !parsed.query.isEmpty {
            return path + "?" + parsed.query
        }
        return path
    }

    public static func resolvedTarget(from urlString: String) -> ResolvedRequestTarget? {
        guard let parsed = parseAbsoluteURL(urlString) else { return nil }
        var path = parsed.path
        if path.isEmpty { path = "/" }
        let origin = path + (parsed.query.isEmpty ? "" : "?" + parsed.query)
        return ResolvedRequestTarget(
            scheme: parsed.scheme,
            host: parsed.host,
            port: parsed.port,
            originFormPath: origin
        )
    }

    /// Parses an absolute http(s) URL without ever re-encoding percent escapes that are
    /// already present. Foundation's `URL(string:)` re-encodes existing `%XX` sequences
    /// (turning `%7B` into `%257B`) as soon as the string contains any character that is
    /// not allowed in a URL (such as `|`, a space, or a non-ASCII character). That silently
    /// corrupts every other query parameter on the way to the upstream server.
    public struct ParsedAbsoluteURL: Equatable, Sendable {
        public let scheme: String
        public let host: String
        public let port: UInt16
        public let path: String
        public let query: String
    }

    public static func parseAbsoluteURL(_ raw: String) -> ParsedAbsoluteURL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        // Fast path: Foundation's own parser is authoritative for userinfo, IPv6 brackets,
        // default ports and the like. It is only unsafe when the input contains any character
        // it considers invalid — in that case it re-encodes *every* existing `%XX` escape in
        // the whole URL (turning `%7B` into `%257B`), corrupting unrelated parameters.
        if !containsURLUnsafeCharacters(trimmed),
           let components = URLComponents(string: trimmed),
           let scheme = components.scheme?.lowercased(),
           (scheme == "http" || scheme == "https"),
           let host = components.host,
           !host.isEmpty {
            var path = components.percentEncodedPath
            if path.isEmpty { path = "/" }
            let rawPort = components.port ?? Int(scheme == "https" ? 443 : 80)
            guard let port = UInt16(exactly: rawPort), port > 0 else { return nil }
            return ParsedAbsoluteURL(
                scheme: scheme,
                host: host,
                port: port,
                path: path,
                query: components.percentEncodedQuery ?? ""
            )
        }

        guard let schemeEnd = trimmed.range(of: "://") else { return nil }
        let scheme = trimmed[..<schemeEnd.lowerBound].lowercased()
        guard scheme == "http" || scheme == "https" else { return nil }
        var rest = String(trimmed[schemeEnd.upperBound...])
        if let hash = rest.firstIndex(of: "#") {
            rest = String(rest[..<hash])
        }
        var authority = rest
        var pathAndQuery = ""
        if let slash = rest.firstIndex(of: "/") {
            authority = String(rest[..<slash])
            pathAndQuery = String(rest[slash...])
        } else if let question = rest.firstIndex(of: "?") {
            authority = String(rest[..<question])
            pathAndQuery = "/" + String(rest[question...])
        }
        // 丢弃可能存在的 userinfo（`user:pass@host`）。
        if let at = authority.lastIndex(of: "@") {
            authority = String(authority[authority.index(after: at)...])
        }
        guard !authority.isEmpty else { return nil }
        let hostAndPort: (host: String, port: UInt16)
        do {
            hostAndPort = try HTTPMessageParser.splitHostAndPort(
                authority,
                defaultPort: scheme == "https" ? 443 : 80
            )
        } catch {
            return nil
        }
        guard !hostAndPort.host.isEmpty else { return nil }

        var path = pathAndQuery
        var query = ""
        if let question = path.firstIndex(of: "?") {
            query = String(path[path.index(after: question)...])
            path = String(path[..<question])
        }
        if path.isEmpty { path = "/" }

        return ParsedAbsoluteURL(
            scheme: scheme,
            host: hostAndPort.host,
            port: hostAndPort.port,
            path: sanitizeURLComponent(path, allowed: urlPathAllowed),
            query: sanitizeURLComponent(query, allowed: urlQueryAllowed)
        )
    }

    /// True when the string contains any character that Foundation would treat as invalid
    /// inside a URL and therefore escape (which also re-escapes existing `%XX` sequences).
    private static func containsURLUnsafeCharacters(_ value: String) -> Bool {
        for scalar in value.unicodeScalars {
            if scalar.value <= 0x20 || scalar.value >= 0x7F {
                return true
            }
            if urlStrictAllowed.contains(scalar) { continue }
            if scalar == "%" { continue }
            return true
        }
        return false
    }

    private static let urlStrictAllowed = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~:/?#[]@!$&'()*+,;="
    )

    private static let urlPathAllowed = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~!$&'()*+,;=:@/%"
    )

    private static let urlQueryAllowed = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~!$&'()*+,;=:@/?%"
    )

    /// Percent-encodes every byte that is not allowed while leaving valid existing `%XX`
    /// escape sequences exactly as they were. A lone `%` is escaped to `%25`.
    static func sanitizeURLComponent(_ text: String, allowed: CharacterSet) -> String {
        guard !text.isEmpty else { return text }
        let scalars = Array(text.unicodeScalars)
        var out = String()
        out.reserveCapacity(text.count)
        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            if scalar == "%" {
                if index + 2 < scalars.count,
                   isHexDigit(scalars[index + 1]),
                   isHexDigit(scalars[index + 2]) {
                    out.unicodeScalars.append(scalar)
                    out.unicodeScalars.append(scalars[index + 1])
                    out.unicodeScalars.append(scalars[index + 2])
                    index += 3
                    continue
                }
                out += "%25"
                index += 1
                continue
            }
            if allowed.contains(scalar) {
                out.unicodeScalars.append(scalar)
                index += 1
                continue
            }
            for byte in String(scalar).utf8 {
                out += String(format: "%%%02X", byte)
            }
            index += 1
        }
        return out
    }

    private static func isHexDigit(_ scalar: Unicode.Scalar) -> Bool {
        (scalar.value >= 48 && scalar.value <= 57)
            || (scalar.value >= 65 && scalar.value <= 70)
            || (scalar.value >= 97 && scalar.value <= 102)
    }

    // MARK: - Query

    public static func queryPairs(from urlString: String) -> [ReplayKeyValuePair] {
        guard let query = queryString(from: urlString), !query.isEmpty else { return [] }
        return parsePairs(query)
    }

    public static func url(_ urlString: String, replacingQueryPairs pairs: [ReplayKeyValuePair]) -> String {
        let serialized = serializePairs(pairs)
        var base = urlString
        var fragment = ""
        if let hash = base.firstIndex(of: "#") {
            fragment = String(base[hash...])
            base = String(base[..<hash])
        }
        if let question = base.firstIndex(of: "?") {
            base = String(base[..<question])
        }
        return base + (serialized.isEmpty ? "" : "?" + serialized) + fragment
    }

    public static func queryString(from urlString: String) -> String? {
        var value = urlString
        if let hash = value.firstIndex(of: "#") {
            value = String(value[..<hash])
        }
        guard let question = value.firstIndex(of: "?") else { return nil }
        return String(value[value.index(after: question)...])
    }

    // MARK: - Form

    public static func formPairs(from body: String) -> [ReplayKeyValuePair] {
        guard looksLikeFormBody(body) else { return [] }
        return parsePairs(body)
    }

    public static func formBody(from pairs: [ReplayKeyValuePair]) -> String {
        serializePairs(pairs)
    }

    public static func looksLikeFormBody(_ body: String) -> Bool {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("\n") else { return false }
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") || trimmed.hasPrefix("<") {
            return false
        }
        let parts = trimmed.split(separator: "&", omittingEmptySubsequences: false)
        guard !parts.isEmpty else { return false }
        return parts.contains { part in
            guard let eq = part.firstIndex(of: "=") else { return false }
            return !part[..<eq].isEmpty
        }
    }

    // MARK: - Raw HTTP message

    public static func rawRequestText(
        method: String,
        urlString: String,
        headers: [HTTPHeader],
        body: String
    ) -> String {
        let resolvedMethod = method.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "GET"
            : method.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let target = requestTarget(from: urlString)
        var lines: [String] = ["\(resolvedMethod) \(target) HTTP/1.1"]
        lines.append(contentsOf: headers.map { "\($0.name): \($0.value)" })
        var text = lines.joined(separator: "\n")
        if !body.isEmpty {
            text += "\n\n" + body
        } else {
            text += "\n"
        }
        return text
    }

    public static func parseRawRequest(_ raw: String, fallbackURL: String) -> ReplayRawRequest? {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        guard let first = lines.first, !first.trimmingCharacters(in: .whitespaces).isEmpty else {
            return nil
        }
        let requestLineTokens = first.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard requestLineTokens.count >= 3 else { return nil }
        let method = requestLineTokens[0].uppercased()
        guard !method.isEmpty else { return nil }
        let rawTarget = requestLineTokens[1]
        let version = requestLineTokens[2]
        guard version.uppercased().hasPrefix("HTTP/") else { return nil }

        var headers: [HTTPHeader] = []
        var index = 1
        while index < lines.count {
            let line = lines[index]
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                index += 1
                break
            }
            guard let colon = line.firstIndex(of: ":") else { return nil }
            let name = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { return nil }
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            headers.append(HTTPHeader(name: name, value: value))
            index += 1
        }
        let body = index < lines.count ? lines[index...].joined(separator: "\n") : ""

        let url: String
        if rawTarget.contains("://") {
            url = rawTarget
        } else {
            let hostHeader = headers.firstValue(named: "Host")
            let fallbackURL = URL(string: fallbackURL)
            let scheme = fallbackURL?.scheme?.lowercased() ?? "http"
            let host = hostHeader ?? fallbackURL?.host ?? "localhost"
            let normalizedTarget = rawTarget.hasPrefix("/") ? rawTarget : "/" + rawTarget
            url = "\(scheme)://\(host)\(normalizedTarget)"
        }
        guard resolvedTarget(from: url) != nil else { return nil }
        return ReplayRawRequest(method: method, url: url, headers: headers, body: body)
    }

    // MARK: - Raw HTTP response

    public static func rawResponseText(
        statusCode: Int,
        reason: String,
        headers: [HTTPHeader],
        body: String
    ) -> String {
        let resolvedReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        var lines: [String] = ["HTTP/1.1 \(statusCode) \(resolvedReason.isEmpty ? defaultReason(for: statusCode) : resolvedReason)"]
        lines.append(contentsOf: headers.map { "\($0.name): \($0.value)" })
        var text = lines.joined(separator: "\n")
        if !body.isEmpty {
            text += "\n\n" + body
        } else {
            text += "\n"
        }
        return text
    }

    public static func parseRawResponse(_ raw: String) -> ReplayRawResponse? {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        guard let first = lines.first, !first.trimmingCharacters(in: .whitespaces).isEmpty else {
            return nil
        }
        let tokens = first.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true).map(String.init)
        guard tokens.count >= 2, tokens[0].uppercased().hasPrefix("HTTP/"), let code = Int(tokens[1]) else {
            return nil
        }
        let reason = tokens.count >= 3 ? tokens[2] : defaultReason(for: code)
        var headers: [HTTPHeader] = []
        var index = 1
        while index < lines.count {
            let line = lines[index]
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                index += 1
                break
            }
            guard let colon = line.firstIndex(of: ":") else { return nil }
            let name = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { return nil }
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            headers.append(HTTPHeader(name: name, value: value))
            index += 1
        }
        let body = index < lines.count ? lines[index...].joined(separator: "\n") : ""
        return ReplayRawResponse(statusCode: code, reason: reason, headers: headers, body: body)
    }

    public static func defaultReason(for statusCode: Int) -> String {
        switch statusCode {
        case 200: "OK"
        case 201: "Created"
        case 202: "Accepted"
        case 204: "No Content"
        case 301: "Moved Permanently"
        case 302: "Found"
        case 304: "Not Modified"
        case 400: "Bad Request"
        case 401: "Unauthorized"
        case 403: "Forbidden"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        case 408: "Request Timeout"
        case 413: "Payload Too Large"
        case 429: "Too Many Requests"
        case 500: "Internal Server Error"
        case 502: "Bad Gateway"
        case 503: "Service Unavailable"
        case 504: "Gateway Timeout"
        default: "Status"
        }
    }

    // MARK: - Headers

    public static func headerText(from headers: [HTTPHeader]) -> String {
        headers.map { "\($0.name): \($0.value)" }.joined(separator: "\n")
    }

    public static func normalizeRequestHeaders(_ headers: [HTTPHeader], body: Data) -> [HTTPHeader] {
        let hadContentLength = headers.containsHeader(named: "Content-Length")
        var result = headers.filter { header in
            let name = header.name.lowercased()
            return name != "content-length" && name != "transfer-encoding"
        }
        if !body.isEmpty || hadContentLength {
            result.append(HTTPHeader(name: "Content-Length", value: String(body.count)))
        }
        return result
    }

    public static func replacingHeader(_ headers: [HTTPHeader], name: String, value: String?) -> [HTTPHeader] {
        var result = headers
        result.removeAll { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        if let value {
            result.append(HTTPHeader(name: name, value: value))
        }
        return result
    }

    public static func syncedHostHeader(
        _ headers: [HTTPHeader],
        oldURL: String,
        newURL: String
    ) -> [HTTPHeader] {
        guard let oldHost = resolvedTarget(from: oldURL)?.host,
              let newHost = resolvedTarget(from: newURL)?.host,
              oldHost.caseInsensitiveCompare(newHost) != .orderedSame else {
            return headers
        }
        guard let existing = headers.firstValue(named: "Host") else { return headers }
        let existingHost = existing.split(separator: ":").first.map(String.init) ?? existing
        guard existingHost.caseInsensitiveCompare(oldHost) == .orderedSame else { return headers }
        let newPort = resolvedTarget(from: newURL)?.port
        let newScheme = resolvedTarget(from: newURL)?.scheme.lowercased()
        let isDefault = (newScheme == "http" && newPort == 80) || (newScheme == "https" && newPort == 443)
        let value = (isDefault || newPort == nil) ? newHost : "\(newHost):\(newPort!)"
        return replacingHeader(headers, name: "Host", value: value)
    }

    // MARK: - Private

    private static func parsePairs(_ raw: String) -> [ReplayKeyValuePair] {
        raw.split(separator: "&", omittingEmptySubsequences: false).map { part in
            if let eq = part.firstIndex(of: "=") {
                return ReplayKeyValuePair(
                    key: String(part[..<eq]),
                    value: String(part[part.index(after: eq)...])
                )
            }
            return ReplayKeyValuePair(key: String(part), value: "")
        }
    }

    /// Characters that can stay literal inside a query / form key. `&`, `=`, `#`, a lone `%`,
    /// whitespace, control characters and non-ASCII characters are always escaped so an
    /// edited key never breaks the surrounding parameter list.
    private static let pairKeyAllowed = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~!$'()*+,;:@/?[]|"
    )

    /// Same idea for values: `=` and `&` are escaped, while `+`, brackets, `|`, etc. that can
    /// legitimately appear in legacy request bodies are kept exactly as the user typed them.
    private static let pairValueAllowed = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~!$'()*+,;:@/?[]|"
    )

    /// Serializes key/value pairs back into `a=1&b=2` form. Existing percent escapes (for
    /// example `%7B%22...` carried over from the original request) are preserved untouched
    /// so an unedited parameter round-trips byte for byte, while a newly typed value with
    /// `&`, spaces, non-ASCII characters or a lone `%` is safely encoded instead of
    /// corrupting the rest of the parameters sent to the server.
    private static func serializePairs(_ pairs: [ReplayKeyValuePair]) -> String {
        pairs.compactMap { pair -> String? in
            let key = sanitizeURLComponent(pair.key, allowed: pairKeyAllowed)
            guard !key.isEmpty else { return nil }
            guard !pair.value.isEmpty else { return key }
            let value = sanitizeURLComponent(pair.value, allowed: pairValueAllowed)
            return "\(key)=\(value)"
        }
        .joined(separator: "&")
    }
}
