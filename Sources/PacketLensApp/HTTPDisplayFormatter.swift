import Foundation
import PacketLensCore

struct KeyValuePair: Identifiable {
    let id = UUID()
    let key: String
    let value: String
}

enum HTTPDisplayFormatter {
    static func headerRows(_ headers: [HTTPHeader], masked: Bool) -> [KeyValuePair] {
        headers.map { header in
            KeyValuePair(
                key: header.name,
                value: masked ? SensitiveMasking.maskedValue(name: header.name, value: header.value) : header.value
            )
        }
    }

    static func queryRows(_ flow: CaptureFlow, masked: Bool) -> [KeyValuePair] {
        flow.queryParameters.map { item in
            KeyValuePair(
                key: item.name,
                value: masked ? SensitiveMasking.maskedQueryValue(name: item.name, value: item.value) : item.value
            )
        }
    }

    /// 解析表单请求体（`application/x-www-form-urlencoded` 或 `multipart/form-data`）为键值对。
    static func formRows(_ flow: CaptureFlow, masked: Bool) -> [KeyValuePair] {
        let contentType = flow.request.headers.firstValue(named: "Content-Type")
        guard let text = flow.request.body.decodedText(contentType: contentType), !text.isEmpty else { return [] }
        return formRows(text: text, contentType: contentType, masked: masked)
    }

    static func formRows(text: String, contentType: String?, masked: Bool) -> [KeyValuePair] {
        guard !text.isEmpty else { return [] }
        let fields = FormBodyParser.fields(text: text, contentType: contentType)
        return fields.map { field in
            let displayValue: String
            if field.isFile {
                let name = field.filename.map { " (\($0))" } ?? ""
                let size = field.byteCount > 0 ? " · \(field.byteCount) B" : ""
                displayValue = "[文件\(name)\(size)]"
            } else {
                displayValue = field.value
            }
            return KeyValuePair(
                key: field.name,
                value: masked ? SensitiveMasking.maskedQueryValue(name: field.name, value: displayValue) : displayValue
            )
        }
    }

