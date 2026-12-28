import AppKit
import CoreServices
import Darwin
import Foundation
import PacketLensCore
import SwiftUI

@main
enum PacketLensLauncher {
    @MainActor
    static func main() {
        ScrollBarStyler.install()
        if let path = ProcessInfo.processInfo.environment["PACKETLENS_OFFSCREEN_SNAPSHOT_PATH"], !path.isEmpty {
            OffscreenSnapshot.render(to: path)
            return
        }
        PacketLensApp.main()
    }
}

struct PacketLensApp: App {
    @NSApplicationDelegateAdaptor(PacketLensAppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .preferredColorScheme(model.resolvedColorScheme)
                .frame(minWidth: 1_184, minHeight: 720)
        }
        .defaultSize(width: 1_680, height: 960)
        .commands {
            PacketLensCommands(model: model)
        }

        Settings {
            SettingsView()
                .environmentObject(model)
                .preferredColorScheme(model.resolvedColorScheme)
                .frame(width: 540)
        }
    }
}

@MainActor
enum PacketLensLifecycle {
    static weak var model: AppModel?
}

@MainActor
final class PacketLensAppDelegate: NSObject, NSApplicationDelegate {
    private var signalSources: [DispatchSourceSignal] = []
    /// 应用刚启动、AppModel 尚未创建时，先缓存 Finder 传入的待导入文件。
    static var pendingOpenURLs: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        installTerminationSignalHandlers()
        registerDocumentTypes()
        drainPendingOpenURLs()
    }

    /// 让 Finder 的「打开方式」立即识别 iNet（.har 文档类型）。
    private func registerDocumentTypes() {
        let bundleURL = Bundle.main.bundleURL as CFURL
        LSRegisterURL(bundleURL, true)
    }

    /// Finder / 双击 .har 文件打开时触发。
    func application(_ application: NSApplication, open urls: [URL]) {
        let harURLs = urls.filter { $0.pathExtension.lowercased() == "har" }
        guard !harURLs.isEmpty else { return }
        if let model = PacketLensLifecycle.model {
            for url in harURLs {
                _ = model.importHAR(from: url)
            }
        } else {
            PacketLensAppDelegate.pendingOpenURLs.append(contentsOf: harURLs)
        }
    }

    static func consumePendingOpenURLs() -> [URL] {
        let urls = pendingOpenURLs
        pendingOpenURLs.removeAll()
        return urls
    }

    private func drainPendingOpenURLs() {
        // 只有 AppModel 已经就绪时才消费队列；否则留给 AppModel 初始化时消费。
        guard let model = PacketLensLifecycle.model else { return }
        let urls = Self.consumePendingOpenURLs()
        guard !urls.isEmpty else { return }
        for url in urls {
            _ = model.importHAR(from: url)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationWillTerminate(_ notification: Notification) {
        PacketLensLifecycle.model?.stopCaptureForAppExit()
        for source in signalSources {
            source.cancel()
        }
        signalSources.removeAll()
    }

    private func installTerminationSignalHandlers() {
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler {
                NSApp.terminate(nil)
            }
            source.resume()
            signalSources.append(source)
        }
    }
}

struct PacketLensCommands: Commands {
    @ObservedObject var model: AppModel
    @ObservedObject var store: FlowStore

    init(model: AppModel) {
        _model = ObservedObject(wrappedValue: model)
        _store = ObservedObject(wrappedValue: model.store)
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button(model.isCapturing ? "停止抓包" : "开始抓包") {
                model.toggleCapture()
            }
            .keyboardShortcut("r", modifiers: [.command])
            .disabled(model.isStarting)

            Button("导入 HAR…") {
                model.chooseHARImport()
            }
            .keyboardShortcut("i", modifiers: [.command, .shift])

            Button("清理全部流量") {
                model.clearFlows()
            }
            .keyboardShortcut(.delete, modifiers: [.command, .shift])
            .disabled(store.flows.isEmpty)
        }

        CommandMenu("请求") {
            Button("全选可见请求") {
                model.selectAllContextual()
            }

            Button("取消多选") {
                store.collapseSelectionToPrimary()
            }
            .disabled(store.selectedFlowIDs.count <= 1)

            Button("导出所选为 HAR…") {
                model.exportSelectedFlows()
            }
            .disabled(store.selectedFlowIDs.isEmpty)

            Button("删除所选请求") {
                model.deleteSelectedFlows()
            }
            .disabled(store.selectedFlowIDs.isEmpty)

            Divider()

            Button("清理全部流量") {
                model.clearFlows()
            }
            .disabled(store.flows.isEmpty)
        }

        CommandMenu("工具") {
            Button("更改代理端口…") {
                model.openProxyPort()
            }

            Divider()

            Button("插件中心…") {
                model.openPluginCenter()
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])

            Button("本地映射…") {
                model.openMapLocalManager()
            }
            .keyboardShortcut("l", modifiers: [.command, .shift])

            Button("远程映射…") {
                model.openMapRemoteManager()
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])

            Button("网络条件…") {
                model.openNetworkConditions()
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])

            Button("断点规则…") {
                model.openBreakpointManager()
            }
            .keyboardShortcut("b", modifiers: [.command, .shift])

            Button("断点窗口…") {
                model.openBreakpointWindow()
            }
            .keyboardShortcut("d", modifiers: [.command, .shift])
            .disabled(model.pendingBreakpoints.isEmpty && model.resolvedBreakpoints.isEmpty)

            Button(model.certificateTrusted ? "HTTPS 证书（已信任）…" : "HTTPS 证书（待安装）…") {
                model.openCertificateManager()
            }
            .keyboardShortcut("c", modifiers: [.command, .shift])

            Button("导出 HAR…") {
                model.exportHAR()
            }
            .keyboardShortcut("e", modifiers: [.command, .shift])

            Divider()

            Button("复制代理命令") {
                model.copyToPasteboard(model.curlCommand)
            }

            Button(model.mcpServerRunning ? "复制 MCP 接入地址" : "MCP 服务未启动") {
                model.copyToPasteboard(model.mcpEndpointURL)
            }
            .disabled(!model.mcpServerRunning)
        }
    }
}
