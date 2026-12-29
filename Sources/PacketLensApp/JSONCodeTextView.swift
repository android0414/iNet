import AppKit
import PacketLensCore
import SwiftUI

struct JSONCodeScrollTarget: Equatable {
    let lineID: Int
    let token: Int
}

struct JSONCodeHighlightSignature: Equatable {
    var text: String
    var matches: [NSRange]
    var currentMatch: NSRange?
}

struct JSONCodeRenderedLineIdentity: Equatable {
    let sourceID: Int
    let collapsed: Bool
    let signature: JSONCodeHighlightSignature
}

/// Bridges SwiftUI and the AppKit editor so callers (for example the Format button)
/// can always read the live text currently shown in the NSTextView.
@MainActor
final class JSONCodeEditorController {
    weak var textView: JSONCodeAppKitTextView?

    var currentText: String? { textView?.string }

    /// Commits any in-progress IME composition and returns the live editor text.
    func commitAndReadText() -> String? {
        guard let textView else { return nil }
        if textView.hasMarkedText() {
            textView.unmarkText()
        }
        return textView.string
    }

    func setText(_ text: String) {
        textView?.string = text
    }
}

/// AppKit-backed JSON text view: supports free multi-line selection (and editing when
/// `isEditable` is true), folding (via gutter chevrons or clicking a collapsed row),
/// search highlighting and hover reporting for the field-path bar.
struct JSONCodeTextView: NSViewRepresentable {
    let lines: [String]
    let visibleLineIDs: [Int]
    let visibleDepths: [Int]
    let collapsedIDs: Set<Int>
    let collapsedPreviewTexts: [Int: String]
    let foldEnds: [Int: Int]
    let matchesByLine: [Int: [NSRange]]
    let searchQuery: String
    let currentMatchLine: Int?
    let currentMatchRange: NSRange?
    let revision: Int
    let scrollTarget: JSONCodeScrollTarget?
    let onToggleFold: (Int) -> Void
    let onHoverLineID: (Int?) -> Void
    var isEditable: Bool = false
    var onTextChange: ((String) -> Void)? = nil
    var onExpandAllFolds: (() -> Void)? = nil
    var focusToken: Int = 0
    var controller: JSONCodeEditorController? = nil
    /// True while the AppKit view holds live edits not yet folded back into `lines`.
    var hasUnsyncedLiveEdit: Bool = false

    final class Coordinator {
        var lastRevision = Int.min
        var lastScrollToken = Int.min
        var lastFocusToken = Int.min
        var visibleLineIDs: [Int] = []
        var visibleDepths: [Int] = []
        var collapsedIDs: Set<Int> = []
        var collapsedPreviewTexts: [Int: String] = [:]
        var foldEnds: [Int: Int] = [:]
        var lines: [String] = []
        var matchesByLine: [Int: [NSRange]] = [:]
        var searchQuery = ""
        var currentMatchLine: Int?
        var currentMatchRange: NSRange?
        var highlightCache: [Int: (signature: JSONCodeHighlightSignature, attributed: NSAttributedString)] = [:]
        var renderedLines: [JSONCodeRenderedLineIdentity] = []
        var renderedLineSourceIDs: [Int] = []
        var renderedOffsets: [Int] = []
        var renderedLengths: [Int] = []
        var onToggleFold: (Int) -> Void = { _ in }
        var onHoverLineID: (Int?) -> Void = { _ in }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = JSONCodeScrollView()
        let clipView = JSONCodeClipView()
        clipView.leadingOffset = JSONCodeGutterRulerView.thickness
        scrollView.contentView = clipView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = NSColor(Theme.codeBackground)
        scrollView.borderType = .noBorder
        scrollView.scrollerStyle = .overlay

        let textView = JSONCodeAppKitTextView(frame: NSRect(x: 0, y: 0, width: 480, height: 320))
        configure(textView)
        controller?.textView = textView
        scrollView.documentView = textView

        let ruler = JSONCodeGutterRulerView(scrollView: scrollView, orientation: .verticalRuler)
        ruler.clientView = textView
        ruler.textView = textView
        ruler.ruleThickness = JSONCodeGutterRulerView.thickness
        scrollView.verticalRulerView = ruler
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        let previousLines = coordinator.lines
        let previousVisibleLineIDs = coordinator.visibleLineIDs
        let previousCollapsedIDs = coordinator.collapsedIDs
        coordinator.lines = lines
        coordinator.visibleLineIDs = visibleLineIDs
        coordinator.visibleDepths = visibleDepths
        coordinator.collapsedIDs = collapsedIDs
        coordinator.collapsedPreviewTexts = collapsedPreviewTexts
        coordinator.foldEnds = foldEnds
        coordinator.matchesByLine = matchesByLine
        coordinator.searchQuery = searchQuery
        coordinator.currentMatchLine = currentMatchLine
        coordinator.currentMatchRange = currentMatchRange
        coordinator.onToggleFold = onToggleFold
        coordinator.onHoverLineID = onHoverLineID

        guard let textView = scrollView.documentView as? JSONCodeAppKitTextView,
              let ruler = scrollView.verticalRulerView as? JSONCodeGutterRulerView else {
            return
        }
        textView.onToggleFold = onToggleFold
        textView.onHoverLineID = onHoverLineID
        textView.isEditableMode = isEditable
        textView.isEditable = isEditable
        textView.onTextChange = onTextChange
        textView.onExpandAllFolds = onExpandAllFolds
        controller?.textView = textView
        if isEditable {
            textView.typingAttributes = [
                .font: JSONCodeLayout.codeFont,
                .foregroundColor: JSONSyntaxPalette.text
            ]
        }
        ruler.onToggleFold = onToggleFold
        ruler.onHoverLineID = onHoverLineID

