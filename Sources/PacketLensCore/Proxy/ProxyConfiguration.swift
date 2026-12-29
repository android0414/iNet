import Darwin
import Foundation

public struct ProxyConfiguration: Codable, Equatable, Sendable {
    public var host: String
    public var port: UInt16
    public var connectTimeout: TimeInterval
    public var upstreamTimeout: TimeInterval
    public var tunnelIdleTimeout: TimeInterval
    public var captureBodyLimit: Int
    public var maxHeaderBytes: Int
    public var maxRequestBodyBytes: Int
    public var maxFlows: Int
    public var mitmEnabled: Bool
    public var mitmBypassHosts: [String]
    public var keepAliveTimeout: TimeInterval
    public var allowLANConnections: Bool
    /// Number of times the proxy retries an upstream connection / request after a failed
    /// attempt. `0` (default) means no internal retry: failures are reported as-is.
    public var upstreamRetryCount: Int

    public init(
        host: String = "127.0.0.1",
        port: UInt16 = 9090,
        connectTimeout: TimeInterval = 8,
        upstreamTimeout: TimeInterval = 30,
        tunnelIdleTimeout: TimeInterval = 300,
        captureBodyLimit: Int = 512 * 1024,
        maxHeaderBytes: Int = 64 * 1024,
        maxRequestBodyBytes: Int = 16 * 1024 * 1024,
        maxFlows: Int = 5_000,
        mitmEnabled: Bool = true,
        mitmBypassHosts: [String] = [],
        keepAliveTimeout: TimeInterval = 60,
        allowLANConnections: Bool = true,
        upstreamRetryCount: Int = 0
    ) {
        self.host = host
        self.port = port
        self.connectTimeout = connectTimeout
        self.upstreamTimeout = upstreamTimeout
        self.tunnelIdleTimeout = tunnelIdleTimeout
        self.captureBodyLimit = captureBodyLimit
        self.maxHeaderBytes = maxHeaderBytes
        self.maxRequestBodyBytes = maxRequestBodyBytes
        self.maxFlows = maxFlows
        self.mitmEnabled = mitmEnabled
        self.mitmBypassHosts = mitmBypassHosts
        self.keepAliveTimeout = keepAliveTimeout
        self.allowLANConnections = allowLANConnections
        self.upstreamRetryCount = max(0, upstreamRetryCount)
    }

    private enum CodingKeys: String, CodingKey {
        case host
        case port
        case connectTimeout
        case upstreamTimeout
        case tunnelIdleTimeout
        case captureBodyLimit
        case maxHeaderBytes
        case maxRequestBodyBytes
        case maxFlows
        case mitmEnabled
        case mitmBypassHosts
        case keepAliveTimeout
        case allowLANConnections
        case upstreamRetryCount
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        host = try container.decodeIfPresent(String.self, forKey: .host) ?? "127.0.0.1"
        port = try container.decodeIfPresent(UInt16.self, forKey: .port) ?? 9090
        connectTimeout = try container.decodeIfPresent(TimeInterval.self, forKey: .connectTimeout) ?? 8
        upstreamTimeout = try container.decodeIfPresent(TimeInterval.self, forKey: .upstreamTimeout) ?? 30
        tunnelIdleTimeout = try container.decodeIfPresent(TimeInterval.self, forKey: .tunnelIdleTimeout) ?? 300
        captureBodyLimit = try container.decodeIfPresent(Int.self, forKey: .captureBodyLimit) ?? 512 * 1024
        maxHeaderBytes = try container.decodeIfPresent(Int.self, forKey: .maxHeaderBytes) ?? 64 * 1024
        maxRequestBodyBytes = try container.decodeIfPresent(Int.self, forKey: .maxRequestBodyBytes) ?? 16 * 1024 * 1024
        maxFlows = try container.decodeIfPresent(Int.self, forKey: .maxFlows) ?? 5_000
        mitmEnabled = try container.decodeIfPresent(Bool.self, forKey: .mitmEnabled) ?? true
        mitmBypassHosts = try container.decodeIfPresent([String].self, forKey: .mitmBypassHosts) ?? []
        keepAliveTimeout = try container.decodeIfPresent(TimeInterval.self, forKey: .keepAliveTimeout) ?? 60
        allowLANConnections = try container.decodeIfPresent(Bool.self, forKey: .allowLANConnections) ?? true
        upstreamRetryCount = max(0, try container.decodeIfPresent(Int.self, forKey: .upstreamRetryCount) ?? 0)
    }

    /// Address used by the listening socket. LAN mode binds all IPv4 interfaces.
    public var listenHost: String {
        if allowLANConnections {
            return "0.0.0.0"
        }
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.lowercased() == "localhost" {
            return "127.0.0.1"
        }
        return trimmed
    }

    /// Address local Mac clients should use. Wildcard bind addresses map back to loopback.
    public var localProxyHost: String {
        let value = listenHost
        if value == "0.0.0.0" || value == "::" {
            return "127.0.0.1"
        }
        return value
    }

    public func withPort(_ port: UInt16) -> ProxyConfiguration {
        var copy = self
        copy.port = port
        return copy
    }

    public func shouldInterceptHTTPS(host: String) -> Bool {
        guard mitmEnabled else { return false }
        let normalizedHost = Self.normalizeHost(host)
        guard !normalizedHost.isEmpty else { return false }
        for rawPattern in mitmBypassHosts {
            let pattern = rawPattern.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !pattern.isEmpty, !pattern.hasPrefix("#") else { continue }
            if pattern.hasPrefix("*.") {
                let suffix = String(pattern.dropFirst())
                if normalizedHost.hasSuffix(suffix), normalizedHost.count > suffix.count {
                    return false
                }
            } else if pattern.contains("*") || pattern.contains("?") {
                let matched = pattern.withCString { patternPointer in
                    normalizedHost.withCString { hostPointer in
                        fnmatch(patternPointer, hostPointer, 0) == 0
                    }
                }
                if matched { return false }
            } else if normalizedHost == pattern {
                return false
            }
        }
        return true
    }

    private static func normalizeHost(_ host: String) -> String {
        var value = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasPrefix("["), value.hasSuffix("]"), value.count > 2 {
            value = String(value.dropFirst().dropLast())
        }
        while value.hasSuffix("."), value.count > 1 {
            value.removeLast()
        }
        return value
    }
}
