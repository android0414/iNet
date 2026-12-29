import AppKit
import PacketLensCore
import SwiftUI

@MainActor
enum OffscreenSnapshot {
    static func render(to path: String) {
        let application = NSApplication.shared
        application.setActivationPolicy(.prohibited)

        let model = AppModel(persistsConfiguration: false)
        let wantsDemo = ProcessInfo.processInfo.environment["PACKETLENS_DEMO_DATA"] == "1"
        let deadline = Date().addingTimeInterval(6)
        while Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            if wantsDemo, !model.store.flows.isEmpty, model.store.selectedFlowID != nil {
                break
            }
            if !wantsDemo, !model.plugins.isEmpty {
                break
            }
        }

        if let rawSequence = ProcessInfo.processInfo.environment["PACKETLENS_SNAPSHOT_FLOW_SEQUENCE"],
           let sequence = Int(rawSequence),
           let flow = model.store.flows.first(where: { $0.sequence == sequence }) {
            if ProcessInfo.processInfo.environment["PACKETLENS_SNAPSHOT_LONG_URL"] == "1" {
                var longFlow = flow
                longFlow.path = "/v1/items?itemId=2048&page=1&count=20&netType=5g&lang=zh_CN&session_id=8C6C1E4B-2A3D-4E5F-9A7B-0C1D2E3F4A5B&sectionID=list_page"
                model.store.upsert(longFlow)
                model.store.selectedFlowID = longFlow.id
            } else {
                model.store.selectedFlowID = flow.id
            }
        }
        if ProcessInfo.processInfo.environment["PACKETLENS_SNAPSHOT_MULTISELECT"] == "1" {
            let visible = model.store.filteredFlows
            if visible.count >= 3 {
                model.store.selectFlowManually(visible[0].id)
                model.store.toggleFlowSelection(visible[1].id)
                model.store.toggleFlowSelection(visible[2].id)
            }
        }
        if let endpoint = ProcessInfo.processInfo.environment["PACKETLENS_SNAPSHOT_ENDPOINT_FILTER"], !endpoint.isEmpty {
            model.store.selectedEndpointKey = endpoint
        }
        if let path = ProcessInfo.processInfo.environment["PACKETLENS_SNAPSHOT_PATH_FILTER"], !path.isEmpty {
            model.store.selectedPathPrefix = path
        }
        if ProcessInfo.processInfo.environment["PACKETLENS_SNAPSHOT_LARGE_BODY"] == "1",
           let flow = model.store.flows.first(where: { $0.sequence == 230 }) {
            var largeFlow = flow
            let items = (0..<2_500)
                .map { "{\"id\":\($0),\"title\":\"item-\($0)\",\"flag\":true}" }
                .joined(separator: ",")
            let json = "{\"items\":[\(items)],\"total\":2500}"
            largeFlow.response = HTTPResponseSnapshot(
                protocolVersion: "HTTP/1.1",
                headers: [HTTPHeader(name: "Content-Type", value: "application/json; charset=utf-8")],
                body: HTTPBody(data: Data(json.utf8))
            )
            model.store.upsert(largeFlow)
            model.store.selectedFlowID = largeFlow.id
        }

        if ProcessInfo.processInfo.environment["PACKETLENS_SNAPSHOT_MULTIPART"] == "1" {
            let boundary = "1798271627437"
            let body = [
                "--\(boundary)",
                "Content-Disposition: form-data; name=\"previewInterval\"",
                "Content-Type: text/plain; charset=utf-8",
                "Content-Length: 1",
                "",
                "0",
                "--\(boundary)",
                "Content-Disposition: form-data; name=\"preview_count\"",
                "Content-Type: text/plain; charset=utf-8",
                "Content-Length: 1",
                "",
                "0",
                "--\(boundary)",
                "Content-Disposition: form-data; name=\"item_id\"",
                "Content-Type: text/plain; charset=utf-8",
                "Content-Length: 21",
                "",
                "catalog:item-0001",
                "--\(boundary)--"
            ].joined(separator: "\r\n")
            let flow = CaptureFlow(
                sequence: 302,
                startedAt: Date(),
                durationMs: 537,
                kind: .https,
                scheme: "https",
                host: "api.example.com",
                port: 443,
                method: "POST",
                path: "/v1/items?netType=wifi",
                statusCode: 200,
                request: HTTPRequestSnapshot(
                    headers: [
                        HTTPHeader(name: "Host", value: "api.example.com"),
                        HTTPHeader(name: "Content-Type", value: "multipart/form-data; boundary=\(boundary)"),
                        HTTPHeader(name: "User-Agent", value: "DemoApp/3.4.0 (macOS; arm64)")
                    ],
                    body: HTTPBody(data: Data(body.utf8))
                ),
                response: HTTPResponseSnapshot(
                    headers: [HTTPHeader(name: "Content-Type", value: "application/json")],
                    body: HTTPBody(data: Data("{\"ok\":1}".utf8))
                ),
                requestBytes: body.utf8.count,
                responseBytes: 8,
                state: .completed,
                clientAppName: "DemoApp",
                clientPID: 9009,
                remoteAddress: "198.51.100.24"
            )
            model.store.upsert(flow)
            model.store.selectedFlowID = flow.id
        }

