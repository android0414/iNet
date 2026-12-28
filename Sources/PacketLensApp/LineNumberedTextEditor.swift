import PacketLensCore
import AppKit
import SwiftUI

/// A monospaced AppKit text editor with a scroll-synchronized line number gutter.
struct LineNumberedTextEditor: NSViewRepresentable {
    @Binding var text: String
    var isEditable: Bool = true
    var fontSize: CGFloat = 11.5
    var focusToken: Int = 0

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: LineNumberedTextEditor
        var isUpdating = false
        var lastFocusToken = Int.min

        init(_ parent: LineNumberedTextEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard !isUpdating, let textView = notification.object as? NSTextView else { return }
            let newValue = textView.string
            if newValue != parent.text {
                parent.text = newValue
            }
            refreshRuler(for: textView)
        }

        private func refreshRuler(for textView: NSTextView) {
            if let scrollView = textView.enclosingScrollView {
                scrollView.verticalRulerView?.needsDisplay = true
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        let textView = PunctuationNormalizingTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 200))
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = true
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = false
        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.scrollerStyle = .overlay

        guard let textView = scrollView.documentView as? PunctuationNormalizingTextView else {
            return scrollView
        }
        configure(textView, coordinator: context.coordinator)

        let ruler = LineNumberRulerView(scrollView: scrollView, orientation: .verticalRuler)
        ruler.clientView = textView
        ruler.textView = textView
        ruler.ruleThickness = 36
        scrollView.verticalRulerView = ruler
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true
        textView.string = text
        ruler.needsDisplay = true
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? PunctuationNormalizingTextView else { return }
        textView.isEditable = isEditable
        textView.font = .monospacedSystemFont(ofSize: fontSize, weight: .regular)
        if focusToken != context.coordinator.lastFocusToken {
            context.coordinator.lastFocusToken = focusToken
            if focusToken > 0 {
                DispatchQueue.main.async { [weak textView] in
                    guard let textView, let window = textView.window else { return }
                    window.makeFirstResponder(textView)
                }
            }
        }
        if textView.string != text {
            context.coordinator.isUpdating = true
            let selectedRanges = textView.selectedRanges
            textView.string = text
            if isEditable {
                textView.selectedRanges = selectedRanges.filter { nsRange in
                    nsRange.rangeValue.location <= (text as NSString).length
                }
            }
            context.coordinator.isUpdating = false
        }
        scrollView.verticalRulerView?.needsDisplay = true
    }

    private func configure(_ textView: NSTextView, coordinator: Coordinator) {
        textView.delegate = coordinator
        textView.isEditable = isEditable
        textView.isSelectable = true
        textView.isRichText = false
        textView.drawsBackground = false
        textView.font = .monospacedSystemFont(ofSize: fontSize, weight: .regular)
        textView.textColor = NSColor(Theme.textPrimary)
        textView.insertionPointColor = NSColor(Theme.accent)
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = true
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.containerSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.textContainer?.widthTracksTextView = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        if #available(macOS 13.0, *) {
            textView.isIncrementalSearchingEnabled = false
            textView.usesFindBar = false
        }
    }
}

/// Editable NSTextView used by replay / breakpoint / mock editors. It converts full-width
/// Chinese IME punctuation into ASCII symbols while leaving marked composition text alone.
final class PunctuationNormalizingTextView: NSTextView {
    private var isApplyingAutoPair = false

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .control, event.charactersIgnoringModifiers?.lowercased() == "a" {
            selectAll(nil)
            return
        }
        if isEditable, !hasMarkedText(), !isApplyingAutoPair {
            if event.keyCode == 51 { // delete (backspace)
                if let range = JSONAutoPairer.backspaceDeletionRange(
                    in: string,
                    selectedRange: selectedRange()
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

    override func insertText(_ string: Any, replacementRange: NSRange) {
        if !hasMarkedText(), !isApplyingAutoPair {
            if let plain = string as? String {
                let normalized = FullWidthPunctuationNormalizer.normalize(plain)
                let targetRange = replacementRange.location == NSNotFound
                    ? selectedRange()
                    : replacementRange
                if isEditable, let action = JSONAutoPairer.action(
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
                let normalized = FullWidthPunctuationNormalizer.normalize(attributed.string)
                if normalized != attributed.string {
                    super.insertText(normalized, replacementRange: replacementRange)
                    return
                }
            }
        }
        super.insertText(string, replacementRange: replacementRange)
    }

    override func didChangeText() {
        super.didChangeText()
        guard !hasMarkedText(), FullWidthPunctuationNormalizer.containsFullWidthPunctuation(string) else { return }
        let normalized = FullWidthPunctuationNormalizer.normalize(string)
        guard normalized != string else { return }
        let selection = selectedRange()
        string = normalized
        let length = (string as NSString).length
        setSelectedRange(NSRange(location: min(selection.location, length), length: 0))
    }
}

final class LineNumberRulerView: NSRulerView {
    weak var textView: NSTextView?
    private let numberFont = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .regular)

    override var requiredThickness: CGFloat { 36 }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        NSColor(Theme.codeBackground).setFill()
        bounds.fill()
        NSColor(Theme.hairline).setFill()
        NSRect(x: bounds.maxX - 0.5, y: bounds.minY, width: 0.5, height: bounds.height).fill()

        guard let textView,
              let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer else {
            return
        }

        let visibleRect = scrollView?.contentView.bounds ?? bounds
        let relativePoint = convert(NSPoint.zero, from: textView)
        let glyphRange = layoutManager.glyphRange(forBoundingRect: visibleRect, in: textContainer)
        let string = textView.string as NSString
        let characterStart = layoutManager.characterIndexForGlyph(at: glyphRange.location)
        var lineNumber = 1
        if characterStart > 0 {
            let prefix = string.substring(to: min(characterStart, string.length)) as NSString
            let newline = UInt16(10)
            var index = 0
            while index < prefix.length {
                if prefix.character(at: index) == newline {
                    lineNumber += 1
                }
                index += 1
            }
        }

        let color = NSColor(Theme.textTertiary)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: numberFont,
            .foregroundColor: color
        ]

        if glyphRange.length == 0 {
            let label = "1" as NSString
            let size = label.size(withAttributes: attributes)
            let y = relativePoint.y + textView.textContainerInset.height
            label.draw(
                at: NSPoint(x: bounds.maxX - size.width - 7, y: y),
                withAttributes: attributes
            )
            return
        }

        var glyphIndex = glyphRange.location
        while glyphIndex < NSMaxRange(glyphRange) {
            var effectiveRange = NSRange(location: 0, length: 0)
            let lineRect = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: &effectiveRange)
            let y = relativePoint.y + lineRect.minY + textView.textContainerInset.height
            if y + lineRect.height >= bounds.minY && y <= bounds.maxY {
                let label = "\(lineNumber)" as NSString
                let size = label.size(withAttributes: attributes)
                let drawPoint = NSPoint(
                    x: bounds.maxX - size.width - 7,
                    y: y + max(0, (lineRect.height - size.height) / 2)
                )
                label.draw(at: drawPoint, withAttributes: attributes)
            }
            lineNumber += 1
            glyphIndex = NSMaxRange(effectiveRange)
            if effectiveRange.length == 0 { break }
        }
    }
}
