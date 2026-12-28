import CoreFoundation
import Foundation

public struct StructuredPayloadMember: Equatable, Sendable {
    public let key: String
    public let value: StructuredPayloadValue

    public init(key: String, value: StructuredPayloadValue) {
        self.key = key
        self.value = value
    }
}

public indirect enum StructuredPayloadValue: Equatable, Sendable {
    case object([StructuredPayloadMember])
    case array([StructuredPayloadValue])
    case string(String)
    case number(String)
    case bool(Bool)
    case null

    public var summary: String {
        switch self {
        case .object(let members): "Object(\(members.count) items)"
        case .array(let items): "Array(\(items.count) items)"
        case .string(let value): value
        case .number(let value): value
        case .bool(let value): value ? "true" : "false"
        case .null: "null"
        }
    }

    public var copyValueText: String {
        switch self {
        case .object, .array:
            return jsonText
        case .string(let value):
            return value
        case .number(let value):
            return value
        case .bool(let value):
            return value ? "true" : "false"
        case .null:
            return "null"
        }
    }

    public var jsonText: String {
        jsonFragment(indent: 0)
    }

    private func jsonFragment(indent: Int) -> String {
        let pad = String(repeating: "  ", count: indent)
        let childPad = String(repeating: "  ", count: indent + 1)
        switch self {
        case .object(let members):
            guard !members.isEmpty else { return "{}" }
            let lines = members.map { member in
                "\(childPad)\(Self.jsonQuoted(member.key)): \(member.value.jsonFragment(indent: indent + 1))"
            }
            return "{\n\(lines.joined(separator: ",\n"))\n\(pad)}"
        case .array(let items):
            guard !items.isEmpty else { return "[]" }
            let lines = items.map { item in
                "\(childPad)\(item.jsonFragment(indent: indent + 1))"
            }
            return "[\n\(lines.joined(separator: ",\n"))\n\(pad)]"
        case .string(let value):
            return Self.jsonQuoted(value)
        case .number(let value):
            return value
        case .bool(let value):
            return value ? "true" : "false"
        case .null:
            return "null"
        }
    }

    private static func jsonQuoted(_ value: String) -> String {
        var result = "\""
        for scalar in value.unicodeScalars {
            switch scalar.value {
            case 0x22: result += "\\\""
            case 0x5C: result += "\\\\"
            case 0x08: result += "\\b"
            case 0x0C: result += "\\f"
            case 0x0A: result += "\\n"
            case 0x0D: result += "\\r"
            case 0x09: result += "\\t"
            case 0x00...0x1F: result += String(format: "\\u%04x", scalar.value)
            default: result.unicodeScalars.append(scalar)
            }
        }
        result += "\""
        return result
    }
}

public enum StructuredPayloadParser {
    public static func parse(body: HTTPBody, contentType: String?) -> StructuredPayloadValue? {
        if HTTPBodyClassifier.isDefinitelyBinary(contentType: contentType) { return nil }
        guard let text = body.decodedText(contentType: contentType) else { return nil }
        return parse(text: text, contentType: contentType)
    }

    public static func parse(text: String, contentType: String?) -> StructuredPayloadValue? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let type = (contentType ?? "").lowercased()

        if type.contains("json") || trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            guard let data = trimmed.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
                return nil
            }
            return makeValue(from: object)
        }

        if type.contains("application/x-www-form-urlencoded") || type.contains("multipart/form-data") {
            let fields = FormBodyParser.fields(text: trimmed, contentType: contentType)
            let members = fields.map { field -> StructuredPayloadMember in
                let displayValue: String
                if field.isFile {
                    let name = field.filename.map { " (\($0))" } ?? ""
                    let size = field.byteCount > 0 ? " · \(field.byteCount) B" : ""
                    displayValue = "[文件\(name)\(size)]"
                } else {
                    displayValue = field.value
                }
                return StructuredPayloadMember(key: field.name, value: .string(displayValue))
            }
            return members.isEmpty ? nil : .object(members)
        }

        return nil
    }

    public static func filter(_ value: StructuredPayloadValue, query: String) -> StructuredPayloadValue? {
        let normalized = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return value }
        return filterValue(value, query: normalized)
    }

    private static func filterValue(_ value: StructuredPayloadValue, query: String) -> StructuredPayloadValue? {
        switch value {
        case .object(let members):
            var matched: [StructuredPayloadMember] = []
            for member in members {
                if member.key.lowercased().contains(query) {
                    matched.append(member)
                } else if let filtered = filterValue(member.value, query: query) {
                    matched.append(StructuredPayloadMember(key: member.key, value: filtered))
                }
            }
            return matched.isEmpty ? nil : .object(matched)
        case .array(let items):
            let matched = items.compactMap { filterValue($0, query: query) }
            return matched.isEmpty ? nil : .array(matched)
        case .string(let text):
            return text.lowercased().contains(query) ? value : nil
        case .number(let text):
            return text.lowercased().contains(query) ? value : nil
        case .bool(let flag):
            let text = flag ? "true" : "false"
            return text.contains(query) ? value : nil
        case .null:
            return "null".contains(query) ? value : nil
        }
    }

    private static func makeValue(from any: Any) -> StructuredPayloadValue {
        if let dictionary = any as? [String: Any] {
            let members = dictionary.keys
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                .map { key in
                    StructuredPayloadMember(key: key, value: makeValue(from: dictionary[key] as Any))
                }
            return .object(members)
        }
        if let array = any as? [Any] {
            return .array(array.map { makeValue(from: $0) })
        }
        if let string = any as? String {
            return .string(string)
        }
        if let number = any as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return .bool(number.boolValue)
            }
            return .number(number.stringValue)
        }
        if any is NSNull {
            return .null
        }
        return .string(String(describing: any))
    }

    private static func decodeFormComponent(_ value: String) -> String {
        value.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? value
    }
}
