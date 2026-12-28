import AppKit
import Combine
import PacketLensCore
import SwiftUI

/// 二级窗口（原 sheet）的种类，用于管理独立窗口的标题、默认尺寸和最小尺寸。
enum PanelKind: String, Hashable {
    case pluginCenter
    case certificate
    case mapLocalManager
    case mapLocalEditor
    case mapRemoteManager
    case mapRemoteEditor
    case networkConditionsManager
    case networkConditionEditor
    case breakpointManager
    case breakpointEditor
    case noteEditor
    case replayEditor
    case mcpGuide
    case pluginExtensionGuide
    case proxyPort

    var title: String {
        switch self {
        case .pluginCenter: return "插件中心"
        case .certificate: return "HTTPS 根证书"
        case .mapLocalManager: return "本地映射"
        case .mapLocalEditor: return "本地映射编辑器"
        case .mapRemoteManager: return "远程映射"
        case .mapRemoteEditor: return "远程映射编辑器"
        case .networkConditionsManager: return "网络条件"
        case .networkConditionEditor: return "网络条件编辑器"
        case .breakpointManager: return "断点规则"
        case .breakpointEditor: return "断点规则编辑器"
        case .noteEditor: return "备注"
        case .replayEditor: return "编辑并重复"
        case .mcpGuide: return "MCP 使用说明与示例"
        case .pluginExtensionGuide: return "扩展插件：内置与外置"
        case .proxyPort: return "更改代理端口"
        }
    }

    var defaultSize: NSSize {
        switch self {
        case .pluginCenter: return NSSize(width: 780, height: 640)
        case .certificate: return NSSize(width: 760, height: 760)
        case .mapLocalManager: return NSSize(width: 1_000, height: 620)
        case .mapLocalEditor: return NSSize(width: 860, height: 780)
        case .mapRemoteManager: return NSSize(width: 1_000, height: 620)
        case .mapRemoteEditor: return NSSize(width: 780, height: 610)
        case .networkConditionsManager: return NSSize(width: 920, height: 560)
        case .networkConditionEditor: return NSSize(width: 820, height: 480)
        case .breakpointManager: return NSSize(width: 1_000, height: 580)
        case .breakpointEditor: return NSSize(width: 720, height: 450)
        case .noteEditor: return NSSize(width: 560, height: 360)
        case .replayEditor: return NSSize(width: 1_160, height: 740)
        case .mcpGuide: return NSSize(width: 860, height: 680)
        case .pluginExtensionGuide: return NSSize(width: 860, height: 640)
        case .proxyPort: return NSSize(width: 600, height: 560)
        }
    }

    var minimumSize: NSSize {
        switch self {
        case .pluginCenter: return NSSize(width: 640, height: 520)
        case .certificate: return NSSize(width: 620, height: 620)
        case .mapLocalManager: return NSSize(width: 760, height: 480)
        case .mapLocalEditor: return NSSize(width: 700, height: 600)
        case .mapRemoteManager: return NSSize(width: 760, height: 480)
        case .mapRemoteEditor: return NSSize(width: 640, height: 500)
        case .networkConditionsManager: return NSSize(width: 720, height: 440)
        case .networkConditionEditor: return NSSize(width: 680, height: 420)
        case .breakpointManager: return NSSize(width: 760, height: 460)
        case .breakpointEditor: return NSSize(width: 600, height: 400)
        case .noteEditor: return NSSize(width: 440, height: 280)
        case .replayEditor: return NSSize(width: 900, height: 600)
        case .mcpGuide: return NSSize(width: 680, height: 480)
        case .pluginExtensionGuide: return NSSize(width: 680, height: 460)
        case .proxyPort: return NSSize(width: 520, height: 480)
        }
    }
}

private struct PanelDismissOverrideKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

extension EnvironmentValues {
    var panelDismissOverride: (() -> Void)? {
        get { self[PanelDismissOverrideKey.self] }
        set { self[PanelDismissOverrideKey.self] = newValue }
    }
}

