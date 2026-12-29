import Foundation
import PacketLensCore

enum SensitiveMasking {
    private static let maskedHeaderNames: Set<String> = [
        "authorization", "proxy-authorization", "cookie", "set-cookie", "x-api-key"
    ]

    private static let sensitiveQueryTokens: [String] = [
        "token", "access_token", "session", "sessionid", "password", "passwd",
        "secret", "api_key", "apikey", "sign", "signature", "ticket", "auth"
    ]

    static func maskedValue(name: String, value: String) -> String {
        guard maskedHeaderNames.contains(name.lowercased()) else { return value }
        if name.caseInsensitiveCompare("Cookie") == .orderedSame || name.caseInsensitiveCompare("Set-Cookie") == .orderedSame {
            return value
                .split(separator: ";")
                .map { component -> String in
                    let parts = component.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                    guard let first = parts.first else { return String(component) }
                    let trimmed = first.trimmingCharacters(in: .whitespaces)
                    return "\(trimmed)=••••••"
                }
                .joined(separator: "; ")
        }
        if name.caseInsensitiveCompare("Authorization") == .orderedSame || name.caseInsensitiveCompare("Proxy-Authorization") == .orderedSame {
            let prefix = value.split(separator: " ", maxSplits: 1).first.map(String.init) ?? ""
            return prefix.isEmpty ? "••••••••" : "\(prefix) ••••••••"
        }
        return "••••••••"
    }

    static func maskedURL(_ urlString: String) -> String {
        // Do not let Foundation re-encode existing `%XX` escapes in the query (it does so
        // whenever the URL contains a raw `|`, space or non-ASCII character). Mask only the
        // sensitive parameter values while keeping every other parameter byte-for-byte.
        guard let parsed = ComposeRequestCodec.parseAbsoluteURL(urlString) else {
            return urlString
        }
        let pairs = ComposeRequestCodec.queryPairs(from: urlString).map { pair -> ReplayKeyValuePair in
            let lowerName = pair.key.lowercased()
            let isSensitive = sensitiveQueryTokens.contains { lowerName.contains($0.lowercased()) }
            return ReplayKeyValuePair(
                key: pair.key,
                value: isSensitive ? "••••" : pair.value
            )
        }
        let serialized = pairs.map { pair in
            pair.value.isEmpty ? pair.key : "\(pair.key)=\(pair.value)"
        }.joined(separator: "&")
        let queryPart = serialized.isEmpty ? "" : "?" + serialized
        let defaultPort: UInt16 = parsed.scheme == "https" ? 443 : 80
        let displayHost = parsed.host.contains(":") && !parsed.host.hasPrefix("[")
            ? "[\(parsed.host)]"
            : parsed.host
        let authority = parsed.port == defaultPort ? displayHost : "\(displayHost):\(parsed.port)"
        return "\(parsed.scheme)://\(authority)\(parsed.path)\(queryPart)"
            .replacingOccurrences(of: "%E2%80%A2", with: "•")
            .replacingOccurrences(of: "%e2%80%a2", with: "•")
    }

    static func maskedQueryValue(name: String, value: String) -> String {
        let lowerName = name.lowercased()
        let isSensitive = sensitiveQueryTokens.contains { lowerName.contains($0.lowercased()) }
        return isSensitive ? "••••" : value
    }

    static func maskedPath(_ path: String) -> String {
        let normalized = path.isEmpty ? "/" : (path.hasPrefix("/") ? path : "/" + path)
        let questionIndex = normalized.firstIndex(of: "?")
        let encodedPath = questionIndex.map { String(normalized[..<$0]) } ?? normalized
        let rawQuery = questionIndex.map { String(normalized[normalized.index(after: $0)...]) } ?? ""
        guard !rawQuery.isEmpty else { return encodedPath }
        let maskedQuery = rawQuery.split(separator: "&", omittingEmptySubsequences: false).map { part -> String in
            let pieces = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let name = String(pieces.first ?? "")
            guard pieces.count > 1 else { return name }
            let value = String(pieces[1])
            let decodedName = name.removingPercentEncoding ?? name
            return "\(name)=\(maskedQueryValue(name: decodedName, value: value))"
        }.joined(separator: "&")
        return (encodedPath + "?" + maskedQuery)
            .replacingOccurrences(of: "%E2%80%A2", with: "•")
            .replacingOccurrences(of: "%e2%80%a2", with: "•")
    }
}