        if ProcessInfo.processInfo.environment["PACKETLENS_SNAPSHOT_FORM"] == "1" {
            let body = "itemId=9000000000000001&tz=Asia%2FShanghai&uid=10000001&dynamic_mode=1&view_style_enable=1&channel_mode=detail"
            let flow = CaptureFlow(
                sequence: 303,
                startedAt: Date(),
                durationMs: 486,
                kind: .https,
                scheme: "https",
                host: "api.example.com",
                port: 443,
                method: "POST",
                path: "/v1/items/detail?netType=wifi",
                statusCode: 200,
                request: HTTPRequestSnapshot(
                    headers: [
                        HTTPHeader(name: "Host", value: "api.example.com"),
                        HTTPHeader(name: "Content-Type", value: "application/x-www-form-urlencoded"),
                        HTTPHeader(name: "User-Agent", value: "DemoApp/3.4.1 (macOS; arm64)")
                    ],
                    body: HTTPBody(data: Data(body.utf8))
                ),
                response: HTTPResponseSnapshot(
                    headers: [HTTPHeader(name: "Content-Type", value: "application/json")],
                    body: HTTPBody(data: Data("{\"ok\":1}".utf8))
                ),
                requestBytes: body.utf8.count,
                responseBytes: 8,
                state: .completed,
                clientAppName: "DemoApp",
                clientPID: 9009,
                remoteAddress: "198.51.100.24"
            )
            model.store.upsert(flow)
            model.store.selectedFlowID = flow.id
        }

