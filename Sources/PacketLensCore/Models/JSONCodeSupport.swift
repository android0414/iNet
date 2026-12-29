import Foundation

public struct JSONCodeFoldRange: Equatable, Sendable {
    public let startLine: Int
    public let endLine: Int
    public let nestingLevel: Int

    public init(startLine: Int, endLine: Int, nestingLevel: Int) {
        self.startLine = startLine
        self.endLine = endLine
        self.nestingLevel = nestingLevel
    }

    public var hiddenLineCount: Int {
        max(0, endLine - startLine)
    }
}

public struct JSONCodeAnalysis: Equatable, Sendable {
    public let foldRanges: [JSONCodeFoldRange]
    public let ancestorFoldsByLine: [Int: [Int]]

    public init(
        foldRanges: [JSONCodeFoldRange],
        ancestorFoldsByLine: [Int: [Int]]
    ) {
        self.foldRanges = foldRanges
        self.ancestorFoldsByLine = ancestorFoldsByLine
    }

    public var foldEnds: [Int: Int] {
        Dictionary(uniqueKeysWithValues: foldRanges.map { ($0.startLine, $0.endLine) })
    }

    public var foldLevelsByStart: [Int: Int] {
        Dictionary(uniqueKeysWithValues: foldRanges.map { ($0.startLine, $0.nestingLevel) })
    }

    /// Folds containers at and below the requested one-based JSON nesting level.
    public func defaultCollapsedStarts(minimumLevel: Int = 3) -> Set<Int> {
        guard minimumLevel > 0 else { return [] }
        return Set(
            foldRanges
                .filter { $0.nestingLevel >= minimumLevel }
                .map(\.startLine)
        )
    }

    public func ancestorFolds(forLine lineIndex: Int) -> [Int] {
        ancestorFoldsByLine[lineIndex] ?? []
    }
}

public enum JSONCodeAnalyzer {
    private struct OpenToken {
        let character: Character
        let line: Int
        let nestingLevel: Int
    }

    public static func analyze(_ source: String) -> JSONCodeAnalysis {
        analyze(lines: source.components(separatedBy: "\n"))
    }

    public static func analyze(lines: [String]) -> JSONCodeAnalysis {
        var stack: [OpenToken] = []
        var foldEnds: [Int: Int] = [:]
        var foldLevels: [Int: Int] = [:]
        var ancestorFoldsByLine: [Int: [Int]] = [:]
        var inString = false
        var escaped = false

        for (lineIndex, lineText) in lines.enumerated() {
            ancestorFoldsByLine[lineIndex] = stack.map(\.line)

            for character in lineText {
                if inString {
                    if escaped {
                        escaped = false
                    } else if character == "\\" {
                        escaped = true
                    } else if character == "\"" {
                        inString = false
                    }
                    continue
                }

                switch character {
                case "\"":
                    inString = true
                case "{", "[":
                    let level = stack.count + 1
                    foldLevels[lineIndex] = min(foldLevels[lineIndex] ?? level, level)
                    stack.append(OpenToken(character: character, line: lineIndex, nestingLevel: level))
                case "}", "]":
                    guard let matchIndex = stack.lastIndex(where: { token in
                        (token.character == "{" && character == "}") || (token.character == "[" && character == "]")
                    }) else {
                        continue
                    }
                    let open = stack[matchIndex]
                    if matchIndex < stack.count - 1 {
                        stack.removeSubrange((matchIndex + 1)..<stack.count)
                    }
                    stack.remove(at: matchIndex)
                    guard lineIndex > open.line else { continue }
                    foldEnds[open.line] = max(foldEnds[open.line] ?? open.line, lineIndex)
                    foldLevels[open.line] = min(foldLevels[open.line] ?? open.nestingLevel, open.nestingLevel)
                default:
                    break
                }
            }
        }

        let foldRanges = foldEnds.map { startLine, endLine in
            JSONCodeFoldRange(
                startLine: startLine,
                endLine: endLine,
                nestingLevel: foldLevels[startLine] ?? 1
            )
        }
        .sorted { $0.startLine < $1.startLine }

        return JSONCodeAnalysis(
            foldRanges: foldRanges,
            ancestorFoldsByLine: ancestorFoldsByLine
        )
    }
}

