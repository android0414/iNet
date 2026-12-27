import AppKit
import SwiftUI

/// A monospaced AppKit text editor with a scroll-synchronized line number gutter.
struct LineNumberedTextEditor: NSViewRepresentable {
    @Binding var text: String
    var isEditable: Bool = true
    var fontSize: CGFloat = 11.5

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: LineNumberedTextEditor
        var isUpdating = false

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
        let scrollView = NSTextView.scrollableTextView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.scrollerStyle = .overlay

        guard let textView = scrollView.documentView as? NSTextView else {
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
        guard let textView = scrollView.documentView as? NSTextView else { return }
        textView.isEditable = isEditable
        textView.font = .monospacedSystemFont(ofSize: fontSize, weight: .regular)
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