        let scope = ProcessInfo.processInfo.environment["PACKETLENS_SNAPSHOT_SCOPE"] ?? ""
        let withChrome = ProcessInfo.processInfo.environment["PACKETLENS_SNAPSHOT_CHROME"] == "1"
        var size: NSSize
        if scope == "traffic" {
            size = NSSize(width: 800, height: 960)
        } else if scope == "trafficNarrow" {
            size = NSSize(width: 300, height: 960)
        } else if scope == "sidebar" {
            size = NSSize(width: 300, height: 960)
        } else if scope == "detail" {
            size = NSSize(width: 760, height: 960)
        } else if scope == "mapLocal" || scope == "mapRemote" {
            size = NSSize(width: 1_000, height: 620)
        } else if scope == "mapLocalEditor" {
            size = NSSize(width: 860, height: 780)
        } else if scope == "mapLocalEditorInline" {
            size = NSSize(width: 860, height: 780)
        } else if scope == "mapRemoteEditor" {
            size = NSSize(width: 780, height: 610)
        } else if scope == "settings" {
            size = NSSize(width: 640, height: 860)
        } else if scope == "plugins" {
            size = NSSize(width: 780, height: 640)
        } else if scope == "mcpGuide" {
            size = NSSize(width: 860, height: 680)
        } else if scope == "pluginExtensionGuide" {
            size = NSSize(width: 860, height: 640)
        } else if scope == "proxyPort" {
            size = NSSize(width: 600, height: 560)
        } else if scope == "networkConditions" {
            size = NSSize(width: 920, height: 560)
        } else if scope == "networkConditionEditor" {
            size = NSSize(width: 820, height: 480)
        } else if scope == "replayEditor" {
            size = NSSize(width: 1_160, height: 740)
        } else if scope == "breakpointManager" {
            size = NSSize(width: 1_000, height: 580)
        } else if scope == "breakpointEditor" {
            size = NSSize(width: 720, height: 450)
        } else if scope == "breakpointWindowRequest" {
            size = NSSize(width: 1_160, height: 740)
        } else if scope == "breakpointWindowResponse" {
            size = NSSize(width: 1_160, height: 740)
        } else if scope == "certificate" {
            size = NSSize(width: 760, height: 760)
        } else if withChrome {
            size = NSSize(width: 1_600, height: 1_000)
        } else {
            size = NSSize(width: 1_600, height: 960)
        }
        if let rawWidth = ProcessInfo.processInfo.environment["PACKETLENS_SNAPSHOT_WIDTH"],
           let width = Double(rawWidth), width > 0 {
            size = NSSize(width: width, height: size.height)
        }
        if let rawHeight = ProcessInfo.processInfo.environment["PACKETLENS_SNAPSHOT_HEIGHT"],
           let height = Double(rawHeight), height > 0 {
            size = NSSize(width: size.width, height: height)
        }
        if scope == "proxyPort" {
            model.lanAddresses = [
                LANAddress(interfaceName: "en0", address: "192.0.2.10"),
                LANAddress(interfaceName: "en1", address: "198.51.100.24")
            ]
        }
        if scope == "settings" || scope == "certificate" || scope == "traffic" || scope == "trafficNarrow" || scope == "sidebar" || scope == "detail" || withChrome {
            model.setLANAccessEnabled(true)
            model.lanAddresses = [LANAddress(interfaceName: "en0", address: "192.0.2.10")]
        }
        if scope == "plugins" || scope == "mcpGuide" || scope == "pluginExtensionGuide" {
            seedDemoMCPConfiguration(model: model)
        }
        if scope == "networkConditions" || scope == "networkConditionEditor" {
            seedDemoNetworkConditions(model: model)
        }
        if scope == "replayEditor" {
            seedDemoReplayFlow(model: model)
        }
        if scope == "breakpointManager" || scope == "breakpointEditor" {
            seedDemoBreakpoints(model: model)
        }
        if scope == "breakpointWindowRequest" {
            seedDemoBreakpointWindowRequest(model: model)
        }
        if scope == "breakpointWindowResponse" {
            seedDemoBreakpointWindowResponse(model: model)
        }

