import AppKit
import ObjectiveC

/// 统一应用内滚动条外观：
/// 1. 无论系统「显示滚动条」偏好如何，都强制使用 overlay 样式（不滚动时不显示，滚动时淡入）；
/// 2. overlay 滚动条宽度从系统默认 17pt 收窄到 9pt，滑块更细且不占用内容宽度；
/// 3. 兜底遍历窗口内已创建的 NSScrollView，开启 autohidesScrollers。
@MainActor
enum ScrollBarStyler {
    /// overlay 滚动条的视觉宽度（系统默认 17pt）。
    static let overlayThickness: CGFloat = 9

    private static var installed = false

    static func install() {
        guard !installed else { return }
        installed = true
        forceOverlayScrollerStyle()
        installThinOverlayWidth()

        let center = NotificationCenter.default
        center.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: nil,
            queue: .main
        ) { notification in
            guard let window = notification.object as? NSWindow else { return }
            DispatchQueue.main.async {
                if let contentView = window.contentView {
                    configureScrollViews(in: contentView)
                }
            }
        }
        center.addObserver(
            forName: NSApplication.didFinishLaunchingNotification,
            object: nil,
            queue: .main
        ) { _ in
            DispatchQueue.main.async {
                configureAllWindows()
            }
        }
    }

    /// 将 `NSScroller.preferredScrollerStyle` 固定为 overlay。
    /// SwiftUI 的 ScrollView 依赖该值决定宿主 NSScrollView 的滚动条样式，
    /// 当系统设置为「始终显示滚动条」时它会返回 legacy，导致滚动条常驻且变宽。
    private static func forceOverlayScrollerStyle() {
        let selector = #selector(getter: NSScroller.preferredScrollerStyle)
        guard let method = class_getClassMethod(NSScroller.self, selector) else { return }
        let block: @convention(block) (AnyObject) -> NSScroller.Style = { _ in .overlay }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }

    /// 仅收窄 overlay 样式的滚动条宽度；legacy 保持系统值，避免影响其它布局假设。
    private static func installThinOverlayWidth() {
        let selector = NSSelectorFromString("scrollerWidthForControlSize:scrollerStyle:")
        guard let method = class_getClassMethod(NSScroller.self, selector) else { return }
        typealias WidthFn = @convention(c) (AnyClass, Selector, NSControl.ControlSize, NSScroller.Style) -> CGFloat
        let original = unsafeBitCast(method_getImplementation(method), to: WidthFn.self)
        let block: @convention(block) (AnyObject, NSControl.ControlSize, NSScroller.Style) -> CGFloat = { _, size, style in
            if style == .overlay {
                return overlayThickness
            }
            return original(NSScroller.self, selector, size, style)
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }

    static func configureScrollViews(in view: NSView) {
        if let scrollView = view as? NSScrollView {
            configure(scrollView)
        }
        for subview in view.subviews {
            configureScrollViews(in: subview)
        }
    }

    /// 遍历当前所有窗口的视图树，供新建面板或后台窗口使用。
    static func configureAllWindows() {
        for window in NSApp.windows {
            if let contentView = window.contentView {
                configureScrollViews(in: contentView)
            }
        }
    }

    static func configure(_ scrollView: NSScrollView) {
        if scrollView.scrollerStyle != .overlay {
            scrollView.scrollerStyle = .overlay
        }
        if !scrollView.autohidesScrollers {
            scrollView.autohidesScrollers = true
        }
    }
}
