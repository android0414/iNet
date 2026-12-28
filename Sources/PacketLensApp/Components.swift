import AppKit
import Foundation
import PacketLensCore
import SwiftUI

struct BrandMarkView: View {
    let size: CGFloat

    private var brandGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color(red: 0.91, green: 0.42, blue: 0.0),
                Color(red: 1.0, green: 0.70, blue: 0.13)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)
                .fill(Color.white)
            RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)
                .strokeBorder(brandGradient, lineWidth: max(1, size * 0.04))
            Text("iNet")
                .font(.custom("SnellRoundhand-Black", size: size * 0.52))
                .foregroundStyle(brandGradient)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .frame(maxWidth: size * 0.86)
                .offset(y: size >= 40 ? -size * 0.06 : 0)
            if size >= 40 {
                Text(">_")
                    .font(.system(size: size * 0.15, weight: .bold, design: .monospaced))
                    .foregroundStyle(brandGradient)
                    .offset(x: size * 0.24, y: size * 0.25)
            }
        }
        .frame(width: size, height: size)
        .shadow(color: Color(red: 1.0, green: 0.52, blue: 0.04).opacity(0.18), radius: size * 0.08, y: size * 0.02)
    }
}

struct MethodBadge: View {
    let method: String
    let kind: CaptureKind
    var showsBackground: Bool = true

    init(method: String, kind: CaptureKind, showsBackground: Bool = true) {
        self.method = method
        self.kind = kind
        self.showsBackground = showsBackground
    }

    var body: some View {
        Text(method.uppercased())
            .font(.system(size: method.count > 5 ? 9.2 : 10.5, weight: .semibold, design: .monospaced))
            .foregroundStyle(showsBackground ? Theme.badgeText : Theme.textPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(.horizontal, showsBackground ? 7 : 0)
            .padding(.vertical, showsBackground ? 3.5 : 0)
            .background(
                showsBackground ? Theme.badgeBackground : Color.clear,
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
    }
}

struct StatusBadge: View {
    let flow: CaptureFlow
    var prominent: Bool = false

    init(flow: CaptureFlow, prominent: Bool = false) {
        self.flow = flow
        self.prominent = prominent
    }

    var body: some View {
        Text(flow.statusText)
            .font(.system(size: prominent ? 12.5 : 10.8, weight: .semibold, design: .monospaced))
            .foregroundStyle(prominent ? Color.white : color)
            .padding(.horizontal, prominent ? 9 : 0)
            .padding(.vertical, prominent ? 4 : 0)
            .background(prominent ? fillColor : Color.clear, in: Capsule())
    }

    private var color: Color {
        if flow.state == .failed || flow.errorMessage != nil { return Theme.red }
        if flow.isActive { return Theme.accent }
        guard let status = flow.statusCode else { return .secondary }
        switch status {
        case 100..<300: return Theme.green
        case 300..<400: return Theme.statusRedirect
        case 400..<500: return Theme.orange
        default: return Theme.red
        }
    }

    private var fillColor: Color {
        if flow.state == .failed || flow.errorMessage != nil { return Theme.red }
        if flow.isActive { return Theme.accent }
        guard let status = flow.statusCode else { return Theme.textSecondary }
        switch status {
        case 100..<300: return Theme.green
        case 300..<400: return Theme.statusRedirect
        case 400..<500: return Theme.orange
        default: return Theme.red
        }
    }
}

struct SchemePill: View {
    let flow: CaptureFlow

    var body: some View {
        Text(label)
            .font(.system(size: 9.2, weight: .semibold, design: .monospaced))
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(Theme.subtleFill, in: Capsule())
    }

    private var label: String {
        if flow.isActive { return "ACTIVE" }
        if flow.kind == .tunnel { return "CONNECT" }
        if flow.kind == .websocket { return "WS" }
        return flow.scheme.uppercased()
    }

}

struct CopyIconButton: View {
    let valueProvider: () -> String
    @State private var copied = false

    init(value: String) {
        valueProvider = { value }
    }

    init(valueProvider: @escaping () -> String) {
        self.valueProvider = valueProvider
    }

    var body: some View {
        Button {
            let value = valueProvider()
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(value, forType: .string)
            copied = true
            Task {
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                copied = false
            }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(copied ? Theme.green : Theme.icon)
                .frame(width: 24, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(copied ? "已复制" : "复制")
    }
}

struct ShortcutKeyBadge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(Color.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}

struct SectionCard<Content: View>: View {
    let title: String
    let subtitle: String?
    let content: () -> Content

    init(title: String, subtitle: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            content()
        }
        .padding(14)
        .background(Theme.panelBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 0.5)
        )
    }
}

struct DetailInfoRow: View {
    let label: String
    let value: String
    var monospaced = false
    var selectable = true

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 92, alignment: .leading)
            Text(value)
                .font(monospaced ? .system(size: 12, design: .monospaced) : .system(size: 12))
                .foregroundStyle(Theme.textPrimary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct HeadersTableView: View {
    let headers: [HTTPHeader]
    let masked: Bool
    @State private var hoveredIndex: Int?
    @State private var selectedIndex: Int?

    var body: some View {
        if headers.isEmpty {
            Text("没有 Header")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8)
        } else {
            VStack(spacing: 0) {
                ForEach(Array(headers.enumerated()), id: \.offset) { index, header in
                    let displayValue = masked ? SensitiveMasking.maskedValue(name: header.name, value: header.value) : header.value
                    HStack(alignment: .top, spacing: 12) {
                        Text(header.name)
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(Theme.keyText)
                            .frame(width: 158, alignment: .leading)
                        Text(displayValue)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(Theme.valueText)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        selectedIndex == index
                            ? Theme.rowSelected
                            : (hoveredIndex == index ? Theme.subtleFill : Color.clear)
                    )
                    .contentShape(Rectangle())
                    .onTapGesture {
                        selectedIndex = index
                    }
                    .onHover { isHovering in
                        hoveredIndex = isHovering ? index : nil
                    }
                    .contextMenu {
                        Button("复制 Key") {
                            selectedIndex = index
                            copyToPasteboard(header.name)
                        }
                        Button("复制 Value") {
                            selectedIndex = index
                            copyToPasteboard(displayValue)
                        }
                    }
                    if index < headers.count - 1 {
                        Divider().opacity(0.45).padding(.leading, 12)
                    }
                }
            }
            .background(Theme.panelBackground)
        }
    }

    private func copyToPasteboard(_ value: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(value, forType: .string)
    }
}

struct InspectorKeyValueTable: View {
    let rows: [KeyValuePair]
    let emptyText: String
    let showsHeader: Bool
    let keyHeader: String
    @State private var hoveredRowID: UUID?
    @State private var selectedRowID: UUID?

    init(
        rows: [KeyValuePair],
        emptyText: String,
        showsHeader: Bool = false,
        keyHeader: String = "名称"
    ) {
        self.rows = rows
        self.emptyText = emptyText
        self.showsHeader = showsHeader
        self.keyHeader = keyHeader
    }

    var body: some View {
        if rows.isEmpty {
            Text(emptyText)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
        } else {
            VStack(spacing: 0) {
                if showsHeader {
                    HStack(spacing: 10) {
                        Text(keyHeader)
                            .frame(width: keyColumnWidth, alignment: .leading)
                        Text("值")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(Theme.panelHeaderBackground)
                    Divider().opacity(0.45)
                }
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    HStack(alignment: .top, spacing: 10) {
                        Text(row.key)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(Theme.keyText)
                            .frame(width: keyColumnWidth, alignment: .leading)
                            .lineLimit(3)
                        Text(row.value)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Theme.valueText)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6.5)
                    .background(rowBackground(for: row.id))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        selectedRowID = row.id
                    }
                    .onHover { isHovering in
                        hoveredRowID = isHovering ? row.id : nil
                    }
                    .contextMenu {
                        Button("复制 Key") {
                            selectedRowID = row.id
                            copyToPasteboard(row.key)
                        }
                        Button("复制 Value") {
                            selectedRowID = row.id
                            copyToPasteboard(row.value)
                        }
                    }
                    if index < rows.count - 1 {
                        Divider().opacity(0.28)
                    }
                }
            }
            .background(Theme.panelBackground)
        }
    }