        let root: AnyView
        if scope == "traffic" {
            root = AnyView(
                TrafficWorkspaceView(store: model.store)
                    .environmentObject(model)
                    .frame(width: size.width, height: size.height)
            )
        } else if scope == "trafficNarrow" {
            root = AnyView(
                TrafficWorkspaceView(store: model.store)
                    .environmentObject(model)
                    .frame(width: size.width, height: size.height)
            )
        } else if scope == "sidebar" {
            root = AnyView(
                SidebarView(store: model.store)
                    .environmentObject(model)
                    .frame(width: size.width, height: size.height)
            )
        } else if scope == "detail" {
            root = AnyView(
                FlowDetailWorkspaceView(store: model.store)
                    .environmentObject(model)
                    .frame(width: size.width, height: size.height)
            )
        } else if scope == "mapLocal" {
            root = AnyView(
                MapLocalManagerView()
                    .environmentObject(model)
                    .frame(width: size.width, height: size.height)
            )
        } else if scope == "mapRemote" {
            root = AnyView(
                MapRemoteManagerView()
                    .environmentObject(model)
                    .frame(width: size.width, height: size.height)
            )
        } else if scope == "mapLocalEditor" {
            let rule = model.mappingConfig.localRules.first ?? MapLocalRule.newRule()
            root = AnyView(
                MapLocalEditorView(rule: rule)
                    .environmentObject(model)
                    .frame(width: size.width, height: size.height)
            )
        } else if scope == "mapLocalEditorInline" {
            let rule = MapLocalRule(
                name: "内联 JSON",
                matchPattern: "api.example.com/v1/notifications",
                targetType: .file,
                path: "",
                inlineBody: "{\n  \"status\": \"ok\",\n  \"items\": [\n    {\"id\": 101, \"title\": \"直接粘贴的 JSON\"},\n    {\"id\": 102, \"title\": \"内联 Map Local 响应\"}\n  ]\n}"
            )
            root = AnyView(
                MapLocalEditorView(rule: rule)
                    .environmentObject(model)
                    .frame(width: size.width, height: size.height)
            )
        } else if scope == "mapRemoteEditor" {
            let rule = model.mappingConfig.remoteRules.first ?? MapRemoteRule.newRule()
            root = AnyView(
                MapRemoteEditorView(rule: rule)
                    .environmentObject(model)
                    .frame(width: size.width, height: size.height)
            )
        } else if scope == "settings" {
            root = AnyView(
                SettingsView()
                    .environmentObject(model)
                    .frame(width: size.width, height: size.height)
            )
        } else if scope == "plugins" {
            root = AnyView(
                PluginCenterView()
                    .environmentObject(model)
                    .frame(width: size.width, height: size.height)
            )
        } else if scope == "mcpGuide" {
            root = AnyView(
                MCPGuideView()
                    .environmentObject(model)
                    .frame(width: size.width, height: size.height)
            )
        } else if scope == "pluginExtensionGuide" {
            root = AnyView(
                PluginExtensionGuideView()
                    .environmentObject(model)
                    .frame(width: size.width, height: size.height)
            )
        } else if scope == "proxyPort" {
            root = AnyView(
                ProxyPortView()
                    .environmentObject(model)
                    .frame(width: size.width, height: size.height)
            )
        } else if scope == "networkConditions" {
            root = AnyView(
                NetworkConditionsManagerView()
                    .environmentObject(model)
                    .frame(width: size.width, height: size.height)
            )
        } else if scope == "networkConditionEditor" {
            let rule = model.networkConditionsConfig.rules.first ?? NetworkConditionRule.newRule()
            root = AnyView(
                NetworkConditionEditorView(rule: rule)
                    .environmentObject(model)
                    .frame(width: size.width, height: size.height)
            )
        } else if scope == "replayEditor" {
            let flow = model.store.flows.first(where: { $0.sequence == 149 })
            let draft = ReplayDraft(
                sourceFlowID: flow?.id,
                method: flow?.method ?? "POST",
                url: flow?.url ?? "https://api.example.com/v1/items?page=1",
                headersText: demoRequestHeaders.map { "\($0.name): \($0.value)" }.joined(separator: "\n"),
                bodyText: demoRequestBody
            )
            let showResponse = ProcessInfo.processInfo.environment["PACKETLENS_SNAPSHOT_REPLAY_RESPONSE"] == "1"
            let response = showResponse
                ? ReplayResponseResult(
                    statusCode: 200,
                    reason: "OK",
                    headers: [
                        HTTPHeader(name: "Content-Type", value: "application/json; charset=utf-8"),
                        HTTPHeader(name: "Server", value: "ExampleEdge/1.0"),
                        HTTPHeader(name: "Content-Encoding", value: "gzip")
                    ],
                    body: Data("{\n  \"ok\": true,\n  \"items\": [1, 2, 3]\n}".utf8),
                    durationMs: 163
                )
                : nil
            let rawTab = ProcessInfo.processInfo.environment["PACKETLENS_SNAPSHOT_REPLAY_TAB"] ?? ""
            let initialTab = ComposeRequestTab(rawValue: rawTab) ?? .header
            root = AnyView(
                ReplayEditorView(draft: draft, initialResponse: response, initialTab: initialTab)
                    .environmentObject(model)
                    .frame(width: size.width, height: size.height)
            )
        } else if scope == "breakpointManager" {
            root = AnyView(
                BreakpointManagerView()
                    .environmentObject(model)
                    .frame(width: size.width, height: size.height)
            )
        } else if scope == "breakpointEditor" {
            let rule = model.breakpointConfig.rules.first ?? BreakpointRule.newRule()
            root = AnyView(
                BreakpointRuleEditorView(rule: rule)
                    .environmentObject(model)
                    .frame(width: size.width, height: size.height)
            )
        } else if scope == "breakpointWindowRequest" || scope == "breakpointWindowResponse" {
            root = AnyView(
                BreakpointWindowView(store: model.store)
                    .environmentObject(model)
                    .frame(width: size.width, height: size.height)
            )
        } else if scope == "certificate" {
            root = AnyView(
                CertificateManagerView()
                    .environmentObject(model)
                    .frame(width: size.width, height: size.height)
            )
        } else if withChrome {
            root = AnyView(
                SnapshotChromeView(model: model)
                    .frame(width: size.width, height: size.height)
            )
        } else {
            root = AnyView(
                RootView()
                    .environmentObject(model)
                    .frame(width: size.width, height: size.height)
            )
        }
        let hosting = NSHostingView(rootView: root)
        hosting.frame = NSRect(origin: .zero, size: size)
        let lightSnapshot = ProcessInfo.processInfo.environment["PACKETLENS_SNAPSHOT_LIGHT"] == "1"
        hosting.appearance = NSAppearance(named: lightSnapshot ? .aqua : .darkAqua)
        hosting.wantsLayer = true

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = hosting
        window.setFrameOrigin(NSPoint(x: -12_000, y: -12_000))
        window.orderFrontRegardless()

        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        hosting.layoutSubtreeIfNeeded()
        hosting.displayIfNeeded()

