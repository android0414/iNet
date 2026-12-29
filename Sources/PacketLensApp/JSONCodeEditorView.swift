import AppKit
import PacketLensCore
import SwiftUI

struct JSONCodeEditorView: View {
    @Binding var text: String
    let isEditable: Bool
    @Binding var searchText: String
    /// `0` means the document opens fully expanded; folding stays available manually.
    var defaultCollapsedLevel: Int = 0
    var showsSearchBar: Bool = true
    var placeholder: String = "粘贴或输入 JSON 内容"
    /// Increment this token to move keyboard focus into the editor body.
    var focusToken: Int = 0
    /// Live AppKit editor bridge; lets callers read the in-progress text before syncing.
    var controller: JSONCodeEditorController? = nil

    @State private var lines: [JSONCodeEditorLine] = []
    @State private var foldEnds: [Int: Int] = [:]
    @State private var collapsedStarts: Set<Int> = []
    @State private var matches: [JSONCodeSearchMatch] = []
    @State private var matchesByLine: [Int: [NSRange]] = [:]
    @State private var currentMatchIndex = 0
    @State private var hasBuilt = false
    @State private var linePaths: [Int: String] = [:]
    @State private var visibleCache: [JSONCodeVisibleLine] = []
    @State private var hoveredLineID: Int?
    @State private var documentRevision = 0
    @State private var scrollRequest: JSONCodeScrollTarget?
    @State private var buildGeneration = 0
    @State private var isLoading = false
    @State private var lineTexts: [String] = []
    @State private var lastSyncedText = ""
    @State private var pendingEditText: String?
    @State private var editDebounceTask: Task<Void, Never>?

    private var isEmptyDocument: Bool {
        lines.isEmpty || (lines.count == 1 && lines[0].text.isEmpty)
    }

    private var normalizedSearchQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var currentMatchLineIndex: Int? {
        guard matches.indices.contains(currentMatchIndex) else { return nil }
        return matches[currentMatchIndex].lineIndex
    }

    private var currentMatchRange: NSRange? {
        guard matches.indices.contains(currentMatchIndex) else { return nil }
        return matches[currentMatchIndex].range
    }

    private func computeVisibleLines() -> [JSONCodeVisibleLine] {
        var result: [JSONCodeVisibleLine] = []
        var skipUntil = -1
        for line in lines {
            if line.id <= skipUntil { continue }
            if collapsedStarts.contains(line.id), let end = line.foldEnd {
                let compact = JSONCodePreview.compact(
                    lines: lineTexts,
                    startLine: line.id,
                    endLine: end,
                    maxCharacters: 160
                )
                result.append(
                    JSONCodeVisibleLine(
                        line: line,
                        collapsedPreview: compact.isEmpty ? "\(line.text.trimmingCharacters(in: .whitespaces))…" : compact
                    )
                )
                skipUntil = max(skipUntil, end)
            } else {
                result.append(JSONCodeVisibleLine(line: line, collapsedPreview: nil))
            }
        }
        return result
    }

    private func refreshVisibleLines() {
        visibleCache = computeVisibleLines()
    }