        let structureChanged = coordinator.lastRevision != revision
        if structureChanged {
            coordinator.lastRevision = revision
            let expectedText = visibleTargetText()
            let viewText = textView.string
            let viewMatchesTarget = viewText.utf16.count == expectedText.utf16.count
                && viewText == expectedText
            // Refresh attributes only when rows and the actual view text are unchanged.
            // If the user's live text differs from the model (debounced sync in flight),
            // a full rebuild of the visible projection is required to keep offsets correct.
            let displayedStructureUnchanged = previousLines == lines
                && previousVisibleLineIDs == visibleLineIDs
                && previousCollapsedIDs == collapsedIDs
            let onlyHighlightChange = displayedStructureUnchanged
                && viewMatchesTarget
                && coordinator.renderedLines.count == visibleLineIDs.count
                && coordinator.renderedLineSourceIDs == visibleLineIDs
                && coordinator.collapsedIDs == collapsedIDs
            if onlyHighlightChange {
                refreshHighlightsOnly(
                    textView: textView,
                    coordinator: coordinator
                )
            } else {
                rebuild(
                    scrollView: scrollView,
                    textView: textView,
                    ruler: ruler,
                    coordinator: coordinator,
                    viewMatchesTarget: viewMatchesTarget,
                    expectedVisibleText: expectedText
                )
            }
        }

        if let scrollTarget, scrollTarget.token != coordinator.lastScrollToken {
            coordinator.lastScrollToken = scrollTarget.token
            scroll(to: scrollTarget.lineID, scrollView: scrollView, textView: textView)
        }

        if focusToken != coordinator.lastFocusToken {
            coordinator.lastFocusToken = focusToken
            if focusToken > 0 {
                DispatchQueue.main.async { [weak textView] in
                    guard let textView, let window = textView.window else { return }
                    window.makeFirstResponder(textView)
                }
            }
        }
    }

    private func configure(_ textView: JSONCodeAppKitTextView) {
        textView.isEditable = isEditable
        textView.isSelectable = true
        textView.isRichText = false
        textView.drawsBackground = false
        textView.importsGraphics = false
        textView.usesFontPanel = false
        textView.usesRuler = false
        textView.usesInspectorBar = false
        textView.font = JSONCodeLayout.codeFont
        textView.textColor = NSColor(Theme.textPrimary)
        textView.insertionPointColor = NSColor(Theme.textPrimary)
        textView.textContainerInset = NSSize(width: 8, height: 6)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = true
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.containerSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.lineFragmentPadding = 0
        textView.autoresizingMask = [.width, .height]
        textView.allowsUndo = isEditable
        textView.smartInsertDeleteEnabled = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.isIncrementalSearchingEnabled = false
        textView.usesFindBar = false
        textView.layoutManager?.allowsNonContiguousLayout = true
    }

    private struct RenderedLine {
        let sourceID: Int
        let collapsed: Bool
        let signature: JSONCodeHighlightSignature
        let cacheKey: Int
        let length: Int

        var identity: JSONCodeRenderedLineIdentity {
            JSONCodeRenderedLineIdentity(sourceID: sourceID, collapsed: collapsed, signature: signature)
        }
    }