        guard let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
            exit(1)
        }
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            exit(1)
        }
        try? data.write(to: URL(fileURLWithPath: path))
        window.orderOut(nil)
        model.mcpServer.stop()
        exit(0)
    }

    private static let demoRequestHeaders: [HTTPHeader] = [
        HTTPHeader(name: "Host", value: "api.example.com"),
        HTTPHeader(name: "Connection", value: "keep-alive"),
        HTTPHeader(name: "Content-Length", value: "1199"),
        HTTPHeader(name: "X-Engine-Type", value: "131.0.6778.103"),
        HTTPHeader(name: "X-Edge-Token", value: "example-token-0001"),
        HTTPHeader(name: "User-Agent", value: "DemoApp/3.4.0 (macOS; arm64)"),
        HTTPHeader(name: "X-Client-Uid", value: "10000001"),
        HTTPHeader(name: "X-Sessionid", value: "00000000-0000-4000-8000-000000000001"),
        HTTPHeader(name: "X-Validator", value: "ZGVtby12YWxpZGF0b3ItMDAwMQ=="),
        HTTPHeader(name: "Content-Type", value: "application/x-www-form-urlencoded"),
        HTTPHeader(name: "Accept-Encoding", value: "gzip, deflate")
    ]

    private static let demoRequestURL = "https://api.example.com/v1/items?page=1&count=15&netType=wifi&lang=zh-CN"
    private static let demoRequestBody = "page=1&loadMode=pull&pagingParams=%7B%22session_id%22%3A%22demo-session-01%22%2C%22page%22%3A1%7D&source=catalog&hasMore=true&actionType=refresh&uid=10000001&count=15&itemId=2048"

    private static func seedDemoReplayFlow(model: AppModel) {
        var flow = CaptureFlow(
            sequence: 149,
            startedAt: Date(),
            durationMs: 0,
            kind: .https,
            scheme: "https",
            host: "api.example.com",
            port: 443,
            method: "POST",
            path: "/v1/items?page=1&count=15",
            statusCode: 200,
            protocolVersion: "HTTP/1.1",
            request: HTTPRequestSnapshot(
                protocolVersion: "HTTP/1.1",
                headers: demoRequestHeaders,
                body: HTTPBody(data: Data(demoRequestBody.utf8))
            ),
            state: .active,
            clientAppName: "DemoApp",
            clientPID: 9009
        )
        flow.note = nil
        model.store.upsert(flow)
    }

    private static func seedDemoBreakpoints(model: AppModel) {
        let rules = [
            BreakpointRule(name: "商品列表", method: "ANY", matchPattern: "api.example.com/v1/items", breakOnRequest: true, breakOnResponse: true),
            BreakpointRule(name: "评价提交", method: "POST", matchPattern: "api.example.com/v1/items/reviews", breakOnRequest: true, breakOnResponse: false),
            BreakpointRule(name: "账户信息", method: "ANY", matchPattern: "api.example.com/v1/account", breakOnRequest: false, breakOnResponse: true)
        ]
        let config = BreakpointConfiguration(isEnabled: true, rules: rules)
        try? model.breakpointStore.update(config)
        model.breakpointConfig = config
    }

    private static func seedDemoBreakpointWindowRequest(model: AppModel) {
        seedDemoReplayFlow(model: model)
        let rule = BreakpointRule(
            name: "商品列表",
            matchPattern: "api.example.com/v1/items",
            breakOnRequest: true,
            breakOnResponse: true
        )
        let item = BreakpointPendingItem(
            id: UUID(),
            sequence: 149,
            phase: .request,
            ruleID: rule.id,
            ruleName: rule.name,
            createdAt: Date(),
            clientAddress: "192.168.1.20",
            method: "POST",
            url: demoRequestURL,
            requestHeaders: demoRequestHeaders,
            requestBody: Data(demoRequestBody.utf8),
            requestBytes: 1170,
            responseStatusCode: nil,
            responseReason: nil,
            responseHeaders: [],
            responseBody: Data(),
            responseBytes: 0,
            continueWillBreakResponse: true
        )
        model.pendingBreakpoints = [item]
    }

    private static func seedDemoBreakpointWindowResponse(model: AppModel) {
        let responseJSON = "{\n  \"ok\": 1,\n  \"data\": {\n    \"items\": [\n      {\"entry_type\": 11, \"title\": \"新版样式\", \"pending\": 2},\n      {\"entry_type\": 11, \"title\": \"列表条目\", \"pending\": 5}\n    ]\n  }\n}"
        var flow = CaptureFlow(
            sequence: 293,
            startedAt: Date(),
            durationMs: 3_160,
            kind: .https,
            scheme: "https",
            host: "api.example.com",
            port: 443,
            method: "POST",
            path: "/v1/items?page=1&count=15",
            statusCode: 200,
            protocolVersion: "HTTP/1.1",
            request: HTTPRequestSnapshot(
                protocolVersion: "HTTP/1.1",
                headers: demoRequestHeaders,
                body: HTTPBody(data: Data(demoRequestBody.utf8))
            ),
            response: HTTPResponseSnapshot(
                protocolVersion: "HTTP/1.1",
                headers: [
                    HTTPHeader(name: "Content-Type", value: "application/json; charset=UTF-8"),
                    HTTPHeader(name: "Connection", value: "keep-alive"),
                    HTTPHeader(name: "Vary", value: "Accept-Encoding"),
                    HTTPHeader(name: "Content-Encoding", value: "gzip"),
                    HTTPHeader(name: "Server", value: "ExampleEdge/1.0")
                ],
                body: HTTPBody(data: Data(responseJSON.utf8))
            ),
            requestBytes: 1_170,
            responseBytes: 471_859,
            state: .completed,
            clientAppName: "DemoApp",
            clientPID: 9009
        )
        flow.durationMs = 3_160
        model.store.upsert(flow)

        let rule = BreakpointRule(
            name: "商品列表",
            matchPattern: "api.example.com/v1/items",
            breakOnRequest: true,
            breakOnResponse: true
        )
        let item = BreakpointPendingItem(
            id: UUID(),
            sequence: 293,
            phase: .response,
            ruleID: rule.id,
            ruleName: rule.name,
            createdAt: flow.startedAt,
            clientAddress: "192.168.1.20",
            method: "POST",
            url: demoRequestURL,
            requestHeaders: demoRequestHeaders,
            requestBody: Data(demoRequestBody.utf8),
            requestBytes: 1_170,
            responseStatusCode: 200,
            responseReason: "OK",
            responseHeaders: flow.response?.headers ?? [],
            responseBody: Data(responseJSON.utf8),
            responseBytes: 471_859,
            continueWillBreakResponse: false
        )
        model.resolvedBreakpoints = [
            BreakpointResolvedRecord(id: item.id, item: item, action: .proceed, resolvedAt: Date(), editedRequest: nil, editedResponse: nil)
        ]
    }

    private static func seedDemoMCPConfiguration(model: AppModel) {
        let newCase = MockResponseCase(
            name: "新版样式",
            body: "{\"style\":\"new\",\"items\":[1,2,3]}"
        )
        let oldCase = MockResponseCase(
            name: "旧版列表",
            body: "{\"style\":\"old\",\"items\":[1]}"
        )
        let itemsEndpoint = MockEndpoint(
            name: "items_list",
            method: "GET",
            matchPattern: "api.example.com/v1/items",
            defaultCaseID: oldCase.id,
            parameterRoutes: [
                MockParameterRoute(
                    key: "view_style",
                    entries: [
                        MockParameterRouteEntry(value: "1", caseID: newCase.id),
                        MockParameterRouteEntry(value: "0", caseID: oldCase.id)
                    ],
                    fallbackCaseID: oldCase.id
                )
            ],
            cases: [newCase, oldCase]
        )
        let accountCase = MockResponseCase(name: "空态账户", body: "{\"empty\":true}")
        let accountEndpoint = MockEndpoint(
            name: "account",
            matchPattern: "api.example.com/v1/account",
            cases: [accountCase]
        )
        let scenario = MockScenario(
            name: "列表联调",
            description: "列表新样式与账户空态同时生效",
            bindings: [
                MockScenarioBinding(endpointID: itemsEndpoint.id, caseID: newCase.id),
                MockScenarioBinding(endpointID: accountEndpoint.id, caseID: accountCase.id)
            ]
        )
        try? model.mockStore.update(
            MockConfiguration(
                isEnabled: true,
                activeScenarioID: scenario.id,
                endpoints: [itemsEndpoint, accountEndpoint],
                scenarios: [scenario]
            )
        )
        _ = try? model.mcpServer.start()
        model.refreshMockState()
    }

    private static func seedDemoNetworkConditions(model: AppModel) {
        let custom = ProcessInfo.processInfo.environment["PACKETLENS_SNAPSHOT_NETWORK_CUSTOM"] == "1"
        let rule = NetworkConditionRule(
            name: "",
            isEnabled: true,
            host: "api.example.com",
            applyGlobally: false,
            preset: custom ? .custom : .threeG,
            profile: custom
                ? NetworkConditionProfile(
                    downloadKbps: 680,
                    uploadKbps: 280,
                    downloadLatencyMs: 450,
                    uploadLatencyMs: 380,
                    downloadPacketLossPercent: 1.5,
                    uploadPacketLossPercent: 0.5
                )
                : nil
        )
        try? model.networkConditionStore.update(
            NetworkConditionsConfiguration(
                isEnabled: true,
                activeRuleID: rule.id,
                rules: [rule]
            )
        )
        model.refreshNetworkConditionsState()
    }
}