    var body: some View {
        VStack(spacing: 0) {
            if showsSearchBar, !isEmptyDocument {
                searchBar
                Divider().opacity(0.32)
            }

            if isEmptyDocument && isLoading {
                VStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在解析 JSON…")
                        .font(.system(size: 11.2))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else if isEmptyDocument {
                Text(placeholder)
                    .font(.system(size: 11.2, design: .monospaced))
                    .foregroundStyle(Theme.textTertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    .padding(12)
            } else if isEditable {
                editableContent
            } else {
                readOnlyContent
            }

            if !isEmptyDocument {
                Divider().opacity(0.32)
                pathBar
            }
        }
        .background(Theme.codeBackground)
        .onAppear {
            if !hasBuilt {
                build(from: text, applyDefaultFolds: true)
            } else {
                if text != lastSyncedText {
                    build(from: text, applyDefaultFolds: false)
                } else {
                    recomputeMatches(resetCurrent: true)
                    jumpToFirstMatchIfNeeded()
                }
            }
        }
        .onChange(of: text) { _, newValue in
            // Edits coming from our own NSTextView are applied incrementally; only
            // external text replacements (paste from parent, file load, clear) need a rebuild.
            guard newValue != lastSyncedText else { return }
            // When the NSTextView reports a native edit it updates `text` itself (same
            // value as `lastSyncedText`, caught above). Anything else here is an external
            // replacement — including Format JSON pressed before the debounce fired — and
            // must rebuild from the new binding immediately.
            build(from: newValue, applyDefaultFolds: true)
        }
        .onChange(of: searchText) { _, _ in
            recomputeMatches(resetCurrent: true)
            jumpToFirstMatchIfNeeded()
        }
    }

    private var editableContent: some View {
        jsonTextView(editable: true)
    }

    private var readOnlyContent: some View {
        jsonTextView(editable: false)
    }

    private func jsonTextView(editable: Bool) -> some View {
        let visible = visibleCache
        var previews: [Int: String] = [:]
        for item in visible where item.collapsedPreview != nil {
            let indent = String(repeating: "  ", count: min(max(0, item.line.visualDepth), 20))
            previews[item.line.id] = indent + (item.collapsedPreview ?? "")
        }
        return JSONCodeTextView(
            lines: lineTexts,
            visibleLineIDs: visible.map(\.id),
            visibleDepths: visible.map(\.line.visualDepth),
            collapsedIDs: collapsedStarts,
            collapsedPreviewTexts: previews,
            foldEnds: foldEnds,
            matchesByLine: matchesByLine,
            searchQuery: normalizedSearchQuery,
            currentMatchLine: currentMatchLineIndex,
            currentMatchRange: currentMatchRange,
            revision: documentRevision,
            scrollTarget: scrollRequest,
            onToggleFold: { lineIndex in
                toggleFold(lineIndex)
            },
            onHoverLineID: { lineID in
                if hoveredLineID != lineID {
                    hoveredLineID = lineID
                }
            },
            isEditable: editable,
            onTextChange: editable ? { newText in
                updateDocumentText(newText)
            } : nil,
            onExpandAllFolds: editable ? {
                expandAllFolds()
            } : nil,
            focusToken: focusToken,
            controller: controller,
            hasUnsyncedLiveEdit: pendingEditText != nil
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var pathBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "point.topleft.down.curvedto.point.bottomright.up")
                .font(.system(size: 9.5))
                .foregroundStyle(Theme.textTertiary)
            if let hoveredLineID, let path = linePaths[hoveredLineID] {
                Text("L\(hoveredLineID + 1)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Theme.textTertiary)
                Text(path)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.textPrimary)
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } else {
                Text("悬停字段查看 JSON 路径")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textTertiary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Theme.panelHeaderBackground)
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Theme.icon)
            TextField("搜索字段、值或行内容，回车查找下一个", text: $searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 10.8, design: .monospaced))
                .onSubmit {
                    goToMatch(offset: 1)
                }
                .onExitCommand {
                    searchText = ""
                }
            if !normalizedSearchQuery.isEmpty {
                Text(matchSummary)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(matches.isEmpty ? Theme.orange : Theme.textSecondary)
                    .fixedSize()
            }
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textTertiary)
                }
                .buttonStyle(.plain)
                .help("清除搜索")
            }

            Divider()
                .frame(height: 13)
                .opacity(0.5)

            Button {
                goToMatch(offset: -1)
            } label: {
                Image(systemName: "chevron.up")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 20, height: 18)
            }
            .buttonStyle(.plain)
            .foregroundStyle(matches.isEmpty ? Theme.textTertiary : Theme.textSecondary)
            .disabled(matches.isEmpty)
            .help("上一个匹配")

            Button {
                goToMatch(offset: 1)
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 20, height: 18)
            }
            .buttonStyle(.plain)
            .foregroundStyle(matches.isEmpty ? Theme.textTertiary : Theme.textSecondary)
            .disabled(matches.isEmpty)
            .help("下一个匹配")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Theme.panelHeaderBackground)
    }

    private var matchSummary: String {
        if normalizedSearchQuery.isEmpty { return "" }
        if matches.isEmpty { return "无匹配" }
        let current = min(max(0, currentMatchIndex), matches.count - 1)
        return "\(current + 1) / \(matches.count)"
    }

    private func build(from source: String, applyDefaultFolds: Bool) {
        // 大 JSON（数万行）的分析在后台线程完成，避免切换请求或打开 Body 时阻塞主线程；
        // 结束后再回到主线程一次性写入状态。
        buildGeneration &+= 1
        let generation = buildGeneration
        let collapseLevel = defaultCollapsedLevel
        isLoading = true
        editDebounceTask?.cancel()
        pendingEditText = nil
        lastSyncedText = source
        if source.utf8.count <= 32_768 {
            // Small bodies (the common case) parse synchronously so opening a request or
            // pasting a short JSON gives instant feedback.
            let rawLines = source.components(separatedBy: "\n")
            let analysis = JSONCodeAnalyzer.analyze(lines: rawLines)
            let newFoldEnds = analysis.foldEnds
            let computedPaths = JSONCodePathAnalyzer.paths(lines: rawLines)
            let editorLines = rawLines.enumerated().map { index, lineText in
                JSONCodeEditorLine(
                    id: index,
                    text: lineText,
                    visualDepth: JSONCodeLayout.leadingSpaces(in: lineText) / 2,
                    foldEnd: newFoldEnds[index],
                    ancestorFolds: analysis.ancestorFolds(forLine: index)
                )
            }
            lines = editorLines
            lineTexts = rawLines
            foldEnds = newFoldEnds
            collapsedStarts = applyDefaultFolds && collapseLevel > 0
                ? analysis.defaultCollapsedStarts(minimumLevel: collapseLevel)
                : []
            linePaths = computedPaths
            refreshVisibleLines()
            hasBuilt = true
            isLoading = false
            documentRevision &+= 1
            recomputeMatches(resetCurrent: true)
            jumpToFirstMatchIfNeeded()
            return
        }
        Task.detached(priority: .userInitiated) {
            let rawLines = source.components(separatedBy: "\n")
            let analysis = JSONCodeAnalyzer.analyze(lines: rawLines)
            let newFoldEnds = analysis.foldEnds
            let computedPaths = JSONCodePathAnalyzer.paths(lines: rawLines)
            let editorLines = rawLines.enumerated().map { index, lineText in
                JSONCodeEditorLine(
                    id: index,
                    text: lineText,
                    visualDepth: JSONCodeLayout.leadingSpaces(in: lineText) / 2,
                    foldEnd: newFoldEnds[index],
                    ancestorFolds: analysis.ancestorFolds(forLine: index)
                )
            }
            let defaultFolds = applyDefaultFolds && collapseLevel > 0
                ? analysis.defaultCollapsedStarts(minimumLevel: collapseLevel)
                : []
            await MainActor.run {
                guard generation == self.buildGeneration else { return }
                self.lines = editorLines
                self.lineTexts = rawLines
                self.foldEnds = newFoldEnds
                if applyDefaultFolds {
                    self.collapsedStarts = defaultFolds
                } else {
                    self.collapsedStarts.formIntersection(Set(newFoldEnds.keys))
                }
                self.linePaths = computedPaths
                self.refreshVisibleLines()
                self.hasBuilt = true
                self.isLoading = false
                self.documentRevision &+= 1
                self.recomputeMatches(resetCurrent: true)
                self.jumpToFirstMatchIfNeeded()
            }
        }
    }

    private func toggleFold(_ lineIndex: Int) {
        guard foldEnds[lineIndex] != nil else { return }
        if collapsedStarts.contains(lineIndex) {
            collapsedStarts.remove(lineIndex)
        } else {
            collapsedStarts.insert(lineIndex)
        }
        refreshVisibleLines()
        documentRevision &+= 1
    }

    private func expandAllFolds() {
        guard !collapsedStarts.isEmpty else { return }
        collapsedStarts = []
        refreshVisibleLines()
        documentRevision &+= 1
    }

    private func updateDocumentText(_ newText: String) {
        guard newText != lastSyncedText else { return }
        lastSyncedText = newText
        pendingEditText = newText
        if text != newText {
            text = newText
        }
        scheduleEditAnalysis()
    }

    private func scheduleEditAnalysis() {
        editDebounceTask?.cancel()
        editDebounceTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 260_000_000)
            guard !Task.isCancelled, let source = pendingEditText else { return }
            applyInlineEdit(source)
        }
    }

    /// Incremental analysis for live typing: only the changed line range is re-analyzed
    /// and only affected lines are refreshed instead of re-parsing the whole document.
    private func applyInlineEdit(_ source: String) {
        guard source == lastSyncedText else { return }
        let newTexts = source.components(separatedBy: "\n")
        let oldTexts = lineTexts
        guard newTexts != oldTexts else {
            pendingEditText = nil
            return
        }

        let oldCount = oldTexts.count
        let newCount = newTexts.count
        var prefix = 0
        while prefix < oldCount, prefix < newCount, oldTexts[prefix] == newTexts[prefix] {
            prefix += 1
        }
        var suffix = 0
        while suffix < oldCount - prefix,
              suffix < newCount - prefix,
              oldTexts[oldCount - 1 - suffix] == newTexts[newCount - 1 - suffix] {
            suffix += 1
        }
        let oldMiddleRange = prefix..<(oldCount - suffix)
        let newMiddleRange = prefix..<(newCount - suffix)

        // Determine whether structural analysis is needed. Structural characters or
        // multi-line edits require a full re-analysis; single-line value edits only need
        // a new entry for that line.
        let sameLineCount = oldCount == newCount
        let singleLineEdit = sameLineCount && newMiddleRange.count == 1
        let touchesStructure = newMiddleRange.contains { index in
            let line = newTexts[index]
            return line.contains("{") || line.contains("}") || line.contains("[") || line.contains("]")
        }
        let requiresStructural = !singleLineEdit || touchesStructure

        buildGeneration &+= 1
        let generation = buildGeneration
        let collapseLevel = defaultCollapsedLevel

        if !requiresStructural {
            // Fast path: update the affected line in place without touching other lines.
            let index = newMiddleRange.lowerBound
            guard index < lines.count else { return }
            let text = newTexts[index]
            var updatedTexts = oldTexts
            updatedTexts[index] = text
            var updatedLines = lines
            updatedLines[index] = JSONCodeEditorLine(
                id: index,
                text: text,
                visualDepth: JSONCodeLayout.leadingSpaces(in: text) / 2,
                foldEnd: updatedLines[index].foldEnd,
                ancestorFolds: updatedLines[index].ancestorFolds
            )
            lineTexts = updatedTexts
            lines = updatedLines
            pendingEditText = nil
            if collapsedStarts.contains(index) { collapsedStarts.remove(index) }
            refreshVisibleLines()
            documentRevision &+= 1
            recomputeMatches(resetCurrent: false)
            return
        }

        isLoading = false
        Task.detached(priority: .userInitiated) {
            let analysis = JSONCodeAnalyzer.analyze(lines: newTexts)
            let newFoldEnds = analysis.foldEnds
            let computedPaths = JSONCodePathAnalyzer.paths(lines: newTexts)
            let editorLines = newTexts.enumerated().map { index, lineText in
                JSONCodeEditorLine(
                    id: index,
                    text: lineText,
                    visualDepth: JSONCodeLayout.leadingSpaces(in: lineText) / 2,
                    foldEnd: newFoldEnds[index],
                    ancestorFolds: analysis.ancestorFolds(forLine: index)
                )
            }
            let defaultFolds = collapseLevel > 0
                ? analysis.defaultCollapsedStarts(minimumLevel: collapseLevel)
                : []
            await MainActor.run {
                guard generation == self.buildGeneration, self.lastSyncedText == source else { return }
                self.lines = editorLines
                self.lineTexts = newTexts
                self.pendingEditText = nil
                self.foldEnds = newFoldEnds
                if collapseLevel > 0 {
                    self.collapsedStarts = Set(defaultFolds)
                } else {
                    // Keep the user's manual folds across incremental edits.
                    self.collapsedStarts = self.collapsedStarts.filter { newFoldEnds[$0] != nil }
                }
                self.linePaths = computedPaths
                self.refreshVisibleLines()
                self.documentRevision &+= 1
                self.recomputeMatches(resetCurrent: false)
            }
        }
    }

    private func recomputeMatches(resetCurrent: Bool) {
        let query = normalizedSearchQuery
        let sourceLines = lineTexts
        if query.isEmpty || sourceLines.count < 2_000 {
            applyMatches(JSONCodeSearch.matches(query: query, lines: sourceLines), resetCurrent: resetCurrent)
            return
        }
        // 大文档搜索放后台线程，避免输入搜索词时阻塞 UI。
        let generation = buildGeneration
        Task.detached(priority: .userInitiated) {
            let found = JSONCodeSearch.matches(query: query, lines: sourceLines)
            await MainActor.run {
                guard generation == self.buildGeneration else { return }
                self.applyMatches(found, resetCurrent: resetCurrent)
            }
        }
    }

    private func applyMatches(_ found: [JSONCodeSearchMatch], resetCurrent: Bool) {
        matches = found
        var byLine: [Int: [NSRange]] = [:]
        for match in found {
            byLine[match.lineIndex, default: []].append(match.range)
        }
        matchesByLine = byLine
        if resetCurrent || !found.indices.contains(currentMatchIndex) {
            currentMatchIndex = 0
        }
        documentRevision &+= 1
    }

    private func jumpToFirstMatchIfNeeded() {
        guard let first = matches.first else { return }
        currentMatchIndex = 0
        documentRevision &+= 1
        jump(to: first.lineIndex)
    }

    private func goToMatch(offset: Int) {
        guard let next = JSONCodeSearch.nextIndex(
            current: currentMatchIndex,
            count: matches.count,
            offset: offset
        ) else {
            return
        }
        currentMatchIndex = next
        documentRevision &+= 1
        jump(to: matches[next].lineIndex)
    }

    private func jump(to lineIndex: Int) {
        guard lines.indices.contains(lineIndex) else { return }
        let hiddenAncestors = Set(lines[lineIndex].ancestorFolds).intersection(collapsedStarts)
        if !hiddenAncestors.isEmpty {
            collapsedStarts.subtract(hiddenAncestors)
            refreshVisibleLines()
            documentRevision &+= 1
        }
        scrollRequest = JSONCodeScrollTarget(
            lineID: lineIndex,
            token: (scrollRequest?.token ?? 0) + 1
        )
    }

}