public enum JSONCodePreview {
    /// Builds a compact single-line preview from a folded JSON range.
    public static func compact(
        lines: [String],
        startLine: Int,
        endLine: Int,
        maxCharacters: Int = 140
    ) -> String {
        guard !lines.isEmpty, maxCharacters > 0 else { return "" }
        let lower = min(max(0, startLine), lines.count - 1)
        let upper = min(max(lower, endLine), lines.count - 1)

        var result = ""
        var resultScalarCount = 0
        var inString = false
        var escaped = false
        var pendingSpace = false
        var truncated = false

        func append(_ character: Character) {
            if resultScalarCount >= maxCharacters {
                truncated = true
                return
            }
            result.append(character)
            resultScalarCount += 1
        }

        func appendPendingSpace(before character: Character) {
            guard pendingSpace, let previous = result.last else {
                pendingSpace = false
                return
            }
            let noSpaceAfter: Set<Character> = ["{", "["]
            let noSpaceBefore: Set<Character> = ["}", "]", ","]
            if !noSpaceAfter.contains(previous), !noSpaceBefore.contains(character) {
                append(" ")
            }
            pendingSpace = false
        }

        for lineIndex in lower...upper {
            let piece = lines[lineIndex].trimmingCharacters(in: .whitespaces)
            guard !piece.isEmpty else { continue }
            if !result.isEmpty {
                pendingSpace = true
            }

            for character in piece {
                if inString {
                    append(character)
                    if escaped {
                        escaped = false
                    } else if character == "\\" {
                        escaped = true
                    } else if character == "\"" {
                        inString = false
                    }
                    if truncated { break }
                    continue
                }

                if character.isWhitespace {
                    pendingSpace = true
                    continue
                }

                appendPendingSpace(before: character)
                if character == "\"" {
                    inString = true
                }
                append(character)
                if truncated { break }
            }
            if truncated { break }
        }

        if truncated || !result.isEmpty {
            result += "…"
        }
        return result
    }
}

public struct JSONCodeSearchMatch: Equatable, Sendable {
    public let lineIndex: Int
    public let range: NSRange

    public init(lineIndex: Int, range: NSRange) {
        self.lineIndex = lineIndex
        self.range = range
    }
}

public enum JSONCodeSearch {
    public static func ranges(of query: String, in line: String) -> [NSRange] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let ns = line as NSString
        guard ns.length > 0 else { return [] }

        var ranges: [NSRange] = []
        var searchRange = NSRange(location: 0, length: ns.length)
        while searchRange.length > 0 {
            let range = ns.range(of: trimmed, options: [.caseInsensitive], range: searchRange)
            if range.location == NSNotFound { break }
            ranges.append(range)
            let next = range.location + max(1, range.length)
            if next >= ns.length { break }
            searchRange = NSRange(location: next, length: ns.length - next)
        }
        return ranges
    }

    public static func matches(query: String, lines: [String]) -> [JSONCodeSearchMatch] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var matches: [JSONCodeSearchMatch] = []
        for (lineIndex, line) in lines.enumerated() {
            for range in ranges(of: trimmed, in: line) {
                matches.append(JSONCodeSearchMatch(lineIndex: lineIndex, range: range))
            }
        }
        return matches
    }

    /// Streaming matcher used by large documents: appends matches as lines are scanned so
    /// callers can publish incremental results while the scan continues.
    public static func scan(query: String, lines: [String], onChunk: ([JSONCodeSearchMatch]) -> Void) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var buffer: [JSONCodeSearchMatch] = []
        for (lineIndex, line) in lines.enumerated() {
            for range in ranges(of: trimmed, in: line) {
                buffer.append(JSONCodeSearchMatch(lineIndex: lineIndex, range: range))
            }
            if buffer.count >= 512 {
                onChunk(buffer)
                buffer.removeAll(keepingCapacity: true)
            }
        }
        if !buffer.isEmpty {
            onChunk(buffer)
        }
    }

    public static func nextIndex(current: Int, count: Int, offset: Int) -> Int? {
        guard count > 0 else { return nil }
        let safeCurrent = min(max(0, current), count - 1)
        return (safeCurrent + offset % count + count) % count
    }
}

