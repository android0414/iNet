import AppKit
import ObjectiveC

/// 统一应用内滚动条外观：
/// 1. 无论系统「显示滚动条」偏好如何，都强制使用 overlay 样式（不滚动时不显示，滚动时淡入）；
/// 2. overlay 滚动条宽度从系统默认 17pt 收窄到 9pt；
/// 3. 系统设为「始终显示滚动条」时 AppKit 不会自动隐藏 overlay 滚动条，这里手动控制：
///    滚动时显示、停止滚动约 0.7 秒后淡出。
@MainActor
enum ScrollBarStyler {
    /// overlay 滚动条的视觉宽度（系统默认 17pt）。
    static let overlayThickness: CGFloat = 9
    /// 停止滚动后滚动条保持可见的时间。
    static let hideDelay: TimeInterval = 0.7

    private static var installed = false
    private static var autoHideTokens: [ObjectIdentifier: AutoHideToken] = [:]

    final class AutoHideToken {
        var hideWork: DispatchWorkItem?
        var observers: [NSObjectProtocol] = []
        weak var scroller: NSScroller?
    }

    static func install() {
        guard !installed else { return }
        installed = true
        forceOverlayScrollerStyle()
        installThinOverlayWidth()
        swizzleTile()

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
            DispatchQueue.main.async { configureAllWindows() }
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

    /// 仅收窄 overlay 样式的滚动条宽度；legacy 保持系统值。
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

    /// 每次 tile 都会重建/布局滚动条，在这里为新建的滚动条安装自动隐藏。
    private static func swizzleTile() {
        let selector = NSSelectorFromString("tile")
        guard let method = class_getInstanceMethod(NSScrollView.self, selector) else { return }
        typealias TileFn = @convention(c) (NSScrollView, Selector) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: TileFn.self)
        let block: @convention(block) (NSScrollView) -> Void = { scrollView in
            original(scrollView, selector)
            ScrollBarStyler.apply(to: scrollView)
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

    static func configureAllWindows() {
        for window in NSApp.windows {
            if let contentView = window.contentView {
                configureScrollViews(in: contentView)
            }
        }
    }

    static func configure(_ scrollView: NSScrollView) {
        apply(to: scrollView)
    }

    private static func apply(to scrollView: NSScrollView) {
        if scrollView.scrollerStyle != .overlay {
            scrollView.scrollerStyle = .overlay
        }
        if !scrollView.autohidesScrollers {
            scrollView.autohidesScrollers = true
        }
        installAutoHide(for: scrollView)
    }

    /// 系统「始终显示滚动条」时 overlay 滚动条不会自动消失，手动实现：
    /// 滚动时显示，停止后 0.7 秒淡出。
    private static func installAutoHide(for scrollView: NSScrollView) {
        scrollView.contentView.postsBoundsChangedNotifications = true
        for scroller in [scrollView.verticalScroller, scrollView.horizontalScroller].compactMap({ $0 }) {
            let id = ObjectIdentifier(scroller)
            if let existing = autoHideTokens[id] {
                // 同一个滚动条被 AppKit 重新显示（例如切换内容或滚动位置复位）时，
                // 保证静止状态仍然隐藏。
                if existing.scroller !== scroller {
                    existing.scroller = scroller
                }
                if scroller.alphaValue != 0 {
                    scheduleHide(existing)
                }
                continue
            }

            let token = AutoHideToken()
            token.scroller = scroller
            autoHideTokens[id] = token

            // 初始隐藏，避免静止时常驻。
            scroller.alphaValue = 0
            scroller.isHidden = false

            let center = NotificationCenter.default
            token.observers.append(
                center.addObserver(
                    forName: NSView.boundsDidChangeNotification,
                    object: scrollView.contentView,
                    queue: .main
                ) { _ in
                    showTemporarily(token)
                }
            )
            token.observers.append(
                center.addObserver(
                    forName: NSScrollView.didLiveScrollNotification,
                    object: scrollView,
                    queue: .main
                ) { _ in
                    showTemporarily(token)
                }
            )
            token.observers.append(
                center.addObserver(
                    forName: NSScrollView.didEndLiveScrollNotification,
                    object: scrollView,
                    queue: .main
                ) { _ in
                    scheduleHide(token)
                }
            )
        }
    }

    private static func showTemporarily(_ token: AutoHideToken) {
        guard let scroller = token.scroller else { return }
        token.hideWork?.cancel()
        if scroller.alphaValue != 1 {
            scroller.alphaValue = 1
        }
        scheduleHide(token)
    }

    private static func scheduleHide(_ token: AutoHideToken) {
        token.hideWork?.cancel()
        let work = DispatchWorkItem { [weak token] in
            token?.scroller?.alphaValue = 0
        }
        token.hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + hideDelay, execute: work)
    }
}
