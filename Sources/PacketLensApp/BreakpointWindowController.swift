import AppKit
import SwiftUI

/// Hosts the breakpoint editor in its own window so it never conflicts with
/// sheets that may already be presented on the main window (for example the
/// breakpoint rules manager that stays open while the phone is under test).
@MainActor
final class BreakpointWindowController: NSObject, NSWindowDelegate {
    static let shared = BreakpointWindowController()

    private var window: NSWindow?
    private weak var hostingView: NSView?
    private weak var model: AppModel?

    private override init() {
        super.init()
    }

    func configure(model: AppModel) {
        self.model = model
    }

    var isVisible: Bool {
        window?.isVisible == true
    }

    func show() {
        guard let model else { return }
        if window == nil {
            createWindow(model: model)
        }
        applyAppearance(model: model)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// 主窗口关闭或应用退出时调用：先按 Abort 释放挂起请求，再关闭窗口。
    func close() {
        model?.abortPendingBreakpointsOnWindowClose()
        window?.close()
    }

    func hide() {
        // 兜底：如果断点窗口被隐藏时仍有等待处理的断点请求，按 Abort 处理，避免客户端一直
        // 处于 loading，也避免代理线程一直阻塞在断点信号量上。
        if model?.pendingBreakpoints.isEmpty == false {
            model?.abortPendingBreakpointsOnWindowClose()
        }
        window?.orderOut(nil)
    }

    /// 用户点击窗口标题栏关闭按钮（红叉）或按 ⌘W 关闭断点窗口时，
    /// 所有等待中的断点请求按 Abort 废弃，客户端立即收到 502 并结束 loading。
    nonisolated func windowWillClose(_ notification: Notification) {
        Task { @MainActor [weak self] in
            self?.model?.abortPendingBreakpointsOnWindowClose()
        }
    }

    private func createWindow(model: AppModel) {
        let content = BreakpointWindowView(store: model.store)
            .environmentObject(model)
        let hosting = NSHostingView(rootView: AnyView(content))
        hosting.frame = NSRect(x: 0, y: 0, width: 1_160, height: 740)

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1_160, height: 740),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "断点"
        win.titleVisibility = .visible
        win.titlebarAppearsTransparent = false
        win.isReleasedWhenClosed = false
        win.tabbingMode = .disallowed
        win.minSize = NSSize(width: 960, height: 620)
        win.contentView = hosting
        win.delegate = self
        win.setFrameAutosaveName("PacketLensBreakpointWindow")
        win.center()

        window = win
        hostingView = hosting
    }

    private func applyAppearance(model: AppModel) {
        switch model.appearance {
        case .dark:
            hostingView?.appearance = NSAppearance(named: .darkAqua)
        case .system:
            hostingView?.appearance = nil
        }
    }
}