public enum JSONCodeFormatter {
    public struct ValidationError: Error, Equatable, Sendable, CustomStringConvertible {
        public let message: String
        public let line: Int?
        public let column: Int?

        public init(message: String, line: Int? = nil, column: Int? = nil) {
            self.message = message
            self.line = line
            self.column = column
        }

        public var description: String {
            if let line, let column {
                return "第 \(line) 行第 \(column) 列：\(message)"
            }
            if let line {
                return "第 \(line) 行：\(message)"
            }
            return message
        }
    }

    /// Validates a JSON document and returns its pretty-printed form on success.
    /// Errors carry a human-readable message plus 1-based line/column when available.
    public static func validate(_ text: String) -> Result<String, ValidationError> {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .failure(ValidationError(message: "JSON 内容为空"))
        }
        guard trimmed.hasPrefix("{") || trimmed.hasPrefix("[") else {
            return .failure(ValidationError(message: "JSON 必须以 { 或 [ 开头"))
        }
        guard let data = trimmed.data(using: .utf8) else {
            return .failure(ValidationError(message: "无法以 UTF-8 编码读取 JSON"))
        }
        do {
            let object = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
            guard JSONSerialization.isValidJSONObject(object) else {
                return .failure(ValidationError(message: "JSON 顶层必须是对象或数组"))
            }
            // Keep the author's original key order and string contents. JSONSerialization
            // dictionaries do not preserve order (and `.sortedKeys` reorders keys), so the
            // pretty-printed output is produced by a small order-preserving printer.
            guard let result = Self.prettyPrintedPreservingOrder(trimmed) else {
                return .failure(ValidationError(message: "格式化结果生成失败"))
            }
            return .success(result)
        } catch {
            return .failure(Self.validationError(from: error, source: trimmed))
        }
    }

    /// Pretty-prints a JSON document while preserving object key order and the raw
    /// spelling of strings/numbers exactly as written in the source text.
    public static func prettyPrintedPreservingOrder(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var parser = OrderedJSONParser(trimmed)
        guard let value = parser.parse() else { return nil }
        var output = ""
        Self.render(value, indent: 0, into: &output)
        return output
    }

    private struct OrderedJSONValue {
        indirect enum Kind {
            case object([(key: String, value: OrderedJSONValue)])
            case array([OrderedJSONValue])
            case scalar(String)
        }
        let kind: Kind
    }

    private struct OrderedJSONParser {
        private let characters: [Character]
        private var index = 0

        init(_ text: String) {
            self.characters = Array(text)
        }

        mutating func parse() -> OrderedJSONValue? {
            skipWhitespace()
            guard let value = parseValue() else { return nil }
            skipWhitespace()
            guard index == characters.count else { return nil }
            return value
        }

        private var current: Character? {
            index < characters.count ? characters[index] : nil
        }

        private mutating func skipWhitespace() {
            while index < characters.count, characters[index].isWhitespace {
                index += 1
            }
        }

        private mutating func parseValue() -> OrderedJSONValue? {
            skipWhitespace()
            guard let ch = current else { return nil }
            switch ch {
            case "{": return parseObject()
            case "[": return parseArray()
            case "\"":
                guard let raw = parseString() else { return nil }
                return OrderedJSONValue(kind: .scalar(raw))
            default:
                return parseScalar()
            }
        }

        private mutating func parseObject() -> OrderedJSONValue? {
            guard current == "{" else { return nil }
            index += 1
            var pairs: [(key: String, value: OrderedJSONValue)] = []
            skipWhitespace()
            if current == "}" {
                index += 1
                return OrderedJSONValue(kind: .object(pairs))
            }
            while true {
                skipWhitespace()
                guard let key = parseString() else { return nil }
                skipWhitespace()
                guard current == ":" else { return nil }
                index += 1
                guard let value = parseValue() else { return nil }
                pairs.append((key, value))
                skipWhitespace()
                if current == "," {
                    index += 1
                    continue
                }
                if current == "}" {
                    index += 1
                    break
                }
                return nil
            }
            return OrderedJSONValue(kind: .object(pairs))
        }

        private mutating func parseArray() -> OrderedJSONValue? {
            guard current == "[" else { return nil }
            index += 1
            var items: [OrderedJSONValue] = []
            skipWhitespace()
            if current == "]" {
                index += 1
                return OrderedJSONValue(kind: .array(items))
            }
            while true {
                guard let value = parseValue() else { return nil }
                items.append(value)
                skipWhitespace()
                if current == "," {
                    index += 1
                    continue
                }
                if current == "]" {
                    index += 1
                    break
                }
                return nil
            }
            return OrderedJSONValue(kind: .array(items))
        }

        private mutating func parseString() -> String? {
            guard current == "\"" else { return nil }
            var result = "\""
            index += 1
            var escaped = false
            while let ch = current {
                result.append(ch)
                index += 1
                if escaped {
                    escaped = false
                    continue
                }
                if ch == "\\" {
                    escaped = true
                    continue
                }
                if ch == "\"" { return result }
            }
            return nil
        }

        private mutating func parseScalar() -> OrderedJSONValue? {
            let start = index
            while let ch = current, !ch.isWhitespace, ch != ",", ch != "}", ch != "]" {
                index += 1
            }
            guard index > start else { return nil }
            return OrderedJSONValue(kind: .scalar(String(characters[start..<index])))
        }
    }

    private static func render(_ value: OrderedJSONValue, indent: Int, into output: inout String) {
        let pad = String(repeating: "  ", count: indent)
        switch value.kind {
        case .scalar(let raw):
            output += raw
        case .array(let items):
            guard !items.isEmpty else {
                output += "[]"
                return
            }
            output += "[\n"
            let childPad = pad + "  "
            for (offset, item) in items.enumerated() {
                output += childPad
                render(item, indent: indent + 1, into: &output)
                if offset < items.count - 1 { output += "," }
                output += "\n"
            }
            output += pad + "]"
        case .object(let pairs):
            guard !pairs.isEmpty else {
                output += "{}"
                return
            }
            output += "{\n"
            let childPad = pad + "  "
            for (offset, pair) in pairs.enumerated() {
                output += childPad + pair.key + " : "
                render(pair.value, indent: indent + 1, into: &output)
                if offset < pairs.count - 1 { output += "," }
                output += "\n"
            }
            output += pad + "}"
        }
    }

    public static func validationError(for text: String) -> ValidationError? {
        switch validate(text) {
        case .success:
            return nil
        case .failure(let error):
            return error
        }
    }

    private static func validationError(from error: Error, source: String) -> ValidationError {
        let nsError = error as NSError
        let debug = (nsError.userInfo["NSDebugDescription"] as? String) ?? nsError.localizedDescription
        let message = Self.cleanedMessage(debug)
        if let parsed = Self.parseLocation(from: debug) {
            return ValidationError(message: message, line: parsed.line, column: parsed.column)
        }
        if let index = nsError.userInfo["NSJSONSerializationErrorIndex"] as? Int {
            let location = Self.lineAndColumn(in: source, utf16Offset: index)
            return ValidationError(message: message, line: location.line, column: location.column)
        }
        return ValidationError(message: message)
    }

    private static func cleanedMessage(_ debug: String) -> String {
        var text = debug
        if let range = text.range(of: " around line ") {
            text = String(text[..<range.lowerBound])
        }
        if let range = text.range(of: " Unexpected") {
            text = String(text[..<range.lowerBound])
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasSuffix(".") { text.removeLast() }
        return text.isEmpty ? "JSON 格式错误" : text
    }

    private static func parseLocation(from debug: String) -> (line: Int, column: Int)? {
        guard let lineRange = debug.range(of: "line "),
              let columnRange = debug.range(of: "column ") else {
            return nil
        }
        let lineDigits = debug[lineRange.upperBound...].prefix { $0.isNumber }
        let columnDigits = debug[columnRange.upperBound...].prefix { $0.isNumber }
        guard let line = Int(lineDigits), let column = Int(columnDigits) else { return nil }
        return (line, column)
    }

    private static func lineAndColumn(in source: String, utf16Offset offset: Int) -> (line: Int, column: Int) {
        let ns = source as NSString
        let clamped = min(max(0, offset), ns.length)
        var line = 1
        var column = 1
        var index = 0
        while index < clamped {
            if ns.character(at: index) == 10 {
                line += 1
                column = 1
            } else {
                column += 1
            }
            index += 1
        }
        return (line, column)
    }

    public static func prettyPrintedIfValid(_ text: String) -> String? {
        try? validate(text).get()
    }
}