    private func rowBackground(for id: UUID) -> Color {
        if selectedRowID == id {
            return Theme.rowSelected
        }
        return hoveredRowID == id ? Theme.subtleFill : Color.clear
    }

    /// 键列宽度按当前行里最长的键自适应（上下限 96...240），避免长字段名被截断或折行。
    private var keyColumnWidth: CGFloat {
        let longest = rows.map { $0.key.unicodeScalars.reduce(0) { $0 + ($1.value > 0x2E80 ? 2 : 1) } }.max() ?? 0
        let estimated = CGFloat(longest) * 6.7 + 12
        return min(max(96, estimated), 240)
    }

    private func copyToPasteboard(_ value: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(value, forType: .string)
    }
}

struct InspectorTextView: View {
    let text: String
    let placeholder: String
    var focusToken: Int = 0

    var body: some View {
        if text.isEmpty {
            Text(placeholder)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 90, alignment: .center)
                .padding(12)
                .background(Theme.subtleFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else {
            MonospacedTextEditor(text: text, focusToken: focusToken)
            .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Theme.hairline, lineWidth: 0.5)
            )
        }
    }
}

private struct MonospacedTextEditor: NSViewRepresentable {
    let text: String
    var focusToken: Int = 0

    final class Coordinator {
        var lastText: String?
        var lastFocusToken = Int.min
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        let textView = InspectorSelectableTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 200))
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
        configure(textView)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? InspectorSelectableTextView else { return }
        if focusToken != context.coordinator.lastFocusToken {
            context.coordinator.lastFocusToken = focusToken
            if focusToken > 0 {
                DispatchQueue.main.async { [weak textView] in
                    guard let textView, let window = textView.window else { return }
                    window.makeFirstResponder(textView)
                    textView.updateInsertionPointStateAndRestartTimer(true)
                }
            }
        }
        guard context.coordinator.lastText != text else { return }
        textView.string = text
        context.coordinator.lastText = text
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private func configure(_ textView: NSTextView) {
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.drawsBackground = false
        textView.font = .monospacedSystemFont(ofSize: 10.8, weight: .regular)
        textView.textColor = .labelColor
        textView.insertionPointColor = NSColor(Theme.textPrimary)
        textView.textContainerInset = NSSize(width: 10, height: 10)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = true
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = false
        textView.allowsUndo = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.usesFindBar = false
    }
}