    private func rebuild(
        scrollView: NSScrollView,
        textView: JSONCodeAppKitTextView,
        ruler: JSONCodeGutterRulerView,
        coordinator: Coordinator,
        viewMatchesTarget: Bool,
        expectedVisibleText: String
    ) {
        let baseAttributes: [NSAttributedString.Key: Any] = [
            .font: JSONCodeLayout.codeFont,
            .foregroundColor: NSColor(Theme.textPrimary)
        ]
        let newline = NSAttributedString(string: "\n", attributes: baseAttributes)

        var descriptors: [RenderedLine] = []
        descriptors.reserveCapacity(visibleLineIDs.count)
        for sourceID in visibleLineIDs {
            if collapsedIDs.contains(sourceID) {
                let preview = collapsedPreviewTexts[sourceID]
                    ?? (sourceID < lines.count ? lines[sourceID] : "")
                let matches = JSONCodeSearch.ranges(of: searchQuery, in: preview)
                descriptors.append(
                    RenderedLine(
                        sourceID: sourceID,
                        collapsed: true,
                        signature: JSONCodeHighlightSignature(text: preview, matches: matches, currentMatch: nil),
                        cacheKey: sourceID &* 2 + 1,
                        length: (preview as NSString).length
                    )
                )
            } else {
                let lineText = sourceID < lines.count ? lines[sourceID] : ""
                let matches = matchesByLine[sourceID] ?? []
                let current = currentMatchLine == sourceID ? currentMatchRange : nil
                descriptors.append(
                    RenderedLine(
                        sourceID: sourceID,
                        collapsed: false,
                        signature: JSONCodeHighlightSignature(text: lineText, matches: matches, currentMatch: current),
                        cacheKey: sourceID &* 2,
                        length: (lineText as NSString).length
                    )
                )
            }
        }
        let newLines = descriptors.map(\.identity)

        var lineLengths: [Int] = []
        lineLengths.reserveCapacity(descriptors.count)
        for descriptor in descriptors {
            lineLengths.append(descriptor.length)
        }
        var lineOffsets: [Int] = []
        lineOffsets.reserveCapacity(descriptors.count)
        var running = 0
        for (index, length) in lineLengths.enumerated() {
            lineOffsets.append(running)
            running += length
            if index < lineLengths.count - 1 {
                running += 1
            }
        }

        let previousSelection = textView.selectedRange()
        let previousOrigin = scrollView.contentView.bounds.origin
        // If the AppKit view already contains the exact visible projection (normal live
        // typing, or a highlight-only refresh), only refresh attributes; never rewrite
        // characters or the input would duplicate. If it differs (fold/unfold, Format
        // JSON, file load, clear), replace characters from the visible target text.
        _ = textView.consumeNativeTextEdit()
        let expectedText = expectedVisibleText
        let nativeEdit = viewMatchesTarget && textView.string == expectedText
        // If the AppKit view already has text from live typing that differs from our last
        // rendered projection, old line offsets are stale. Never do an incremental update
        // against stale offsets (that duplicates text); rewrite the whole document instead.
        let viewHasDivergedText = !coordinator.renderedLines.isEmpty
            && textView.string != renderedViewText(coordinator)

        if hasUnsyncedLiveEdit, !viewMatchesTarget, viewHasDivergedText {
            // Live typing has not been folded back into the model yet. Never rewrite the
            // AppKit text from stale model offsets here; wait for the debounced sync.
            return
        }

        if let storage = textView.textStorage {
            if nativeEdit {
                // 文本内容已经由用户在当前 NSTextView 中直接改好，这里只按差异刷新变化行的
                // 语法/搜索高亮属性，不再替换字符，避免打断光标、选区和连续输入。
                applyAttributeRefresh(
                    storage: storage,
                    oldLines: coordinator.renderedLines,
                    newLines: newLines,
                    descriptors: descriptors,
                    lineOffsets: lineOffsets,
                    highlightCache: &coordinator.highlightCache
                )
            } else if coordinator.renderedLines.isEmpty || viewHasDivergedText {
                // 首次渲染，或 AppKit 视图里的实时文本与上次渲染的行不一致（用户刚输入、
                // 防抖尚未同步，随后点格式化/加载文件等）。此时旧行偏移量已失效，必须整段
                // 重写字符内容，否则增量替换会在错误位置插入文本，造成重复行/重复字符。
                let attributed = NSMutableAttributedString()
                for (index, descriptor) in descriptors.enumerated() {
                    attributed.append(
                        highlighted(
                            cacheKey: descriptor.cacheKey,
                            text: descriptor.signature.text,
                            matches: descriptor.signature.matches,
                            currentMatch: descriptor.signature.currentMatch,
                            cache: &coordinator.highlightCache
                        )
                    )
                    if index < descriptors.count - 1 {
                        attributed.append(newline)
                    }
                }
                storage.beginEditing()
                storage.setAttributedString(attributed)
                storage.endEditing()
            } else {
                // 折叠/展开/搜索高亮只改动局部行：只替换变化的那一段文本，
                // 既避免整段重排导致的卡顿，也避免 NSTextStorage 重建 O(n²) 的 run 数组开销。
                applyIncrementalUpdate(
                    storage: storage,
                    oldLines: coordinator.renderedLines,
                    oldOffsets: coordinator.renderedOffsets,
                    newLines: newLines,
                    descriptors: descriptors,
                    newline: newline,
                    textLength: storage.length,
                    highlightCache: &coordinator.highlightCache
                )
            }
        } else if textView.string != expectedText {
            // Fallback when text storage is unavailable.
            textView.string = expectedText
        }

        coordinator.renderedLines = newLines
        coordinator.renderedLineSourceIDs = visibleLineIDs
        coordinator.renderedOffsets = lineOffsets
        coordinator.renderedLengths = lineLengths

        textView.visibleLineIDs = visibleLineIDs
        textView.visibleDepths = visibleDepths
        textView.collapsedLineIDs = collapsedIDs
        textView.lineStartOffsets = lineOffsets
        textView.visibleLineLengths = lineLengths
        textView.fullLines = lines
        textView.foldEnds = foldEnds

        if !nativeEdit {
            let length = textView.string.utf16.count
            let clampedLocation = min(previousSelection.location, length)
            let clampedLength = min(previousSelection.length, length - clampedLocation)
            textView.setSelectedRange(NSRange(location: clampedLocation, length: max(0, clampedLength)))

            let contentSize = scrollView.contentSize
            let restingX = -(scrollView.verticalRulerView?.ruleThickness ?? 0)
            let maxX = max(restingX, textView.frame.width - contentSize.width + restingX)
            let maxY = max(0, textView.frame.height - contentSize.height)
            if contentSize.width > 0 {
                let sourceX = previousOrigin == .zero ? restingX : previousOrigin.x
                let restoredOrigin = NSPoint(
                    x: min(max(restingX, sourceX), maxX),
                    y: min(max(0, previousOrigin.y), maxY)
                )
                scrollView.contentView.scroll(to: restoredOrigin)
                scrollView.reflectScrolledClipView(scrollView.contentView)
            }
        }
        textView.needsDisplay = true
        ruler.visibleLineIDs = visibleLineIDs
        ruler.collapsedIDs = collapsedIDs
        ruler.foldableIDs = Set(foldEnds.keys)
        ruler.needsDisplay = true
    }