/// Normalizes full-width / Chinese IME punctuation into ASCII symbols so code editors
/// keep producing valid JSON, headers, query strings and shell commands.
public enum FullWidthPunctuationNormalizer {
    private static let mapping: [Character: Character] = [
        "｛": "{", "｝": "}", "［": "[", "］": "]", "（": "(", "）": ")",
        "【": "[", "】": "]", "〈": "<", "〉": ">", "《": "<", "》": ">",
        "“": "\"", "”": "\"", "‘": "'", "’": "'", "「": "\"", "」": "\"",
        "：": ":", "，": ",", "。": ".", "．": ".", "；": ";", "、": ",",
        "！": "!", "？": "?", "～": "~", "＼": "\\", "｜": "|", "／": "/",
        "＜": "<", "＞": ">", "＋": "+", "－": "-", "＝": "=", "＿": "_",
        "＠": "@", "＃": "#", "＄": "$", "％": "%", "＆": "&", "＊": "*",
        "＾": "^", "｀": "`", "　": " "
    ]

    public static func normalize(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: { mapping[Character($0)] != nil }) else {
            return text
        }
        var result = ""
        result.reserveCapacity(text.count)
        for character in text {
            result.append(mapping[character] ?? character)
        }
        return result
    }

    public static func containsFullWidthPunctuation(_ text: String) -> Bool {
        text.unicodeScalars.contains { mapping[Character($0)] != nil }
    }
}