private struct JSONCodeEditorLine: Identifiable {
    let id: Int
    var text: String
    let visualDepth: Int
    let foldEnd: Int?
    let ancestorFolds: [Int]
}

private struct JSONCodeVisibleLine: Identifiable {
    var line: JSONCodeEditorLine
    let collapsedPreview: String?

    var id: Int { line.id }
}

enum JSONCodeLayout {
    static let foldWidth: CGFloat = 18
    static let lineNumberWidth: CGFloat = 40
    static let dividerWidth: CGFloat = 1
    static let gutterWidth: CGFloat = foldWidth + lineNumberWidth + 6 + dividerWidth
    static let rowHeight: CGFloat = 21
    static let characterWidth: CGFloat = 6.8
    static let indentSpacing: CGFloat = 12.4
    static let codeFont = NSFont.monospacedSystemFont(ofSize: 11.2, weight: .regular)

    static func leadingSpaces(in text: String) -> Int {
        var count = 0
        for character in text {
            if character == " " {
                count += 1
            } else if character == "\t" {
                count += 2
            } else {
                break
            }
        }
        return count
    }

    static func weightedLength(of text: String) -> Int {
        text.unicodeScalars.reduce(0) { total, scalar in
            total + (scalar.value > 0x2E80 ? 2 : 1)
        }
    }

