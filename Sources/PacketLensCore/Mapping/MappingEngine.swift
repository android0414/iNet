import Darwin
import Foundation

public enum MappingDecision: Equatable, Sendable {
    case none
    case local(MapLocalRule)
    case remote(MapRemoteRule)
}

public struct MappedRemoteTarget: Equatable, Sendable {
    public let target: ResolvedRequestTarget
    public let hostHeaderOverride: String?

    public init(target: ResolvedRequestTarget, hostHeaderOverride: String?) {
        self.target = target
        self.hostHeaderOverride = hostHeaderOverride
    }
}

public enum MappingEngine {
    public static let methods = ["ANY", "GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"]

    public static func decision(
        for requestHead: ParsedHTTPRequestHead,
        target: ResolvedRequestTarget,
        configuration: MappingConfiguration
    ) -> MappingDecision {
        let canonical = canonicalTarget(for: target)

        if configuration.mapLocalEnabled {
            for rule in configuration.localRules where rule.isEnabled {
                guard methodMatches(rule.method, requestMethod: requestHead.method) else { continue }
                if matches(
                    pattern: rule.matchPattern,
                    matchType: rule.matchType,
                    includeSubpaths: rule.includeSubpaths,
                    canonicalTarget: canonical
                ) {
                    return .local(rule)
                }
            }
        }

        if configuration.mapRemoteEnabled {
            for rule in configuration.remoteRules where rule.isEnabled {
                guard methodMatches(rule.method, requestMethod: requestHead.method) else { continue }
                if matches(
                    pattern: rule.matchPattern,
                    matchType: rule.matchType,
                    includeSubpaths: rule.includeSubpaths,
                    canonicalTarget: canonical
                ) {
                    return .remote(rule)
                }
            }
        }

        return .none
    }

    public static func canonicalTarget(for target: ResolvedRequestTarget) -> String {
        let scheme = target.scheme.lowercased()
        let defaultPort: UInt16?
        switch scheme {
        case "https", "wss": defaultPort = 443
        case "http", "ws": defaultPort = 80
        default: defaultPort = nil
        }
        let host = target.host.lowercased()
        let displayHost = host.contains(":") && !host.hasPrefix("[")
            ? "[\(host)]"
            : host
        let authority = defaultPort == target.port ? displayHost : "\(displayHost):\(target.port)"
        let path = target.originFormPath.isEmpty ? "/" : target.originFormPath
        return authority + (path.hasPrefix("/") ? path : "/" + path)
    }

    public static func matches(
        pattern rawPattern: String,
        matchType: MappingMatchType,
        includeSubpaths: Bool,
        canonicalTarget: String
    ) -> Bool {
        guard let pattern = normalizePattern(rawPattern), !pattern.isEmpty else {
            return false
        }

        let slashIndex = canonicalTarget.firstIndex(of: "/")
        let authority = slashIndex.map { String(canonicalTarget[..<$0]) } ?? canonicalTarget
        let hasPath = pattern.contains("/")

        if !hasPath {
            if matchesSingle(pattern: pattern, value: authority, matchType: matchType) {
                return true
            }
            if !pattern.contains(":") {
                return matchesSingle(pattern: pattern, value: hostOnly(from: authority), matchType: matchType)
            }
            return false
        }

        if !includeSubpaths {
            return matchesSingle(pattern: pattern, value: canonicalTarget, matchType: matchType)
        }

        if matchesSingle(pattern: pattern, value: canonicalTarget, matchType: matchType) {
            return true
        }

        let prefixBase = pattern.hasSuffix("/") ? String(pattern.dropLast()) : pattern
        switch matchType {
        case .exact:
            if canonicalTarget.hasPrefix(prefixBase + "/") {
                return true
            }
            return prefixBase.contains("/") && canonicalTarget.hasPrefix(prefixBase + "?")
        case .wildcard:
            if wildcardMatch(prefixBase + "/*", canonicalTarget) {
                return true
            }
            return prefixBase.contains("/") && wildcardMatch(prefixBase + "?*", canonicalTarget)
        }
    }

    public static func applyRemote(
        _ rule: MapRemoteRule,
        to original: ResolvedRequestTarget,
        originalHostHeader: String?
    ) -> MappedRemoteTarget {
        let originalScheme = original.scheme.lowercased()
        let scheme = nonEmpty(rule.scheme)?.lowercased() ?? originalScheme
        let host = nonEmpty(rule.host) ?? original.host
        let port = rule.port ?? original.port

        let pathAndQuery = original.originFormPath.isEmpty ? "/" : original.originFormPath
        let parts = pathAndQuery.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let originalPath = String(parts.first ?? "/")
        let originalQuery = parts.count > 1 ? String(parts[1]) : nil

        var path = nonEmpty(rule.path) ?? originalPath
        if !path.hasPrefix("/") {
            path = "/" + path
        }
        let query = nonEmpty(rule.query).map { value in
            value.hasPrefix("?") ? String(value.dropFirst()) : value
        } ?? originalQuery
        let originFormPath = path + (query.map { "?" + $0 } ?? "")

        let mappedTarget = ResolvedRequestTarget(
            scheme: scheme,
            host: host,
            port: port,
            originFormPath: originFormPath
        )

        let hostValue: String
        if rule.preserveHostHeader {
            hostValue = nonEmpty(originalHostHeader) ?? HTTPMessageParser.hostHeaderValue(for: original)
        } else {
            hostValue = HTTPMessageParser.hostHeaderValue(for: mappedTarget)
        }
        return MappedRemoteTarget(target: mappedTarget, hostHeaderOverride: hostValue)
    }

    private static func methodMatches(_ ruleMethod: String, requestMethod: String) -> Bool {
        let configured = ruleMethod.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return configured.isEmpty || configured == "ANY" || configured == requestMethod.uppercased()
    }

    private static func normalizePattern(_ raw: String) -> String? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if let range = value.range(of: "://") {
            value = String(value[range.upperBound...])
        }
        while value.hasPrefix("//") {
            value.removeFirst(2)
        }
        guard !value.isEmpty else { return nil }

        if let slash = value.firstIndex(of: "/") {
            let authority = value[..<slash].lowercased()
            let path = value[slash...]
            return authority + path
        }
        return value.lowercased()
    }

    private static func matchesSingle(
        pattern: String,
        value: String,
        matchType: MappingMatchType
    ) -> Bool {
        switch matchType {
        case .exact:
            return value == pattern
        case .wildcard:
            return wildcardMatch(pattern, value)
        }
    }

    private static func hostOnly(from authority: String) -> String {
        if authority.hasPrefix("["), let closing = authority.firstIndex(of: "]") {
            return String(authority[...closing])
        }
        guard let colon = authority.lastIndex(of: ":"),
              authority[authority.startIndex..<colon].filter({ $0 == ":" }).isEmpty else {
            return authority
        }
        return String(authority[..<colon])
    }

    private static func wildcardMatch(_ pattern: String, _ value: String) -> Bool {
        pattern.withCString { patternPointer in
            value.withCString { valuePointer in
                fnmatch(patternPointer, valuePointer, 0) == 0
            }
        }
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
