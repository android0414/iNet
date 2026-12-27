import Foundation

public struct HTTPHeader: Codable, Hashable, Sendable {
    public let name: String
    public let value: String

    public init(name: String, value: String) {
        self.name = name
        self.value = value
    }
}

public extension Sequence where Element == HTTPHeader {
    func firstValue(named name: String) -> String? {
        first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value
    }

    func values(named name: String) -> [String] {
        filter { $0.name.caseInsensitiveCompare(name) == .orderedSame }.map(\.value)
    }

    func containsHeader(named name: String) -> Bool {
        firstValue(named: name) != nil
    }

    func asDictionary() -> [String: String] {
        var result: [String: String] = [:]
        for header in self {
            if let existing = result[header.name] {
                result[header.name] = existing + ", " + header.value
            } else {
                result[header.name] = header.value
            }
        }
        return result
    }
}

public struct HTTPBody: Codable, Hashable, Sendable {
    /// Captured bytes, limited by the configured preview budget.
    public let data: Data
    /// Actual payload size reported by Content-Length or decoded byte count.
    public let byteCount: Int
    public let isTruncated: Bool

    public init(data: Data, byteCount: Int? = nil, isTruncated: Bool = false) {
        self.data = data
        self.byteCount = byteCount ?? data.count
        self.isTruncated = isTruncated
    }

    public static func captured(from data: Data, byteCount: Int? = nil, limit: Int) -> HTTPBody {
        let safeLimit = max(0, limit)
        let actualCount = byteCount ?? data.count
        let captured = data.count > safeLimit ? Data(data.prefix(safeLimit)) : data
        return HTTPBody(
            data: captured,
            byteCount: actualCount,
            isTruncated: data.count > safeLimit || actualCount > captured.count
        )
    }

    public var isEmpty: Bool {
        byteCount == 0 && data.isEmpty
    }

    public var utf8Text: String? {
        guard !data.contains(0) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public var base64: String {
        data.base64EncodedString()
    }
}

public struct HTTPRequestSnapshot: Codable, Hashable, Sendable {
    public var protocolVersion: String
    public var headers: [HTTPHeader]
    public var body: HTTPBody

    public init(protocolVersion: String = "HTTP/1.1", headers: [HTTPHeader] = [], body: HTTPBody = HTTPBody(data: Data())) {
        self.protocolVersion = protocolVersion
        self.headers = headers
        self.body = body
    }
}

public struct HTTPResponseSnapshot: Codable, Hashable, Sendable {
    public var protocolVersion: String
    public var headers: [HTTPHeader]
    public var body: HTTPBody

    public init(protocolVersion: String = "HTTP/1.1", headers: [HTTPHeader] = [], body: HTTPBody = HTTPBody(data: Data())) {
        self.protocolVersion = protocolVersion
        self.headers = headers
        self.body = body
    }
}