private struct SnapshotChromeView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            titleBar
            Rectangle().fill(Theme.hairline).frame(height: 1)
            RootView()
                .environmentObject(model)
                .frame(height: 906)
            Rectangle().fill(Theme.hairline).frame(height: 1)
            caption
        }
        .background(Theme.panelBackground)
    }

    private var titleBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Circle().fill(Color(red: 1, green: 0.37, blue: 0.34)).frame(width: 11, height: 11)
                Circle().fill(Color(red: 1, green: 0.74, blue: 0.18)).frame(width: 11, height: 11)
                Circle().fill(Color(red: 0.15, green: 0.79, blue: 0.25)).frame(width: 11, height: 11)
            }
            BrandMarkView(size: 22)
            Text("iNet")
                .font(.system(size: 14, weight: .bold))
            Text("抓包助手")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.textSecondary)
            Spacer()

            HStack(spacing: 6) {
                Circle().fill(model.isCapturing ? Theme.green : Theme.textTertiary).frame(width: 7, height: 7)
                Text("iNet | 监听 \(model.statusProxyAddress)")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.textPrimary)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(Theme.fieldBackground, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 0.5))

            Spacer()
            HStack(spacing: 8) {
                toolbarIcon("trash", prominent: false)
                    .padding(.leading, 8)
                toolbarIcon("record.circle", prominent: true)
                toolbarIcon("network", prominent: false)
                toolbarIcon("shield.lefthalf.filled", prominent: false)
                toolbarIcon("puzzlepiece.extension", prominent: false)
                toolbarIcon("moon.fill", prominent: false)
                toolbarIcon("gearshape", prominent: false)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 46)
        .background(Theme.toolbarBackground)
    }

    private var caption: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("iNet \(PacketLensMetadata.displayVersion) · macOS 主工作台设计图")
                    .font(.system(size: 13, weight: .bold))
                Text("顶部内容筛选 / 三栏与子区域可拖拽 / Summary / TreeView / Mock Case 与组合场景 / MCP")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            HStack(spacing: 6) {
                captionPill("HTTPS MITM")
                captionPill("持久连接")
                captionPill("WebSocket 转发")
                captionPill("Map Local / Remote")
                captionPill("手机抓包 / 证书门户")
                captionPill("固定 URL 树")
                captionPill("Body / TreeView")
                captionPill("Summary")
                captionPill("黑色风格")
                captionPill("MCP Mock")
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 47)
        .background(Theme.sidebarBackground)
    }

    private func toolbarIcon(_ icon: String, prominent: Bool) -> some View {
        Image(systemName: icon)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(prominent ? Theme.textPrimary : Theme.textSecondary)
            .frame(width: 28, height: 26)
        .background(
            Theme.subtleFill,
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 0.5)
        )
    }

    private func captionPill(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9.8, weight: .semibold))
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Theme.subtleFill, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 0.5))
    }
}