/// Auto-pairing rules for JSON editing: typing `{`, `[` or a quote inserts the matching
/// closer and keeps the caret inside. Typing a closer that is already ahead moves the
/// caret past it instead of duplicating it, and backspace removes empty pairs together.
public enum JSONAutoPairer {
    public enum Action: Equatable, Sendable {
        case insert(replacement: String, selectionAfter: NSRange)
        case moveCaret(Int)
    }

    private static let pairs: [Character: Character] = [
        "{": "}",
        "[": "]",
        "\"": "\""
    ]
    private static let closers: Set<Character> = ["}", "]", "\""]

    public static func action(
        forTyped typed: String,
        in document: String,
        selectedRange: NSRange
    ) -> Action? {
        guard typed.count == 1, let character = typed.first else { return nil }
        let ns = document as NSString
        let length = ns.length
        let location = min(max(0, selectedRange.location), length)
        let selectionLength = min(max(0, selectedRange.length), length - location)
        let range = NSRange(location: location, length: selectionLength)

        if selectionLength > 0 {
            guard let closer = pairs[character] else { return nil }
            if character == "\"", isInsideString(ns, at: location) {
                return nil
            }
            let selected = ns.substring(with: range)
            let replacement = String(character) + selected + String(closer)
            return .insert(
                replacement: replacement,
                selectionAfter: NSRange(location: location + 1, length: selectionLength)
            )
        }

        // Closing characters: jump over a matching closer that is already directly ahead.
        if closers.contains(character), location < length, ns.character(at: location) == utf16(character) {
            return .moveCaret(location + 1)
        }

        switch character {
        case "{", "[":
            guard let closer = pairs[character] else { return nil }
            return .insert(
                replacement: String(character) + String(closer),
                selectionAfter: NSRange(location: location + 1, length: 0)
            )
        case "\"":
            if isInsideString(ns, at: location) {
                return nil
            }
            return .insert(
                replacement: "\"\"",
                selectionAfter: NSRange(location: location + 1, length: 0)
            )
        default:
            return nil
        }
    }

