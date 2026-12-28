import AppKit
import SwiftUI

/// 记录主窗口，用于判断快捷键是否应该作用于请求列表。
@MainActor
enum MainWindowTracker {
    static weak var window: NSWindow?

    struct Accessor: NSViewRepresentable {
        func makeNSView(context: Context) -> TrackerView { TrackerView() }
        func updateNSView(_ nsView: TrackerView, context: Context) {}

        final class TrackerView: NSView {
            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                if let window {
                    Task { @MainActor in MainWindowTracker.window = window }
                }
            }
        }
    }
}

/// 请求列表的局部快捷键：仅在主窗口内且没有文本输入框聚焦时生效。
/// - ⌘A：全选当前筛选结果中的请求
/// - ⌫ / ⌦：删除选中的请求（多选时批量删除）
/// - Esc：退出多选，只保留主选中项
@MainActor
enum TrafficListKeyMonitor {
    private static var monitor: Any?

    static func install(model: AppModel) {
        remove()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let window = NSApp.keyWindow, window === MainWindowTracker.window else {
                return event
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            // Any focused text view (editable or read-only/selectable) should keep
            // standard text shortcuts such as ⌘A/⌘C; only background clicks fall back
            // to selecting or deleting captured flows.
            if window.firstResponder is NSTextView {
                return event
            }
            switch event.keyCode {
            case 0: // A
                if flags == .command {
                    model.store.selectAllVisibleFlows()
                    return nil
                }
            case 51, 117: // delete / forward delete
                // ⌘⌫ 删除当前选中项；裸 ⌫ 只在多选状态下批量删除，避免误删单条请求。
                if flags == .command, !model.store.selectedFlowIDs.isEmpty {
                    model.deleteSelectedFlows()
                    return nil
                }
                if flags.isEmpty, model.store.selectedFlowIDs.count > 1 {
                    model.deleteSelectedFlows()
                    return nil
                }
            case 53: // Esc
                if flags.isEmpty, model.store.selectedFlowIDs.count > 1 {
                    model.store.collapseSelectionToPrimary()
                    return nil
                }
            default:
                break
            }
            return event
        }
    }

    static func remove() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
    }
}