/// 在独立窗口里调用 dismiss() 时关闭窗口；仍处于 SwiftUI sheet 环境时回退到系统实现。
@propertyWrapper
struct PanelDismiss: DynamicProperty {
    @Environment(\.dismiss) private var swiftUIDismiss
    @Environment(\.panelDismissOverride) private var override

    var wrappedValue: PanelDismissAction {
        PanelDismissAction(swiftUIDismiss: swiftUIDismiss, override: override)
    }
}

struct PanelDismissAction {
    let swiftUIDismiss: DismissAction
    let override: (() -> Void)?

    func callAsFunction() {
        if let override {
            override()
        } else {
            swiftUIDismiss()
        }
    }
}

/// 把 SwiftUI 内容放进标准 macOS 二级窗口：系统红黄绿按钮、可最小化、可缩放。
@MainActor
final class PanelWindowController: NSObject, NSWindowDelegate {
    static let shared = PanelWindowController()

    private var windows: [PanelKind: NSWindow] = [:]
    private var closeHandlers: [PanelKind: () -> Void] = [:]
    private var appearanceCancellables: [PanelKind: AnyCancellable] = [:]
    private let autosavePrefix = "PacketLens.Panel."

    private override init() {
        super.init()
    }

    func isVisible(_ kind: PanelKind) -> Bool {
        windows[kind]?.isVisible == true
    }