/// Read-only selectable NSTextView for inspector bodies; supports Ctrl+A as Select All
/// in addition to the standard ⌘A shortcut.
final class InspectorSelectableTextView: NSTextView {
    /// Read-only text views suppress the insertion caret by default; show it while
    /// focused so clicking Body makes the caret position visible for selection/copying.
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
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .control, event.charactersIgnoringModifiers?.lowercased() == "a" {
            selectAll(nil)
            return
        }
        super.keyDown(with: event)
    }
}

struct BodyViewer: View {
    let title: String
    let payload: HTTPBody
    let contentType: String?

    init(title: String, body: HTTPBody, contentType: String?) {
        self.title = title
        self.payload = body
        self.contentType = contentType
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                if let contentType, !contentType.isEmpty {
                    Text(contentType)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Theme.subtleFill, in: Capsule())
                }
                Spacer()
                if payload.isTruncated {
                    Label("已截断", systemImage: "scissors")
                        .font(.caption)
                        .foregroundStyle(Theme.orange)
                }
                Text(DisplayFormatter.bytes(payload.byteCount))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                CopyIconButton(value: copyValue)
            }

            if payload.isEmpty {
                Text("没有正文内容")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 70, alignment: .center)
                    .background(Theme.subtleFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                if payload.isTruncated {
                    HStack(spacing: 8) {
                        Image(systemName: "info.circle")
                        Text("仅保留前 \(DisplayFormatter.bytes(payload.data.count))，原始大小 \(DisplayFormatter.bytes(payload.byteCount))。")
                        Spacer()
                    }
                    .font(.caption)
                    .foregroundStyle(Theme.orange)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Theme.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                ScrollView([.vertical, .horizontal]) {
                    Text(rendered)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                }
                .frame(minHeight: 150, maxHeight: 460)
                .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Theme.hairline, lineWidth: 0.5)
                )
            }
        }
    }

    private var copyValue: String {
        payload.utf8Text ?? hexDump
    }

    private var rendered: String {
        if let text = payload.utf8Text {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let looksLikeJSON = trimmed.hasPrefix("{") || trimmed.hasPrefix("[")
            let isJSONType = contentType?.lowercased().contains("json") ?? false
            if looksLikeJSON || isJSONType,
               let data = text.data(using: .utf8),
               let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
               let prettyData = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
               let pretty = String(data: prettyData, encoding: .utf8) {
                return pretty
            }
            return text
        }
        return hexDump
    }

    private var hexDump: String {
        let bytes = Array(payload.data.prefix(1_024))
        guard !bytes.isEmpty else { return "" }
        return stride(from: 0, to: bytes.count, by: 16).map { offset in
            let slice = bytes[offset..<min(offset + 16, bytes.count)]
            let hex = slice.map { String(format: "%02X", $0) }.joined(separator: " ")
            let ascii = slice.map { byte -> String in
                (32...126).contains(byte) ? String(Character(UnicodeScalar(byte))) : "."
            }.joined()
            let offsetText = String(format: "%06X", UInt32(offset))
            let paddedHex = hex.padding(toLength: 47, withPad: " ", startingAt: 0)
            return "\(offsetText)  \(paddedHex)  \(ascii)"
        }.joined(separator: "\n")
    }
}

struct AnnotationCard: View {
    let annotation: PluginAnnotation

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: iconName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 28, height: 28)
                .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(annotation.title)
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text(annotation.severity.displayName)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(color)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(color.opacity(0.12), in: Capsule())
                }
                Text(annotation.detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                HStack(spacing: 10) {
                    Label(annotation.pluginName, systemImage: "puzzlepiece.extension")
                    Text(annotation.category)
                        .font(.system(size: 10.5, design: .monospaced))
                }
                .font(.caption)
                .foregroundStyle(.tertiary)
            }
        }
        .padding(12)
        .background(Theme.panelBackground, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 0.5)
        )
    }

    private var color: Color {
        switch annotation.severity {
        case .info: return Theme.accent
        case .success: return Theme.green
        case .warning: return Theme.orange
        case .error: return Theme.red
        }
    }

    private var iconName: String {
        switch annotation.severity {
        case .info: return "info.circle.fill"
        case .success: return "checkmark.seal.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }
}

struct MetricCard: View {
    let title: String
    let value: String
    let systemImage: String
    let color: Color

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 30, height: 30)
                .background(Theme.subtleFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                Text(value)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(11)
        .background(Theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 0.5)
        )
    }
}