    static func codeWidth(for lines: [String]) -> CGFloat {
        let maximum = lines.reduce(0) { currentMax, line in
            max(currentMax, weightedLength(of: line))
        }
        return max(240, CGFloat(maximum) * characterWidth + 32)
    }
}

enum JSONSyntaxPalette {
    static let key = dynamic(light: 0xA23D8B, dark: 0xE685C6)
    static let string = dynamic(light: 0x2F7D3A, dark: 0x7BCB8B)
    static let number = dynamic(light: 0x187487, dark: 0x4EC9D9)
    static let bool = dynamic(light: 0xA75A16, dark: 0xE0A05A)
    static let null = dynamic(light: 0xA75A16, dark: 0xE0A05A)
    static let punctuation = dynamic(light: 0x55565A, dark: 0x9C9DA0)
    static let text = dynamic(light: 0x1E1F21, dark: 0xD8D9DA)
    static let matchBackground = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(calibratedRed: 0.95, green: 0.79, blue: 0.28, alpha: 0.28)
            : NSColor(calibratedRed: 1.0, green: 0.85, blue: 0.2, alpha: 0.42)
    }
    static let currentMatchBackground = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(calibratedRed: 0.95, green: 0.55, blue: 0.18, alpha: 0.62)
            : NSColor(calibratedRed: 1.0, green: 0.62, blue: 0.16, alpha: 0.70)
    }

    private static func dynamic(light: UInt32, dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let hex = isDark ? dark : light
            return NSColor(
                srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
        }
    }
}