    /// Returns the range covering an empty `{}` / `[]` / `""` pair around the caret so
    /// a single backspace removes both characters.
    public static func backspaceDeletionRange(in document: String, selectedRange: NSRange) -> NSRange? {
        guard selectedRange.length == 0, selectedRange.location > 0 else { return nil }
        let ns = document as NSString
        let location = selectedRange.location
        guard location < ns.length else { return nil }
        let previous = ns.character(at: location - 1)
        let next = ns.character(at: location)
        let matches: Bool
        switch (previous, next) {
        case (123, 125), (91, 93): // { } and [ ]
            matches = true
        case (34, 34): // " "
            // Only treat as an empty string when the previous quote opens the string.
            matches = !isInsideString(ns, at: location - 1)
        default:
            matches = false
        }
        guard matches else { return nil }
        return NSRange(location: location - 1, length: 2)
    }

    private static func isInsideString(_ ns: NSString, at location: Int) -> Bool {
        let bounded = min(max(0, location), ns.length)
        var lineStart = bounded
        while lineStart > 0, ns.character(at: lineStart - 1) != 10 {
            lineStart -= 1
        }
        var inString = false
        var escaped = false
        var index = lineStart
        while index < bounded {
            let code = ns.character(at: index)
            if inString {
                if escaped {
                    escaped = false
                } else if code == 92 { // backslash
                    escaped = true
                } else if code == 34 { // quote
                    inString = false
                }
            } else if code == 34 {
                inString = true
            }
            index += 1
        }
        return inString
    }

    public static func isInsideString(in document: String, utf16Location: Int) -> Bool {
        isInsideString(document as NSString, at: utf16Location)
    }

    private static func utf16(_ character: Character) -> unichar {
        character.utf16.first ?? 0
    }
}

/// Computes indentation when pressing Return in a JSON editor: a new line aligns
/// with child elements after an opening brace/bracket, keeps the current indentation
/// otherwise, and splits `{|}` into an indented block with the closing bracket on its
/// own line at the parent indentation.
public enum JSONAutoIndenter {
    public static let indentUnit = "  "

    public struct Result: Equatable, Sendable {
        public let replacement: String
        public let selectionOffsetInReplacement: Int
    }

    public static func newline(in document: String, selectedRange: NSRange) -> Result? {
        let ns = document as NSString
        let length = ns.length
        let location = min(max(0, selectedRange.location), length)
        let selectionLength = min(max(0, selectedRange.length), length - location)

        var lineStart = location
        while lineStart > 0, ns.character(at: lineStart - 1) != 10 {
            lineStart -= 1
        }
        var indentEnd = lineStart
        while indentEnd < location {
            let code = ns.character(at: indentEnd)
            if code == 32 || code == 9 {
                indentEnd += 1
            } else {
                break
            }
        }
        let baseIndent = ns.substring(with: NSRange(location: lineStart, length: indentEnd - lineStart))

        var beforeEnd = location
        while beforeEnd > indentEnd {
            let code = ns.character(at: beforeEnd - 1)
            if code == 32 || code == 9 {
                beforeEnd -= 1
            } else {
                break
            }
        }
        let before = ns.substring(with: NSRange(location: indentEnd, length: beforeEnd - indentEnd))

        var next = location + selectionLength
        while next < length {
            let code = ns.character(at: next)
            if code == 32 || code == 9 {
                next += 1
            } else {
                break
            }
        }
        var nextCharacter: Character?
        if next < length {
            let code = ns.character(at: next)
            if code != 10, let scalar = UnicodeScalar(code) {
                nextCharacter = Character(scalar)
            }
        }

        let insideString = isInsideString(ns, at: location)
        let opensBlock = !insideString && (before.hasSuffix("{") || before.hasSuffix("["))
        let deeperIndent = baseIndent + indentUnit

        if opensBlock, nextCharacter == "}" || nextCharacter == "]" {
            let replacement = "\n" + deeperIndent + "\n" + baseIndent
            return Result(
                replacement: replacement,
                selectionOffsetInReplacement: 1 + deeperIndent.utf16.count
            )
        }
        if opensBlock {
            let replacement = "\n" + deeperIndent
            return Result(
                replacement: replacement,
                selectionOffsetInReplacement: replacement.utf16.count
            )
        }
        // A line that starts with a closing brace keeps the parent indentation.
        let replacement = "\n" + baseIndent
        return Result(
            replacement: replacement,
            selectionOffsetInReplacement: replacement.utf16.count
        )
    }

