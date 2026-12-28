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

    /// 若正文超过 `limit`，裁剪为更小的预览副本（保留真实总字节数并标记截断）。
    /// 用于内存预算触发时的正文收缩；未超过时返回 nil，调用方无需替换。
    public func shrunk(to limit: Int) -> HTTPBody? {
        let safeLimit = max(0, limit)
        guard data.count > safeLimit else { return nil }
        return HTTPBody(
            data: Data(data.prefix(safeLimit)),
            byteCount: max(byteCount, data.count),
            isTruncated: true
        )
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

    /// 按 Content-Type 走更快、更有针对性的文本解码：
    /// - 明确是媒体/二进制类型时直接返回 nil，不再扫描 512 KB 起的原始字节；
    /// - 明确是文本类型时跳过整段 NUL 扫描，直接尝试 UTF-8 解码。
    public func decodedText(contentType: String?) -> String? {
        if HTTPBodyClassifier.isDefinitelyBinary(contentType: contentType) {
            return nil
        }
        if HTTPBodyClassifier.isDefinitelyText(contentType: contentType) {
            if HTTPBodyClassifier.containsNULByte(in: data) { return nil }
            return String(data: data, encoding: .utf8)
        }
        guard !HTTPBodyClassifier.containsNULByte(in: data) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public var base64: String {
        data.base64EncodedString()
    }
}

/// 依据 Content-Type 与字节特征判断正文类型，避免对视频、图片等二进制大正文做文本/JSON 解析。
public enum HTTPBodyClassifier {
    public static func mediaKind(contentType: String?) -> String? {
        let type = (contentType ?? "").lowercased()
        guard let main = type.split(separator: ";").first.map(String.init) else { return nil }
        if main.hasPrefix("video/") { return "视频" }
        if main.hasPrefix("audio/") { return "音频" }
        if main.hasPrefix("image/") {
            if main == "image/svg+xml" { return nil }
            return "图片"
        }
        if main.hasPrefix("font/") { return "字体" }
        if ["application/pdf", "application/zip", "application/gzip", "application/x-gzip",
            "application/x-tar", "application/x-rar-compressed", "application/vnd.rar",
            "application/octet-stream", "application/x-protobuf", "application/protobuf",
            "application/wasm", "application/vnd.apple.mpegurl"].contains(main) {
            return "二进制"
        }
        return nil
    }

    public static func isDefinitelyBinary(contentType: String?) -> Bool {
        mediaKind(contentType: contentType) != nil
    }

    public static func isDefinitelyText(contentType: String?) -> Bool {
        let type = (contentType ?? "").lowercased()
        guard let main = type.split(separator: ";").first.map(String.init) else { return false }
        if main.hasPrefix("text/") { return true }
        if main.contains("json") || main.contains("xml") || main.contains("javascript")
            || main.contains("ecmascript") || main.contains("x-www-form-urlencoded")
            || main.contains("multipart/form-data") || main.contains("graphql")
            || main.contains("x-yaml") || main.contains("yaml") {
            return true
        }
        return false
    }

    public static func containsNULByte(in data: Data) -> Bool {
        data.withUnsafeBytes { raw in
            raw.contains(0)
        }
    }

    /// 结合 Content-Type 与正文头部字节判断是否应按二进制处理。
    public static func looksBinary(body: HTTPBody, contentType: String?) -> Bool {
        if isDefinitelyBinary(contentType: contentType) { return true }
        if body.isEmpty { return false }
        if isDefinitelyText(contentType: contentType) { return false }
        let head = body.data.prefix(512)
        if HTTPBodyClassifier.containsNULByte(in: Data(head)) { return true }
        if String(data: Data(head), encoding: .utf8) == nil { return true }
        return false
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
