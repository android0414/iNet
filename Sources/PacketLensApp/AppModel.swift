import AppKit
import CFNetwork
import Combine
import Foundation
import PacketLensBuiltinPlugins
import PacketLensCore
import SwiftUI
import UniformTypeIdentifiers

struct ReplayDraft: Identifiable {
    let id = UUID()
    let sourceFlowID: UUID?
    var method: String
    var url: String
    var headersText: String
    var bodyText: String
}

struct BreakpointResolvedRecord: Identifiable, Equatable {
    let id: UUID
    let item: BreakpointPendingItem
    let action: BreakpointAction
    let resolvedAt: Date
    /// The request as the user left it in the breakpoint editor. Used so the already
    /// resolved row shows what was actually sent upstream instead of the pre-edit values.
    let editedRequest: BreakpointRequestEdit?
    /// Same for the response: what was actually sent back to the client.
    let editedResponse: BreakpointResponseEdit?
}

struct BreakpointPrefill: Equatable {
    var method: String
    var matchPattern: String
    var suggestedName: String
}

enum AppAppearance: String, CaseIterable, Identifiable {
    case system
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "跟随系统"
        case .dark: "黑色风格"
        }
    }

    /// SwiftUI 在 macOS 上把 `preferredColorScheme(.dark)` 改回 `nil` 时，环境里的
    /// `colorScheme` 不会从 dark 回到 light，导致界面卡在暗色。这里始终解析成显式的
    /// `.light` / `.dark`，保证两个方向切换都能立即生效。
    func resolvedColorScheme(systemIsDark: Bool) -> ColorScheme {
        switch self {
        case .system: systemIsDark ? .dark : .light
        case .dark: .dark
        }
    }
}

@MainActor
final class AppModel: ObservableObject {
    let store: FlowStore
    let pluginManager: PluginManager
    let certificateAuthority: CertificateAuthority
    let mappingStore: MappingRuleStore
    let mockStore: MockRuleStore
    let networkConditionStore: NetworkConditionStore
    let breakpointStore: BreakpointRuleStore
    let breakpointController: BreakpointController
    let captureFlowStore: CaptureFlowSnapshotStore
    let mcpServer: MCPMockServer
    let pluginDirectory: URL
    let pluginDirectories: [URL]

    @Published var configuration: ProxyConfiguration {
        didSet {
            guard configuration != oldValue else { return }
            persistConfiguration()
        }
    }
    @Published var selectedFilter: FlowFilter? = .all {
        didSet { store.filter = selectedFilter ?? .all }
    }
    @Published var isCapturing = false
    @Published var isStarting = false
    @Published var activePort: UInt16?
    @Published var lastError: String?
    @Published var statusMessage: String?
    @Published var plugins: [PluginDescriptor] = []
    @Published var pluginIssues: [PluginLoadIssue] = []
    @Published var breakpointConfig: BreakpointConfiguration = .empty
    @Published var quickBreakpointDraft: BreakpointRule?
    @Published var breakpointPrefill: BreakpointPrefill?
    @Published var pendingBreakpoints: [BreakpointPendingItem] = []
    @Published var resolvedBreakpoints: [BreakpointResolvedRecord] = []
    @Published var maskSensitiveData = true
    /// 流量条数镜像：RootView / 工具栏不是直接观察 FlowStore 的，
    /// 需要这个 @Published 值来驱动清理按钮可用态与计数刷新。
    @Published private(set) var flowCount: Int = 0

    @Published var certificateTrusted = false
    @Published var certificateFingerprint = ""
    @Published var certificateBusy = false
    @Published var systemProxyEnabled = false
    @Published var systemProxyBusy = false
    @Published var lanAddresses: [LANAddress] = []
    @Published var pinnedHosts: [String] = [] {
        didSet { pinnedHostSet = Set(pinnedHosts) }
    }
    @Published var pinnedURLs: [String] = [] {
        didSet { pinnedURLSet = Set(pinnedURLs) }
    }
    /// 供列表逐行判断固定状态使用的集合索引，避免每行 O(n) 数组查找。
    private var pinnedHostSet: Set<String> = []
    private var pinnedURLSet: Set<String> = []
    @Published var appearance: AppAppearance = .dark {
        didSet {
            guard appearance != oldValue else { return }
            persistAppearance()
        }
    }
    @Published var systemIsDark: Bool = AppModel.currentSystemIsDark()

    @Published var noteEditingFlow: CaptureFlow?
    @Published var noteDraft = ""
    @Published var replayDraft: ReplayDraft?
    @Published var mappingConfig = MappingConfiguration()
    @Published var mockConfig = MockConfiguration()
    @Published var networkConditionsConfig = NetworkConditionsConfiguration()
    @Published var mcpServerRunning = false
    @Published var mcpServerPort: UInt16 = 0
    @Published var mcpServerError: String?

    private var engine: ProxyEngine?
    private var breakpointAutoCloseTask: Task<Void, Never>?
    private var expectsResponseBreakpoint = false
    private var cancellables = Set<AnyCancellable>()
    private var appearanceObservers: [NSObjectProtocol] = []
    private var bootstrapTask: Task<Void, Never>?
    private var systemProxyConfiguredByApp = false
    private var isTerminationRequested = false
    private let persistsConfiguration: Bool

    init(persistsConfiguration: Bool = true) {
        self.persistsConfiguration = persistsConfiguration
        let flowStore = FlowStore()
        store = flowStore
        let captureSnapshots = CaptureFlowSnapshotStore()
        captureFlowStore = captureSnapshots
        pluginManager = PluginManager()
        certificateAuthority = CertificateAuthority()
        mappingStore = MappingRuleStore()
        let snapshotMockURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("PacketLens-Snapshot-\(UUID().uuidString).mocks.json")
        let loadedMockStore = MockRuleStore(fileURL: persistsConfiguration ? nil : snapshotMockURL)
        mockStore = loadedMockStore
        mcpServer = MCPMockServer(
            mockStore: loadedMockStore,
            captureFlowStore: captureSnapshots,
            port: Self.configuredMCPPort()
        )
        let snapshotNetworkURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("PacketLens-Snapshot-\(UUID().uuidString).network-conditions.json")
        let loadedNetworkStore = NetworkConditionStore(fileURL: persistsConfiguration ? nil : snapshotNetworkURL)
        networkConditionStore = loadedNetworkStore
        let snapshotBreakpointURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("PacketLens-Snapshot-\(UUID().uuidString).breakpoints.json")
        let loadedBreakpointStore = BreakpointRuleStore(
            fileURL: persistsConfiguration ? nil : snapshotBreakpointURL
        )
        breakpointStore = loadedBreakpointStore
        breakpointController = BreakpointController(store: loadedBreakpointStore)
        mappingConfig = mappingStore.snapshot()
        mockConfig = loadedMockStore.snapshot()
        networkConditionsConfig = loadedNetworkStore.snapshot()
        breakpointConfig = loadedBreakpointStore.snapshot()
        configuration = persistsConfiguration ? Self.loadConfiguration() : ProxyConfiguration()
        if persistsConfiguration {
            let loadedPinnedHosts = Self.loadStringArray(forKey: Self.pinnedHostsKey)
            let loadedPinnedURLs = Self.loadStringArray(forKey: Self.pinnedURLsKey)
            pinnedHosts = loadedPinnedHosts
            pinnedURLs = loadedPinnedURLs
            pinnedHostSet = Set(loadedPinnedHosts)
            pinnedURLSet = Set(loadedPinnedURLs)
            if let rawAppearance = UserDefaults.standard.string(forKey: Self.appearanceKey),
               let savedAppearance = AppAppearance(rawValue: rawAppearance) {
                appearance = savedAppearance
            }
        }
        let fileManager = FileManager.default
        let applicationSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        let defaultPluginDirectory = applicationSupport
            .appendingPathComponent("PacketLens", isDirectory: true)
            .appendingPathComponent("Plugins", isDirectory: true)
        pluginDirectory = defaultPluginDirectory

        if let overridePath = ProcessInfo.processInfo.environment["PACKETLENS_PLUGIN_DIR"], !overridePath.isEmpty {
            pluginDirectories = [URL(fileURLWithPath: overridePath, isDirectory: true), defaultPluginDirectory]
        } else {
            pluginDirectories = [defaultPluginDirectory]
        }

        bootstrapTask = Task { [weak self] in
            await self?.bootstrap()
        }
        mockStore.setChangeHandler { [weak self] configuration in
            Task { @MainActor in
                self?.mockConfig = configuration
            }
        }
        networkConditionStore.setChangeHandler { [weak self] configuration in
            Task { @MainActor in
                self?.networkConditionsConfig = configuration
            }
        }
        breakpointStore.setChangeHandler { [weak self] configuration in
            Task { @MainActor in
                self?.breakpointConfig = configuration
            }
        }
        breakpointController.setChangeHandler { [weak self] items in
            Task { @MainActor in
                self?.handlePendingBreakpointsChanged(items)
            }
        }
        BreakpointWindowController.shared.configure(model: self)
        PacketLensLifecycle.model = self
        TrafficListKeyMonitor.install(model: self)
        let pendingOpenURLs = PacketLensAppDelegate.consumePendingOpenURLs()
        if !pendingOpenURLs.isEmpty {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                for url in pendingOpenURLs {
                    _ = self.importHAR(from: url)
                }
            }
        }

