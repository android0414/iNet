import AppKit
import SwiftUI

/// 在 SwiftUI HSplitView / VSplitView 首次布局完成后，按给定比例设置分隔条位置。
///
/// SwiftUI 的 HSplitView 不会按 idealWidth 分配初始宽度（多栏时通常平均分配），
/// 内容变化时还会重新分配宽度（例如请求列表出现数据后被撑宽、挤压其它栏）。
/// 这里通过一个不可见的 AppKit 视图找到包裹它的 NSSplitView：
/// - 首次布局与内容变化引发重排时：按当前比例恢复宽度；
/// - 用户拖动分隔条时（按下位置落在分栏区域内）：记住拖出来的比例，
///   窗口缩放或内容变化后仍保持该比例。
struct SplitViewDefaultRatio: NSViewRepresentable {
    /// 前 N-1 栏的占比（0...1），最后一栏占用剩余空间。
    let ratios: [CGFloat]

    func makeNSView(context: Context) -> RatioProbeView {
        let view = RatioProbeView()
        view.ratios = ratios
        return view
    }

    func updateNSView(_ nsView: RatioProbeView, context: Context) {
        nsView.ratios = ratios
    }

    final class RatioProbeView: NSView {
        var ratios: [CGFloat] = []
        /// 生效比例：默认等于 ratios，用户拖动后更新为拖出来的比例。
        private var effectiveRatios: [CGFloat] = []
        private var lastAppliedOffsets: [CGFloat] = []
        private var lastAppliedSize: CGSize = .zero
        private var isScheduling = false
        private var mouseDownMonitor: Any?
        private var mouseDownInSplit = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            effectiveRatios = ratios
            installMouseMonitor()
            scheduleApply()
        }

        deinit {
            if let mouseDownMonitor {
                NSEvent.removeMonitor(mouseDownMonitor)
            }
        }

        override func layout() {
            super.layout()
            scheduleApply()
        }

        /// 记录鼠标按下位置是否落在分栏区域内，用于区分「用户拖动」与「SwiftUI 内容重排」。
        private func installMouseMonitor() {
            guard mouseDownMonitor == nil else { return }
            mouseDownMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] event in
                guard let self, let split = self.enclosingSplitView(), let window = split.window else {
                    return event
                }
                let point = split.convert(event.locationInWindow, from: nil)
                let inside = split.bounds.contains(point)
                let nearDivider = self.isNearDivider(point, in: split)
                switch event.type {
                case .leftMouseDown:
                    self.mouseDownInSplit = inside && nearDivider
                case .leftMouseUp:
                    if self.mouseDownInSplit, inside {
                        // 松开鼠标时记录最终拖动结果。
                        let total = split.isVertical ? split.bounds.width : split.bounds.height
                        let current = self.dividerOffsets(in: split)
                        if total > 100, current.count == self.ratios.count,
                           current != self.lastAppliedOffsets {
                            self.effectiveRatios = self.ratios(from: current, total: total)
                            self.lastAppliedOffsets = current
                            self.lastAppliedSize = split.bounds.size
                        }
                    }
                    self.mouseDownInSplit = false
                default:
                    break
                }
                return event
            }
        }

        private func scheduleApply() {
            guard !isScheduling else { return }
            guard let split = enclosingSplitView() else { return }
            let count = split.arrangedSubviews.count
            guard count >= 2, ratios.count == count - 1 else { return }
            let total = split.isVertical ? split.bounds.width : split.bounds.height
            guard total > 100 else { return }
            if effectiveRatios.isEmpty { effectiveRatios = ratios }

            let current = dividerOffsets(in: split)

            // 用户正在按住鼠标拖动分隔条：实时记录拖出来的比例。
            if mouseDownInSplit {
                if current.count == ratios.count, current != lastAppliedOffsets {
                    effectiveRatios = ratios(from: current, total: total)
                    lastAppliedOffsets = current
                    lastAppliedSize = split.bounds.size
                }
                return
            }

            // 未拖动时，宽度被 SwiftUI 内容重排改变（或窗口尺寸变化）→ 按当前比例恢复。
            if current == lastAppliedOffsets, split.bounds.size == lastAppliedSize {
                return
            }

            isScheduling = true
            let ratiosToApply = effectiveRatios
            DispatchQueue.main.async { [weak self, weak split] in
                guard let self else { return }
                self.isScheduling = false
                guard let split else { return }
                let size = split.bounds.size
                let total = split.isVertical ? size.width : size.height
                guard total > 100 else { return }
                var offset: CGFloat = 0
                for (index, ratio) in ratiosToApply.enumerated() {
                    offset += total * ratio
                    split.setPosition(offset, ofDividerAt: index)
                }
                self.lastAppliedSize = size
                self.lastAppliedOffsets = self.dividerOffsets(in: split)
            }
        }

        /// 判断鼠标是否按在分隔条附近（±10pt），只有这种情况才算用户开始拖动。
        private func isNearDivider(_ point: NSPoint, in split: NSSplitView) -> Bool {
            let tolerance: CGFloat = 10
            let offsets = dividerOffsets(in: split)
            if split.isVertical {
                return offsets.contains { abs(point.x - $0) <= tolerance }
            }
            let isFlipped = split.isFlipped
            return offsets.contains { offset in
                let y = isFlipped ? point.y : split.bounds.height - point.y
                return abs(y - offset) <= tolerance
            }
        }

        private func dividerOffsets(in split: NSSplitView) -> [CGFloat] {
            ratios.indices.map { index in
                let view = split.arrangedSubviews[index]
                return split.isVertical ? view.frame.maxX : view.frame.maxY
            }
        }

        private func ratios(from offsets: [CGFloat], total: CGFloat) -> [CGFloat] {
            var result: [CGFloat] = []
            var previous: CGFloat = 0
            for offset in offsets {
                result.append(max(0.05, (offset - previous) / total))
                previous = offset
            }
            return result
        }

        private func enclosingSplitView() -> NSSplitView? {
            var candidate = superview
            while let view = candidate {
                if let split = view as? NSSplitView { return split }
                candidate = view.superview
            }
            return nil
        }
    }
}