    /// Search and highlight refreshes keep the exact same rows: only attributes on the
    /// affected lines are rewritten, avoiding O(n) descriptor/offset rebuilding.
    private func refreshHighlightsOnly(
        textView: JSONCodeAppKitTextView,
        coordinator: Coordinator
    ) {
        guard let storage = textView.textStorage else { return }
        let oldLines = coordinator.renderedLines
        guard !oldLines.isEmpty, oldLines.count == coordinator.visibleLineIDs.count else { return }
        var newLines = oldLines
        let offsets = coordinator.renderedOffsets
        storage.beginEditing()
        for index in oldLines.indices {
            let old = oldLines[index]
            let sourceID = old.sourceID
            let matches: [NSRange]
            let current: NSRange?
            if old.collapsed {
                matches = JSONCodeSearch.ranges(of: coordinator.searchQuery, in: old.signature.text)
                current = nil
            } else {
                matches = coordinator.matchesByLine[sourceID] ?? []
                current = coordinator.currentMatchLine == sourceID ? coordinator.currentMatchRange : nil
            }
            let signature = JSONCodeHighlightSignature(
                text: old.signature.text,
                matches: matches,
                currentMatch: current
            )
            guard signature != old.signature else { continue }
            newLines[index] = JSONCodeRenderedLineIdentity(
                sourceID: sourceID,
                collapsed: old.collapsed,
                signature: signature
            )
            let attributed = highlighted(
                cacheKey: sourceID &* 2 + (old.collapsed ? 1 : 0),
                text: signature.text,
                matches: matches,
                currentMatch: current,
                cache: &coordinator.highlightCache
            )
            guard index < offsets.count, offsets[index] < storage.length else { continue }
            let base = offsets[index]
            attributed.enumerateAttributes(in: NSRange(location: 0, length: attributed.length)) { attributes, runRange, _ in
                let location = base + runRange.location
                guard location < storage.length else { return }
                let length = min(runRange.length, storage.length - location)
                if length > 0 {
                    storage.setAttributes(attributes, range: NSRange(location: location, length: length))
                }
            }
        }
        storage.endEditing()
        coordinator.renderedLines = newLines
        textView.visibleLineIDs = coordinator.visibleLineIDs
        textView.visibleDepths = coordinator.visibleDepths
        textView.collapsedLineIDs = coordinator.collapsedIDs
        textView.fullLines = coordinator.lines
        textView.foldEnds = coordinator.foldEnds
        textView.needsDisplay = true
    }

    private func applyAttributeRefresh(
        storage: NSTextStorage,
        oldLines: [JSONCodeRenderedLineIdentity],
        newLines: [JSONCodeRenderedLineIdentity],
        descriptors: [RenderedLine],
        lineOffsets: [Int],
        highlightCache: inout [Int: (signature: JSONCodeHighlightSignature, attributed: NSAttributedString)]
    ) {
        let oldCount = oldLines.count
        let newCount = newLines.count
        var prefix = 0
        while prefix < oldCount, prefix < newCount, oldLines[prefix] == newLines[prefix] {
            prefix += 1
        }
        var suffix = 0
        while suffix < oldCount - prefix,
              suffix < newCount - prefix,
              oldLines[oldCount - 1 - suffix] == newLines[newCount - 1 - suffix] {
            suffix += 1
        }
        let end = newCount - suffix
        guard end > prefix else { return }
        // If the text storage lost its syntax colors (for example after a whole-string
        // replacement), only rewriting `prefix..<end` would leave earlier lines gray.
        // Detect that and rewrite every line's attributes instead.
        let prefixLostColors = prefix > 0 && storageHasLostSyntaxColors(storage: storage, oldLines: oldLines)
        if prefixLostColors {
            rewriteAllAttributes(
                storage: storage,
                lines: newLines,
                descriptors: descriptors,
                lineOffsets: lineOffsets,
                highlightCache: &highlightCache
            )
            return
        }
        let storageLength = storage.length
        storage.beginEditing()
        for index in prefix..<end {
            let descriptor = descriptors[index]
            let attributed = highlighted(
                cacheKey: descriptor.cacheKey,
                text: descriptor.signature.text,
                matches: descriptor.signature.matches,
                currentMatch: descriptor.signature.currentMatch,
                cache: &highlightCache
            )
            let base = lineOffsets[index]
            guard base < storageLength else { break }
            attributed.enumerateAttributes(in: NSRange(location: 0, length: attributed.length)) { attributes, runRange, _ in
                let location = base + runRange.location
                guard location < storageLength else { return }
                let length = min(runRange.length, storageLength - location)
                if length > 0 {
                    storage.setAttributes(attributes, range: NSRange(location: location, length: length))
                }
            }
        }
        storage.endEditing()
    }

