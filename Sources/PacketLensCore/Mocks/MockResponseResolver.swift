import Foundation

public struct MockRuntimeResponse: Sendable {
    public let statusCode: Int
    public let reason: String
    public let headers: [HTTPHeader]
    public let body: Data

    public init(statusCode: Int, reason: String, headers: [HTTPHeader], body: Data) {
        self.statusCode = statusCode
        self.reason = reason
        self.headers = headers
        self.body = body
    }
}

public enum MockResponseResolver {
    public static func resolve(_ resolution: MockResolution) -> MockRuntimeResponse {
        let responseCase = resolution.responseCase
        let body = responseCase.bodyData
        let statusCode = (100...599).contains(responseCase.statusCode) ? responseCase.statusCode : 200
        let resolvedReason = responseCase.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? HTTPURLResponse.localizedString(forStatusCode: statusCode)
            : headerSafe(responseCase.reason)

        var headers: [HTTPHeader] = []
        for header in responseCase.headers {
            let name = header.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard isValidHeaderName(name) else { continue }
            let lowercased = name.lowercased()
            guard ![
                "content-length",
                "connection",
                "keep-alive",
                "proxy-connection",
                "transfer-encoding",
                "x-packetlens-mock",
                "x-packetlens-mock-case",
                "x-packetlens-mock-mode",
                "x-packetlens-mock-scenario"
            ].contains(lowercased) else { continue }
            headers.append(HTTPHeader(name: name, value: headerSafe(header.value)))
        }

        if !headers.containsHeader(named: "Content-Type"), !responseCase.contentType.isEmpty {
            headers.append(HTTPHeader(name: "Content-Type", value: headerSafe(responseCase.contentType)))
        }
        headers.append(HTTPHeader(name: "Content-Length", value: String(body.count)))
        headers.append(HTTPHeader(name: "X-PacketLens-Mock", value: headerSafe(resolution.endpoint.name)))
        headers.append(HTTPHeader(name: "X-PacketLens-Mock-Case", value: responseCase.id.uuidString))
        headers.append(HTTPHeader(name: "X-PacketLens-Mock-Mode", value: resolution.reason.rawValue))
        if let scenario = resolution.scenario {
            headers.append(HTTPHeader(name: "X-PacketLens-Mock-Scenario", value: headerSafe(scenario.name)))
        }

        return MockRuntimeResponse(
            statusCode: statusCode,
            reason: resolvedReason,
            headers: headers,
            body: body
        )
    }

    private static func headerSafe(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
    }

    private static func isValidHeaderName(_ name: String) -> Bool {
        guard !name.isEmpty else { return false }
        let allowed = CharacterSet(charactersIn: "!#$%&'*+-.^_`|~0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz")
        return name.unicodeScalars.allSatisfy { allowed.contains($0) }
    }
}