    static func bodyDisplayText(body: HTTPBody, contentType: String?) -> String {
        guard !body.isEmpty else { return "" }
        if HTTPBodyClassifier.isDefinitelyBinary(contentType: contentType) {
            return hexDump(body.data)
        }
        guard let text = body.decodedText(contentType: contentType) else {
            return hexDump(body.data)
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let type = contentType?.lowercased() ?? ""

        if (type.contains("json") || trimmed.hasPrefix("{") || trimmed.hasPrefix("[")),
           let data = trimmed.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
           let prettyData = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
           let pretty = String(data: prettyData, encoding: .utf8) {
            return pretty
        }

        if type.contains("application/x-www-form-urlencoded") {
            return text.split(separator: "&").map { pair -> String in
                let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                let key = String(parts.first ?? "").removingPercentEncoding ?? String(parts.first ?? "")
                let value = parts.count > 1 ? (String(parts[1]).removingPercentEncoding ?? String(parts[1])) : ""
                return "\(key) = \(value)"
            }.joined(separator: "\n")
        }

        if type.contains("multipart/form-data"),
           let boundaryText = MultipartFormParser.formattedText(text: text, contentType: contentType) {
            return boundaryText
        }

        if type.contains("xml") {
            return trimmed.replacingOccurrences(of: "><", with: ">\n<")
        }

        return text
    }

    static func rawBodyText(from body: HTTPBody, contentType: String? = nil) -> String {
        if HTTPBodyClassifier.isDefinitelyBinary(contentType: contentType) {
            return hexDump(body.data)
        }
        if let text = body.decodedText(contentType: contentType) {
            return text
        }
        return hexDump(body.data)
    }

    static func rawRequestText(for flow: CaptureFlow, masked: Bool) -> String {
        let body = bodyDisplayText(
            body: flow.request.body,
            contentType: flow.request.headers.firstValue(named: "Content-Type")
        )
        return rawRequestText(for: flow, masked: masked, formattedBody: body)
    }

    static func rawRequestText(for flow: CaptureFlow, masked: Bool, formattedBody: String) -> String {
        let version = flow.protocolVersion ?? "HTTP/1.1"
        let rawPath = flow.path.isEmpty ? "/" : flow.path
        let path = flow.kind == .tunnel
            ? "\(flow.host):\(flow.port)"
            : (masked ? SensitiveMasking.maskedPath(rawPath) : rawPath)
        var lines = ["\(flow.method) \(path) \(version)"]
        let headers = headerRows(flow.request.headers, masked: masked)
        lines.append(contentsOf: headers.map { "\($0.key): \($0.value)" })
        return lines.joined(separator: "\r\n") + "\r\n\r\n" + formattedBody
    }

    static func rawResponseText(for flow: CaptureFlow, masked: Bool) -> String {
        guard let response = flow.response else {
            return flow.errorMessage ?? "等待响应…"
        }
        let contentType = response.headers.firstValue(named: "Content-Type")
        // 媒体/二进制响应在「复制原始响应」时只输出十六进制摘要，避免对大正文做 JSON/文本解析。
        let body = HTTPBodyClassifier.isDefinitelyBinary(contentType: contentType)
            ? hexDump(response.body.data, limit: 4_096)
            : bodyDisplayText(body: response.body, contentType: contentType)
        return rawResponseText(for: flow, masked: masked, formattedBody: body)
    }

    static func rawResponseText(for flow: CaptureFlow, masked: Bool, formattedBody: String) -> String {
        guard let response = flow.response else {
            return flow.errorMessage ?? "等待响应…"
        }
        let version = response.protocolVersion.isEmpty ? "HTTP/1.1" : response.protocolVersion
        let reason = statusReason(flow.statusCode)
        var lines = ["\(version) \(flow.statusCode ?? 0) \(reason)"]
        let headers = headerRows(response.headers, masked: masked)
        lines.append(contentsOf: headers.map { "\($0.key): \($0.value)" })
        return lines.joined(separator: "\r\n") + "\r\n\r\n" + formattedBody
    }

    private static let hexByteTable: [String] = (0..<256).map { String(format: "%02X", $0) }

    static func hexDump(_ data: Data, limit: Int = 2_048) -> String {
        guard !data.isEmpty, limit > 0 else { return "" }
        let count = min(data.count, limit)
        var lines: [String] = []
        lines.reserveCapacity((count + 15) / 16)
        data.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            var offset = 0
            while offset < count {
                let end = min(offset + 16, count)
                var hex = ""
                var ascii = ""
                hex.reserveCapacity(48)
                ascii.reserveCapacity(16)
                for index in offset..<end {
                    let byte = bytes[index]
                    hex += hexByteTable[Int(byte)]
                    if index < end - 1 { hex += " " }
                    ascii.append((32...126).contains(byte) ? Character(UnicodeScalar(byte)) : ".")
                }
                let offsetText = String(format: "%06X", UInt32(offset))
                lines.append("\(offsetText)  \(hex.padding(toLength: 47, withPad: " ", startingAt: 0))  \(ascii)")
                offset = end
            }
        }
        let suffix = data.count > count ? "\n\n… 仅显示前 \(count) 字节，共 \(data.count) 字节" : ""
        return lines.joined(separator: "\n") + suffix
    }

    static func statusReason(_ code: Int?) -> String {
        switch code {
        case 101: return "Switching Protocols"
        case 200: return "OK"
        case 201: return "Created"
        case 204: return "No Content"
        case 301: return "Moved Permanently"
        case 302: return "Found"
        case 304: return "Not Modified"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 408: return "Request Timeout"
        case 413: return "Payload Too Large"
        case 429: return "Too Many Requests"
        case 500: return "Internal Server Error"
        case 502: return "Bad Gateway"
        case 503: return "Service Unavailable"
        case 504: return "Gateway Timeout"
        default: return ""
        }
    }
}