enum JSONCodeSyntaxHighlighter {
    static func attributedString(
        for line: String,
        matches: [NSRange],
        currentMatch: NSRange?
    ) -> NSAttributedString {
        let ns = line as NSString
        let result = NSMutableAttributedString(
            string: line,
            attributes: [
                .font: JSONCodeLayout.codeFont,
                .foregroundColor: JSONSyntaxPalette.text
            ]
        )
        guard ns.length > 0 else { return result }

        var index = 0
        while index < ns.length {
            let code = ns.character(at: index)
            if code == 34 { // "
                let start = index
                index += 1
                var escaped = false
                while index < ns.length {
                    let current = ns.character(at: index)
                    if escaped {
                        escaped = false
                    } else if current == 92 { // backslash
                        escaped = true
                    } else if current == 34 {
                        index += 1
                        break
                    }
                    index += 1
                }
                let range = NSRange(location: start, length: index - start)
                let isKey = nextNonWhitespaceCharacter(in: ns, from: index) == 58 // :
                result.addAttribute(
                    .foregroundColor,
                    value: isKey ? JSONSyntaxPalette.key : JSONSyntaxPalette.string,
                    range: range
                )
                continue
            }
            if code == 45 || (code >= 48 && code <= 57) { // - or 0-9
                let start = index
                index += 1
                while index < ns.length {
                    let c = ns.character(at: index)
                    let isNumberChar = (c >= 48 && c <= 57)
                        || c == 46 || c == 101 || c == 69 || c == 43 || c == 45
                    if !isNumberChar { break }
                    index += 1
                }
                result.addAttribute(
                    .foregroundColor,
                    value: JSONSyntaxPalette.number,
                    range: NSRange(location: start, length: index - start)
                )
                continue
            }
            if (code >= 65 && code <= 90) || (code >= 97 && code <= 122) {
                let start = index
                index += 1
                while index < ns.length {
                    let c = ns.character(at: index)
                    if (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95 {
                        index += 1
                    } else {
                        break
                    }
                }
                let word = ns.substring(with: NSRange(location: start, length: index - start))
                let color: NSColor?
                switch word {
                case "true", "false": color = JSONSyntaxPalette.bool
                case "null": color = JSONSyntaxPalette.null
                default: color = nil
                }
                if let color {
                    result.addAttribute(
                        .foregroundColor,
                        value: color,
                        range: NSRange(location: start, length: index - start)
                    )
                }
                continue
            }
            if [123, 125, 91, 93, 44, 58].contains(code) { // {}[],:
                result.addAttribute(
                    .foregroundColor,
                    value: JSONSyntaxPalette.punctuation,
                    range: NSRange(location: index, length: 1)
                )
            }
            index += 1
        }

        for range in matches {
            let safe = clamped(range, length: ns.length)
            guard safe.length > 0 else { continue }
            result.addAttribute(.backgroundColor, value: JSONSyntaxPalette.matchBackground, range: safe)
        }
        if let currentMatch {
            let safe = clamped(currentMatch, length: ns.length)
            if safe.length > 0 {
                result.addAttribute(.backgroundColor, value: JSONSyntaxPalette.currentMatchBackground, range: safe)
            }
        }
        return result
    }

    private static func nextNonWhitespaceCharacter(in string: NSString, from index: Int) -> unichar? {
        var current = index
        while current < string.length {
            let code = string.character(at: current)
            if code == 32 || code == 9 || code == 10 || code == 13 {
                current += 1
            } else {
                return code
            }
        }
        return nil
    }

    private static func clamped(_ range: NSRange, length: Int) -> NSRange {
        let location = min(max(0, range.location), max(0, length))
        let maxLength = max(0, length - location)
        return NSRange(location: location, length: min(max(0, range.length), maxLength))
    }
}