    private static func isInsideString(_ ns: NSString, at location: Int) -> Bool {
        let bounded = min(max(0, location), ns.length)
        var lineStart = bounded
        while lineStart > 0, ns.character(at: lineStart - 1) != 10 {
            lineStart -= 1
        }
        var inString = false
        var escaped = false
        var index = lineStart
        while index < bounded {
            let code = ns.character(at: index)
            if inString {
                if escaped {
                    escaped = false
                } else if code == 92 {
                    escaped = true
                } else if code == 34 {
                    inString = false
                }
            } else if code == 34 {
                inString = true
            }
            index += 1
        }
        return inString
    }
}

/// Computes a JSONPath-style field path for every line of a JSON document.
/// Used by the code viewer to show the field path under the mouse pointer.
public enum JSONCodePathAnalyzer {
    private struct Frame {
        var isArray: Bool
        var path: String
        var nextIndex: Int = 0
        var pendingKey: String?
    }

    public static func paths(lines: [String]) -> [Int: String] {
        paths(in: lines.joined(separator: "\n"))
    }

    public static func paths(in text: String) -> [Int: String] {
        var result: [Int: String] = [:]
        var stack: [Frame] = []
        var line = 0

        func join(_ parent: String, _ key: String) -> String {
            let component = formatKey(key)
            if parent.isEmpty || parent == "$" {
                return parent.isEmpty ? component : "$.\(component)"
            }
            return "\(parent).\(component)"
        }

        func formatKey(_ key: String) -> String {
            guard !key.isEmpty else { return "\"\"" }
            let isPlain = key.unicodeScalars.allSatisfy { scalar in
                (scalar.value >= 48 && scalar.value <= 57)
                    || (scalar.value >= 65 && scalar.value <= 90)
                    || (scalar.value >= 97 && scalar.value <= 122)
                    || scalar.value == 95
                    || scalar.value == 45
            }
            if isPlain { return key }
            return "[\"\(key.replacingOccurrences(of: "\\\"", with: "\\\\\\\""))\"]"
        }

        func record(_ path: String, line index: Int) {
            guard result[index] == nil else { return }
            result[index] = path.isEmpty ? "$" : path
        }

        var cursor = text.startIndex
        while cursor < text.endIndex {
            let ch = text[cursor]
            switch ch {
            case "\n":
                line += 1
                cursor = text.index(after: cursor)
            case "\"":
                let open = cursor
                cursor = text.index(after: cursor)
                var escaped = false
                var closed = false
                while cursor < text.endIndex {
                    let current = text[cursor]
                    if escaped {
                        escaped = false
                    } else if current == "\\" {
                        escaped = true
                    } else if current == "\"" {
                        closed = true
                        break
                    }
                    cursor = text.index(after: cursor)
                }
                guard closed else { return result }
                let content = String(text[text.index(after: open)..<cursor])
                cursor = text.index(after: cursor)
                var lookahead = cursor
                while lookahead < text.endIndex, text[lookahead] == " " || text[lookahead] == "\t" {
                    lookahead = text.index(after: lookahead)
                }
                let isObjectKey = lookahead < text.endIndex
                    && text[lookahead] == ":"
                    && stack.last.map { !$0.isArray } == true
                guard let last = stack.last else {
                    record("$", line: line)
                    continue
                }
                if isObjectKey {
                    stack[stack.count - 1].pendingKey = content
                    record(join(last.path, content), line: line)
                } else if last.isArray {
                    let element = "\(last.path)[\(last.nextIndex)]"
                    record(element, line: line)
                    stack[stack.count - 1].nextIndex += 1
                } else if let key = last.pendingKey {
                    record(join(last.path, key), line: line)
                    stack[stack.count - 1].pendingKey = nil
                } else {
                    record(last.path, line: line)
                }
            case "{", "[":
                let isArray = ch == "["
                var newPath = "$"
                if let last = stack.last {
                    if last.isArray {
                        newPath = "\(last.path)[\(last.nextIndex)]"
                        stack[stack.count - 1].nextIndex += 1
                        record(newPath, line: line)
                    } else if let key = last.pendingKey {
                        newPath = join(last.path, key)
                        stack[stack.count - 1].pendingKey = nil
                        record(newPath, line: line)
                    } else {
                        newPath = last.path
                        record(newPath, line: line)
                    }
                } else {
                    newPath = "$"
                    record(newPath, line: line)
                }
                stack.append(Frame(isArray: isArray, path: newPath))
                cursor = text.index(after: cursor)
            case "}", "]":
                if let popped = stack.popLast() {
                    record(popped.path, line: line)
                }
                cursor = text.index(after: cursor)
            case ":", ",", " ", "\t", "\r":
                cursor = text.index(after: cursor)
            default:
                var end = cursor
                while end < text.endIndex {
                    let current = text[end]
                    if current == "," || current == "}" || current == "]"
                        || current == " " || current == "\n" || current == "\r" || current == "\t" {
                        break
                    }
                    end = text.index(after: end)
                }
                if let last = stack.last {
                    if last.isArray {
                        let element = "\(last.path)[\(last.nextIndex)]"
                        record(element, line: line)
                        stack[stack.count - 1].nextIndex += 1
                    } else if let key = last.pendingKey {
                        record(join(last.path, key), line: line)
                        stack[stack.count - 1].pendingKey = nil
                    } else {
                        record(last.path, line: line)
                    }
                } else {
                    record("$", line: line)
                }
                cursor = end > cursor ? end : text.index(after: cursor)
            }
        }
        return result
    }
}

