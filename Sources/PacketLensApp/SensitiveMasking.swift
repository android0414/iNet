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
        guard var components = URLComponents(string: urlString), let items = components.queryItems else {
            return urlString
        }
        components.queryItems = items.map { item in
            let lowerName = item.name.lowercased()
            let isSensitive = sensitiveQueryTokens.contains { lowerName.contains($0.lowercased()) }
            return URLQueryItem(name: item.name, value: isSensitive ? "••••" : item.value)
        }
        let masked = components.string ?? urlString
        return masked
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
        guard var components = URLComponents(string: "http://placeholder" + normalized) else {
            return path
        }
        if let items = components.queryItems {
            components.queryItems = items.map { item in
                URLQueryItem(name: item.name, value: maskedQueryValue(name: item.name, value: item.value ?? ""))
            }
        }
        let encodedPath = components.percentEncodedPath.isEmpty ? "/" : components.percentEncodedPath
        let query = components.percentEncodedQuery.map { "?" + $0 } ?? ""
        return (encodedPath + query)
            .replacingOccurrences(of: "%E2%80%A2", with: "•")
            .replacingOccurrences(of: "%e2%80%a2", with: "•")
    }
}
