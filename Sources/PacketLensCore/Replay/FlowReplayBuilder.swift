import Foundation

public enum FlowReplayError: Error, LocalizedError {
    case unsupportedFlow
    case invalidURL(String)
    case truncatedBody

    public var errorDescription: String? {
        switch self {
        case .unsupportedFlow:
            return "该记录不支持重放"
        case .invalidURL(let value):
            return "无效的请求地址：\(value)"
        case .truncatedBody:
            return "请求正文已截断，无法完整重放"
        }
    }
}

public enum FlowReplayBuilder {
    private static let skippedHeaders: Set<String> = [
        "host", "content-length", "connection", "proxy-connection",
        "accept-encoding", "transfer-encoding", "keep-alive", "upgrade", "te"
    ]

    private static let curlSkippedHeaders: Set<String> = [
        "content-length", "proxy-connection", "transfer-encoding", "upgrade", "te"
    ]

    public static func urlRequest(for flow: CaptureFlow) throws -> URLRequest {
        guard flow.kind != .tunnel else {
            throw FlowReplayError.unsupportedFlow
        }
        let url = try safeURL(from: flow.url)
        guard !flow.request.body.isTruncated else {
            throw FlowReplayError.truncatedBody
        }

        var request = URLRequest(url: url)
        request.httpMethod = flow.method
        request.cachePolicy = .reloadIgnoringLocalCacheData
        for header in flow.request.headers where !skippedHeaders.contains(header.name.lowercased()) {
            request.setValue(header.value, forHTTPHeaderField: header.name)
        }
        if !flow.request.body.data.isEmpty {
            request.httpBody = flow.request.body.data
        }
        return request
    }

    public static func curlCommand(
        for flow: CaptureFlow,
        proxyURL: String? = nil
    ) -> String? {
        guard flow.kind != .tunnel, !flow.url.isEmpty else { return nil }

        var lines: [String] = []
        var notes: [String] = []
        lines.append("curl \(shellQuote(flow.url))")

        let method = flow.method
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        let resolvedMethod = method.isEmpty ? "GET" : method
        if resolvedMethod != "GET" || !flow.request.body.isEmpty {
            lines.append("-X \(resolvedMethod)")
        }

        for header in flow.request.headers where !curlSkippedHeaders.contains(header.name.lowercased()) {
            lines.append("-H \(shellQuote("\(header.name): \(header.value)"))")
        }

        let body = flow.request.body
        if !body.data.isEmpty {
            if let text = body.utf8Text, !text.isEmpty {
                lines.append("--data-raw \(shellQuote(text))")
            } else {
                notes.append("# 二进制请求体未包含在命令中")
            }
        }
        if body.isTruncated {
            notes.append("# 请求正文已截断，以上只包含已捕获部分")
        }

        if let proxyURL = proxyURL?.trimmingCharacters(in: .whitespacesAndNewlines),
           !proxyURL.isEmpty {
            lines.append("--proxy \(proxyURL)")
        }

        var command = lines.joined(separator: " \\\n")
        if !notes.isEmpty {
            command += "\n" + notes.joined(separator: "\n")
        }
        return command
    }

    public static func editableHeaders(for flow: CaptureFlow) -> String {
        flow.request.headers
            .filter { !skippedHeaders.contains($0.name.lowercased()) }
            .map { "\($0.name): \($0.value)" }
            .joined(separator: "\n")
    }

    public static func buildRequest(
        method: String,
        urlString: String,
        headers: [HTTPHeader],
        body: Data
    ) throws -> URLRequest {
        let url = try safeURL(from: urlString)
        var request = URLRequest(url: url)
        request.httpMethod = method.isEmpty ? "GET" : method
        request.cachePolicy = .reloadIgnoringLocalCacheData
        for header in headers where !skippedHeaders.contains(header.name.lowercased()) {
            request.setValue(header.value, forHTTPHeaderField: header.name)
        }
        // Host 允许用户显式覆盖（URLSession 会采用自定义 Host 头）。
        if let host = headers.firstValue(named: "Host"), !host.isEmpty {
            request.setValue(host, forHTTPHeaderField: "Host")
        }
        if !body.isEmpty {
            request.httpBody = body
        }
        return request
    }

    public static func buildRequest(
        method: String,
        urlString: String,
        headersText: String,
        bodyText: String
    ) throws -> URLRequest {
        let url = try safeURL(from: urlString)
        var request = URLRequest(url: url)
        request.httpMethod = method.isEmpty ? "GET" : method
        request.cachePolicy = .reloadIgnoringLocalCacheData
        for rawLine in headersText.split(whereSeparator: \.isNewline) {
            let line = String(rawLine).trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, let colon = line.firstIndex(of: ":") else { continue }
            let name = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, !skippedHeaders.contains(name.lowercased()) else { continue }
            request.setValue(value, forHTTPHeaderField: name)
        }
        if !bodyText.isEmpty {
            request.httpBody = Data(bodyText.utf8)
        }
        return request
    }

    /// Builds a `URL` from an arbitrary user-supplied string without letting Foundation
    /// double-encode percent escapes that are already part of the URL. Foundation's
    /// `URL(string:)` re-encodes every existing `%XX` (e.g. `%7B` → `%257B`) when the
    /// string also contains characters it considers invalid (`|`, a space, non-ASCII ...),
    /// which would corrupt the parameters sent to the server.
    public static func safeURL(from urlString: String) throws -> URL {
        guard let parsed = ComposeRequestCodec.parseAbsoluteURL(urlString) else {
            throw FlowReplayError.invalidURL(urlString)
        }
        let authority: String
        let defaultPort: UInt16 = parsed.scheme == "https" ? 443 : 80
        let displayHost = parsed.host.contains(":") && !parsed.host.hasPrefix("[")
            ? "[\(parsed.host)]"
            : parsed.host
        authority = parsed.port == defaultPort ? displayHost : "\(displayHost):\(parsed.port)"
        let queryPart = parsed.query.isEmpty ? "" : "?" + parsed.query
        let sanitized = "\(parsed.scheme)://\(authority)\(parsed.path)\(queryPart)"
        guard let url = URL(string: sanitized) else {
            throw FlowReplayError.invalidURL(urlString)
        }
        return url
    }

    private static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
