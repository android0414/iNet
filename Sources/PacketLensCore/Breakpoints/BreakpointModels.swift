import Foundation

public enum BreakpointPhase: String, Codable, Sendable {
    case request
    case response

    public var displayName: String {
        switch self {
        case .request: "Request"
        case .response: "Response"
        }
    }
}

public enum BreakpointAction: String, Sendable {
    case proceed = "continue"
    case execute
    case abort
}

public struct BreakpointRule: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var isEnabled: Bool
    public var method: String
    public var matchPattern: String
    public var matchType: MappingMatchType
    public var includeSubpaths: Bool
    public var breakOnRequest: Bool
    public var breakOnResponse: Bool

    public init(
        id: UUID = UUID(),
        name: String = "无题",
        isEnabled: Bool = true,
        method: String = "ANY",
        matchPattern: String = "",
        matchType: MappingMatchType = .wildcard,
        includeSubpaths: Bool = true,
        breakOnRequest: Bool = true,
        breakOnResponse: Bool = true
    ) {
        self.id = id
        self.name = name
        self.isEnabled = isEnabled
        self.method = method
        self.matchPattern = matchPattern
        self.matchType = matchType
        self.includeSubpaths = includeSubpaths
        self.breakOnRequest = breakOnRequest
        self.breakOnResponse = breakOnResponse
    }

    public static func newRule() -> BreakpointRule {
        BreakpointRule()
    }

    public var hasActivePhase: Bool {
        breakOnRequest || breakOnResponse
    }

    public var phaseSummary: String {
        switch (breakOnRequest, breakOnResponse) {
        case (true, true): "Request + Response"
        case (true, false): "Request"
        case (false, true): "Response"
        case (false, false): "未启用"
        }
    }
}

public struct BreakpointConfiguration: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var rules: [BreakpointRule]

    public init(isEnabled: Bool = false, rules: [BreakpointRule] = []) {
        self.isEnabled = isEnabled
        self.rules = rules
    }

    public static let empty = BreakpointConfiguration()
}

public enum BreakpointMatcher {
    public static func rule(
        forMethod method: String,
        target: ResolvedRequestTarget,
        configuration: BreakpointConfiguration
    ) -> BreakpointRule? {
        guard configuration.isEnabled else { return nil }
        let canonical = MappingEngine.canonicalTarget(for: target)
        let requestMethod = method.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        for rule in configuration.rules where rule.isEnabled && rule.hasActivePhase {
            let configured = rule.method.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let methodMatches = configured.isEmpty || configured == "ANY" || configured == requestMethod
            guard methodMatches else { continue }
            if MappingEngine.matches(
                pattern: rule.matchPattern,
                matchType: rule.matchType,
                includeSubpaths: rule.includeSubpaths,
                canonicalTarget: canonical
            ) {
                return rule
            }
            // URL 带有查询参数时，也允许用不带查询的路径规则命中。
            if let question = canonical.firstIndex(of: "?") {
                let pathOnly = String(canonical[..<question])
                if MappingEngine.matches(
                    pattern: rule.matchPattern,
                    matchType: rule.matchType,
                    includeSubpaths: rule.includeSubpaths,
                    canonicalTarget: pathOnly
                ) {
                    return rule
                }
            }
        }
        return nil
    }
}

public struct BreakpointRequestEdit: Equatable, Sendable {
    public var method: String
    public var url: String
    public var headers: [HTTPHeader]
    public var body: Data

    public init(method: String, url: String, headers: [HTTPHeader], body: Data) {
        self.method = method
        self.url = url
        self.headers = headers
        self.body = body
    }
}

public struct BreakpointResponseEdit: Equatable, Sendable {
    public var statusCode: Int
    public var reason: String
    public var headers: [HTTPHeader]
    public var body: Data

    public init(statusCode: Int, reason: String, headers: [HTTPHeader], body: Data) {
        self.statusCode = statusCode
        self.reason = reason
        self.headers = headers
        self.body = body
    }
}

public struct BreakpointRequestDecision: Equatable, Sendable {
    public let action: BreakpointAction
    public let edit: BreakpointRequestEdit?
    /// True when the pending item was withdrawn automatically because the client
    /// disconnected while the request was paused (for example a phone request timeout).
    public let clientDisconnected: Bool

    public init(
        action: BreakpointAction,
        edit: BreakpointRequestEdit? = nil,
        clientDisconnected: Bool = false
    ) {
        self.action = action
        self.edit = edit
        self.clientDisconnected = clientDisconnected
    }
}

public struct BreakpointResponseDecision: Equatable, Sendable {
    public let action: BreakpointAction
    public let edit: BreakpointResponseEdit?
    /// See `BreakpointRequestDecision.clientDisconnected`.
    public let clientDisconnected: Bool

    public init(
        action: BreakpointAction,
        edit: BreakpointResponseEdit? = nil,
        clientDisconnected: Bool = false
    ) {
        self.action = action
        self.edit = edit
        self.clientDisconnected = clientDisconnected
    }
}

public struct BreakpointRequestContext: Sendable {
    public let sequence: Int
    public let rule: BreakpointRule
    public let clientAddress: String?
    public let method: String
    public let url: String
    public let headers: [HTTPHeader]
    public let body: Data
    public let requestBytes: Int
    public let continueWillBreakResponse: Bool