        let themeObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.refreshSystemAppearance() }
        }
        let activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.refreshSystemAppearance() }
        }
        appearanceObservers = [themeObserver, activeObserver]

        // MCP 快照改为增量同步：只在单条 upsert/删除时更新对应条目，
        // 不再每条新请求都整表拷贝（大正文时尤其明显）。
        flowStore.onMutation = { [weak captureSnapshots] mutation in
            guard let captureSnapshots else { return }
            switch mutation {
            case .upsert(let flow):
                captureSnapshots.upsert(flow)
            case .remove(let ids):
                captureSnapshots.remove(ids: ids)
            case .reset:
                captureSnapshots.removeAll()
            }
        }

        flowStore.$flows
            .sink { [weak self, weak captureSnapshots] flows in
                // 初始化时快照为空：同步一次全量；后续变化走 onMutation 增量。
                if let captureSnapshots, captureSnapshots.snapshot().isEmpty, !flows.isEmpty {
                    captureSnapshots.update(flows)
                }
                let count = flows.count
                if self?.flowCount != count {
                    self?.flowCount = count
                }
            }
            .store(in: &cancellables)
    }

    var currentProxyPort: UInt16 {
        activePort ?? configuration.port
    }

    var mcpEndpointURL: String {
        let port = mcpServerPort == 0 ? mcpServer.requestedPort : mcpServerPort
        return MCPMetadata.endpointURL(host: mcpServer.host, port: port)
    }

    var isMCPPluginEnabled: Bool {
        plugins.first(where: { $0.id == MCPMetadata.pluginIdentifier })?.isEnabled ?? false
    }

    var activeNetworkConditionRule: NetworkConditionRule? {
        guard networkConditionsConfig.isEnabled else { return nil }
        if let activeID = networkConditionsConfig.activeRuleID,
           let rule = networkConditionsConfig.rules.first(where: { $0.id == activeID && $0.isEnabled }) {
            return rule
        }
        return networkConditionsConfig.rules.first(where: \.isEnabled)
    }

    var localProxyHost: String {
        configuration.localProxyHost
    }

    var proxyAddress: String {
        "\(localProxyHost):\(currentProxyPort)"
    }

    var lanProxyEndpoints: [String] {
        lanAddresses.map { "\($0.address):\(currentProxyPort)" }
    }

    var primaryLANProxyEndpoint: String? {
        lanProxyEndpoints.first
    }

    var detectedLANProxyEndpoint: String? {
        lanAddresses.first.map { "\($0.address):\(currentProxyPort)" }
    }

    var preferredLANProxyEndpoint: String? {
        if configuration.allowLANConnections, let endpoint = primaryLANProxyEndpoint {
            return endpoint
        }
        return detectedLANProxyEndpoint
    }

    var certificatePortalURL: String {
        if let endpoint = preferredLANProxyEndpoint {
            return "http://\(endpoint)/ssl"
        }
        return "http://127.0.0.1:\(currentProxyPort)/ssl"
    }

    var statusProxyAddress: String {
        if configuration.allowLANConnections, let endpoint = primaryLANProxyEndpoint {
            return endpoint
        }
        return proxyAddress
    }

    var listeningAddressSummary: String {
        if configuration.allowLANConnections, let endpoint = primaryLANProxyEndpoint {
            return endpoint
        }
        return proxyAddress
    }

    var curlCommand: String {
        "curl -x http://\(localProxyHost):\(currentProxyPort) http://example.com/"
    }

    var enabledPluginCount: Int {
        plugins.filter(\.isEnabled).count
    }

    var activeFilter: FlowFilter {
        selectedFilter ?? .all
    }

    var hasActiveSidebarSelection: Bool {
        store.selectedDomain != nil
            || store.selectedEndpointKey != nil
            || store.selectedPathPrefix != nil
            || store.selectedApp != nil
            || store.contentFilter != .all
            || !store.searchText.isEmpty
    }

    func bootstrap() async {
        refreshLANAddresses()
        if persistsConfiguration, Self.isSystemProxyOwned() {
            let host = localProxyHost
            let port = currentProxyPort
            let stillPointsToPacketLens = await Task.detached(priority: .utility) {
                SystemProxyManager.isProxyEnabled(host: host, port: port)
            }.value
            if stillPointsToPacketLens {
                await disableSystemProxyQuietly()
            } else {
                setSystemProxyOwned(false)
            }
        }
        await refreshCertificateStatus()
        for plugin in BuiltinPluginCatalog.makePlugins() {
            await pluginManager.registerBuiltIn(plugin)
        }
        await reloadPlugins()
        await refreshSystemProxyStatus()
        seedDemoDataIfRequested()
        scheduleAutoStartIfNeeded()
    }

    private func scheduleAutoStartIfNeeded() {
        guard persistsConfiguration, !isTerminationRequested else { return }
        Task { [weak self] in
            guard let self, !self.isTerminationRequested else { return }
            await self.startCapture()
        }
    }

    private func seedDemoDataIfRequested() {
        guard ProcessInfo.processInfo.environment["PACKETLENS_DEMO_DATA"] == "1" else { return }

        let now = Date()
        let itemsJSON = """
        {
          "items": [
            {"id": 38291, "title": "示例条目 A", "stock": 12},
            {"id": 38290, "title": "示例条目 B", "stock": 0},
            {"id": 38289, "title": "示例条目 C", "stock": 3}
          ],
          "next_cursor": "eyJwYWdlIjoyLCJsaW1pdCI6MjB9",
          "user": {"id": 10001, "name": "iNet Demo"}
        }
        """

        var itemsFlow = CaptureFlow(
            sequence: 230,
            startedAt: now.addingTimeInterval(-1.2),
            durationMs: 86,
            kind: .https,
            scheme: "https",
            host: "api.example.com",
            port: 443,
            method: "GET",
            path: "/v1/items?limit=20&token=demo",
            statusCode: 200,
            protocolVersion: "HTTP/1.1",
            request: HTTPRequestSnapshot(
                protocolVersion: "HTTP/1.1",
                headers: [
                    HTTPHeader(name: "Host", value: "api.example.com"),
                    HTTPHeader(name: "Connection", value: "keep-alive"),
                    HTTPHeader(name: "User-Agent", value: PacketLensMetadata.demoUserAgent),
                    HTTPHeader(name: "Accept", value: "application/json"),
                    HTTPHeader(name: "Accept-Encoding", value: "gzip, deflate")
                ],
                body: HTTPBody(data: Data())
            ),
            response: HTTPResponseSnapshot(
                protocolVersion: "HTTP/1.1",
                headers: [
                    HTTPHeader(name: "Content-Type", value: "application/json; charset=utf-8"),
                    HTTPHeader(name: "Content-Length", value: String(itemsJSON.utf8.count)),
                    HTTPHeader(name: "Connection", value: "keep-alive"),
                    HTTPHeader(name: "Server", value: "DemoEdge/1.0"),
                    HTTPHeader(name: "Cache-Control", value: "private, max-age=0")
                ],
                body: HTTPBody(data: Data(itemsJSON.utf8), byteCount: itemsJSON.utf8.count)
            ),
            requestBytes: 486,
            responseBytes: 744,
            state: .completed,
            clientAppName: "Google Chrome Helper",
            clientPID: 4321,
            remoteAddress: "203.0.113.20",
            note: "商品列表接口，响应为 JSON。"
        )
        itemsFlow.isFavorite = true
        itemsFlow.annotations = [
            PluginAnnotation(
                pluginID: "builtin.sensitive-data",
                pluginName: "敏感信息检测",
                title: "检测到 1 处敏感信息",
                detail: "查询参数 token。分享或导出前请确认已脱敏。",
                severity: .warning,
                category: "privacy"
            ),
            PluginAnnotation(
                pluginID: "builtin.security-headers",
                pluginName: "安全响应头审计",
                title: "可补充安全响应头",
                detail: "缺少 X-Content-Type-Options\n缺少 Content-Security-Policy",
                severity: .info,
                category: "security"
            )
        ]
        store.upsert(itemsFlow)

        let notificationCount = CaptureFlow(
            sequence: 228,
            startedAt: now.addingTimeInterval(-2.4),
            durationMs: 54,
            kind: .https,
            scheme: "https",
            host: "api.example.com",
            port: 443,
            method: "GET",
            path: "/v1/notifications/count",
            statusCode: 200,
            request: HTTPRequestSnapshot(headers: [
                HTTPHeader(name: "Host", value: "api.example.com"),
                HTTPHeader(name: "Connection", value: "keep-alive"),
                HTTPHeader(name: "Accept", value: "application/json")
            ]),
            response: HTTPResponseSnapshot(
                headers: [
                    HTTPHeader(name: "Content-Type", value: "application/json; charset=utf-8"),
                    HTTPHeader(name: "X-Engine-Type", value: "edge-proxy")
                ],
                body: HTTPBody(data: Data("{\"count\":3}".utf8))
            ),
            requestBytes: 214,
            responseBytes: 391,
            state: .completed,
            clientAppName: "Google Chrome Helper",
            clientPID: 4321,
            remoteAddress: "203.0.113.20"
        )
        store.upsert(notificationCount)

        var order = CaptureFlow(
            sequence: 225,
            startedAt: now.addingTimeInterval(-4.1),
            durationMs: 1_240,
            kind: .https,
            scheme: "https",
            host: "order.example.com",
            port: 443,
            method: "POST",
            path: "/v1/orders",
            statusCode: 500,
            request: HTTPRequestSnapshot(headers: [
                HTTPHeader(name: "Host", value: "order.example.com"),
                HTTPHeader(name: "Content-Type", value: "application/json"),
                HTTPHeader(name: "Authorization", value: "Bearer demo"),
                HTTPHeader(name: "Connection", value: "keep-alive")
            ], body: HTTPBody(data: Data("{\"sku\":\"PL-001\",\"sku_name\":\"iNet Pro 年度订阅\",\"count\":2,\"options\":{\"coupon\":\"DEMO10\",\"gift\":true},\"tags\":[\"proxy\",\"debug\"]}".utf8))),
            response: HTTPResponseSnapshot(headers: [
                HTTPHeader(name: "Content-Type", value: "application/json"),
                HTTPHeader(name: "Server", value: "OrderService")
            ], body: HTTPBody(data: Data("{\"error\":\"upstream_timeout\"}".utf8))),
            requestBytes: 742,
            responseBytes: 2_380,
            state: .completed,
            clientAppName: "DemoApp",
            clientPID: 5120,
            remoteAddress: "198.51.100.24",
            note: "订单提交接口返回 500，结合慢请求标注排查。"
        )
        order.annotations = [
            PluginAnnotation(pluginID: "builtin.performance", pluginName: "性能与状态检查", title: "服务端错误 500", detail: "目标服务返回 500，建议结合响应体与时间线排查。", severity: .error, category: "status"),
            PluginAnnotation(pluginID: "builtin.performance", pluginName: "性能与状态检查", title: "慢请求", detail: "本次请求耗时 1.24s，超过 1 秒阈值。", severity: .warning, category: "performance"),
            PluginAnnotation(pluginID: "builtin.sensitive-data", pluginName: "敏感信息检测", title: "检测到 1 处敏感信息", detail: "请求头 Authorization。", severity: .warning, category: "privacy")
        ]
        store.upsert(order)

        let tunnel = CaptureFlow(
            sequence: 221,
            startedAt: now.addingTimeInterval(-6.2),
            durationMs: 432,
            kind: .tunnel,
            scheme: "tcp",
            host: "poke.example.com",
            port: 443,
            method: "CONNECT",
            path: "",
            statusCode: 200,
            request: HTTPRequestSnapshot(headers: [
                HTTPHeader(name: "Host", value: "poke.example.com:443"),
                HTTPHeader(name: "Proxy-Connection", value: "keep-alive")
            ]),
            response: HTTPResponseSnapshot(headers: [HTTPHeader(name: "Proxy-Agent", value: PacketLensMetadata.proxyAgent)]),
            requestBytes: 6_142,
            responseBytes: 18_200,
            state: .completed,
            clientAppName: "SampleApp",
            clientPID: 6402,
            remoteAddress: "203.0.113.30"
        )
        store.upsert(tunnel)

        let script = CaptureFlow(
            sequence: 218,
            startedAt: now.addingTimeInterval(-7.3),
            durationMs: 24,
            kind: .http,
            scheme: "http",
            host: "cdn.example.com",
            port: 80,
            method: "GET",
            path: "/assets/app.js",
            statusCode: 200,
            request: HTTPRequestSnapshot(headers: [HTTPHeader(name: "Host", value: "cdn.example.com")]),
            response: HTTPResponseSnapshot(headers: [
                HTTPHeader(name: "Content-Type", value: "application/javascript; charset=utf-8"),
                HTTPHeader(name: "Content-Length", value: "82400")
            ], body: HTTPBody(data: Data("function bootINet(){return true;}".utf8))),
            requestBytes: 220,
            responseBytes: 82_600,
            state: .completed,
            clientAppName: "Safari",
            clientPID: 7712,
            remoteAddress: "203.0.113.40"
        )
        store.upsert(script)

        let webSocket = CaptureFlow(
            sequence: 214,
            startedAt: now.addingTimeInterval(-9.2),
            durationMs: 112,
            kind: .websocket,
            scheme: "https",
            host: "ws.example.com",
            port: 443,
            method: "GET",
            path: "/ws/notifications",
            statusCode: 101,
            request: HTTPRequestSnapshot(headers: [
                HTTPHeader(name: "Host", value: "ws.example.com"),
                HTTPHeader(name: "Upgrade", value: "websocket"),
                HTTPHeader(name: "Connection", value: "Upgrade")
            ]),
            response: HTTPResponseSnapshot(headers: [
                HTTPHeader(name: "Upgrade", value: "websocket"),
                HTTPHeader(name: "Connection", value: "Upgrade")
            ]),
            requestBytes: 312,
            responseBytes: 241,
            state: .completed,
            clientAppName: "Google Chrome Helper",
            clientPID: 4321,
            remoteAddress: "203.0.113.20",
            note: "WebSocket 握手已捕获。"
        )
        store.upsert(webSocket)

        let notFound = CaptureFlow(
            sequence: 209,
            startedAt: now.addingTimeInterval(-11.1),
            durationMs: 61,
            kind: .https,
            scheme: "https",
            host: "cdn.example.com",
            port: 443,
            method: "GET",
            path: "/v1/missing",
            statusCode: 404,
            request: HTTPRequestSnapshot(headers: [HTTPHeader(name: "Host", value: "cdn.example.com")]),
            response: HTTPResponseSnapshot(headers: [HTTPHeader(name: "Content-Type", value: "text/html")], body: HTTPBody(data: Data("<h1>Not Found</h1>".utf8))),
            requestBytes: 202,
            responseBytes: 512,
            state: .completed,
            clientAppName: "Safari",
            clientPID: 7712,
            remoteAddress: "203.0.113.40"
        )
        store.upsert(notFound)

        seedDemoMappingRulesIfRequested()
        if pinnedHosts.isEmpty && pinnedURLs.isEmpty {
            pinnedHosts = ["api.example.com", "cdn.example.com"]
            pinnedURLs = [
                "https://api.example.com/v1/items",
                "https://api.example.com/v1/notifications/count"
            ]
        }

        store.selectedFlowID = itemsFlow.id
    }

    private func seedDemoMappingRulesIfRequested() {
        guard ProcessInfo.processInfo.environment["PACKETLENS_DEMO_MAPPING"] == "1"
            || ProcessInfo.processInfo.environment["PACKETLENS_DEMO_DATA"] == "1" else {
            return
        }
        let fileManager = FileManager.default
        let demoDirectory = fileManager.temporaryDirectory
            .appendingPathComponent("PacketLensDemoMapping", isDirectory: true)
        let statusDirectory = demoDirectory.appendingPathComponent("catalog", isDirectory: true)
        try? fileManager.createDirectory(at: statusDirectory, withIntermediateDirectories: true)
        let itemsFile = demoDirectory.appendingPathComponent("item_list.json")
        let itemsContent = """
        HTTP/1.1 200 OK
        Content-Type: application/json; charset=utf-8

        {
          "status": "ok",
          "items": [
            {"id": 101, "title": "本地映射响应"},
            {"id": 102, "title": "离线联调 Mock"}
          ]
        }
        """
        let statusFile = statusDirectory.appendingPathComponent("item_cache.json")
        if !fileManager.fileExists(atPath: itemsFile.path) {
            try? Data(itemsContent.utf8).write(to: itemsFile)
        }
        if !fileManager.fileExists(atPath: statusFile.path) {
            try? Data("{\"items\":[{\"id\":9001},{\"id\":9002}]}".utf8).write(to: statusFile)
        }

        mappingConfig = MappingConfiguration(
            mapLocalEnabled: true,
            mapRemoteEnabled: true,
            localRules: [
                MapLocalRule(
                    name: "Items Mock",
                    method: "ANY",
                    matchPattern: "api.example.com",
                    matchType: .wildcard,
                    includeSubpaths: true,
                    targetType: .file,
                    path: itemsFile.path
                ),
                MapLocalRule(
                    name: "目录映射",
                    method: "GET",
                    matchPattern: "192.0.2.20:9080/v1/items",
                    matchType: .wildcard,
                    includeSubpaths: true,
                    targetType: .directory,
                    path: demoDirectory.path
                )
            ],
            remoteRules: [
                MapRemoteRule(
                    name: "灰度环境",
                    method: "ANY",
                    matchPattern: "api.example.com",
                    matchType: .wildcard,
                    includeSubpaths: true,
                    scheme: "http",
                    host: "192.0.2.30",
                    port: 9080,
                    path: nil,
                    query: nil,
                    preserveHostHeader: false
                ),
                MapRemoteRule(
                    name: "订单接口",
                    method: "POST",
                    matchPattern: "192.0.2.40:8085/v1/relationships/*",
                    matchType: .wildcard,
                    includeSubpaths: true,
                    scheme: "http",
                    host: "192.0.2.50",
                    port: 9080,
                    path: nil,
                    query: nil,
                    preserveHostHeader: true
                )
            ]
        )
    }

    func waitForBootstrap() async {
        await bootstrapTask?.value
    }

    func toggleCapture() {
        if isCapturing {
            stopCapture()
        } else {
            Task { await startCapture() }
        }
    }

    func startCapture() async {
        guard !isCapturing, !isStarting else { return }
        isStarting = true
        lastError = nil
        await waitForBootstrap()

        do {
            let newEngine = makeProxyEngine()
            let port = try newEngine.start()
            engine = newEngine
            activePort = port
            isCapturing = true
            refreshLANAddresses()
            await refreshSystemProxyStatus()
        } catch {
            let message = error.localizedDescription
            if message.localizedCaseInsensitiveContains("address already in use") || message.contains("48") {
                lastError = "代理端口 \(configuration.port) 已被占用，可能正在运行其他代理程序。请在设置中更换端口或先关闭占用程序。"
            } else {
                lastError = message
            }
            activePort = nil
            engine = nil
            isCapturing = false
            if systemProxyConfiguredByApp {
                await disableSystemProxyQuietly()
            }
        }
        isStarting = false
    }

    func stopCapture() {
        stopEngineOnly()
        if systemProxyConfiguredByApp {
            Task {
                await disableSystemProxyQuietly()
            }
        }
    }

    func stopCaptureForAppExit() {
        isTerminationRequested = true
        TrafficListKeyMonitor.remove()
        mcpServer.stop()
        mcpServerRunning = false
        let host = localProxyHost
        let port = currentProxyPort
        let shouldDisableSystemProxy = systemProxyConfiguredByApp || Self.isSystemProxyOwned()
        stopEngineOnly()
        guard shouldDisableSystemProxy else { return }
        if systemProxyConfiguredByApp || SystemProxyManager.isProxyEnabled(host: host, port: port) {
            try? SystemProxyManager.setEnabled(false, host: host, port: port)
        }
        systemProxyConfiguredByApp = false
        setSystemProxyOwned(false)
    }

    private func stopEngineOnly() {
        expectsResponseBreakpoint = false
        breakpointController.cancelAll()
        pendingBreakpoints = []
        scheduleBreakpointWindowAutoClose()
        engine?.stop()
        engine = nil
        activePort = nil
        isCapturing = false
    }

    func restartCaptureIfNeeded() {
        guard isCapturing else { return }
        stopEngineOnly()
        Task { await startCapture() }
    }

    func clearFlows() {
        store.clear()
        PayloadPresentationCache.shared.clear()
    }

    func toggleDarkAppearance() {
        appearance = appearance == .dark ? .system : .dark
        refreshSystemAppearance()
    }

    var resolvedColorScheme: ColorScheme {
        appearance.resolvedColorScheme(systemIsDark: systemIsDark)
    }

    static func currentSystemIsDark() -> Bool {
        if let app = NSApp {
            return app.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }
        let style = UserDefaults.standard.string(forKey: "AppleInterfaceStyle")?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return style == "dark"
    }

    func refreshSystemAppearance() {
        let isDark = Self.currentSystemIsDark()
        if systemIsDark != isDark {
            systemIsDark = isDark
        }
    }

    private func persistAppearance() {
        guard persistsConfiguration else { return }
        UserDefaults.standard.set(appearance.rawValue, forKey: Self.appearanceKey)
    }

    func toggleFavorite(for flowID: UUID) {
        store.toggleFavorite(id: flowID)
    }

    func deleteFlow(_ flow: CaptureFlow) {
        store.delete(id: flow.id)
    }

    /// ⌘A：文本输入框聚焦时执行文本框全选，否则全选当前请求列表可见项。
    func selectAllContextual() {
        if let textView = NSApp.keyWindow?.firstResponder as? NSTextView {
            textView.selectAll(nil)
        } else {
            store.selectAllVisibleFlows()
        }
    }

    /// 删除当前多选的请求。
    func deleteSelectedFlows() {
        let count = store.deleteSelectedFlows()
        guard count > 0 else { return }
        statusMessage = "已删除 \(count) 条请求"
    }

    /// 删除某个域名/端点（可带路径前缀）下的全部请求，用于侧栏路径整体删除。
    func deleteFlows(host: String? = nil, endpointKey: String? = nil, pathPrefix: String? = nil) {
        let targets = store.flows(host: host, endpointKey: endpointKey, pathPrefix: pathPrefix)
        guard !targets.isEmpty else { return }
        store.delete(ids: Set(targets.map(\.id)))
        // 如果当前正在查看的正是刚被删掉的路径，清掉筛选回到全部列表，避免停留在空结果。
        if let host, store.selectedDomain == host {
            store.selectedDomain = nil
            store.selectedPathPrefix = nil
        }
        if let endpointKey, store.selectedEndpointKey == endpointKey {
            if let pathPrefix {
                if let current = store.selectedPathPrefix,
                   current == pathPrefix || current.hasPrefix(pathPrefix + "/") {
                    store.selectedPathPrefix = nil
                }
            } else {
                store.selectedEndpointKey = nil
                store.selectedPathPrefix = nil
            }
        }
        statusMessage = "已删除 \(targets.count) 条请求"
    }

    /// 导出指定的一批请求为 HAR。
    func exportHAR(flows: [CaptureFlow], filenamePrefix: String = "iNet") {
        guard !flows.isEmpty else {
            lastError = "当前没有可导出的流量记录"
            return
        }
        let panel = NSSavePanel()
        panel.title = "导出 HAR"
        panel.nameFieldStringValue = "\(filenamePrefix)-\(Self.timestampForFilename()).har"
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [UTType(filenameExtension: "har") ?? .json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try HARExporter.data(from: flows)
            try data.write(to: url, options: .atomic)
            statusMessage = "HAR 已导出（\(flows.count) 条请求）"
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// 从 HAR 文件导入流量。保留原有 sequence；如与现有记录冲突则从当前最大序号后顺延。
    @discardableResult
    func importHAR(from url: URL) -> Int {
        do {
            let existing = Set(store.flows.map(\.sequence))
            let starting = (existing.max() ?? 0) + 1
            var flows = try HARImporter.flows(from: url, startingSequence: starting)
            let hasConflict = flows.contains { existing.contains($0.sequence) }
            if hasConflict {
                for index in flows.indices {
                    flows[index].sequence = starting + index
                }
            }
            for index in flows.indices {
                store.upsert(flows[index])
            }
            if let first = flows.first {
                store.selectFlowManually(first.id)
            }
            statusMessage = "已导入 HAR：\(flows.count) 条请求"
            return flows.count
        } catch {
            lastError = "导入 HAR 失败：\(error.localizedDescription)"
            return 0
        }
    }

    /// 弹出文件选择器导入 HAR。
    func chooseHARImport() {
        let panel = NSOpenPanel()
        panel.title = "导入 HAR"
        panel.message = "选择要导入的 .har 文件"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [UTType(filenameExtension: "har") ?? .json]
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        for url in panel.urls {
            importHAR(from: url)
        }
    }

    /// 导出当前多选的请求为 HAR。
    func exportSelectedFlows() {
        let flows = store.selectedFlows
        guard !flows.isEmpty else {
            lastError = "请先在请求列表中选中要导出的请求"
            return
        }
        exportHAR(flows: flows, filenamePrefix: "iNet-selected")
    }

    /// 导出某个域名/端点（可带路径前缀）下的请求为 HAR，用于侧栏路径整体导出。
    func exportFlows(host: String? = nil, endpointKey: String? = nil, pathPrefix: String? = nil) {
        let flows = store.flows(host: host, endpointKey: endpointKey, pathPrefix: pathPrefix)
        guard !flows.isEmpty else {
            lastError = "该路径下没有可导出的请求"
            return
        }
        let base = (endpointKey ?? host ?? "iNet").replacingOccurrences(of: ":", with: "_")
        let suffix = pathPrefix.map { $0.replacingOccurrences(of: "/", with: "_") } ?? ""
        exportHAR(flows: flows, filenamePrefix: "\(base)\(suffix)")
    }

    func copyToPasteboard(_ value: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(value, forType: .string)
    }

    func copyURL(for flow: CaptureFlow) {
        copyToPasteboard(flow.url)
        statusMessage = "已复制网址"
    }

    func copyCurl(for flow: CaptureFlow) {
        let host: String
        if localProxyHost == "127.0.0.1" {
            host = "localhost"
        } else if localProxyHost.contains(":") && !localProxyHost.hasPrefix("[") {
            host = "[\(localProxyHost)]"
        } else {
            host = localProxyHost
        }
        let proxyURL = "http://\(host):\(currentProxyPort)"
        guard let command = FlowReplayBuilder.curlCommand(for: flow, proxyURL: proxyURL) else {
            lastError = "该记录不支持复制为 cURL"
            return
        }
        copyToPasteboard(command)
        statusMessage = "已复制 cURL"
    }

    // MARK: - Breakpoints

    func beginBreakpoint(from flow: CaptureFlow) {
        let pathWithoutQuery = flow.path.split(separator: "?", maxSplits: 1)
            .first.map(String.init) ?? flow.path
        let pattern = "\(flow.endpointKey)\(pathWithoutQuery)"
        beginBreakpoint(matchPattern: pattern, suggestedName: pattern, method: flow.method)
    }

    func beginBreakpoint(matchPattern: String, suggestedName: String, method: String = "ANY") {
        breakpointPrefill = BreakpointPrefill(
            method: method,
            matchPattern: matchPattern,
            suggestedName: suggestedName
        )
        openBreakpointManager()
    }

    func openBreakpointWindow() {
        guard !pendingBreakpoints.isEmpty || !resolvedBreakpoints.isEmpty else { return }
        BreakpointWindowController.shared.show()
    }

    // MARK: - Secondary windows

    func openPluginCenter() {
        PanelWindowController.shared.presentPluginCenter(model: self)
    }

    func openProxyPort() {
        PanelWindowController.shared.presentProxyPort(model: self)
    }

    /// 系统保留/低权限端口提示（< 1024）。
    func isReservedPort(_ port: UInt16) -> Bool {
        port > 0 && port < 1024
    }

    /// 应用新的代理端口：
    /// - 抓包中：先停掉旧监听，写入端口并重启；若新端口占用则回滚旧端口并返回 false。
    /// - 未抓包：只更新配置并持久化。
    @discardableResult
    func applyProxyPort(_ port: UInt16) -> Bool {
        let previousPort = configuration.port
        guard port > 0, port != previousPort else { return true }
        guard !isStarting else {
            lastError = "代理正在启动，请稍后再修改端口。"
            return false
        }

        let wasCapturing = isCapturing
        let systemProxyWasEnabled = systemProxyEnabled || systemProxyConfiguredByApp
        if wasCapturing {
            stopEngineOnly()
        }
        configuration.port = port

        guard wasCapturing else {
            if systemProxyWasEnabled {
                // 未运行时不应该有系统代理，但保持幂等：尝试把旧端口的系统代理关闭。
                Task { await disableSystemProxyQuietly() }
            }
            statusMessage = "代理端口已改为 \(port)，开始抓包后生效"
            return true
        }

        do {
            let newEngine = makeProxyEngine()
            let boundPort = try newEngine.start()
            engine = newEngine
            activePort = boundPort
            isCapturing = true
            refreshLANAddresses()
            statusMessage = "代理端口已改为 \(boundPort)"
            if systemProxyWasEnabled {
                Task {
                    await disableSystemProxyQuietly(port: previousPort)
                    await refreshSystemProxyStatus()
                    enableSystemProxy()
                }
            }
            return true
        } catch {
            // 新端口不可用：回滚到旧端口并恢复监听。
            configuration.port = previousPort
            let fallbackEngine = makeProxyEngine()
            if let fallbackPort = try? fallbackEngine.start() {
                engine = fallbackEngine
                activePort = fallbackPort
                isCapturing = true
            }
            let message: String
            if error.localizedDescription.localizedCaseInsensitiveContains("address already in use")
                || error.localizedDescription.contains("48") {
                message = "端口 \(port) 已被占用，已恢复为 \(previousPort)。"
            } else {
                message = "无法使用端口 \(port)：\(error.localizedDescription)"
            }
            lastError = message
            refreshLANAddresses()
            return false
        }
    }

    /// 创建代理引擎，供 startCapture 与端口热切换复用。
    private func makeProxyEngine() -> ProxyEngine {
        let flowStore = store
        return ProxyEngine(
            configuration: configuration,
            certificateAuthority: certificateAuthority,
            mappingStore: mappingStore,
            mockStore: mockStore,
            networkConditionStore: networkConditionStore,
            breakpointController: breakpointController,
            annotator: pluginManager
        ) { flow in
            Task { @MainActor in
                flowStore.upsert(flow)
            }
        }
    }

    func openMCPGuide() {
        PanelWindowController.shared.presentMCPGuide(model: self)
    }

    func openPluginExtensionGuide() {
        PanelWindowController.shared.presentPluginExtensionGuide(model: self)
    }

    func openCertificateManager() {
        PanelWindowController.shared.presentCertificate(model: self)
    }

    func openMapLocalManager() {
        PanelWindowController.shared.presentMapLocalManager(model: self)
    }

    func openMapRemoteManager() {
        PanelWindowController.shared.presentMapRemoteManager(model: self)
    }

    func openNetworkConditions() {
        PanelWindowController.shared.presentNetworkConditionsManager(model: self)
    }

    func openBreakpointManager() {
        PanelWindowController.shared.presentBreakpointManager(model: self)
    }

    func consumeBreakpointPrefill() -> BreakpointPrefill? {
        defer { breakpointPrefill = nil }
        return breakpointPrefill
    }

    func upsertBreakpointRule(_ rule: BreakpointRule) {
        if let index = breakpointConfig.rules.firstIndex(where: { $0.id == rule.id }) {
            breakpointConfig.rules[index] = rule
        } else {
            breakpointConfig.rules.append(rule)
        }
        persistBreakpointConfig()
    }

    func setBreakpointToolEnabled(_ enabled: Bool) {
        breakpointConfig.isEnabled = enabled
        persistBreakpointConfig()
        // 关闭断点工具时把已经暂停等待的请求按 Abort 释放，避免它们一直卡在 loading。
        if !enabled, !pendingBreakpoints.isEmpty {
            abortPendingBreakpointsOnWindowClose()
        }
    }

    func setBreakpointRuleEnabled(id: UUID, enabled: Bool) {
        guard let index = breakpointConfig.rules.firstIndex(where: { $0.id == id }) else { return }
        breakpointConfig.rules[index].isEnabled = enabled
        persistBreakpointConfig()
    }

    func setBreakpointPhase(id: UUID, phase: BreakpointPhase, enabled: Bool) {
        guard let index = breakpointConfig.rules.firstIndex(where: { $0.id == id }) else { return }
        switch phase {
        case .request: breakpointConfig.rules[index].breakOnRequest = enabled
        case .response: breakpointConfig.rules[index].breakOnResponse = enabled
        }
        persistBreakpointConfig()
    }

    func deleteBreakpointRule(id: UUID) {
        breakpointConfig.rules.removeAll { $0.id == id }
        persistBreakpointConfig()
    }

    func duplicateBreakpointRule(id: UUID) {
        guard let index = breakpointConfig.rules.firstIndex(where: { $0.id == id }) else { return }
        var copy = breakpointConfig.rules[index]
        copy = BreakpointRule(
            name: copy.name,
            isEnabled: copy.isEnabled,
            method: copy.method,
            matchPattern: copy.matchPattern,
            matchType: copy.matchType,
            includeSubpaths: copy.includeSubpaths,
            breakOnRequest: copy.breakOnRequest,
            breakOnResponse: copy.breakOnResponse
        )
        breakpointConfig.rules.insert(copy, at: index + 1)
        persistBreakpointConfig()
    }

    func moveBreakpointRule(id: UUID, by offset: Int) {
        guard let index = breakpointConfig.rules.firstIndex(where: { $0.id == id }) else { return }
        let target = index + offset
        guard breakpointConfig.rules.indices.contains(target) else { return }
        breakpointConfig.rules.swapAt(index, target)
        persistBreakpointConfig()
    }

    func resolveBreakpoint(
        id: UUID,
        action: BreakpointAction,
        requestEdit: BreakpointRequestEdit? = nil,
        responseEdit: BreakpointResponseEdit? = nil
    ) {
        guard let item = pendingBreakpoints.first(where: { $0.id == id }) else { return }
        let record = BreakpointResolvedRecord(
            id: id,
            item: item,
            action: action,
            resolvedAt: Date(),
            editedRequest: requestEdit,
            editedResponse: responseEdit
        )
        // 同一笔交易在 Request 断点后还会继续进入 Response 断点，只保留最新一行。
        resolvedBreakpoints.removeAll { $0.item.sequence == item.sequence }
        resolvedBreakpoints.append(record)
        if resolvedBreakpoints.count > 60 {
            resolvedBreakpoints.removeFirst(resolvedBreakpoints.count - 60)
        }
        pendingBreakpoints.removeAll { $0.id == id }
        expectsResponseBreakpoint = item.phase == .request
            && action == .proceed
            && item.continueWillBreakResponse
        breakpointController.resolve(
            id: id,
            action: action,
            requestEdit: requestEdit,
            responseEdit: responseEdit
        )
        if pendingBreakpoints.isEmpty && !expectsResponseBreakpoint {
            scheduleBreakpointWindowAutoClose()
        }
    }

    private func handlePendingBreakpointsChanged(_ items: [BreakpointPendingItem]) {
        pendingBreakpoints = items
        if items.isEmpty {
            if !expectsResponseBreakpoint {
                scheduleBreakpointWindowAutoClose()
            }
            return
        }
        expectsResponseBreakpoint = false
        breakpointAutoCloseTask?.cancel()
        breakpointAutoCloseTask = nil
        BreakpointWindowController.shared.show()
    }

    private func scheduleBreakpointWindowAutoClose() {
        breakpointAutoCloseTask?.cancel()
        guard BreakpointWindowController.shared.isVisible else { return }
        breakpointAutoCloseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled, let self, self.pendingBreakpoints.isEmpty, !self.expectsResponseBreakpoint else {
                return
            }
            BreakpointWindowController.shared.hide()
        }
    }

    /// 断点窗口被用户关闭时调用：把所有等待中的断点请求按 Abort 处理，
    /// 让代理会话解除阻塞、客户端收到 502 并结束 loading，不留下悬挂的线程或信号量。
    func abortPendingBreakpointsOnWindowClose() {
        let pending = pendingBreakpoints.isEmpty ? breakpointController.pendingItems() : pendingBreakpoints
        let hasPending = !pending.isEmpty || expectsResponseBreakpoint
        guard hasPending else { return }
        expectsResponseBreakpoint = false
        breakpointAutoCloseTask?.cancel()
        breakpointAutoCloseTask = nil
        // 记录被中止的断点，之后重新打开断点窗口仍能看到这些请求被「已放弃」。
        for item in pending {
            let record = BreakpointResolvedRecord(
                id: item.id,
                item: item,
                action: .abort,
                resolvedAt: Date(),
                editedRequest: nil,
                editedResponse: nil
            )
            resolvedBreakpoints.removeAll { $0.item.sequence == item.sequence }
            resolvedBreakpoints.append(record)
        }
        if resolvedBreakpoints.count > 60 {
            resolvedBreakpoints.removeFirst(resolvedBreakpoints.count - 60)
        }
        pendingBreakpoints = []
        // cancelAll 会把每个挂起项设为 .abort 并 signal 信号量，代理线程随即返回错误响应。
        breakpointController.cancelAll()
    }

    func clearResolvedBreakpoints() {
        resolvedBreakpoints.removeAll()
    }

    private func persistBreakpointConfig() {
        guard persistsConfiguration else { return }
        do {
            try breakpointStore.update(breakpointConfig)
        } catch {
            lastError = "保存断点规则失败：\(error.localizedDescription)"
        }
    }

    // MARK: - Notes and replay

    func beginNoteEditing(for flow: CaptureFlow) {
        noteDraft = flow.note ?? ""
        noteEditingFlow = flow
        PanelWindowController.shared.presentNoteEditor(model: self, flow: flow)
    }

    func saveNote() {
        guard let flow = noteEditingFlow else { return }
        store.setNote(id: flow.id, note: noteDraft)
        noteEditingFlow = nil
        noteDraft = ""
    }

    func cancelNoteEditing() {
        noteEditingFlow = nil
        noteDraft = ""
    }

    func beginReplayEditor(for flow: CaptureFlow) {
        guard flow.kind != .tunnel, let url = URL(string: flow.url),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            lastError = "该记录不支持编辑后重放"
            return
        }
        let draft = ReplayDraft(
            sourceFlowID: flow.id,
            method: flow.method,
            url: flow.url,
            headersText: flow.request.headers
                .map { "\($0.name): \($0.value)" }
                .joined(separator: "\n"),
            bodyText: flow.request.body.utf8Text ?? ""
        )
        replayDraft = draft
        PanelWindowController.shared.presentReplayEditor(model: self, draft: draft)
    }

    func replay(_ flow: CaptureFlow) async {
        do {
            let request = try FlowReplayBuilder.urlRequest(for: flow)
            _ = await sendRequest(request, label: "重放")
        } catch {
            lastError = error.localizedDescription
        }
    }

    func matchingBreakpointRule(for state: ComposeRequestState) -> BreakpointRule? {
        guard let target = state.resolvedTarget else { return nil }
        return BreakpointMatcher.rule(
            forMethod: state.method,
            target: target,
            configuration: breakpointConfig
        )
    }

    func pendingBreakpoint(for state: ComposeRequestState) -> BreakpointPendingItem? {
        guard let target = state.resolvedTarget else { return nil }
        let normalizedURL = ComposeRequestCodec.absoluteURL(for: target)
        let method = state.method.uppercased()
        return pendingBreakpoints.first { item in
            item.method.uppercased() == method && item.url == normalizedURL
        }
    }

    func sendComposeRequest(_ state: ComposeRequestState) async -> Result<ReplayResponseResult, Error> {
        do {
            let request = try FlowReplayBuilder.buildRequest(
                method: state.method,
                urlString: state.url,
                headers: state.currentHeaders,
                body: state.bodyData
            )
            let response = try await performReplayRequest(request)
            statusMessage = "编辑并重复请求已发送"
            return .success(response)
        } catch {
            // 错误直接显示在编辑器的 Response 面板中，避免主窗口弹窗遮挡当前 sheet。
            return .failure(error)
        }
    }

    private func performReplayRequest(_ request: URLRequest) async throws -> ReplayResponseResult {
        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.requestCachePolicy = .reloadIgnoringLocalCacheData
        sessionConfiguration.urlCache = nil
        // 抓包时重放请求会经过本地代理，可能因为断点规则而暂停，留出更长的等待时间。
        sessionConfiguration.timeoutIntervalForRequest = 120
        sessionConfiguration.timeoutIntervalForResource = 180

        if isCapturing {
            let port = Int(currentProxyPort)
            sessionConfiguration.connectionProxyDictionary = [
                kCFNetworkProxiesHTTPEnable as String: true,
                kCFNetworkProxiesHTTPProxy as String: localProxyHost,
                kCFNetworkProxiesHTTPPort as String: port,
                kCFNetworkProxiesHTTPSEnable as String: true,
                kCFNetworkProxiesHTTPSProxy as String: localProxyHost,
                kCFNetworkProxiesHTTPSPort as String: port
            ]
        }

        let session = URLSession(configuration: sessionConfiguration)
        defer { session.finishTasksAndInvalidate() }
        let started = Date()
        let (data, response) = try await session.data(for: request)
        let duration = Date().timeIntervalSince(started) * 1000
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        let headers = http.allHeaderFields.compactMap { key, value -> HTTPHeader? in
            guard let name = key as? String else { return nil }
            return HTTPHeader(name: name, value: "\(value)")
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return ReplayResponseResult(
            statusCode: http.statusCode,
            reason: ComposeRequestCodec.defaultReason(for: http.statusCode),
            headers: headers,
            body: data,
            durationMs: duration
        )
    }

    @discardableResult
    func sendReplayDraft(_ draft: ReplayDraft) async -> Bool {
        do {
            let request = try FlowReplayBuilder.buildRequest(
                method: draft.method,
                urlString: draft.url,
                headersText: draft.headersText,
                bodyText: draft.bodyText
            )
            let success = await sendRequest(request, label: "编辑并重复")
            if success {
                replayDraft = nil
            }
            return success
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    private func sendRequest(_ request: URLRequest, label: String) async -> Bool {
        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.requestCachePolicy = .reloadIgnoringLocalCacheData
        sessionConfiguration.urlCache = nil
        sessionConfiguration.timeoutIntervalForRequest = 30

        if isCapturing {
            let port = Int(currentProxyPort)
            sessionConfiguration.connectionProxyDictionary = [
                kCFNetworkProxiesHTTPEnable as String: true,
                kCFNetworkProxiesHTTPProxy as String: localProxyHost,
                kCFNetworkProxiesHTTPPort as String: port,
                kCFNetworkProxiesHTTPSEnable as String: true,
                kCFNetworkProxiesHTTPSProxy as String: localProxyHost,
                kCFNetworkProxiesHTTPSPort as String: port
            ]
        }

        let session = URLSession(configuration: sessionConfiguration)
        defer { session.finishTasksAndInvalidate() }
        do {
            _ = try await session.data(for: request)
            statusMessage = "\(label)请求已发送"
            return true
        } catch {
            lastError = "\(label)失败：\(error.localizedDescription)"
            return false
        }
    }

    // MARK: - SSL proxying rules

    func isSSLProxyingDisabled(for host: String) -> Bool {
        !configuration.shouldInterceptHTTPS(host: host) && configuration.mitmEnabled
    }

    func toggleSSLProxying(for host: String) {
        let normalized = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return }
        var hosts = configuration.mitmBypassHosts
        if let index = hosts.firstIndex(where: { $0.lowercased() == normalized }) {
            hosts.remove(at: index)
            statusMessage = "已对 \(normalized) 启用 SSL 解密"
        } else {
            hosts.append(normalized)
            statusMessage = "已对 \(normalized) 禁用 SSL 解密，新连接将按隧道转发"
        }
        configuration.mitmBypassHosts = hosts
        restartCaptureIfNeeded()
    }

    func setSSLProxyingEnabled(_ enabled: Bool) {
        configuration.mitmEnabled = enabled
        restartCaptureIfNeeded()
    }

    func updateMITMBypassHosts(_ text: String) {
        let hosts = text
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
        guard hosts != configuration.mitmBypassHosts else {
            statusMessage = "SSL 不拦截列表未变化"
            return
        }
        configuration.mitmBypassHosts = hosts
        restartCaptureIfNeeded()
        statusMessage = "已更新 SSL 不拦截列表"
    }

    // MARK: - Certificates

    func refreshCertificateStatus() async {
        let authority = certificateAuthority
        let result = await Task.detached(priority: .userInitiated) { () -> (String, Bool) in
            try? authority.ensureRootCA()
            let fingerprint = (try? authority.fingerprintSHA256()) ?? ""
            return (fingerprint, authority.isRootCertificateTrusted())
        }.value
        certificateFingerprint = result.0
        certificateTrusted = result.1
    }

    func installRootCertificate() {
        guard !certificateBusy else { return }
        certificateBusy = true
        let authority = certificateAuthority
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try authority.installAndTrustRootCertificate()
                }.value
                await refreshCertificateStatus()
                statusMessage = certificateTrusted ? "根证书已安装并信任" : "已执行安装命令，请在系统设置中确认信任状态"
            } catch {
                lastError = error.localizedDescription
            }
            certificateBusy = false
        }
    }

    func exportRootCertificate() {
        let panel = NSSavePanel()
        panel.title = "导出 PacketLens 根证书"
        panel.nameFieldStringValue = "PacketLensRootCA.cer"
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [UTType(filenameExtension: "cer") ?? .data]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try certificateAuthority.exportRootCertificate(to: url)
            statusMessage = "根证书已导出"
        } catch {
            lastError = error.localizedDescription
        }
    }

    func copyRootCertificatePEM() {
        do {
            let pem = try String(contentsOf: certificateAuthority.rootCertificatePEMURL, encoding: .utf8)
            copyToPasteboard(pem)
            statusMessage = "已复制根证书 PEM"
        } catch {
            lastError = error.localizedDescription
        }
    }

    func openCertificateDirectory() {
        try? FileManager.default.createDirectory(at: certificateAuthority.directoryURL, withIntermediateDirectories: true)
        NSWorkspace.shared.open(certificateAuthority.directoryURL)
    }

    func clearLeafCertificates() {
        do {
            try certificateAuthority.clearLeafCertificates()
            statusMessage = "已清理站点证书缓存"
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: - System proxy

    func refreshSystemProxyStatus() async {
        let host = localProxyHost
        let port = currentProxyPort
        let enabled = await Task.detached(priority: .utility) {
            SystemProxyManager.isProxyEnabled(host: host, port: port)
        }.value
        systemProxyEnabled = enabled
    }

    func enableSystemProxy() {
        guard isCapturing else {
            lastError = "请先开始抓包，再启用系统代理"
            return
        }
        guard !systemProxyBusy else { return }
        systemProxyBusy = true
        let host = localProxyHost
        let port = currentProxyPort
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try SystemProxyManager.setEnabled(true, host: host, port: port)
                }.value
                systemProxyConfiguredByApp = true
                setSystemProxyOwned(true)
                await refreshSystemProxyStatus()
                statusMessage = "系统代理已指向 \(host):\(port)"
            } catch {
                lastError = error.localizedDescription
            }
            systemProxyBusy = false
        }
    }

    func disableSystemProxy() {
        guard !systemProxyBusy else { return }
        systemProxyBusy = true
        let host = localProxyHost
        let port = currentProxyPort
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try SystemProxyManager.setEnabled(false, host: host, port: port)
                }.value
                systemProxyConfiguredByApp = false
                setSystemProxyOwned(false)
                await refreshSystemProxyStatus()
                statusMessage = "系统代理已关闭"
            } catch {
                lastError = error.localizedDescription
            }
            systemProxyBusy = false
        }
    }

    private func disableSystemProxyQuietly() async {
        await disableSystemProxyQuietly(port: currentProxyPort)
    }

    private func disableSystemProxyQuietly(port: UInt16) async {
        let host = localProxyHost
        try? await Task.detached(priority: .utility) {
            try SystemProxyManager.setEnabled(false, host: host, port: port)
        }.value
        systemProxyConfiguredByApp = false
        setSystemProxyOwned(false)
        await refreshSystemProxyStatus()
    }

    private func setSystemProxyOwned(_ owned: Bool) {
        guard persistsConfiguration else { return }
        UserDefaults.standard.set(owned, forKey: Self.systemProxyOwnedKey)
    }

    private static func isSystemProxyOwned() -> Bool {
        UserDefaults.standard.bool(forKey: systemProxyOwnedKey)
    }

    // MARK: - Plugins / HAR

    // MARK: - LAN sharing

    func refreshLANAddresses() {
        lanAddresses = LANAddressResolver.sharedIPv4Addresses()
    }

    // MARK: - Pinned hosts and URLs

    func isHostPinned(_ flow: CaptureFlow) -> Bool {
        pinnedHostSet.contains(flow.endpointKey)
    }

    func isURLPinned(_ flow: CaptureFlow) -> Bool {
        pinnedURLSet.contains(flow.pinnedURLKey)
    }

    func togglePinnedHost(for flow: CaptureFlow) {
        togglePinnedHostKey(flow.endpointKey)
    }

    func togglePinnedHostKey(_ key: String) {
        if let index = pinnedHosts.firstIndex(of: key) {
            pinnedHosts.remove(at: index)
        } else {
            pinnedHosts.insert(key, at: 0)
        }
        persistPinnedItems()
    }

    func togglePinnedURL(for flow: CaptureFlow) {
        guard flow.kind != .tunnel else { return }
        togglePinnedURLKey(flow.pinnedURLKey)
    }

    func togglePinnedURLKey(_ key: String) {
        if let index = pinnedURLs.firstIndex(of: key) {
            pinnedURLs.remove(at: index)
        } else {
            pinnedURLs.insert(key, at: 0)
        }
        persistPinnedItems()
    }

    func clearPinnedItems() {
        pinnedHosts.removeAll()
        pinnedURLs.removeAll()
        persistPinnedItems()
    }

    private static func loadStringArray(forKey key: String) -> [String] {
        UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    private func persistPinnedItems() {
        guard persistsConfiguration else { return }
        UserDefaults.standard.set(pinnedHosts, forKey: Self.pinnedHostsKey)
        UserDefaults.standard.set(pinnedURLs, forKey: Self.pinnedURLsKey)
    }

    func setLANAccessEnabled(_ enabled: Bool) {
        guard configuration.allowLANConnections != enabled else { return }
        configuration.allowLANConnections = enabled
        refreshLANAddresses()
        restartCaptureIfNeeded()
        statusMessage = enabled ? "已切换为局域网监听，手机可连接上方地址" : "已切换为仅本机监听"
    }

    private static let configurationDefaultsKey = "PacketLens.ProxyConfiguration.v1"
    private static let pinnedHostsKey = "PacketLens.PinnedHosts.v1"
    private static let pinnedURLsKey = "PacketLens.PinnedURLs.v1"
    private static let appearanceKey = "PacketLens.Appearance.v1"
    private static let systemProxyOwnedKey = "PacketLens.SystemProxyOwned.v1"

    private static func loadConfiguration() -> ProxyConfiguration {
        guard let data = UserDefaults.standard.data(forKey: configurationDefaultsKey),
              let configuration = try? JSONDecoder().decode(ProxyConfiguration.self, from: data) else {
            return ProxyConfiguration()
        }
        return configuration
    }

    private func persistConfiguration() {
        guard persistsConfiguration,
              let data = try? JSONEncoder().encode(configuration) else {
            return
        }
        UserDefaults.standard.set(data, forKey: Self.configurationDefaultsKey)
    }

    // MARK: - Mapping rules

    func setMapLocalEnabled(_ enabled: Bool) {
        mappingConfig.mapLocalEnabled = enabled
        persistMappingConfig()
    }

    func setMapRemoteEnabled(_ enabled: Bool) {
        mappingConfig.mapRemoteEnabled = enabled
        persistMappingConfig()
    }

    func beginLocalMapping(matchPattern: String, suggestedName: String) {
        var rule = MapLocalRule.newRule()
        rule.name = suggestedName
        rule.matchPattern = matchPattern
        rule.matchType = .wildcard
        rule.includeSubpaths = true
        if !mappingConfig.mapLocalEnabled {
            mappingConfig.mapLocalEnabled = true
            persistMappingConfig()
        }
        PanelWindowController.shared.presentMapLocalEditor(model: self, rule: rule)
    }

    func beginRemoteMapping(matchPattern: String, suggestedName: String) {
        var rule = MapRemoteRule.newRule()
        rule.name = suggestedName
        rule.matchPattern = matchPattern
        rule.matchType = .wildcard
        rule.includeSubpaths = true
        if !mappingConfig.mapRemoteEnabled {
            mappingConfig.mapRemoteEnabled = true
            persistMappingConfig()
        }
        PanelWindowController.shared.presentMapRemoteEditor(model: self, rule: rule)
    }

    func upsertLocalRule(_ rule: MapLocalRule) {
        if let index = mappingConfig.localRules.firstIndex(where: { $0.id == rule.id }) {
            mappingConfig.localRules[index] = rule
        } else {
            mappingConfig.localRules.append(rule)
        }
        persistMappingConfig()
    }

    func setLocalRuleEnabled(id: UUID, enabled: Bool) {
        guard let index = mappingConfig.localRules.firstIndex(where: { $0.id == id }) else { return }
        mappingConfig.localRules[index].isEnabled = enabled
        persistMappingConfig()
    }

    func deleteLocalRule(id: UUID) {
        mappingConfig.localRules.removeAll { $0.id == id }
        persistMappingConfig()
    }

    func duplicateLocalRule(id: UUID) {
        guard let index = mappingConfig.localRules.firstIndex(where: { $0.id == id }) else { return }
        let rule = mappingConfig.localRules[index]
        let copy = MapLocalRule(
            id: UUID(),
            name: rule.name + " 副本",
            isEnabled: rule.isEnabled,
            method: rule.method,
            matchPattern: rule.matchPattern,
            matchType: rule.matchType,
            includeSubpaths: rule.includeSubpaths,
            targetType: rule.targetType,
            path: rule.path,
            inlineBody: rule.inlineBody
        )
        mappingConfig.localRules.insert(copy, at: index + 1)
        persistMappingConfig()
    }

    func moveLocalRule(id: UUID, by offset: Int) {
        guard let index = mappingConfig.localRules.firstIndex(where: { $0.id == id }) else { return }
        let target = index + offset
        guard mappingConfig.localRules.indices.contains(target) else { return }
        mappingConfig.localRules.swapAt(index, target)
        persistMappingConfig()
    }

    func upsertRemoteRule(_ rule: MapRemoteRule) {
        if let index = mappingConfig.remoteRules.firstIndex(where: { $0.id == rule.id }) {
            mappingConfig.remoteRules[index] = rule
        } else {
            mappingConfig.remoteRules.append(rule)
        }
        persistMappingConfig()
    }

    func setRemoteRuleEnabled(id: UUID, enabled: Bool) {
        guard let index = mappingConfig.remoteRules.firstIndex(where: { $0.id == id }) else { return }
        mappingConfig.remoteRules[index].isEnabled = enabled
        persistMappingConfig()
    }

    func deleteRemoteRule(id: UUID) {
        mappingConfig.remoteRules.removeAll { $0.id == id }
        persistMappingConfig()
    }

    func duplicateRemoteRule(id: UUID) {
        guard let index = mappingConfig.remoteRules.firstIndex(where: { $0.id == id }) else { return }
        let rule = mappingConfig.remoteRules[index]
        let copy = MapRemoteRule(
            id: UUID(),
            name: rule.name + " 副本",
            isEnabled: rule.isEnabled,
            method: rule.method,
            matchPattern: rule.matchPattern,
            matchType: rule.matchType,
            includeSubpaths: rule.includeSubpaths,
            scheme: rule.scheme,
            host: rule.host,
            port: rule.port,
            path: rule.path,
            query: rule.query,
            preserveHostHeader: rule.preserveHostHeader
        )
        mappingConfig.remoteRules.insert(copy, at: index + 1)
        persistMappingConfig()
    }

    func moveRemoteRule(id: UUID, by offset: Int) {
        guard let index = mappingConfig.remoteRules.firstIndex(where: { $0.id == id }) else { return }
        let target = index + offset
        guard mappingConfig.remoteRules.indices.contains(target) else { return }
        mappingConfig.remoteRules.swapAt(index, target)
        persistMappingConfig()
    }

    private func persistMappingConfig() {
        do {
            try mappingStore.update(mappingConfig)
        } catch {
            lastError = "保存映射规则失败：\(error.localizedDescription)"
        }
    }

    func reloadPlugins() async {
        let fileManager = FileManager.default
        for directory in pluginDirectories {
            try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        pluginIssues = await pluginManager.loadExternalPlugins(from: pluginDirectories)
        plugins = await pluginManager.descriptors()
        if persistsConfiguration {
            syncMCPServer()
        }
    }

    func setPluginEnabled(id: String, enabled: Bool) async {
        await pluginManager.setEnabled(id: id, isEnabled: enabled)
        plugins = await pluginManager.descriptors()
        if id == MCPMetadata.pluginIdentifier {
            syncMCPServer()
        }
    }

    func refreshMockState() {
        mockConfig = mockStore.snapshot()
        mcpServerRunning = mcpServer.isRunning
        mcpServerPort = mcpServer.boundPort
    }

    func restartMCPServer() {
        mcpServer.stop()
        mcpServerRunning = false
        mcpServerError = nil
        syncMCPServer()
    }

    func setMockEnabled(_ enabled: Bool) {
        do {
            _ = try mockStore.mutate { $0.isEnabled = enabled }
            mockConfig = mockStore.snapshot()
            statusMessage = enabled ? "Mock 已启用" : "Mock 已关闭"
        } catch {
            lastError = "更新 Mock 总开关失败：\(error.localizedDescription)"
        }
    }

    func deactivateMockScenario() {
        do {
            _ = try mockStore.mutate { $0.activeScenarioID = nil }
            mockConfig = mockStore.snapshot()
        } catch {
            lastError = "取消激活 Mock 场景失败：\(error.localizedDescription)"
        }
    }

    func activateMockScenario(id: UUID) {
        do {
            _ = try mockStore.mutate { config in
                guard let scenario = config.scenarios.first(where: { $0.id == id && $0.isEnabled }) else {
                    throw NSError(domain: "PacketLens.Mock", code: 1, userInfo: [NSLocalizedDescriptionKey: "场景不存在或已停用"])
                }
                config.activeScenarioID = scenario.id
            }
            mockConfig = mockStore.snapshot()
        } catch {
            lastError = "激活 Mock 场景失败：\(error.localizedDescription)"
        }
    }

    func refreshNetworkConditionsState() {
        networkConditionsConfig = networkConditionStore.snapshot()
    }

    func setNetworkConditionsEnabled(_ enabled: Bool) {
        do {
            _ = try networkConditionStore.mutate { config in
                config.isEnabled = enabled
                if enabled, config.activeRuleID == nil {
                    if let firstEnabled = config.rules.first(where: \.isEnabled) {
                        config.activeRuleID = firstEnabled.id
                    }
                }
            }
            networkConditionsConfig = networkConditionStore.snapshot()
            statusMessage = enabled ? "网络条件已启用" : "网络条件已关闭"
        } catch {
            lastError = "更新网络条件总开关失败：\(error.localizedDescription)"
        }
    }

    func setNetworkConditionRuleEnabled(id: UUID, enabled: Bool) {
        do {
            _ = try networkConditionStore.mutate { config in
                guard let index = config.rules.firstIndex(where: { $0.id == id }) else { return }
                if enabled {
                    for ruleIndex in config.rules.indices {
                        config.rules[ruleIndex].isEnabled = ruleIndex == index
                    }
                    config.activeRuleID = id
                } else {
                    config.rules[index].isEnabled = false
                    if config.activeRuleID == id {
                        config.activeRuleID = nil
                    }
                }
            }
            networkConditionsConfig = networkConditionStore.snapshot()
        } catch {
            lastError = "更新网络条件规则失败：\(error.localizedDescription)"
        }
    }

    func upsertNetworkConditionRule(_ rule: NetworkConditionRule) {
        do {
            _ = try networkConditionStore.mutate { config in
                if let index = config.rules.firstIndex(where: { $0.id == rule.id }) {
                    var updated = rule
                    updated.isEnabled = config.rules[index].isEnabled
                    config.rules[index] = updated
                    if updated.isEnabled {
                        config.activeRuleID = updated.id
                    }
                } else {
                    let inserted = rule
                    if inserted.isEnabled {
                        for index in config.rules.indices {
                            config.rules[index].isEnabled = false
                        }
                        config.activeRuleID = inserted.id
                    }
                    config.rules.append(inserted)
                }
                if let activeID = config.activeRuleID,
                   !config.rules.contains(where: { $0.id == activeID && $0.isEnabled }) {
                    config.activeRuleID = nil
                }
            }
            networkConditionsConfig = networkConditionStore.snapshot()
        } catch {
            lastError = "保存网络条件规则失败：\(error.localizedDescription)"
        }
    }

    func deleteNetworkConditionRule(id: UUID) {
        do {
            _ = try networkConditionStore.mutate { config in
                config.rules.removeAll { $0.id == id }
                if config.activeRuleID == id {
                    config.activeRuleID = nil
                }
            }
            networkConditionsConfig = networkConditionStore.snapshot()
        } catch {
            lastError = "删除网络条件规则失败：\(error.localizedDescription)"
        }
    }

    func duplicateNetworkConditionRule(id: UUID) {
        do {
            _ = try networkConditionStore.mutate { config in
                guard let source = config.rules.first(where: { $0.id == id }) else { return }
                let copy = NetworkConditionRule(
                    name: "\(source.displayName) 副本",
                    isEnabled: false,
                    host: source.host,
                    applyGlobally: source.applyGlobally,
                    preset: source.preset,
                    profile: source.profile
                )
                config.rules.append(copy)
            }
            networkConditionsConfig = networkConditionStore.snapshot()
        } catch {
            lastError = "复制网络条件规则失败：\(error.localizedDescription)"
        }
    }

    private func syncMCPServer() {
        guard persistsConfiguration else { return }
        if isMCPPluginEnabled {
            if !mcpServer.isRunning {
                do {
                    let port = try mcpServer.start()
                    mcpServerPort = port
                    mcpServerRunning = true
                    mcpServerError = nil
                } catch {
                    mcpServerRunning = false
                    mcpServerPort = 0
                    mcpServerError = "MCP 服务启动失败：\(error.localizedDescription)"
                }
            } else {
                mcpServerRunning = true
                mcpServerPort = mcpServer.boundPort
                mcpServerError = nil
            }
        } else {
            mcpServer.stop()
            mcpServerRunning = false
            mcpServerPort = 0
            mcpServerError = nil
        }
    }

    private static func configuredMCPPort() -> UInt16 {
        if let raw = ProcessInfo.processInfo.environment["PACKETLENS_MCP_PORT"],
           let port = UInt16(raw), port > 0 {
            return port
        }
        let saved = UserDefaults.standard.integer(forKey: "PacketLens.MCP.Port")
        if saved > 0, let port = UInt16(exactly: saved) {
            return port
        }
        return MCPMetadata.defaultPort
    }

    /// 打开附带文档：优先 .app/Contents/Resources/docs，其次仓库 docs/。
    func openReleaseDoc(_ filename: String) {
        let fileManager = FileManager.default
        var candidates: [URL] = []
        if let resource = Bundle.main.resourceURL {
            candidates.append(resource.appendingPathComponent("docs/\(filename)"))
        }
        candidates.append(
            URL(fileURLWithPath: fileManager.currentDirectoryPath, isDirectory: true)
                .appendingPathComponent("docs/\(filename)")
        )
        candidates.append(
            URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("docs/\(filename)")
        )
        if let url = candidates.first(where: { fileManager.fileExists(atPath: $0.path) }) {
            NSWorkspace.shared.open(url)
        } else {
            lastError = "找不到文档：\(filename)"
        }
    }

    func openPluginDirectory() {
        try? FileManager.default.createDirectory(at: pluginDirectory, withIntermediateDirectories: true)
        NSWorkspace.shared.open(pluginDirectory)
    }

    /// 从用户选择的插件文件夹安装外置插件：校验 plugin.json 与可执行入口后复制到插件目录并重新加载。
    func installPluginFromDirectory() {
        let panel = NSOpenPanel()
        panel.title = "选择插件文件夹"
        panel.message = "选择包含 plugin.json 和可执行入口的插件文件夹"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let source = panel.url else { return }
        installPlugin(from: source)
    }

    func installPlugin(from source: URL) {
        do {
            let manifest = try PluginManager.validatePluginDirectory(source)
            let fileManager = FileManager.default
            try fileManager.createDirectory(at: pluginDirectory, withIntermediateDirectories: true)
            let destination = pluginDirectory.appendingPathComponent(source.lastPathComponent, isDirectory: true)
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.copyItem(at: source, to: destination)
            // 保证入口文件保留可执行权限。
            let executable = destination.appendingPathComponent(manifest.entrypoint)
            try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
            Task { @MainActor in
                await self.reloadPlugins()
                self.statusMessage = "已安装插件：\(manifest.name)"
            }
        } catch {
            lastError = "安装插件失败：\(error.localizedDescription)"
        }
    }

    /// 在插件目录中创建一个可运行的外置插件模板。
    func createPluginTemplate() {
        let fileManager = FileManager.default
        let name = "my-plugin"
        do {
            try fileManager.createDirectory(at: pluginDirectory, withIntermediateDirectories: true)
            let dir = pluginDirectory.appendingPathComponent(name, isDirectory: true)
            let manifest = PluginManifest(
                identifier: "com.example.my-plugin",
                name: "我的插件",
                version: "1.0.0",
                description: "示例外置插件：收到 flow.completed 后返回一条标注。",
                author: "Your Name",
                entrypoint: "run.sh",
                events: ["flow.completed"],
                capabilities: ["analysis"]
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(manifest).write(to: dir.appendingPathComponent("plugin.json"), options: .atomic)
            let script = """
            #!/bin/zsh
            set -euo pipefail

            # 读取 iNet 通过 stdin 传入的 flow.completed JSON。
            INPUT="$(cat)"
            printf '%s' '{"annotations":[{"title":"示例插件已运行","detail":"收到一条流量并完成了检查。","severity":"info","category":"demo"}]}'
            """
            let scriptURL = dir.appendingPathComponent("run.sh")
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
            Task { @MainActor in
                await self.reloadPlugins()
                self.statusMessage = "已创建插件模板：\(dir.path)"
            }
        } catch {
            lastError = "创建插件模板失败：\(error.localizedDescription)"
        }
    }

    /// 把内置示例插件（json-audit）复制到插件目录，方便直接启用与二次修改。
    func installExamplePlugin() {
        let fileManager = FileManager.default
        guard let source = examplePluginDirectory() else {
            lastError = "找不到内置示例插件目录"
            return
        }
        do {
            try fileManager.createDirectory(at: pluginDirectory, withIntermediateDirectories: true)
            let destination = pluginDirectory.appendingPathComponent(source.lastPathComponent, isDirectory: true)
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.copyItem(at: source, to: destination)
            for name in ["run.sh", "main.js"] {
                let file = destination.appendingPathComponent(name)
                try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
            }
            Task { @MainActor in
                await self.reloadPlugins()
                self.statusMessage = "已安装示例插件 json-audit"
            }
        } catch {
            lastError = "安装示例插件失败：\(error.localizedDescription)"
        }
    }

    /// 查找随应用打包的 plugin-examples/json-audit。
    private func examplePluginDirectory() -> URL? {
        var candidates: [URL] = []
        if let resource = Bundle.main.resourceURL {
            candidates.append(resource.appendingPathComponent("plugin-examples/json-audit", isDirectory: true))
        }
        candidates.append(
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
                .appendingPathComponent("plugin-examples/json-audit", isDirectory: true)
        )
        candidates.append(
            URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("plugin-examples/json-audit", isDirectory: true)
        )
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    func exportHAR() {
        guard !store.flows.isEmpty else {
            lastError = "当前没有可导出的流量记录"
            return
        }
        let panel = NSSavePanel()
        panel.title = "导出 HAR"
        panel.nameFieldStringValue = "iNet-\(Self.timestampForFilename()).har"
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [UTType(filenameExtension: "har") ?? .json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try HARExporter.data(from: store.flows)
            try data.write(to: url, options: .atomic)
            statusMessage = "HAR 已导出"
        } catch {
            lastError = error.localizedDescription
        }
    }

    private static func timestampForFilename() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date())
    }
}