    /// True when the rendered portion of the storage no longer carries syntax colors
    /// (every glyph fell back to the plain text color).
    private func storageHasLostSyntaxColors(
        storage: NSTextStorage,
        oldLines: [JSONCodeRenderedLineIdentity]
    ) -> Bool {
        let plain = JSONSyntaxPalette.text
        let end = min(storage.length, oldLines.reduce(0) { $0 + ($1.signature.text as NSString).length + 1 })
        guard end > 0 else { return false }
        var sawColored = false
        storage.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: end)) { value, range, stop in
            guard let color = value as? NSColor else { return }
            sawColored = color != plain
            if sawColored { stop.pointee = true }
        }
        return !sawColored
    }

    private func rewriteAllAttributes(
        storage: NSTextStorage,
        lines: [JSONCodeRenderedLineIdentity],
        descriptors: [RenderedLine],
        lineOffsets: [Int],
        highlightCache: inout [Int: (signature: JSONCodeHighlightSignature, attributed: NSAttributedString)]
    ) {
        let storageLength = storage.length
        storage.beginEditing()
        for (index, descriptor) in descriptors.enumerated() {
            let attributed = highlighted(
                cacheKey: descriptor.cacheKey,
                text: descriptor.signature.text,
                matches: descriptor.signature.matches,
                currentMatch: descriptor.signature.currentMatch,
                cache: &highlightCache
            )
            guard index < lineOffsets.count, lineOffsets[index] < storageLength else { break }
            let base = lineOffsets[index]
            attributed.enumerateAttributes(in: NSRange(location: 0, length: attributed.length)) { attributes, runRange, _ in
                let location = base + runRange.location
                guard location < storageLength else { return }
                let length = min(runRange.length, storageLength - location)
                if length > 0 {
                    storage.setAttributes(attributes, range: NSRange(location: location, length: length))
                }
            }
        }
        storage.endEditing()
    }

    private func applyIncrementalUpdate(
        storage: NSTextStorage,
        oldLines: [JSONCodeRenderedLineIdentity],
        oldOffsets: [Int],
        newLines: [JSONCodeRenderedLineIdentity],
        descriptors: [RenderedLine],
        newline: NSAttributedString,
        textLength: Int,
        highlightCache: inout [Int: (signature: JSONCodeHighlightSignature, attributed: NSAttributedString)]
    ) {
        let oldCount = oldLines.count
        let newCount = newLines.count
        var prefix = 0
        while prefix < oldCount, prefix < newCount, oldLines[prefix] == newLines[prefix] {
            prefix += 1
        }
        var suffix = 0
        while suffix < oldCount - prefix,
              suffix < newCount - prefix,
              oldLines[oldCount - 1 - suffix] == newLines[newCount - 1 - suffix] {
            suffix += 1
        }
        let oldMiddleCount = oldCount - prefix - suffix
        let newMiddleCount = newCount - prefix - suffix
        guard oldMiddleCount > 0 || newMiddleCount > 0 else { return }

        let hasOldSuffix = suffix > 0
        var start = prefix < oldCount ? oldOffsets[prefix] : textLength
        let end = hasOldSuffix ? oldOffsets[oldCount - suffix] : textLength
        if !hasOldSuffix, newMiddleCount == 0, prefix > 0, prefix < oldCount {
            // 删除尾部行时，同时去掉它前面的换行符。
            start = max(0, start - 1)
        }

        let chunk = NSMutableAttributedString()
        if prefix == oldCount, prefix > 0, newMiddleCount > 0 {
            // 追加在最后一行之后，需要补一个换行分隔符。
            chunk.append(newline)
        }
        for offset in 0..<newMiddleCount {
            let descriptor = descriptors[prefix + offset]
            if offset > 0 {
                chunk.append(newline)
            }
            chunk.append(
                highlighted(
                    cacheKey: descriptor.cacheKey,
                    text: descriptor.signature.text,
                    matches: descriptor.signature.matches,
                    currentMatch: descriptor.signature.currentMatch,
                    cache: &highlightCache
                )
            )
        }
        if hasOldSuffix, newMiddleCount > 0 {
            chunk.append(newline)
        }

        if prefix == 0, suffix == 0 {
            // 整篇内容都变了（例如切换请求）：先清空再写入，比在已有大量 run 的存储上整段替换更快。
            storage.setAttributedString(NSAttributedString())
            storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: chunk)
            return
        }

        let safeStart = min(max(0, start), textLength)
        let safeEnd = max(safeStart, min(end, textLength))
        let range = NSRange(location: safeStart, length: safeEnd - safeStart)
        storage.beginEditing()
        storage.replaceCharacters(in: range, with: chunk)
        storage.endEditing()
    }

    private func highlighted(
        cacheKey: Int,
        text: String,
        matches: [NSRange],
        currentMatch: NSRange?,
        cache: inout [Int: (signature: JSONCodeHighlightSignature, attributed: NSAttributedString)]
    ) -> NSAttributedString {
        let signature = JSONCodeHighlightSignature(text: text, matches: matches, currentMatch: currentMatch)
        if let cached = cache[cacheKey], cached.signature == signature {
            return cached.attributed
        }
        let attributed = JSONCodeSyntaxHighlighter.attributedString(
            for: text,
            matches: matches,
            currentMatch: currentMatch
        )
        cache[cacheKey] = (signature, attributed)
        return attributed
    }

    private func renderedViewText(_ coordinator: Coordinator) -> String {
        coordinator.renderedLines
            .map(\.signature.text)
            .joined(separator: "\n")
    }

    /// The exact text the AppKit view should display for the current visible rows
    /// (collapsed rows use their single-line preview instead of the full subtree).
    private func visibleTargetText() -> String {
        visibleLineIDs.map { sourceID in
            if collapsedIDs.contains(sourceID) {
                return collapsedPreviewTexts[sourceID] ?? (sourceID < lines.count ? lines[sourceID] : "")
            }
            return sourceID < lines.count ? lines[sourceID] : ""
        }
        .joined(separator: "\n")
    }

    private func scroll(to sourceID: Int, scrollView: NSScrollView, textView: JSONCodeAppKitTextView) {
        guard let index = visibleLineIDs.firstIndex(of: sourceID) else { return }
        let start = index < textView.lineStartOffsets.count ? textView.lineStartOffsets[index] : 0
        guard let layoutManager = textView.layoutManager else { return }
        let charIndex = min(start, max(0, (textView.string as NSString).length - 1))
        let glyphIndex = layoutManager.glyphIndexForCharacter(at: charIndex)
        layoutManager.ensureLayout(forGlyphRange: NSRange(location: glyphIndex, length: 1))
        let lineRect = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil)
        let origin = textView.textContainerOrigin
        let y = origin.y + lineRect.minY
        let visibleHeight = scrollView.contentView.bounds.height
        let targetY = max(0, y - visibleHeight / 2 + lineRect.height / 2)
        let restingX = -(scrollView.verticalRulerView?.ruleThickness ?? 0)
        scrollView.contentView.scroll(to: NSPoint(x: restingX, y: targetY))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }
}

