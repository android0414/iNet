import Foundation

/// 表单字段（urlencoded 与 multipart/form-data 通用）。
public struct FormField: Equatable, Sendable {
    public let name: String
    public let value: String
    public let isFile: Bool
    public let filename: String?
    public let contentType: String?
    public let byteCount: Int

    public init(name: String, value: String, isFile: Bool = false, filename: String? = nil, contentType: String? = nil, byteCount: Int = 0) {
        self.name = name
        self.value = value
        self.isFile = isFile
        self.filename = filename
        self.contentType = contentType
        self.byteCount = byteCount
    }
}

/// multipart/form-data 的一个分区。
public struct MultipartPart: Equatable, Sendable {
    public let name: String
    public let filename: String?
    public let contentType: String?
    public let headers: [HTTPHeader]
    public let value: String
    public let isBinary: Bool

    public init(name: String, filename: String? = nil, contentType: String? = nil, headers: [HTTPHeader], value: String, isBinary: Bool) {
        self.name = name
        self.filename = filename
        self.contentType = contentType
        self.headers = headers
        self.value = value
        self.isBinary = isBinary
    }
}

public enum FormBodyParser {
    /// 解析表单正文（urlencoded 或 multipart/form-data）为有序字段列表。
    public static func fields(text: String, contentType: String?) -> [FormField] {
        let type = (contentType ?? "").lowercased()
        if type.contains("multipart/form-data") || MultipartFormParser.looksMultipart(text: text, contentType: contentType) {
            return MultipartFormParser.parts(text: text, contentType: contentType).map { part in
                FormField(
                    name: part.name,
                    value: part.value,
                    isFile: part.filename != nil || part.isBinary,
                    filename: part.filename,
                    contentType: part.contentType,
                    byteCount: part.value.utf8.count
                )
            }
        }
        if type.contains("application/x-www-form-urlencoded") {
            return urlencodedFields(text: text)
        }
        return []
    }

    static func urlencodedFields(text: String) -> [FormField] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return trimmed.split(separator: "&", omittingEmptySubsequences: true).map { pair in
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let key = decodeFormComponent(String(parts.first ?? ""))
            let rawValue = parts.count > 1 ? String(parts[1]) : ""
            return FormField(name: key, value: decodeFormComponent(rawValue))
        }
    }

    static func decodeFormComponent(_ value: String) -> String {
        value.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? value
    }
}

public enum MultipartFormParser {
    /// 从 Content-Type 中提取 boundary（去掉引号）。
    public static func boundary(from contentType: String?) -> String? {
        guard let contentType, !contentType.isEmpty else { return nil }
        for component in contentType.split(separator: ";") {
            let piece = component.trimmingCharacters(in: .whitespaces)
            guard piece.lowercased().hasPrefix("boundary=") else { continue }
            var value = String(piece.dropFirst("boundary=".count))
            if value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2 {
                value = String(value.dropFirst().dropLast())
            }
            return value.isEmpty ? nil : value
        }
        return nil
    }

    public static func looksMultipart(text: String, contentType: String?) -> Bool {
        if (contentType ?? "").lowercased().contains("multipart/form-data") { return true }
        return text.hasPrefix("--")
    }

    public static func parts(text: String, contentType: String?) -> [MultipartPart] {
        guard let boundary = boundary(from: contentType) else { return [] }
        let delimiter = "--" + boundary
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        let components = normalized.components(separatedBy: delimiter)
        guard components.count > 1 else { return [] }
        var parts: [MultipartPart] = []
        for rawChunk in components.dropFirst() {
            var chunk = rawChunk
            if chunk.hasPrefix("--") { break }
            if chunk.hasPrefix("\n") { chunk.removeFirst() }
            if chunk.hasSuffix("\n") { chunk.removeLast() }
            guard !chunk.isEmpty else { continue }
            let headerBlock: String
            let bodyBlock: String
            if let range = chunk.range(of: "\n\n") {
                headerBlock = String(chunk[..<range.lowerBound])
                bodyBlock = String(chunk[range.upperBound...])
            } else {
                headerBlock = chunk
                bodyBlock = ""
            }
            var headers: [HTTPHeader] = []
            var dispositionName: String?
            var dispositionFilename: String?
            var partContentType: String?
            for line in headerBlock.split(separator: "\n", omittingEmptySubsequences: true) {
                let textLine = String(line)
                guard let colon = textLine.firstIndex(of: ":") else { continue }
                let name = textLine[..<colon].trimmingCharacters(in: .whitespaces)
                let value = textLine[textLine.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                headers.append(HTTPHeader(name: name, value: value))
                if name.lowercased() == "content-disposition" {
                    dispositionName = parameterValue(in: value, key: "name")
                    dispositionFilename = parameterValue(in: value, key: "filename")
                } else if name.lowercased() == "content-type" {
                    partContentType = value
                }
            }
            let isBinary = partContentType.map { type in
                let lower = type.lowercased()
                return !(lower.hasPrefix("text/") || lower.contains("json") || lower.contains("xml") || lower.contains("javascript") || lower.contains("x-www-form-urlencoded"))
            } ?? false
            parts.append(
                MultipartPart(
                    name: dispositionName ?? "",
                    filename: dispositionFilename,
                    contentType: partContentType,
                    headers: headers,
                    value: bodyBlock,
                    isBinary: isBinary
                )
            )
        }
        return parts
    }

    /// 按「标准分界线格式」格式化 multipart 正文，便于阅读。
    public static func formattedText(text: String, contentType: String?) -> String? {
        guard let boundary = boundary(from: contentType) else { return nil }
        let parts = parts(text: text, contentType: contentType)
        guard !parts.isEmpty else { return nil }
        let delimiter = "--" + boundary
        var blocks: [String] = []
        for part in parts {
            var lines: [String] = [delimiter]
            lines.append(contentsOf: part.headers.map { "\($0.name): \($0.value)" })
            lines.append("")
            if part.isBinary || part.filename != nil {
                let filename = part.filename.map { "filename=\"\($0)\" " } ?? ""
                lines.append("<\(filename)binary \(part.value.utf8.count) bytes>")
            } else {
                lines.append(part.value)
            }
            blocks.append(lines.joined(separator: "\n"))
        }
        blocks.append("\(delimiter)--")
        return blocks.joined(separator: "\n")
    }

    private static func parameterValue(in headerValue: String, key: String) -> String? {
        let lower = headerValue.lowercased()
        let pattern = "\(key)=\""
        guard let start = lower.range(of: pattern) else {
            let plain = "\(key)="
            guard let range = lower.range(of: plain) else { return nil }
            let rest = headerValue[range.upperBound...]
            let end = rest.firstIndex(of: ";") ?? rest.endIndex
            return String(rest[..<end]).trimmingCharacters(in: .whitespaces)
        }
        let remainder = headerValue[start.upperBound...]
        guard let end = remainder.firstIndex(of: "\"") else { return nil }
        return String(remainder[..<end])
    }
}
