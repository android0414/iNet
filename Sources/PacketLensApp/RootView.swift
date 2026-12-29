import AppKit
import PacketLensCore
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @State private var pendingSystemProxyEnable: Bool?

    var body: some View {
        VStack(spacing: 0) {
            ContentFilterBar(store: model.store)
            Divider()
            HSplitView {
                SidebarView(store: model.store)
                    .frame(minWidth: 180, idealWidth: 310, maxWidth: 420)
                    .background(SplitViewDefaultRatio(ratios: [0.216, 0.257]))
                TrafficWorkspaceView(store: model.store)
                    .frame(minWidth: 260, idealWidth: 370, maxWidth: .infinity)
                FlowDetailWorkspaceView(store: model.store)
                    .frame(minWidth: 420, idealWidth: 760, maxWidth: .infinity)
            }
        }
        .frame(minWidth: 1_184, minHeight: 720)
        .background(MainWindowTracker.Accessor().frame(width: 0, height: 0))
        .focusEffectDisabled()
        .toolbar {
            ToolbarItem(placement: .principal) {
                proxyStatusPill
            }
            ToolbarItemGroup(placement: .primaryAction) {
                ToolbarIconButton {
                    model.clearFlows()
                } label: {
                    Image(systemName: "trash")
                }
                .foregroundStyle(model.flowCount == 0 ? Theme.textTertiary : Theme.textSecondary)
                .disabled(model.flowCount == 0)
                .help("清理全部流量（⇧⌘⌫）")

                Button {
                    model.toggleCapture()
                } label: {
                    Image(systemName: model.isCapturing ? "pause.fill" : "record.circle")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(model.isCapturing ? Theme.textPrimary : Theme.textSecondary)
                .disabled(model.isStarting)
                .help(model.isCapturing ? "停止抓包（⌘R）" : "开始抓包（⌘R）")

                Button {
                    pendingSystemProxyEnable = !model.systemProxyEnabled
                } label: {
                    Image(systemName: model.systemProxyEnabled ? "network.badge.shield.half.filled" : "network")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(model.systemProxyEnabled ? Theme.textPrimary : Theme.textSecondary)
                .disabled(model.systemProxyBusy || (!model.isCapturing && !model.systemProxyEnabled))
                .help(model.isCapturing ? "启用或关闭 macOS 系统 HTTP/HTTPS 代理" : "请先开始抓包")

                Button {
                    model.openCertificateManager()
                } label: {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: model.certificateTrusted ? "checkmark.shield" : "shield.lefthalf.filled")
                        if !model.certificateTrusted {
                            Circle()
                                .fill(Theme.orange)
                                .frame(width: 6, height: 6)
                                .offset(x: 3, y: -2)
                        }
                    }
                }
                .help(model.certificateTrusted ? "HTTPS 根证书已信任" : "安装 HTTPS 根证书")

                Button {
                    model.openPluginCenter()
                } label: {
                    Image(systemName: "puzzlepiece.extension")
                }
                .help("插件中心")

                Button {
                    model.toggleDarkAppearance()
                } label: {
                    Image(systemName: model.appearance == .dark ? "moon.fill" : "moon")
                }
                .help(model.appearance == .dark ? "切换为跟随系统" : "切换为黑色风格")

                SettingsLink {
                    Image(systemName: "gearshape")
                }
                .help("设置")
            }
        }
        .alert("抓包助手", isPresented: errorAlertBinding) {
            Button("好") { model.lastError = nil }
        } message: {
            Text(model.lastError ?? "")
        }
        .alert(
            pendingSystemProxyEnable == true ? "启用系统代理？" : "关闭系统代理？",
            isPresented: systemProxyAlertBinding
        ) {
            Button(pendingSystemProxyEnable == true ? "启用" : "关闭") {
                if pendingSystemProxyEnable == true {
                    model.enableSystemProxy()
                } else {
                    model.disableSystemProxy()
                }
                pendingSystemProxyEnable = nil
            }
            Button("取消", role: .cancel) {
                pendingSystemProxyEnable = nil
            }
        } message: {
            Text("iNet 会调用 networksetup 配置已启用的网络服务，macOS 可能请求管理员权限。停止抓包时，由本应用启用的系统代理会自动关闭。")
        }
        .overlay(alignment: .bottomTrailing) {
            if let statusMessage = model.statusMessage {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Theme.green)
                    Text(statusMessage)
                        .font(.system(size: 11.5, weight: .medium))
                    Button {
                        model.statusMessage = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(Theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Theme.hairline, lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
                .padding(14)
            }
        }
        .onAppear {
            scheduleSnapshotIfRequested()
        }
        .onDisappear {
            BreakpointWindowController.shared.close()
            PanelWindowController.shared.closeAll()
            model.stopCaptureForAppExit()
        }
    }

    private var proxyStatusPill: some View {
        Button {
            model.copyToPasteboard(model.statusProxyAddress)
            model.statusMessage = "已复制代理地址 \(model.statusProxyAddress)"
        } label: {
            HStack(spacing: 7) {
                Circle()
                    .fill(model.isCapturing ? Theme.green : Color.secondary.opacity(0.45))
                    .frame(width: 7, height: 7)
                Text("iNet | 监听 \(model.listeningAddressSummary)")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                if model.flowCount > 0 {
                    Text("\(model.flowCount) 条")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Theme.subtleFill, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .help("点击复制手机代理服务器 IP:端口")
    }

    private var errorAlertBinding: Binding<Bool> {
        Binding(
            get: { model.lastError != nil },
            set: { newValue in
                if !newValue { model.lastError = nil }
            }
        )
    }

    private var systemProxyAlertBinding: Binding<Bool> {
        Binding(
            get: { pendingSystemProxyEnable != nil },
            set: { newValue in
                if !newValue { pendingSystemProxyEnable = nil }
            }
        )
    }

    private func scheduleSnapshotIfRequested() {
        guard let path = ProcessInfo.processInfo.environment["PACKETLENS_SNAPSHOT_PATH"], !path.isEmpty else {
            return
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            if let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }) {
                window.setFrame(NSRect(x: 60, y: 60, width: 1_600, height: 960), display: true)
                try? await Task.sleep(nanoseconds: 500_000_000)
                let targetView = window.contentView?.superview ?? window.contentView
                if let targetView {
                    targetView.layoutSubtreeIfNeeded()
                    targetView.displayIfNeeded()
                    if let rep = targetView.bitmapImageRepForCachingDisplay(in: targetView.bounds) {
                        targetView.cacheDisplay(in: targetView.bounds, to: rep)
                        if let data = rep.representation(using: .png, properties: [:]) {
                            try? data.write(to: URL(fileURLWithPath: path))
                        }
                    }
                }
            }
            NSApp.terminate(nil)
        }
    }
}

struct ContentFilterBar: View {
    @ObservedObject var store: FlowStore

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(ContentFilter.allCases) { filter in
                    if filter == .json {
                        Rectangle()
                            .fill(Theme.hairline)
                            .frame(width: 1, height: 16)
                            .padding(.horizontal, 4)
                    }
                    Button {
                        store.contentFilter = filter
                    } label: {
                        Text(filter.title)
                            .font(.system(size: 11.5, weight: store.contentFilter == filter ? .semibold : .medium))
                            .foregroundStyle(store.contentFilter == filter ? Theme.pillSelectedText : Theme.textSecondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(
                                store.contentFilter == filter ? Theme.pillSelectedFill : Color.clear,
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
        }
        .background(Theme.toolbarBackground)
    }
}

/// 工具栏按钮统一使用固定命中区域与居中图标，避免首个按钮贴近圆角边框。
/// 清理按钮在圆角边框内额外保留左侧留白，与右侧设置按钮保持视觉平衡。
private struct ToolbarIconButton<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    init(action: @escaping () -> Void, @ViewBuilder label: @escaping () -> Label) {
        self.action = action
        self.label = label
    }

    var body: some View {
        Button(action: action) {
            label()
                .font(.system(size: 12.5, weight: .medium))
                .frame(width: 28, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .padding(.leading, 8)
    }
}