/// NSScrollView subclass that keeps the ruler gutter offset in place.
/// In SwiftUI-hosted view hierarchies the system does not always apply the
/// negative clip origin for the vertical ruler, so we enforce it during tiling.
final class JSONCodeScrollView: NSScrollView {
    override func tile() {
        super.tile()
        ScrollBarStyler.configure(self)
        if rulersVisible, let ruler = verticalRulerView, ruler.ruleThickness > 0 {
            var origin = contentView.bounds.origin
            if origin.x == 0 {
                origin.x = -ruler.ruleThickness
                contentView.setBoundsOrigin(origin)
            }
        }
    }

    /// AppKit 的滚动优化在部分情况下只会增量刷新标尺，行号会与正文错位/重叠；
    /// 每次滚动后都整块重绘标尺，确保行号和折叠箭头始终与正文对齐。
    override func reflectScrolledClipView(_ cView: NSClipView) {
        super.reflectScrolledClipView(cView)
        verticalRulerView?.needsDisplay = true
    }
}

/// NSClipView subclass that lets the document sit to the right of the overlay gutter.
/// `NSClipView` normally clamps the horizontal origin to `>= 0`, which would hide the
/// leading text under the ruler whenever the document is narrower than the viewport
/// or after a layout pass; restoring a negative resting origin keeps the left edge visible.
final class JSONCodeClipView: NSClipView {
    var leadingOffset: CGFloat = 0

    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var result = super.constrainBoundsRect(proposedBounds)
        if proposedBounds.origin.x <= 0, leadingOffset > 0 {
            result.origin.x = -leadingOffset
        }
        return result
    }
}

final class JSONCodeAppKitTextView: NSTextView {
    var visibleLineIDs: [Int] = []
    var visibleDepths: [Int] = []
    var collapsedLineIDs: Set<Int> = []
    var lineStartOffsets: [Int] = []
    var visibleLineLengths: [Int] = []
    var fullLines: [String] = []
    var foldEnds: [Int: Int] = [:]
    var isEditableMode = false
    var onToggleFold: ((Int) -> Void)?
    var onHoverLineID: ((Int?) -> Void)?
    var onTextChange: ((String) -> Void)?
    var onExpandAllFolds: (() -> Void)?
    private var nativeEditPending = false
    private var hoverTrackingArea: NSTrackingArea?
    private var isApplyingAutoPair = false

    override var acceptsFirstResponder: Bool { true }

