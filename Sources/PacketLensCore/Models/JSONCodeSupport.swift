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

    public static func nextIndex(current: Int, count: Int, offset: Int) -> Int? {
        guard count > 0 else { return nil }
        let safeCurrent = min(max(0, current), count - 1)
        return (safeCurrent + offset % count + count) % count
    }
}

public enum JSONCodeFormatter {
    public static func prettyPrintedIfValid(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{") || trimmed.hasPrefix("[") else { return nil }
        guard let data = trimmed.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
              JSONSerialization.isValidJSONObject(object),
              let pretty = try? JSONSerialization.data(
                withJSONObject: object,
                options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
              ),
              let result = String(data: pretty, encoding: .utf8) else {
            return nil
        }
        return result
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