/// Expands a selection made against the rendered visible JSON lines back into the
/// complete source text. Collapsed rows render a compact preview (which may end in an
/// ellipsis), so a copy that touches a collapsed row should return the whole subtree
/// instead of the truncated preview.
public enum JSONCodeSelectionExpander {
    public static func expandedText(
        visibleLineIDs: [Int],
        visibleLineLengths: [Int],
        lineStartOffsets: [Int],
        collapsedLineIDs: Set<Int>,
        foldEnds: [Int: Int],
        fullLines: [String],
        selection: NSRange
    ) -> String {
        guard selection.length > 0 else { return "" }
        let selectionStart = selection.location
        let selectionEnd = selection.location + selection.length
        let lineCount = min(visibleLineIDs.count, min(visibleLineLengths.count, lineStartOffsets.count))
        var result = ""

        for index in 0..<lineCount {
            let start = lineStartOffsets[index]
            let end = start + visibleLineLengths[index]
            let contentStart = max(selectionStart, start)
            let contentEnd = min(selectionEnd, end)
            let contentSelected = contentStart < contentEnd
            // The newline that separates this line from the next one sits at `end`.
            let newlineSelected = selectionStart <= end && selectionEnd > end

            if contentSelected {
                let sourceID = visibleLineIDs[index]
                if collapsedLineIDs.contains(sourceID),
                   let foldEnd = foldEnds[sourceID],
                   sourceID >= 0,
                   sourceID < fullLines.count,
                   foldEnd >= sourceID,
                   foldEnd < fullLines.count {
                    result += fullLines[sourceID...foldEnd].joined(separator: "\n")
                } else if sourceID >= 0, sourceID < fullLines.count {
                    let lineText = fullLines[sourceID] as NSString
                    let from = min(max(0, contentStart - start), lineText.length)
                    let to = min(max(from, contentEnd - start), lineText.length)
                    result += lineText.substring(with: NSRange(location: from, length: to - from))
                }
            }

            if newlineSelected {
                result += "\n"
            }
        }

        return result
    }
}