    /// Show the caret in read-only JSON bodies when focused so users can see where
    /// selection starts (⌘A / drag / arrow keys).
    override var shouldDrawInsertionPoint: Bool {
        window?.firstResponder === self || super.shouldDrawInsertionPoint
    }

    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        if result {
            updateInsertionPointStateAndRestartTimer(true)
            needsDisplay = true
        }
        return result
    }

    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        if result {
            needsDisplay = true
        }
        return result
    }

    override func keyDown(with event: NSEvent) {
        // Support Windows-style Ctrl+A in the body editor as an alias for Select All.
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .control, event.charactersIgnoringModifiers?.lowercased() == "a" {
            selectAll(nil)
            return
        }
        if event.keyCode == 36 || event.keyCode == 76 { // Return / numeric keypad Enter
            if isEditable, !hasMarkedText(), !isApplyingAutoPair,
               !flags.contains(.shift), !flags.contains(.option), !flags.contains(.command), !flags.contains(.control) {
                if let result = JSONAutoIndenter.newline(in: string, selectedRange: selectedRange()) {
                    let selection = selectedRange()
                    isApplyingAutoPair = true
                    defer { isApplyingAutoPair = false }
                    insertText(result.replacement, replacementRange: selection)
                    let newLocation = min(selection.location + result.selectionOffsetInReplacement, (string as NSString).length)
                    setSelectedRange(NSRange(location: newLocation, length: 0))
                    return
                }
            }
        }
        if isEditable, !hasMarkedText(), !isApplyingAutoPair {
            if event.keyCode == 51 { // delete (backspace)
                let selection = selectedRange()
                if let range = JSONAutoPairer.backspaceDeletionRange(
                    in: string,
                    selectedRange: selection
                ) {
                    setSelectedRange(range)
                    deleteBackward(nil)
                    return
                }
            }
            if let characters = event.characters, characters.count == 1,
               let action = JSONAutoPairer.action(
                   forTyped: characters,
                   in: string,
                   selectedRange: selectedRange()
               ) {
                applyAutoPair(action)
                return
            }
        }
        super.keyDown(with: event)
    }

    private func applyAutoPair(_ action: JSONAutoPairer.Action) {
        switch action {
        case .moveCaret(let location):
            setSelectedRange(NSRange(location: location, length: 0))
        case .insert(let replacement, let selectionAfter):
            let selection = selectedRange()
            isApplyingAutoPair = true
            defer { isApplyingAutoPair = false }
            insertText(replacement, replacementRange: selection)
            if selectedRange() != selectionAfter {
                setSelectedRange(selectionAfter)
            }
        }
    }

    /// Normalizes full-width / Chinese IME punctuation into ASCII so typing JSON never
    /// produces characters that break parsing. Marked IME composition text is untouched.
    override func insertText(_ string: Any, replacementRange: NSRange) {
        if isEditable, !hasMarkedText(), !isApplyingAutoPair {
            if let plain = string as? String {
                // Only normalize + auto-pair single-typed characters. Multi-character
                // insertions (paste / drop / programmatic replace) must stay verbatim so
                // Chinese quotes and punctuation inside JSON string values are preserved.
                guard plain.count == 1 else {
                    super.insertText(plain, replacementRange: replacementRange)
                    return
                }
                let normalized = FullWidthPunctuationNormalizer.normalize(plain)
                let targetRange = replacementRange.location == NSNotFound
                    ? selectedRange()
                    : replacementRange
                if let action = JSONAutoPairer.action(
                    forTyped: normalized,
                    in: self.string,
                    selectedRange: targetRange
                ) {
                    applyAutoPair(action)
                    return
                }
                super.insertText(normalized, replacementRange: replacementRange)
                return
            }
            if let attributed = string as? NSAttributedString {
                guard attributed.string.count == 1 else {
                    super.insertText(attributed, replacementRange: replacementRange)
                    return
                }
                let normalized = FullWidthPunctuationNormalizer.normalize(attributed.string)
                if normalized != attributed.string {
                    super.insertText(normalized, replacementRange: replacementRange)
                    return
                }
            }
        }
        super.insertText(string, replacementRange: replacementRange)
    }

    override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool {
        if isEditableMode, !collapsedLineIDs.isEmpty {
            // 折叠状态下正文只是“可见行投影”，直接编辑无法一一映射回原始 JSON；
            // 先把折叠全部展开，再让用户继续编辑。
            onExpandAllFolds?()
            return false
        }
        return super.shouldChangeText(in: affectedCharRange, replacementString: replacementString)
    }

    override func didChangeText() {
        super.didChangeText()
        guard isEditableMode else { return }
        // 输入法组合输入（marked text）期间先不同步，等上屏后再随正常输入同步。
        guard !hasMarkedText() else { return }
        nativeEditPending = true
        onTextChange?(string)
    }

    func consumeNativeTextEdit() -> Bool {
        let pending = nativeEditPending
        nativeEditPending = false
        return pending
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window, !window.acceptsMouseMovedEvents {
            window.acceptsMouseMovedEvents = true
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        onHoverLineID?(hoveredSourceLineID(for: event))
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onHoverLineID?(nil)
    }

    override func mouseDown(with event: NSEvent) {
        if let sourceID = hoveredSourceLineID(for: event), collapsedLineIDs.contains(sourceID) {
            onToggleFold?(sourceID)
            return
        }
        super.mouseDown(with: event)
    }

    override func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        let selection = selectedRange()
        guard selection.length > 0, !fullLines.isEmpty else {
            return super.writeSelection(to: pboard, types: types)
        }
        let displayed = (string as NSString).substring(with: selection)
        let expanded = JSONCodeSelectionExpander.expandedText(
            visibleLineIDs: visibleLineIDs,
            visibleLineLengths: visibleLineLengths,
            lineStartOffsets: lineStartOffsets,
            collapsedLineIDs: collapsedLineIDs,
            foldEnds: foldEnds,
            fullLines: fullLines,
            selection: selection
        )
        guard expanded != displayed else {
            return super.writeSelection(to: pboard, types: types)
        }
        pboard.clearContents()
        pboard.setString(expanded, forType: .string)
        return true
    }

    func hoveredSourceLineID(for event: NSEvent) -> Int? {
        let point = convert(event.locationInWindow, from: nil)
        guard let index = visibleLineIndex(forViewPoint: point), visibleLineIDs.indices.contains(index) else {
            return nil
        }
        return visibleLineIDs[index]
    }

    func visibleLineIndex(forViewPoint point: NSPoint) -> Int? {
        guard !visibleLineIDs.isEmpty, let layoutManager, let textContainer else { return nil }
        let origin = textContainerOrigin
        let containerPoint = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
        let glyphIndex = layoutManager.glyphIndex(for: containerPoint, in: textContainer)
        let characterIndex = layoutManager.characterIndexForGlyph(at: glyphIndex)
        return visibleLineIndex(forCharacterIndex: characterIndex)
    }

    func visibleLineIndex(forCharacterIndex characterIndex: Int) -> Int {
        guard !lineStartOffsets.isEmpty else { return 0 }
        var low = 0
        var high = lineStartOffsets.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if lineStartOffsets[mid] <= characterIndex {
                low = mid
            } else {
                high = mid - 1
            }
        }
        return low
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let layoutManager, let textContainer, !visibleLineIDs.isEmpty else { return }
        let origin = textContainerOrigin
        let glyphRange = layoutManager.glyphRange(forBoundingRect: rect, in: textContainer)
        var glyphIndex = glyphRange.location
        let drawWidth = max(bounds.width, rect.width)
        while glyphIndex < NSMaxRange(glyphRange) {
            var effective = NSRange(location: 0, length: 0)
            let lineRect = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: &effective)
            let characterIndex = layoutManager.characterIndexForGlyph(at: glyphIndex)
            let lineIndex = visibleLineIndex(forCharacterIndex: characterIndex)
            guard visibleLineIDs.indices.contains(lineIndex) else { break }
            let sourceID = visibleLineIDs[lineIndex]
            let y = origin.y + lineRect.minY
            if collapsedLineIDs.contains(sourceID) {
                NSColor(Theme.tabSelectedFill).setFill()
                NSRect(x: 0, y: y, width: drawWidth, height: lineRect.height).fill()
            } else {
                let depth = lineIndex < visibleDepths.count ? min(max(0, visibleDepths[lineIndex]), 20) : 0
                if depth > 0 {
                    NSColor(Theme.codeIndentGuide).setFill()
                    for level in 0..<depth {
                        let x = origin.x + 6 + CGFloat(level) * JSONCodeLayout.indentSpacing
                        NSRect(x: x, y: y, width: 1, height: lineRect.height).fill()
                    }
                }
            }
            if effective.length == 0 { break }
            glyphIndex = NSMaxRange(effective)
        }
    }
}