    func show<Content: View>(
        _ kind: PanelKind,
        model: AppModel,
        parent: NSWindow? = nil,
        title: String? = nil,
        onClose: @escaping () -> Void = {},
        @ViewBuilder content: () -> Content
    ) {
        if let existing = windows[kind] {
            closeHandlers[kind] = nil
            existing.delegate = nil
            existing.close()
            windows[kind] = nil
            appearanceCancellables[kind]?.cancel()
            appearanceCancellables[kind] = nil
        }

        let root = PanelHostRoot(kind: kind, model: model, content: content())
        let hosting = NSHostingView(rootView: AnyView(root))
        hosting.wantsLayer = true

        let styleMask: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: kind.defaultSize),
            styleMask: styleMask,
            backing: .buffered,
            defer: false
        )
        window.title = title ?? kind.title
        window.titleVisibility = .visible
        window.titlebarAppearsTransparent = false
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.minSize = kind.minimumSize
        window.contentMinSize = kind.minimumSize
        window.collectionBehavior = [.managed, .participatesInCycle]
        window.isRestorable = false
        window.contentView = hosting
        window.delegate = self
        let autosaveName = autosavePrefix + kind.rawValue
        let hasSavedFrame = UserDefaults.standard.string(forKey: "NSWindow Frame \(autosaveName)") != nil
        window.setFrameAutosaveName(autosaveName)

        applyAppearance(model.appearance, to: window)
        appearanceCancellables[kind] = model.$appearance
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak window] appearance in
                guard let window else { return }
                self.applyAppearance(appearance, to: window)
            }

        if !hasSavedFrame {
            position(window, kind: kind, parent: parent ?? NSApp.mainWindow)
        }
        windows[kind] = window
        closeHandlers[kind] = onClose

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func close(_ kind: PanelKind) {
        windows[kind]?.close()
    }

    func closeAll() {
        for kind in Array(windows.keys) {
            windows[kind]?.delegate = nil
            windows[kind]?.close()
        }
        windows.removeAll()
        closeHandlers.removeAll()
        appearanceCancellables.removeAll()
    }

    // MARK: - Presenters

    func presentPluginCenter(model: AppModel) {
        show(.pluginCenter, model: model) {
            PluginCenterView()
        }
    }

    func presentMCPGuide(model: AppModel) {
        show(.mcpGuide, model: model) {
            MCPGuideView()
        }
    }

    func presentPluginExtensionGuide(model: AppModel) {
        show(.pluginExtensionGuide, model: model) {
            PluginExtensionGuideView()
        }
    }

    func presentProxyPort(model: AppModel) {
        show(.proxyPort, model: model) {
            ProxyPortView()
        }
    }

    func presentCertificate(model: AppModel) {
        show(.certificate, model: model) {
            CertificateManagerView()
        }
    }

    func presentMapLocalManager(model: AppModel) {
        show(.mapLocalManager, model: model) {
            MapLocalManagerView()
        }
    }

    func presentMapLocalEditor(model: AppModel, rule: MapLocalRule) {
        let name = rule.name.isEmpty ? "无题" : rule.name
        show(.mapLocalEditor, model: model, title: "本地映射编辑器 · \(name)") {
            MapLocalEditorView(rule: rule)
        }
    }

    func presentMapRemoteManager(model: AppModel) {
        show(.mapRemoteManager, model: model) {
            MapRemoteManagerView()
        }
    }

    func presentMapRemoteEditor(model: AppModel, rule: MapRemoteRule) {
        let name = rule.name.isEmpty ? "无题" : rule.name
        show(.mapRemoteEditor, model: model, title: "远程映射编辑器 · \(name)") {
            MapRemoteEditorView(rule: rule)
        }
    }

    func presentNetworkConditionsManager(model: AppModel) {
        show(.networkConditionsManager, model: model) {
            NetworkConditionsManagerView()
        }
    }

    func presentNetworkConditionEditor(model: AppModel, rule: NetworkConditionRule) {
        let name = rule.name.isEmpty ? "无题" : rule.name
        show(.networkConditionEditor, model: model, title: "网络条件编辑器 · \(name)") {
            NetworkConditionEditorView(rule: rule)
        }
    }

    func presentBreakpointManager(model: AppModel) {
        show(.breakpointManager, model: model) {
            BreakpointManagerView()
        }
    }

    func presentBreakpointEditor(model: AppModel, rule: BreakpointRule) {
        let name = rule.name.isEmpty ? "无题" : rule.name
        show(.breakpointEditor, model: model, title: "断点规则编辑器 · \(name)") {
            BreakpointRuleEditorView(rule: rule)
        }
    }

    func presentNoteEditor(model: AppModel, flow: CaptureFlow) {
        show(.noteEditor, model: model, title: flow.note == nil ? "添加备注" : "编辑备注", onClose: {
            model.cancelNoteEditing()
        }) {
            NoteEditorView(flow: flow)
        }
    }

    func presentReplayEditor(model: AppModel, draft: ReplayDraft) {
        show(.replayEditor, model: model, title: "编辑并重复") {
            ReplayEditorView(draft: draft)
        }
    }

    private func applyAppearance(_ appearance: AppAppearance, to window: NSWindow) {
        window.appearance = appearance == .dark ? NSAppearance(named: .darkAqua) : nil
    }

    private func position(_ window: NSWindow, kind: PanelKind, parent: NSWindow?) {
        let size = kind.defaultSize
        let screen = (parent?.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1_440, height: 900)
        var origin: NSPoint
        if let parent, parent.isVisible {
            origin = NSPoint(
                x: parent.frame.midX - size.width / 2,
                y: parent.frame.midY - size.height / 2
            )
        } else {
            origin = NSPoint(
                x: screen.midX - size.width / 2,
                y: screen.midY - size.height / 2
            )
        }
        origin.x = max(screen.minX, min(origin.x, screen.maxX - size.width))
        origin.y = max(screen.minY, min(origin.y, screen.maxY - size.height))
        window.setContentSize(size)
        window.setFrameOrigin(origin)
    }

    nonisolated func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard let kind = self.windows.first(where: { $0.value === window })?.key else { return }
            let handler = self.closeHandlers[kind]
            self.windows[kind] = nil
            self.closeHandlers[kind] = nil
            self.appearanceCancellables[kind]?.cancel()
            self.appearanceCancellables[kind] = nil
            handler?()
        }
    }
}

private struct PanelHostRoot<Content: View>: View {
    let kind: PanelKind
    @ObservedObject var model: AppModel
    let content: Content

    var body: some View {
        content
            .environmentObject(model)
            .environment(\.panelDismissOverride, { PanelWindowController.shared.close(kind) })
            .preferredColorScheme(model.resolvedColorScheme)
            .focusEffectDisabled()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.panelBackground)
    }
}