    public init(
        sequence: Int,
        rule: BreakpointRule,
        clientAddress: String?,
        method: String,
        url: String,
        headers: [HTTPHeader],
        body: Data,
        requestBytes: Int,
        continueWillBreakResponse: Bool
    ) {
        self.sequence = sequence
        self.rule = rule
        self.clientAddress = clientAddress
        self.method = method
        self.url = url
        self.headers = headers
        self.body = body
        self.requestBytes = requestBytes
        self.continueWillBreakResponse = continueWillBreakResponse
    }
}

public struct BreakpointResponseContext: Sendable {
    public let sequence: Int
    public let rule: BreakpointRule
    public let clientAddress: String?
    public let method: String
    public let url: String
    public let requestHeaders: [HTTPHeader]
    public let requestBody: Data
    public let requestBytes: Int
    public let statusCode: Int
    public let reason: String
    public let headers: [HTTPHeader]
    public let body: Data
    public let responseBytes: Int

    public init(
        sequence: Int,
        rule: BreakpointRule,
        clientAddress: String?,
        method: String,
        url: String,
        requestHeaders: [HTTPHeader],
        requestBody: Data,
        requestBytes: Int,
        statusCode: Int,
        reason: String,
        headers: [HTTPHeader],
        body: Data,
        responseBytes: Int
    ) {
        self.sequence = sequence
        self.rule = rule
        self.clientAddress = clientAddress
        self.method = method
        self.url = url
        self.requestHeaders = requestHeaders
        self.requestBody = requestBody
        self.requestBytes = requestBytes
        self.statusCode = statusCode
        self.reason = reason
        self.headers = headers
        self.body = body
        self.responseBytes = responseBytes
    }
}

public struct BreakpointPendingItem: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let sequence: Int
    public let phase: BreakpointPhase
    public let ruleID: UUID
    public let ruleName: String
    public let createdAt: Date
    public let clientAddress: String?
    public let method: String
    public let url: String
    public let requestHeaders: [HTTPHeader]
    public let requestBody: Data
    public let requestBytes: Int
    public let responseStatusCode: Int?
    public let responseReason: String?
    public let responseHeaders: [HTTPHeader]
    public let responseBody: Data
    public let responseBytes: Int
    public let continueWillBreakResponse: Bool

    public init(
        id: UUID,
        sequence: Int,
        phase: BreakpointPhase,
        ruleID: UUID,
        ruleName: String,
        createdAt: Date,
        clientAddress: String?,
        method: String,
        url: String,
        requestHeaders: [HTTPHeader],
        requestBody: Data,
        requestBytes: Int,
        responseStatusCode: Int?,
        responseReason: String?,
        responseHeaders: [HTTPHeader],
        responseBody: Data,
        responseBytes: Int,
        continueWillBreakResponse: Bool
    ) {
        self.id = id
        self.sequence = sequence
        self.phase = phase
        self.ruleID = ruleID
        self.ruleName = ruleName
        self.createdAt = createdAt
        self.clientAddress = clientAddress
        self.method = method
        self.url = url
        self.requestHeaders = requestHeaders
        self.requestBody = requestBody
        self.requestBytes = requestBytes
        self.responseStatusCode = responseStatusCode
        self.responseReason = responseReason
        self.responseHeaders = responseHeaders
        self.responseBody = responseBody
        self.responseBytes = responseBytes
        self.continueWillBreakResponse = continueWillBreakResponse
    }
}

extension BreakpointPendingItem {
    /// Returns a copy reflecting the edits the user applied before resolving this breakpoint,
    /// so already-handled rows in the breakpoint window show what was actually sent.
    public func applyingEdits(
        requestEdit: BreakpointRequestEdit?,
        responseEdit: BreakpointResponseEdit?
    ) -> BreakpointPendingItem {
        var method = method
        var url = url
        var requestHeaders = requestHeaders
        var requestBody = requestBody
        if let requestEdit {
            method = requestEdit.method
            url = requestEdit.url
            requestHeaders = requestEdit.headers
            requestBody = requestEdit.body
        }
        var responseStatusCode = responseStatusCode
        var responseReason = responseReason
        var responseHeaders = responseHeaders
        var responseBody = responseBody
        if let responseEdit {
            responseStatusCode = responseEdit.statusCode
            responseReason = responseEdit.reason
            responseHeaders = responseEdit.headers
            responseBody = responseEdit.body
        }
        return BreakpointPendingItem(
            id: id,
            sequence: sequence,
            phase: phase,
            ruleID: ruleID,
            ruleName: ruleName,
            createdAt: createdAt,
            clientAddress: clientAddress,
            method: method,
            url: url,
            requestHeaders: requestHeaders,
            requestBody: requestBody,
            requestBytes: requestEdit == nil ? requestBytes : max(requestBytes, requestBody.count),
            responseStatusCode: responseStatusCode,
            responseReason: responseReason,
            responseHeaders: responseHeaders,
            responseBody: responseBody,
            responseBytes: responseEdit == nil ? responseBytes : max(responseBytes, responseBody.count),
            continueWillBreakResponse: continueWillBreakResponse
        )
    }
}