final class JSONCodeGutterRulerView: NSRulerView {
    static let thickness: CGFloat = 52

    weak var textView: JSONCodeAppKitTextView?
    var visibleLineIDs: [Int] = []
    var collapsedIDs: Set<Int> = []
    var foldableIDs: Set<Int> = []
    var onToggleFold: ((Int) -> Void)?
    var onHoverLineID: ((Int?) -> Void)?
    private var hoverTrackingArea: NSTrackingArea?

    private let numberFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)

    override var requiredThickness: CGFloat { Self.thickness }
    override var isOpaque: Bool { true }

    /// NSRulerView 会把整块脏区（包含滚动视图上方搜索栏对应的负坐标区域）交给
    /// `drawHashMarksAndLabels` 且不按自身 bounds 裁剪，直接绘制分隔线会“漏”到
    /// 上方搜索栏。这里把标尺绘制严格裁剪到自己的 bounds 内。
    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current else {
            super.draw(dirtyRect)
            return
        }
        context.saveGraphicsState()
        NSBezierPath(rect: bounds).addClip()
        super.draw(dirtyRect)
        context.restoreGraphicsState()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        guard let textView else {
            onHoverLineID?(nil)
            return
        }
        let textPoint = textView.convert(event.locationInWindow, from: nil)
        if let lineIndex = textView.visibleLineIndex(forViewPoint: textPoint),
           visibleLineIDs.indices.contains(lineIndex) {
            onHoverLineID?(visibleLineIDs[lineIndex])
        } else {
            onHoverLineID?(nil)
        }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        guard let textView else {
            onHoverLineID?(nil)
            return
        }
        let textPoint = textView.convert(event.locationInWindow, from: nil)
        if !textView.bounds.contains(textPoint) {
            onHoverLineID?(nil)
        }
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        NSColor(Theme.codeBackground).setFill()
        bounds.fill()
        NSColor(Theme.hairline).setFill()
        NSRect(x: bounds.maxX - 0.5, y: bounds.minY, width: 0.5, height: bounds.height).fill()

        guard let textView,
              let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer,
              !visibleLineIDs.isEmpty else {
            return
        }

        let visibleRect = scrollView?.contentView.bounds ?? bounds
        let relativePoint = convert(NSPoint.zero, from: textView)
        let containerOrigin = textView.textContainerOrigin
        let glyphRange = layoutManager.glyphRange(forBoundingRect: visibleRect, in: textContainer)
        let numberColor = NSColor(Theme.textTertiary)
        let chevronColor = NSColor(Theme.icon)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: numberFont,
            .foregroundColor: numberColor
        ]

        var glyphIndex = glyphRange.location
        while glyphIndex < NSMaxRange(glyphRange) {
            var effective = NSRange(location: 0, length: 0)
            let lineRect = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: &effective)
            let characterIndex = layoutManager.characterIndexForGlyph(at: glyphIndex)
            let lineIndex = textView.visibleLineIndex(forCharacterIndex: characterIndex)
            guard visibleLineIDs.indices.contains(lineIndex) else { break }
            let sourceID = visibleLineIDs[lineIndex]
            let y = relativePoint.y + containerOrigin.y + lineRect.minY
            if y + lineRect.height >= bounds.minY && y <= bounds.maxY {
                if foldableIDs.contains(sourceID) {
                    let collapsed = collapsedIDs.contains(sourceID)
                    let box = NSRect(x: 5, y: y + (lineRect.height - 9) / 2, width: 9, height: 9)
                    let path = NSBezierPath()
                    if collapsed {
                        path.move(to: NSPoint(x: box.minX + 2, y: box.maxY - 1))
                        path.line(to: NSPoint(x: box.maxX - 1, y: box.midY))
                        path.line(to: NSPoint(x: box.minX + 2, y: box.minY + 1))
                    } else {
                        path.move(to: NSPoint(x: box.minX, y: box.minY + 2))
                        path.line(to: NSPoint(x: box.midX, y: box.maxY - 1))
                        path.line(to: NSPoint(x: box.maxX, y: box.minY + 2))
                    }
                    path.lineWidth = 1.5
                    path.lineCapStyle = .round
                    path.lineJoinStyle = .round
                    chevronColor.setStroke()
                    path.stroke()
                }
                let label = "\(sourceID + 1)" as NSString
                let size = label.size(withAttributes: attributes)
                label.draw(
                    at: NSPoint(x: bounds.maxX - size.width - 7, y: y + max(0, (lineRect.height - size.height) / 2)),
                    withAttributes: attributes
                )
            }
            if effective.length == 0 { break }
            glyphIndex = NSMaxRange(effective)
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let textView else {
            super.mouseDown(with: event)
            return
        }
        let textPoint = textView.convert(event.locationInWindow, from: nil)
        let rulerPoint = convert(event.locationInWindow, from: nil)
        if rulerPoint.x <= 20,
           let lineIndex = textView.visibleLineIndex(forViewPoint: textPoint),
           visibleLineIDs.indices.contains(lineIndex) {
            let sourceID = visibleLineIDs[lineIndex]
            if foldableIDs.contains(sourceID) {
                onToggleFold?(sourceID)
                return
            }
        }
        super.mouseDown(with: event)
    }
}
