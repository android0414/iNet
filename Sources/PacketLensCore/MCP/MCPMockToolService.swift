import Foundation

public struct MCPEmbeddedResource: Sendable {
    public let uri: String
    public let mimeType: String
    public let text: String?
    public let blobBase64: String?

    public init(
        uri: String,
        mimeType: String,
        text: String? = nil,
        blobBase64: String? = nil
    ) {
        self.uri = uri
        self.mimeType = mimeType
        self.text = text
        self.blobBase64 = blobBase64
    }
}

public struct MCPToolCallResult: Sendable {
    public let text: String
    public let isError: Bool
    public let embeddedResources: [MCPEmbeddedResource]

    public init(
        text: String,
        isError: Bool = false,
        embeddedResources: [MCPEmbeddedResource] = []
    ) {
        self.text = text
        self.isError = isError
        self.embeddedResources = embeddedResources
    }
}

public struct MCPToolDefinition: Sendable {
    public let name: String
    public let description: String
    public let inputSchema: [String: Any]

    public init(name: String, description: String, inputSchema: [String: Any]) {
        self.name = name
        self.description = description
        self.inputSchema = inputSchema
    }
}

public final class MCPMockToolService: @unchecked Sendable {
    private let store: MockRuleStore
    private let captureFlowStore: CaptureFlowSnapshotStore
    private let exportDirectory: URL
    private let resourceRegistry: MCPResourceRegistry

    public init(
        store: MockRuleStore,
        captureFlowStore: CaptureFlowSnapshotStore = CaptureFlowSnapshotStore(),
        exportDirectory: URL? = nil,
        resourceRegistry: MCPResourceRegistry = MCPResourceRegistry()
    ) {
        self.store = store
        self.captureFlowStore = captureFlowStore
        let fileManager = FileManager.default
        let applicationSupport = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true)
        self.exportDirectory = exportDirectory ?? applicationSupport
            .appendingPathComponent("PacketLens", isDirectory: true)
            .appendingPathComponent("Exports", isDirectory: true)
        self.resourceRegistry = resourceRegistry
    }

    public func tools() -> [MCPToolDefinition] {
        captureTools() + [
            tool(
                "mock_status",
                "查看 Mock 总开关、当前激活场景、规则、case 和场景数量。",
                properties: [:]
            ),
            tool(
                "mock_get_config",
                "获取完整 Mock 配置 JSON，包含接口规则、参数路由、case 数据和组合场景。",
                properties: [:]
            ),
            tool(
                "mock_set_enabled",
                "打开或关闭 Mock 总开关。关闭后请求会继续走正常上游或 Map Local / Remote。",
                properties: [
                    "enabled": ["type": "boolean", "description": "是否启用 Mock"]
                ],
                required: ["enabled"]
            ),
            tool(
                "mock_upsert_endpoint",
                "新建或更新一个 Mock 接口规则。匹配模式与 Map Local/Remote 一致，可使用域名+路径通配符。",
                properties: [
                    "endpointId": ["type": "string", "description": "已有规则 ID，省略表示新建"],
                    "name": ["type": "string", "description": "规则名称"],
                    "matchPattern": ["type": "string", "description": "匹配地址，如 api.example.com/v1/items"],
                    "method": ["type": "string", "description": "ANY/GET/POST 等，默认 ANY"],
                    "matchType": ["type": "string", "enum": ["wildcard", "exact"]],
                    "includeSubpaths": ["type": "boolean"],
                    "strategy": ["type": "string", "enum": ["fixed", "cycle", "random", "conditional"]],
                    "defaultCaseId": ["type": "string", "description": "固定或兜底 case ID"],
                    "isEnabled": ["type": "boolean"]
                ],
                required: ["matchPattern"]
            ),
            tool(
                "mock_delete_endpoint",
                "删除一个 Mock 接口规则，并清理场景中对该规则的绑定。",
                properties: ["endpointId": ["type": "string"]],
                required: ["endpointId"]
            ),
            tool(
                "mock_set_endpoint_enabled",
                "启用或停用单个 Mock 接口规则。",
                properties: [
                    "endpointId": ["type": "string"],
                    "enabled": ["type": "boolean"]
                ],
                required: ["endpointId", "enabled"]
            ),
            tool(
                "mock_set_selection",
                "设置接口的 case 选择策略。fixed 固定、cycle 循环切换、random 随机、conditional 按条件匹配。",
                properties: [
                    "endpointId": ["type": "string"],
                    "strategy": ["type": "string", "enum": ["fixed", "cycle", "random", "conditional"]],
                    "defaultCaseId": ["type": "string"],
                    "resetCycle": ["type": "boolean", "description": "是否重置循环游标"]
                ],
                required: ["endpointId", "strategy"]
            ),
            tool(
                "mock_upsert_case",
                "新建或更新接口的一个响应 case。body 支持字符串、JSON 对象/数组或 Base64。",
                properties: [
                    "endpointId": ["type": "string"],
                    "caseId": ["type": "string"],
                    "name": ["type": "string"],
                    "isEnabled": ["type": "boolean"],
                    "statusCode": ["type": "integer"],
                    "reason": ["type": "string"],
                    "contentType": ["type": "string"],
                    "headers": ["type": "object"],
                    "body": ["description": "字符串、JSON 对象或 JSON 数组"],
                    "bodyBase64": ["type": "boolean"],
                    "conditions": ["type": "array", "description": "条件数组：{source,key,operator,value}"]
                ],
                required: ["endpointId"]
            ),
            tool(
                "mock_delete_case",
                "删除一个响应 case，并清理参数路由、默认 case 和场景绑定中的引用。",
                properties: [
                    "endpointId": ["type": "string"],
                    "caseId": ["type": "string"]
                ],
                required: ["endpointId", "caseId"]
            ),
            tool(
                "mock_upsert_parameter_route",
                "为接口配置参数到 case 的映射。例如 query 参数 view_style=1 返回新版数据，0 返回旧版数据。",
                properties: [
                    "endpointId": ["type": "string"],
                    "routeId": ["type": "string"],
                    "source": ["type": "string", "enum": ["query", "header", "body_json", "path"]],
                    "key": ["type": "string", "description": "参数名、Header 名或 JSON 路径"],
                    "routes": ["type": "object", "description": "参数值到 caseId 的映射"],
                    "fallbackCaseId": ["type": "string"],
                    "isEnabled": ["type": "boolean"]
                ],
                required: ["endpointId", "key", "routes"]
            ),
            tool(
                "mock_delete_parameter_route",
                "删除一个参数到 case 的映射。",
                properties: [
                    "endpointId": ["type": "string"],
                    "routeId": ["type": "string"]
                ],
                required: ["endpointId", "routeId"]
            ),
            tool(
                "mock_upsert_scenario",
                "新建或更新组合场景。一个场景可同时绑定多个接口到指定 case，激活后这些接口一起生效。",
                properties: [
                    "scenarioId": ["type": "string"],
                    "name": ["type": "string"],
                    "description": ["type": "string"],
                    "isEnabled": ["type": "boolean"],
                    "activate": ["type": "boolean"],
                    "bindings": [
                        "type": "array",
                        "items": [
                            "type": "object",
                            "properties": [
                                "endpointId": ["type": "string"],
                                "caseId": ["type": "string"]
                            ],
                            "required": ["endpointId", "caseId"]
                        ]
                    ]
                ]
            ),
            tool(
                "mock_activate_scenario",
                "激活一个组合场景；传 null 表示取消激活。",
                properties: ["scenarioId": ["type": ["string", "null"]]]
            ),
            tool(
                "mock_delete_scenario",
                "删除一个组合场景。",
                properties: ["scenarioId": ["type": "string"]],
                required: ["scenarioId"]
            ),
            tool(
                "mock_reset_cycle",
                "重置循环切换游标。不传 endpointId 时重置全部接口。",
                properties: ["endpointId": ["type": "string"]]
            ),
            tool(
                "mock_preview_match",
                "预览一次请求会命中哪个接口和 case，不消费循环游标，可用于验证 Mock 配置。",
                properties: [
                    "method": ["type": "string"],
                    "url": ["type": "string"],
                    "scheme": ["type": "string"],
                    "host": ["type": "string"],
                    "port": ["type": "integer"],
                    "path": ["type": "string"],
                    "headers": ["type": "object"],
                    "body": ["description": "字符串或 JSON 对象"]
                ],
                required: ["method"]
            ),
            tool(
                "mock_import_config",
                "整体导入 Mock 配置 JSON。也可由智能体批量生成多个接口、case 和场景后一次导入。",
                properties: [
                    "config": ["type": "object"],
                    "configJson": ["type": "string"]
                ]
            )
        ]
    }

    public func call(name: String, arguments: [String: Any]) -> MCPToolCallResult {
        do {
            if name == "capture_export" {
                let result = try captureExport(arguments)
                return MCPToolCallResult(
                    text: try prettyJSON(result.output),
                    isError: false,
                    embeddedResources: result.embeddedResources
                )
            }
            let output = try dispatch(name: name, arguments: arguments)
            return MCPToolCallResult(text: try prettyJSON(output), isError: false)
        } catch {
            return MCPToolCallResult(text: "错误：\(error.localizedDescription)", isError: true)
        }
    }

    public func resourceList() -> [[String: Any]] {
        resourceRegistry.list().map { descriptor in
            [
                "uri": descriptor.uri,
                "name": descriptor.name,
                "description": descriptor.description,
                "mimeType": descriptor.mimeType
            ]
        }
    }

    public func readResource(uri: String) throws -> [[String: Any]] {
        guard let descriptor = resourceRegistry.descriptor(for: uri) else {
            throw CaptureQueryError.invalidArgument("找不到 MCP 资源：\(uri)")
        }
        let data = try Data(contentsOf: descriptor.fileURL)
        if let text = String(data: data, encoding: .utf8) {
            return [[
                "uri": descriptor.uri,
                "mimeType": descriptor.mimeType,
                "text": text
            ]]
        }
        return [[
            "uri": descriptor.uri,
            "mimeType": "application/octet-stream",
            "blob": data.base64EncodedString()
        ]]
    }

    private func dispatch(name: String, arguments: [String: Any]) throws -> Any {
        switch name {
        case "capture_search": return try captureSearch(arguments)
        case "capture_stats": return try captureStats(arguments)
        case "capture_get": return try captureGet(arguments)
        case "capture_export": return try captureExport(arguments).output
        case "mock_status": return try status()
        case "mock_get_config": return try encodeObject(store.snapshot())
        case "mock_set_enabled": return try setEnabled(arguments)
        case "mock_upsert_endpoint": return try upsertEndpoint(arguments)
        case "mock_delete_endpoint": return try deleteEndpoint(arguments)
        case "mock_set_endpoint_enabled": return try setEndpointEnabled(arguments)
        case "mock_set_selection": return try setSelection(arguments)
        case "mock_upsert_case": return try upsertCase(arguments)
        case "mock_delete_case": return try deleteCase(arguments)
        case "mock_upsert_parameter_route": return try upsertParameterRoute(arguments)
        case "mock_delete_parameter_route": return try deleteParameterRoute(arguments)
        case "mock_upsert_scenario": return try upsertScenario(arguments)
        case "mock_activate_scenario": return try activateScenario(arguments)
        case "mock_delete_scenario": return try deleteScenario(arguments)
        case "mock_reset_cycle": return resetCycle(arguments)
        case "mock_preview_match": return try previewMatch(arguments)
        case "mock_import_config": return try importConfig(arguments)
        default:
            throw ToolInputError("未知工具：\(name)")
        }
    }

    private func status() throws -> Any {
        let config = store.snapshot()
        let activeScenario = config.scenarios.first(where: { $0.id == config.activeScenarioID })
        let endpointSummaries: [[String: Any]] = config.endpoints.map { endpoint in
            [
                "id": endpoint.id.uuidString,
                "name": endpoint.name,
                "isEnabled": endpoint.isEnabled,
                "method": endpoint.method,
                "matchPattern": endpoint.matchPattern,
                "strategy": endpoint.strategy.rawValue,
                "caseCount": endpoint.cases.count,
                "defaultCaseId": orNull(endpoint.defaultCaseID?.uuidString)
            ]
        }
        let scenarioSummaries: [[String: Any]] = config.scenarios.map { scenario in
            [
                "id": scenario.id.uuidString,
                "name": scenario.name,
                "description": scenario.description,
                "isEnabled": scenario.isEnabled,
                "bindingCount": scenario.bindings.count
            ]
        }
        let activeScenarioValue: Any = orNull(activeScenario.map { scenario -> [String: Any] in
            [
                "id": scenario.id.uuidString,
                "name": scenario.name,
                "bindingCount": scenario.bindings.count
            ]
        })
        return [
            "mockEnabled": config.isEnabled,
            "activeScenario": activeScenarioValue,
            "endpointCount": config.endpoints.count,
            "caseCount": config.endpoints.reduce(0) { $0 + $1.cases.count },
            "scenarioCount": config.scenarios.count,
            "endpoints": endpointSummaries,
            "scenarios": scenarioSummaries
        ]
    }

    private func setEnabled(_ arguments: [String: Any]) throws -> Any {
        let enabled = try requiredBool("enabled", in: arguments)
        let config = try store.mutate { $0.isEnabled = enabled }
        return ["mockEnabled": config.isEnabled]
    }

    private func upsertEndpoint(_ arguments: [String: Any]) throws -> Any {
        let requestedID = try optionalUUID("endpointId", in: arguments)
        var created = false
        var updatedEndpoint: MockEndpoint?

        _ = try store.mutate { config in
            if let requestedID {
                guard let index = config.endpoints.firstIndex(where: { $0.id == requestedID }) else {
                    throw ToolInputError("找不到 Mock 接口：\(requestedID.uuidString)")
                }
                var endpoint = config.endpoints[index]
                try applyEndpointFields(&endpoint, arguments: arguments, isCreate: false)
                config.endpoints[index] = endpoint
                updatedEndpoint = endpoint
            } else {
                let pattern = try requiredString("matchPattern", in: arguments)
                let name = optionalString("name", in: arguments) ?? pattern
                var endpoint = MockEndpoint(name: name, matchPattern: pattern)
                try applyEndpointFields(&endpoint, arguments: arguments, isCreate: true)
                config.endpoints.append(endpoint)
                updatedEndpoint = endpoint
                created = true
            }
        }

        let endpoint = try requireValue(updatedEndpoint, "Mock 接口保存失败")
        return ["created": created, "endpoint": try encodeObject(endpoint)]
    }

    private func applyEndpointFields(_ endpoint: inout MockEndpoint, arguments: [String: Any], isCreate: Bool) throws {
        if let name = optionalString("name", in: arguments) {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { throw ToolInputError("name 不能为空") }
            endpoint.name = trimmed
        }
        if let pattern = optionalString("matchPattern", in: arguments) {
            let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { throw ToolInputError("matchPattern 不能为空") }
            endpoint.matchPattern = trimmed
        } else if isCreate {
            throw ToolInputError("缺少 matchPattern")
        }
        if let method = optionalString("method", in: arguments) {
            endpoint.method = method.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        }
        if let rawMatchType = optionalString("matchType", in: arguments) {
            guard let matchType = MappingMatchType(rawValue: rawMatchType) else {
                throw ToolInputError("matchType 只能是 wildcard 或 exact")
            }
            endpoint.matchType = matchType
        }
        if let includeSubpaths = optionalBool("includeSubpaths", in: arguments) {
            endpoint.includeSubpaths = includeSubpaths
        }
        if let rawStrategy = optionalString("strategy", in: arguments) {
            guard let strategy = MockSelectionStrategy(rawValue: rawStrategy) else {
                throw ToolInputError("strategy 只能是 fixed、cycle、random 或 conditional")
            }
            endpoint.strategy = strategy
        }
        if arguments["defaultCaseId"] != nil {
            if arguments["defaultCaseId"] is NSNull {
                endpoint.defaultCaseID = nil
            } else {
                let caseID = try requiredUUID("defaultCaseId", in: arguments)
                guard endpoint.cases.contains(where: { $0.id == caseID }) else {
                    throw ToolInputError("defaultCaseId 不属于当前接口")
                }
                endpoint.defaultCaseID = caseID
            }
        }
        if let isEnabled = optionalBool("isEnabled", in: arguments) {
            endpoint.isEnabled = isEnabled
        }
    }

    private func deleteEndpoint(_ arguments: [String: Any]) throws -> Any {
        let endpointID = try requiredUUID("endpointId", in: arguments)
        _ = try store.mutate { config in
            guard config.endpoints.contains(where: { $0.id == endpointID }) else {
                throw ToolInputError("找不到 Mock 接口：\(endpointID.uuidString)")
            }
            config.endpoints.removeAll { $0.id == endpointID }
            for index in config.scenarios.indices {
                config.scenarios[index].bindings.removeAll { $0.endpointID == endpointID }
            }
        }
        store.resetCycle(endpointID: endpointID)
        return ["deletedEndpointId": endpointID.uuidString]
    }

    private func setEndpointEnabled(_ arguments: [String: Any]) throws -> Any {
        let endpointID = try requiredUUID("endpointId", in: arguments)
        let enabled = try requiredBool("enabled", in: arguments)
        var updated: MockEndpoint?
        _ = try store.mutate { config in
            guard let index = config.endpoints.firstIndex(where: { $0.id == endpointID }) else {
                throw ToolInputError("找不到 Mock 接口：\(endpointID.uuidString)")
            }
            config.endpoints[index].isEnabled = enabled
            updated = config.endpoints[index]
        }
        return ["endpoint": try encodeObject(try requireValue(updated, "接口更新失败"))]
    }

    private func setSelection(_ arguments: [String: Any]) throws -> Any {
        let endpointID = try requiredUUID("endpointId", in: arguments)
        let rawStrategy = try requiredString("strategy", in: arguments)
        guard let strategy = MockSelectionStrategy(rawValue: rawStrategy) else {
            throw ToolInputError("strategy 只能是 fixed、cycle、random 或 conditional")
        }
        let resetCycle = optionalBool("resetCycle", in: arguments) ?? (strategy == .cycle)
        var updated: MockEndpoint?
        _ = try store.mutate { config in
            guard let index = config.endpoints.firstIndex(where: { $0.id == endpointID }) else {
                throw ToolInputError("找不到 Mock 接口：\(endpointID.uuidString)")
            }
            var endpoint = config.endpoints[index]
            endpoint.strategy = strategy
            if arguments["defaultCaseId"] != nil {
                if arguments["defaultCaseId"] is NSNull {
                    endpoint.defaultCaseID = nil
                } else {
                    let caseID = try requiredUUID("defaultCaseId", in: arguments)
                    guard endpoint.cases.contains(where: { $0.id == caseID }) else {
                        throw ToolInputError("defaultCaseId 不属于当前接口")
                    }
                    endpoint.defaultCaseID = caseID
                }
            } else if strategy == .fixed, endpoint.defaultCaseID == nil, let first = endpoint.enabledCases.first {
                endpoint.defaultCaseID = first.id
            }
            config.endpoints[index] = endpoint
            updated = endpoint
        }
        if resetCycle {
            store.resetCycle(endpointID: endpointID)
        }
        return ["endpoint": try encodeObject(try requireValue(updated, "选择策略更新失败"))]
    }

    private func upsertCase(_ arguments: [String: Any]) throws -> Any {
        let endpointID = try requiredUUID("endpointId", in: arguments)
        let requestedCaseID = try optionalUUID("caseId", in: arguments)
        var created = false
        var updatedCase: MockResponseCase?

        _ = try store.mutate { config in
            guard let endpointIndex = config.endpoints.firstIndex(where: { $0.id == endpointID }) else {
                throw ToolInputError("找不到 Mock 接口：\(endpointID.uuidString)")
            }
            var endpoint = config.endpoints[endpointIndex]

            if let requestedCaseID {
                guard let caseIndex = endpoint.cases.firstIndex(where: { $0.id == requestedCaseID }) else {
                    throw ToolInputError("找不到响应 case：\(requestedCaseID.uuidString)")
                }
                var responseCase = endpoint.cases[caseIndex]
                try applyCaseFields(&responseCase, arguments: arguments, isCreate: false)
                endpoint.cases[caseIndex] = responseCase
                updatedCase = responseCase
            } else {
                let fallbackName = "Case \(endpoint.cases.count + 1)"
                var responseCase = MockResponseCase(name: fallbackName)
                try applyCaseFields(&responseCase, arguments: arguments, isCreate: true)
                endpoint.cases.append(responseCase)
                if endpoint.defaultCaseID == nil {
                    endpoint.defaultCaseID = responseCase.id
                }
                updatedCase = responseCase
                created = true
            }

            config.endpoints[endpointIndex] = endpoint
        }

        return ["created": created, "case": try encodeObject(try requireValue(updatedCase, "case 保存失败"))]
    }

    private func applyCaseFields(_ responseCase: inout MockResponseCase, arguments: [String: Any], isCreate: Bool) throws {
        if let name = optionalString("name", in: arguments) {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { throw ToolInputError("case name 不能为空") }
            responseCase.name = trimmed
        }
        if let isEnabled = optionalBool("isEnabled", in: arguments) {
            responseCase.isEnabled = isEnabled
        }
        if let statusCode = optionalInt("statusCode", in: arguments) {
            guard (100...599).contains(statusCode) else {
                throw ToolInputError("statusCode 必须在 100 到 599 之间")
            }
            responseCase.statusCode = statusCode
        }
        if let reason = optionalString("reason", in: arguments) {
            responseCase.reason = reason
        }
        if let contentType = optionalString("contentType", in: arguments) {
            responseCase.contentType = contentType
        }
        if arguments["headers"] != nil {
            responseCase.headers = try parseHeaders(arguments["headers"])
        }
        if arguments["body"] != nil {
            let parsed = try parseMockBody(arguments["body"])
            responseCase.body = parsed.text
            if let base64 = optionalBool("bodyBase64", in: arguments) {
                responseCase.isBodyBase64 = base64
            }
            if parsed.isJSON, optionalString("contentType", in: arguments) == nil {
                responseCase.contentType = "application/json; charset=utf-8"
            }
        } else if let base64 = optionalBool("bodyBase64", in: arguments) {
            responseCase.isBodyBase64 = base64
        }
        if responseCase.isBodyBase64, Data(base64Encoded: responseCase.body) == nil {
            throw ToolInputError("bodyBase64 为 true 时，body 必须是合法的 Base64 字符串")
        }
        if arguments["conditions"] != nil {
            responseCase.conditions = try parseConditions(arguments["conditions"])
        }
    }

    private func deleteCase(_ arguments: [String: Any]) throws -> Any {
        let endpointID = try requiredUUID("endpointId", in: arguments)
        let caseID = try requiredUUID("caseId", in: arguments)
        var updated: MockEndpoint?
        _ = try store.mutate { config in
            guard let endpointIndex = config.endpoints.firstIndex(where: { $0.id == endpointID }) else {
                throw ToolInputError("找不到 Mock 接口：\(endpointID.uuidString)")
            }
            var endpoint = config.endpoints[endpointIndex]
            guard endpoint.cases.contains(where: { $0.id == caseID }) else {
                throw ToolInputError("找不到响应 case：\(caseID.uuidString)")
            }
            endpoint.cases.removeAll { $0.id == caseID }
            if endpoint.defaultCaseID == caseID {
                endpoint.defaultCaseID = endpoint.enabledCases.first?.id
            }
            for index in endpoint.parameterRoutes.indices {
                endpoint.parameterRoutes[index].entries.removeAll { $0.caseID == caseID }
                if endpoint.parameterRoutes[index].fallbackCaseID == caseID {
                    endpoint.parameterRoutes[index].fallbackCaseID = nil
                }
            }
            endpoint.parameterRoutes.removeAll { route in
                route.entries.isEmpty && route.fallbackCaseID == nil
            }
            config.endpoints[endpointIndex] = endpoint
            for index in config.scenarios.indices {
                config.scenarios[index].bindings.removeAll { $0.endpointID == endpointID && $0.caseID == caseID }
            }
            updated = endpoint
        }
        return ["endpoint": try encodeObject(try requireValue(updated, "case 删除失败"))]
    }

    private func upsertParameterRoute(_ arguments: [String: Any]) throws -> Any {
        let endpointID = try requiredUUID("endpointId", in: arguments)
        let routeID = try optionalUUID("routeId", in: arguments)
        let key = try requiredString("key", in: arguments).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw ToolInputError("参数名 key 不能为空") }

        let source: MockConditionSource
        if let rawSource = optionalString("source", in: arguments) {
            guard let parsed = MockConditionSource(rawValue: rawSource) else {
                throw ToolInputError("source 只能是 query、header、body_json 或 path")
            }
            source = parsed
        } else {
            source = .query
        }

        var updatedRoute: MockParameterRoute?
        _ = try store.mutate { config in
            guard let endpointIndex = config.endpoints.firstIndex(where: { $0.id == endpointID }) else {
                throw ToolInputError("找不到 Mock 接口：\(endpointID.uuidString)")
            }
            var endpoint = config.endpoints[endpointIndex]
            let validCaseIDs = Set(endpoint.cases.map(\.id))

            let entries = try parseRouteEntries(arguments["routes"] ?? arguments["entries"], validCaseIDs: validCaseIDs)
            let fallbackCaseID: UUID?
            if arguments["fallbackCaseId"] is NSNull {
                fallbackCaseID = nil
            } else if let parsed = try optionalUUID("fallbackCaseId", in: arguments) {
                guard validCaseIDs.contains(parsed) else {
                    throw ToolInputError("fallbackCaseId 不属于当前接口")
                }
                fallbackCaseID = parsed
            } else {
                fallbackCaseID = nil
            }

            if let routeID {
                guard let routeIndex = endpoint.parameterRoutes.firstIndex(where: { $0.id == routeID }) else {
                    throw ToolInputError("找不到参数路由：\(routeID.uuidString)")
                }
                endpoint.parameterRoutes[routeIndex].source = source
                endpoint.parameterRoutes[routeIndex].key = key
                endpoint.parameterRoutes[routeIndex].entries = entries
                endpoint.parameterRoutes[routeIndex].fallbackCaseID = fallbackCaseID
                if let enabled = optionalBool("isEnabled", in: arguments) {
                    endpoint.parameterRoutes[routeIndex].isEnabled = enabled
                }
                updatedRoute = endpoint.parameterRoutes[routeIndex]
            } else {
                let route = MockParameterRoute(
                    source: source,
                    key: key,
                    entries: entries,
                    fallbackCaseID: fallbackCaseID
                )
                endpoint.parameterRoutes.append(route)
                updatedRoute = route
            }
            config.endpoints[endpointIndex] = endpoint
        }

        return ["route": try encodeObject(try requireValue(updatedRoute, "参数路由保存失败"))]
    }

    private func deleteParameterRoute(_ arguments: [String: Any]) throws -> Any {
        let endpointID = try requiredUUID("endpointId", in: arguments)
        let routeID = try requiredUUID("routeId", in: arguments)
        var updated: MockEndpoint?
        _ = try store.mutate { config in
            guard let endpointIndex = config.endpoints.firstIndex(where: { $0.id == endpointID }) else {
                throw ToolInputError("找不到 Mock 接口：\(endpointID.uuidString)")
            }
            var endpoint = config.endpoints[endpointIndex]
            guard endpoint.parameterRoutes.contains(where: { $0.id == routeID }) else {
                throw ToolInputError("找不到参数路由：\(routeID.uuidString)")
            }
            endpoint.parameterRoutes.removeAll { $0.id == routeID }
            config.endpoints[endpointIndex] = endpoint
            updated = endpoint
        }
        return ["endpoint": try encodeObject(try requireValue(updated, "参数路由删除失败"))]
    }

    private func upsertScenario(_ arguments: [String: Any]) throws -> Any {
        let requestedID = try optionalUUID("scenarioId", in: arguments)
        let activate = optionalBool("activate", in: arguments) ?? false
        var created = false
        var updatedScenario: MockScenario?

        _ = try store.mutate { config in
            let bindings: [MockScenarioBinding]? = arguments["bindings"] == nil
                ? nil
                : try parseScenarioBindings(arguments["bindings"], config: config)

            if let requestedID {
                guard let index = config.scenarios.firstIndex(where: { $0.id == requestedID }) else {
                    throw ToolInputError("找不到 Mock 场景：\(requestedID.uuidString)")
                }
                var scenario = config.scenarios[index]
                if let name = optionalString("name", in: arguments) {
                    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { throw ToolInputError("场景名称不能为空") }
                    scenario.name = trimmed
                }
                if let description = optionalString("description", in: arguments) {
                    scenario.description = description
                }
                if let enabled = optionalBool("isEnabled", in: arguments) {
                    scenario.isEnabled = enabled
                }
                if let bindings {
                    scenario.bindings = bindings
                }
                config.scenarios[index] = scenario
                if activate {
                    guard scenario.isEnabled else { throw ToolInputError("停用的场景不能激活") }
                    config.activeScenarioID = scenario.id
                }
                updatedScenario = scenario
            } else {
                let name = try requiredString("name", in: arguments).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { throw ToolInputError("场景名称不能为空") }
                let scenario = MockScenario(
                    name: name,
                    description: optionalString("description", in: arguments) ?? "",
                    isEnabled: optionalBool("isEnabled", in: arguments) ?? true,
                    bindings: bindings ?? []
                )
                guard scenario.isEnabled || !activate else {
                    throw ToolInputError("停用的场景不能激活")
                }
                config.scenarios.append(scenario)
                if activate {
                    config.activeScenarioID = scenario.id
                }
                updatedScenario = scenario
                created = true
            }
        }

        return ["created": created, "scenario": try encodeObject(try requireValue(updatedScenario, "场景保存失败"))]
    }

    private func activateScenario(_ arguments: [String: Any]) throws -> Any {
        let value = arguments["scenarioId"]
        if value == nil || value is NSNull {
            _ = try store.mutate { $0.activeScenarioID = nil }
            return ["activeScenario": NSNull()]
        }
        let scenarioID = try requiredUUID("scenarioId", in: arguments)
        var activated: MockScenario?
        _ = try store.mutate { config in
            guard let scenario = config.scenarios.first(where: { $0.id == scenarioID }) else {
                throw ToolInputError("找不到 Mock 场景：\(scenarioID.uuidString)")
            }
            guard scenario.isEnabled else { throw ToolInputError("场景已停用，无法激活") }
            config.activeScenarioID = scenarioID
            activated = scenario
        }
        return ["activeScenario": try encodeObject(try requireValue(activated, "场景激活失败"))]
    }

    private func deleteScenario(_ arguments: [String: Any]) throws -> Any {
        let scenarioID = try requiredUUID("scenarioId", in: arguments)
        _ = try store.mutate { config in
            guard config.scenarios.contains(where: { $0.id == scenarioID }) else {
                throw ToolInputError("找不到 Mock 场景：\(scenarioID.uuidString)")
            }
            config.scenarios.removeAll { $0.id == scenarioID }
            if config.activeScenarioID == scenarioID {
                config.activeScenarioID = nil
            }
        }
        return ["deletedScenarioId": scenarioID.uuidString]
    }

    private func resetCycle(_ arguments: [String: Any]) -> Any {
        if let endpointID = try? requiredUUID("endpointId", in: arguments) {
            store.resetCycle(endpointID: endpointID)
            return ["resetEndpointId": endpointID.uuidString]
        }
        store.resetCycle()
        return ["resetEndpointId": NSNull(), "resetAll": true]
    }

    private func previewMatch(_ arguments: [String: Any]) throws -> Any {
        let method = try requiredString("method", in: arguments).uppercased()
        let target = try parsePreviewTarget(arguments)
        let headers = arguments["headers"] == nil ? [] : try parseHeaders(arguments["headers"])
        let body: Data
        if let rawBody = arguments["body"] {
            body = try parseMockBody(rawBody).data
        } else {
            body = Data()
        }
        let context = MockRequestContext(method: method, target: target, headers: headers, body: body)
        guard let resolution = store.preview(context) else {
            return [
                "matched": false,
                "target": MappingEngine.canonicalTarget(for: target)
            ]
        }
        let runtime = MockResponseResolver.resolve(resolution)
        return [
            "matched": true,
            "endpointId": resolution.endpoint.id.uuidString,
            "endpointName": resolution.endpoint.name,
            "caseId": resolution.responseCase.id.uuidString,
            "caseName": resolution.responseCase.name,
            "scenarioId": orNull(resolution.scenario?.id.uuidString),
            "scenarioName": orNull(resolution.scenario?.name),
            "reason": resolution.reason.rawValue,
            "statusCode": runtime.statusCode,
            "contentType": resolution.responseCase.contentType,
            "bodyPreview": String(data: runtime.body.prefix(2_000), encoding: .utf8) ?? "<binary>"
        ]
    }

    private func importConfig(_ arguments: [String: Any]) throws -> Any {
        let data: Data
        if let configObject = arguments["config"] {
            data = try JSONSerialization.data(withJSONObject: configObject)
        } else if let json = optionalString("configJson", in: arguments) {
            data = Data(json.utf8)
        } else {
            throw ToolInputError("需要 config 对象或 configJson 字符串")
        }
        let decoded: MockConfiguration
        do {
            decoded = try JSONDecoder().decode(MockConfiguration.self, from: data)
        } catch {
            throw ToolInputError("Mock 配置 JSON 无效：\(error.localizedDescription)")
        }
        try validate(configuration: decoded)
        try store.update(decoded)
        return [
            "imported": true,
            "endpointCount": decoded.endpoints.count,
            "caseCount": decoded.endpoints.reduce(0) { $0 + $1.cases.count },
            "scenarioCount": decoded.scenarios.count
        ]
    }

    private func parsePreviewTarget(_ arguments: [String: Any]) throws -> ResolvedRequestTarget {
        if let urlString = optionalString("url", in: arguments), let components = URLComponents(string: urlString) {
            let scheme = (components.scheme ?? "https").lowercased()
            guard let host = components.host, !host.isEmpty else {
                throw ToolInputError("url 缺少主机名")
            }
            let defaultPort: UInt16 = (scheme == "https" || scheme == "wss") ? 443 : 80
            let port = UInt16(components.port ?? Int(defaultPort))
            var path = components.percentEncodedPath.isEmpty ? "/" : components.percentEncodedPath
            if let query = components.percentEncodedQuery, !query.isEmpty {
                path += "?" + query
            }
            return ResolvedRequestTarget(scheme: scheme, host: host, port: port, originFormPath: path)
        }

        guard let host = optionalString("host", in: arguments), !host.isEmpty else {
            throw ToolInputError("需要 url，或者 host 与 path")
        }
        let scheme = (optionalString("scheme", in: arguments) ?? "https").lowercased()
        let defaultPort: UInt16 = (scheme == "https" || scheme == "wss") ? 443 : 80
        let port = UInt16(optionalInt("port", in: arguments) ?? Int(defaultPort))
        var path = optionalString("path", in: arguments) ?? "/"
        if !path.hasPrefix("/") {
            path = "/" + path
        }
        return ResolvedRequestTarget(scheme: scheme, host: host, port: port, originFormPath: path)
    }

    private func validate(configuration: MockConfiguration) throws {
        var endpointIDs = Set<UUID>()
        var casesByEndpoint: [UUID: Set<UUID>] = [:]
        for endpoint in configuration.endpoints {
            guard endpointIDs.insert(endpoint.id).inserted else {
                throw ToolInputError("Mock 配置包含重复的接口 ID：\(endpoint.id.uuidString)")
            }
            var caseIDs = Set<UUID>()
            for responseCase in endpoint.cases {
                guard caseIDs.insert(responseCase.id).inserted else {
                    throw ToolInputError("接口 \(endpoint.name) 包含重复的 case ID：\(responseCase.id.uuidString)")
                }
            }
            casesByEndpoint[endpoint.id] = caseIDs
            if let defaultCaseID = endpoint.defaultCaseID, !caseIDs.contains(defaultCaseID) {
                throw ToolInputError("接口 \(endpoint.name) 的 defaultCaseId 不属于该接口")
            }
            for route in endpoint.parameterRoutes {
                for entry in route.entries where !caseIDs.contains(entry.caseID) {
                    throw ToolInputError("接口 \(endpoint.name) 的参数路由引用了不存在的 case：\(entry.caseID.uuidString)")
                }
                if let fallback = route.fallbackCaseID, !caseIDs.contains(fallback) {
                    throw ToolInputError("接口 \(endpoint.name) 的参数兜底 case 不存在：\(fallback.uuidString)")
                }
            }
        }

        var scenarioIDs = Set<UUID>()
        for scenario in configuration.scenarios {
            guard scenarioIDs.insert(scenario.id).inserted else {
                throw ToolInputError("Mock 配置包含重复的场景 ID：\(scenario.id.uuidString)")
            }
            for binding in scenario.bindings {
                guard let caseIDs = casesByEndpoint[binding.endpointID] else {
                    throw ToolInputError("场景 \(scenario.name) 引用了不存在的接口：\(binding.endpointID.uuidString)")
                }
                guard caseIDs.contains(binding.caseID) else {
                    throw ToolInputError("场景 \(scenario.name) 引用的 case 不属于绑定接口")
                }
            }
        }
        if let activeScenarioID = configuration.activeScenarioID, !scenarioIDs.contains(activeScenarioID) {
            throw ToolInputError("activeScenarioID 引用了不存在的场景：\(activeScenarioID.uuidString)")
        }
    }

    private func parseHeaders(_ value: Any?) throws -> [HTTPHeader] {
        guard let value else { return [] }
        if let object = value as? [String: Any] {
            return object.keys.sorted().map { key in
                HTTPHeader(name: key, value: stringifyJSONScalar(object[key]))
            }
        }
        if let array = value as? [[String: Any]] {
            return try array.map { item in
                guard let name = item["name"] as? String, !name.isEmpty else {
                    throw ToolInputError("headers 数组项缺少 name")
                }
                return HTTPHeader(name: name, value: stringifyJSONScalar(item["value"]))
            }
        }
        throw ToolInputError("headers 必须是对象或 {name,value} 数组")
    }

    private func parseMockBody(_ value: Any?) throws -> (text: String, isJSON: Bool, data: Data) {
        guard let value else {
            return ("{}", true, Data("{}".utf8))
        }
        if let text = value as? String {
            return (text, false, Data(text.utf8))
        }
        guard JSONSerialization.isValidJSONObject(value) else {
            throw ToolInputError("body 必须是字符串、JSON 对象或 JSON 数组")
        }
        let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
        let text = String(decoding: data, as: UTF8.self)
        return (text, true, data)
    }

    private func parseConditions(_ value: Any?) throws -> [MockCondition] {
        guard let value else { return [] }
        guard let array = value as? [[String: Any]] else {
            throw ToolInputError("conditions 必须是对象数组")
        }
        return try array.map { item in
            guard let key = item["key"] as? String, !key.isEmpty else {
                throw ToolInputError("条件缺少 key")
            }
            let rawSource = (item["source"] as? String) ?? MockConditionSource.query.rawValue
            guard let source = MockConditionSource(rawValue: rawSource) else {
                throw ToolInputError("未知条件 source：\(rawSource)")
            }
            let rawOperator = (item["operator"] as? String) ?? (item["op"] as? String) ?? MockConditionOperator.equals.rawValue
            guard let op = MockConditionOperator(rawValue: rawOperator) else {
                throw ToolInputError("未知条件 operator：\(rawOperator)")
            }
            return MockCondition(
                source: source,
                key: key,
                op: op,
                value: stringifyJSONScalar(item["value"])
            )
        }
    }

    private func parseRouteEntries(_ value: Any?, validCaseIDs: Set<UUID>) throws -> [MockParameterRouteEntry] {
        guard let value else { return [] }
        var entries: [MockParameterRouteEntry] = []
        if let object = value as? [String: Any] {
            for key in object.keys.sorted() {
                guard let rawCaseID = object[key] as? String, let caseID = UUID(uuidString: rawCaseID) else {
                    throw ToolInputError("routes.\(key) 不是合法的 case UUID")
                }
                guard validCaseIDs.contains(caseID) else {
                    throw ToolInputError("routes.\(key) 引用了不属于当前接口的 case")
                }
                entries.append(MockParameterRouteEntry(value: key, caseID: caseID))
            }
            return entries
        }
        if let array = value as? [[String: Any]] {
            for item in array {
                guard let rawValue = item["value"].map(stringifyJSONScalar),
                      let rawCaseID = item["caseId"] as? String,
                      let caseID = UUID(uuidString: rawCaseID) else {
                    throw ToolInputError("routes 数组项需要 value 和合法 caseId")
                }
                guard validCaseIDs.contains(caseID) else {
                    throw ToolInputError("routes 引用了不属于当前接口的 case")
                }
                entries.append(MockParameterRouteEntry(value: rawValue, caseID: caseID))
            }
            return entries
        }
        throw ToolInputError("routes 必须是 {参数值: caseId} 对象或数组")
    }

    private func parseScenarioBindings(_ value: Any?, config: MockConfiguration) throws -> [MockScenarioBinding] {
        guard let array = value as? [[String: Any]] else {
            throw ToolInputError("bindings 必须是对象数组")
        }
        return try array.map { item in
            guard let rawEndpointID = item["endpointId"] as? String,
                  let endpointID = UUID(uuidString: rawEndpointID),
                  let rawCaseID = item["caseId"] as? String,
                  let caseID = UUID(uuidString: rawCaseID) else {
                throw ToolInputError("binding 需要合法的 endpointId 和 caseId")
            }
            guard let endpoint = config.endpoints.first(where: { $0.id == endpointID }) else {
                throw ToolInputError("binding 引用了不存在的接口：\(rawEndpointID)")
            }
            guard endpoint.cases.contains(where: { $0.id == caseID }) else {
                throw ToolInputError("binding 引用的 case 不属于接口 \(endpoint.name)")
            }
            return MockScenarioBinding(endpointID: endpointID, caseID: caseID)
        }
    }

    private func captureTools() -> [MCPToolDefinition] {
        let searchProperties = captureToolProperties([
            "limit": ["type": "integer", "description": "返回数量，默认 100，最大 1000"],
            "offset": ["type": "integer", "description": "结果偏移量，用于分页，默认 0"],
            "order": ["type": "string", "enum": ["newest", "oldest"], "description": "按抓包序号排序，默认 newest"],
            "includeBodyPreviews": ["type": "boolean", "description": "是否附带请求和响应正文预览"],
            "previewLength": ["type": "integer", "description": "正文预览最多显示多少字符，默认 300"]
        ])
        let statsProperties = captureToolProperties([
            "top": ["type": "integer", "description": "每个分组最多返回多少项，默认 20"]
        ])
        let getProperties = captureToolProperties([
            "limit": ["type": "integer", "description": "最多返回多少条详情，默认 20，最大 200"],
            "includeBodies": ["type": "boolean", "description": "是否返回请求和响应正文，默认 true"],
            "includeHeaders": ["type": "boolean", "description": "是否返回完整 Header 列表，默认 true"],
            "includeRawBody": ["type": "boolean", "description": "是否额外返回未解码的原始正文，默认 false"],
            "maxBodyLength": ["type": "integer", "description": "单个正文最大返回字节/字符数，省略返回全部已捕获内容"]
        ])
        let exportProperties = captureToolProperties([
            "outputDirectory": ["type": "string", "description": "导出根目录，必须是绝对路径或以 ~ 开头；省略时使用 PacketLens 的 Exports 目录"],
            "folderName": ["type": "string", "description": "批次文件夹名称；省略时按自动规则命名"],
            "groupByPath": ["type": "boolean", "description": "多条记录时是否额外按接口路径建文件夹；省略时记录数大于 1 自动开启"],
            "limit": ["type": "integer", "description": "最多导出多少条，默认 200，最大 1000"],
            "order": ["type": "string", "enum": ["newest", "oldest"], "description": "导出顺序，默认 newest"],
            "includeFileContents": ["type": "boolean", "description": "是否把导出的 request.txt 和 response.txt 作为 MCP Resource 一并返回，默认 false"]
        ])

        return [
            tool(
                "capture_search",
                "按规则搜索当前抓包会话中的流量，返回摘要列表和总数。支持域名/IP、路径、方法、状态码、时间范围、关键字、请求/响应正文、耗时和大小等过滤。",
                properties: searchProperties
            ),
            tool(
                "capture_stats",
                "对被筛选的抓包流量做汇总统计，按域名/IP、接口路径、方法、状态码和内容类型统计数量与字节数。",
                properties: statsProperties
            ),
            tool(
                "capture_get",
                "获取指定抓包记录的完整请求和响应信息，包含 Header、Query、解码后的正文、状态、耗时、远端 IP、客户端、映射规则和插件标注。可用 sequences 或筛选规则一次获取多条。",
                properties: getProperties
            ),
            tool(
                "capture_export",
                "按规则筛选抓包记录并导出。每条记录生成 request.txt 和 response.txt 两个文件，文件夹按序号和日期命名；导出多条时自动再套一层按接口路径命名的文件夹。返回文件夹、文件和 MCP Resource URI，可通过 resources/read 读取。",
                properties: exportProperties
            )
        ]
    }

    private func captureFilterProperties() -> [String: Any] {
        [
            "sequences": [
                "type": "array",
                "items": ["type": "integer"],
                "description": "指定抓包序号列表"
            ],
            "hosts": [
                "type": "array",
                "items": ["type": "string"],
                "description": "域名或 IP 精确值或通配符，例如 api.example.com、*.example.com、192.0.2.10"
            ],
            "hostContains": [
                "type": "array",
                "items": ["type": "string"],
                "description": "域名/IP 包含的字符串列表"
            ],
            "ips": [
                "type": "array",
                "items": ["type": "string"],
                "description": "匹配远端 IP 或主机 IP 的字符串，支持部分 IP"
            ],
            "pathPatterns": [
                "type": "array",
                "items": ["type": "string"],
                "description": "接口路径精确值或通配符，例如 /v1/items/*"
            ],
            "pathContains": [
                "type": "array",
                "items": ["type": "string"],
                "description": "接口路径包含的字符串列表"
            ],
            "urlContains": [
                "type": "array",
                "items": ["type": "string"],
                "description": "完整 URL 包含的字符串列表"
            ],
            "methods": [
                "type": "array",
                "items": ["type": "string"],
                "description": "HTTP 方法列表，例如 GET、POST"
            ],
            "kinds": [
                "type": "array",
                "items": ["type": "string"],
                "description": "流量类型：http、https、websocket、tunnel"
            ],
            "statusCodes": [
                "type": "array",
                "items": ["type": "integer"],
                "description": "状态码列表"
            ],
            "statusMin": ["type": "integer", "description": "最小状态码"],
            "statusMax": ["type": "integer", "description": "最大状态码"],
            "startedAfter": ["type": ["string", "number"], "description": "开始时间下界，ISO8601 字符串或 Unix 时间戳"],
            "startedBefore": ["type": ["string", "number"], "description": "开始时间上界，ISO8601 字符串或 Unix 时间戳"],
            "contentTypes": [
                "type": "array",
                "items": ["type": "string"],
                "description": "Content-Type 包含的字符串列表"
            ],
            "clientApps": [
                "type": "array",
                "items": ["type": "string"],
                "description": "客户端应用名称包含的字符串列表"
            ],
            "queryContains": [
                "type": "array",
                "items": ["type": "string"],
                "description": "Query 参数包含的字符串，例如 itemId=2048"
            ],
            "requestHeaderContains": [
                "type": "array",
                "items": ["type": "string"],
                "description": "请求 Header 包含的字符串"
            ],
            "responseHeaderContains": [
                "type": "array",
                "items": ["type": "string"],
                "description": "响应 Header 包含的字符串"
            ],
            "headerContains": [
                "type": "array",
                "items": ["type": "string"],
                "description": "同时匹配请求 Header 和响应 Header"
            ],
            "keywords": [
                "type": "array",
                "items": ["type": "string"],
                "description": "在 URL、Header、正文、应用、远端 IP 和插件标注中搜索的关键字"
            ],
            "matchAllKeywords": ["type": "boolean", "description": "多个关键字是否必须全部命中，默认 true"],
            "requestBodyContains": [
                "type": "array",
                "items": ["type": "string"],
                "description": "请求正文包含的字符串"
            ],
            "responseBodyContains": [
                "type": "array",
                "items": ["type": "string"],
                "description": "响应正文包含的字符串"
            ],
            "minDurationMs": ["type": "number", "description": "最小耗时毫秒"],
            "maxDurationMs": ["type": "number", "description": "最大耗时毫秒"],
            "minRequestBytes": ["type": "integer", "description": "请求最小字节数"],
            "maxRequestBytes": ["type": "integer", "description": "请求最大字节数"],
            "minResponseBytes": ["type": "integer", "description": "响应最小字节数"],
            "maxResponseBytes": ["type": "integer", "description": "响应最大字节数"],
            "onlyErrors": ["type": "boolean", "description": "只返回失败或 4xx/5xx 流量"],
            "onlyFavorites": ["type": "boolean", "description": "只返回已收藏流量"],
            "onlyMapped": ["type": "boolean", "description": "只返回命中 Map Local、Map Remote 或 Mock 的流量"],
            "includeActive": ["type": "boolean", "description": "是否包含尚未完成的请求，默认 true"]
        ]
    }

    private func captureToolProperties(_ extra: [String: Any]) -> [String: Any] {
        let filterProperties = captureFilterProperties()
        var properties = filterProperties
        properties["filter"] = [
            "type": "object",
            "description": "可选，把所有筛选条件放进 filter 对象；顶层同名字段优先",
            "properties": filterProperties
        ]
        for (key, value) in extra {
            properties[key] = value
        }
        return properties
    }

    private func captureSearch(_ arguments: [String: Any]) throws -> Any {
        let query = try CaptureFlowQuery(arguments: arguments, defaultLimit: 100, maxLimit: 1_000)
        let snapshot = captureFlowStore.snapshot()
        let result = CaptureFlowMatcher.apply(to: snapshot, query: query)
        let includePreviews = CaptureFlowQuery.boolValue(arguments["includeBodyPreviews"]) ?? false
        let previewLength = max(1, CaptureFlowQuery.intValue(arguments["previewLength"]) ?? 300)
        let summaries = result.flows.map { flow in
            CaptureFlowPresentation.summary(
                for: flow,
                includeBodyPreviews: includePreviews,
                previewLength: previewLength
            )
        }
        return [
            "capturedTotal": snapshot.count,
            "totalMatched": result.totalMatched,
            "returned": summaries.count,
            "offset": result.offset,
            "limit": result.limit,
            "hasMore": result.offset + summaries.count < result.totalMatched,
            "flows": summaries
        ]
    }

    private func captureStats(_ arguments: [String: Any]) throws -> Any {
        var query = try CaptureFlowQuery(arguments: arguments, defaultLimit: 10_000, maxLimit: 10_000)
        query.limit = 10_000
        query.offset = 0
        let flows = CaptureFlowMatcher.allMatches(in: captureFlowStore.snapshot(), query: query)
        let top = min(max(1, CaptureFlowQuery.intValue(arguments["top"]) ?? 20), 200)
        let totalRequestBytes = flows.reduce(0) { $0 + $1.requestBytes }
        let totalResponseBytes = flows.reduce(0) { $0 + $1.responseBytes }

        let byHost: [[String: Any]] = groupedCaptureStats(flows, top: top) { flow in
            (flow.endpointKey, ["host": flow.endpointKey])
        }
        let byEndpointPath: [[String: Any]] = groupedCaptureStats(flows, top: top) { flow in
            let path = flow.pathWithoutQuery
            return (
                "\(flow.endpointKey)\(path)",
                ["endpoint": flow.endpointKey, "path": path]
            )
        }
        let byMethod: [[String: Any]] = groupedCaptureStats(flows, top: top) { flow in
            let method = flow.method.uppercased()
            return (method, ["method": method])
        }
        let byStatus: [[String: Any]] = groupedCaptureStats(flows, top: top) { flow in
            let key = flow.statusCode.map(String.init) ?? "none"
            return (key, ["status": key, "statusCode": orNull(flow.statusCode)])
        }
        let byContentType: [[String: Any]] = groupedCaptureStats(flows, top: top) { flow in
            let type = flow.contentType.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = type.isEmpty ? "none" : type
            return (key, ["contentType": key])
        }

        let errorCount = flows.filter(\.isError).count
        let activeCount = flows.filter(\.isActive).count
        let favoriteCount = flows.filter(\.isFavorite).count
        let mappedCount = flows.filter { $0.mappingKind != nil || $0.mappedRuleName != nil }.count
        let firstSequence: Any = orNull(flows.map(\.sequence).min())
        let lastSequence: Any = orNull(flows.map(\.sequence).max())

        return [
            "totalMatched": flows.count,
            "totalRequestBytes": totalRequestBytes,
            "totalResponseBytes": totalResponseBytes,
            "totalBytes": totalRequestBytes + totalResponseBytes,
            "errorCount": errorCount,
            "activeCount": activeCount,
            "favoriteCount": favoriteCount,
            "mappedCount": mappedCount,
            "firstSequence": firstSequence,
            "lastSequence": lastSequence,
            "byHost": byHost,
            "byEndpointPath": byEndpointPath,
            "byMethod": byMethod,
            "byStatus": byStatus,
            "byContentType": byContentType
        ]
    }

    private func groupedCaptureStats(
        _ flows: [CaptureFlow],
        top: Int,
        key: (CaptureFlow) -> (String, [String: Any])
    ) -> [[String: Any]] {
        var buckets: [String: CaptureStatsBucket] = [:]
        for flow in flows {
            let (bucketKey, fields) = key(flow)
            var bucket = buckets[bucketKey] ?? CaptureStatsBucket()
            bucket.count += 1
            bucket.requestBytes += flow.requestBytes
            bucket.responseBytes += flow.responseBytes
            if bucket.fields.isEmpty {
                bucket.fields = fields
            }
            buckets[bucketKey] = bucket
        }
        let sorted = buckets.sorted { lhs, rhs in
            if lhs.value.count != rhs.value.count {
                return lhs.value.count > rhs.value.count
            }
            return lhs.key.localizedStandardCompare(rhs.key) == .orderedAscending
        }
        return sorted.prefix(top).map { _, bucket in
            var item = bucket.fields
            item["count"] = bucket.count
            item["requestBytes"] = bucket.requestBytes
            item["responseBytes"] = bucket.responseBytes
            return item
        }
    }

    private func captureGet(_ arguments: [String: Any]) throws -> Any {
        let explicitLimit = CaptureFlowQuery.intValue(arguments["limit"])
        var query = try CaptureFlowQuery(arguments: arguments, defaultLimit: 20, maxLimit: 200)
        if explicitLimit == nil, !query.sequences.isEmpty {
            query.limit = min(max(query.sequences.count, 1), 200)
        }
        let snapshot = captureFlowStore.snapshot()
        let result = CaptureFlowMatcher.apply(to: snapshot, query: query)
        let includeBodies = CaptureFlowQuery.boolValue(arguments["includeBodies"]) ?? true
        let includeHeaders = CaptureFlowQuery.boolValue(arguments["includeHeaders"]) ?? true
        let includeRawBody = CaptureFlowQuery.boolValue(arguments["includeRawBody"]) ?? false
        let maxBodyLength = CaptureFlowQuery.intValue(arguments["maxBodyLength"]).flatMap { $0 > 0 ? $0 : nil }
        let details = result.flows.map { flow in
            CaptureFlowPresentation.detail(
                for: flow,
                includeBodies: includeBodies,
                includeHeaders: includeHeaders,
                includeRawBody: includeRawBody,
                maxBodyLength: maxBodyLength
            )
        }
        return [
            "capturedTotal": snapshot.count,
            "totalMatched": result.totalMatched,
            "returned": details.count,
            "offset": result.offset,
            "limit": result.limit,
            "hasMore": result.offset + details.count < result.totalMatched,
            "flows": details
        ]
    }

    private func captureExport(
        _ arguments: [String: Any]
    ) throws -> (output: [String: Any], embeddedResources: [MCPEmbeddedResource]) {
        let query = try CaptureFlowQuery(arguments: arguments, defaultLimit: 200, maxLimit: 1_000)
        let snapshot = captureFlowStore.snapshot()
        let matched = CaptureFlowMatcher.apply(to: snapshot, query: query)
        let explicitGrouping = CaptureFlowQuery.boolValue(arguments["groupByPath"])
        let groupByPath = explicitGrouping ?? (matched.flows.count > 1)
        let exportRoot = try resolveExportRoot(arguments)
        let report = try CaptureTrafficExporter.export(
            flows: matched.flows,
            to: exportRoot,
            groupByPath: groupByPath
        )

        var resourceUris: [String] = []
        var itemDicts: [[String: Any]] = []
        for item in report.items {
            let requestDescriptor = resourceRegistry.register(
                fileURL: item.requestFileURL,
                name: "request_\(item.flow.sequence).txt",
                description: "Captured request for \(item.flow.method) \(item.flow.url)",
                mimeType: "text/plain"
            )
            let responseDescriptor = resourceRegistry.register(
                fileURL: item.responseFileURL,
                name: "response_\(item.flow.sequence).txt",
                description: "Captured response for \(item.flow.method) \(item.flow.url)",
                mimeType: "text/plain"
            )
            resourceUris.append(contentsOf: [requestDescriptor.uri, responseDescriptor.uri])

            var itemDict = CaptureFlowPresentation.summary(for: item.flow)
            itemDict["folder"] = item.folderURL.path
            itemDict["relativeFolder"] = item.relativeFolder
            itemDict["requestFile"] = item.requestFileURL.path
            itemDict["responseFile"] = item.responseFileURL.path
            itemDict["requestUri"] = requestDescriptor.uri
            itemDict["responseUri"] = responseDescriptor.uri
            itemDict["requestFileBytes"] = item.requestByteCount
            itemDict["responseFileBytes"] = item.responseByteCount
            itemDicts.append(itemDict)
        }

        let includeFileContents = CaptureFlowQuery.boolValue(arguments["includeFileContents"]) ?? false
        var embeddedResources: [MCPEmbeddedResource] = []
        var embeddingSkippedReason: String?
        if includeFileContents {
            let totalBytes = report.items.reduce(0) {
                $0 + $1.requestByteCount + $1.responseByteCount
            }
            if totalBytes > 10 * 1_024 * 1_024 {
                embeddingSkippedReason = "导出文件总大小超过 10 MB，未内嵌文件内容，请通过 resourceUri 或文件路径读取"
            } else {
                for item in report.items {
                    for fileURL in [item.requestFileURL, item.responseFileURL] {
                        let data = try Data(contentsOf: fileURL)
                        if let text = String(data: data, encoding: .utf8) {
                            embeddedResources.append(
                                MCPEmbeddedResource(
                                    uri: fileURL.absoluteString,
                                    mimeType: "text/plain",
                                    text: text
                                )
                            )
                        } else {
                            embeddedResources.append(
                                MCPEmbeddedResource(
                                    uri: fileURL.absoluteString,
                                    mimeType: "application/octet-stream",
                                    blobBase64: data.base64EncodedString()
                                )
                            )
                        }
                    }
                }
            }
        }

        let output: [String: Any] = [
            "exportRoot": report.exportRoot.path,
            "exportRootUri": report.exportRoot.absoluteString,
            "groupByPath": groupByPath,
            "capturedTotal": snapshot.count,
            "matchedCount": matched.totalMatched,
            "exportedCount": report.items.count,
            "offset": matched.offset,
            "limit": matched.limit,
            "hasMore": matched.offset + report.items.count < matched.totalMatched,
            "items": itemDicts,
            "resourceUris": resourceUris,
            "embeddedFileCount": embeddedResources.count,
            "embeddingSkippedReason": orNull(embeddingSkippedReason)
        ]
        return (output, embeddedResources)
    }

    private func resolveExportRoot(_ arguments: [String: Any]) throws -> URL {
        let rawOutput = CaptureFlowQuery.stringValue(arguments["outputDirectory"])?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let baseRoot: URL
        if let rawOutput, !rawOutput.isEmpty {
            let expanded = (rawOutput as NSString).expandingTildeInPath
            guard expanded.hasPrefix("/") else {
                throw CaptureQueryError.invalidArgument("outputDirectory 必须是绝对路径或以 ~ 开头")
            }
            let candidate = URL(fileURLWithPath: expanded, isDirectory: true)
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDirectory),
               !isDirectory.boolValue {
                throw CaptureQueryError.invalidArgument("outputDirectory 指向的是文件，不是目录：\(candidate.path)")
            }
            baseRoot = candidate
        } else {
            baseRoot = exportDirectory
        }

        if let rawFolder = CaptureFlowQuery.stringValue(arguments["folderName"]),
           !rawFolder.isEmpty {
            let safeFolder = CaptureTrafficExporter.sanitizedComponent(rawFolder, fallback: "export")
            return baseRoot.appendingPathComponent(safeFolder, isDirectory: true)
        }

        if rawOutput == nil || rawOutput?.isEmpty == true {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let stamp = formatter.string(from: Date())
            return baseRoot.appendingPathComponent("export_\(stamp)", isDirectory: true)
        }
        return baseRoot
    }

    private func tool(
        _ name: String,
        _ description: String,
        properties: [String: Any],
        required: [String] = []
    ) -> MCPToolDefinition {
        var schema: [String: Any] = [
            "type": "object",
            "properties": properties,
            "additionalProperties": false
        ]
        if !required.isEmpty {
            schema["required"] = required
        }
        return MCPToolDefinition(name: name, description: description, inputSchema: schema)
    }

    private func encodeObject<T: Encodable>(_ value: T) throws -> Any {
        let data = try JSONEncoder().encode(value)
        return try JSONSerialization.jsonObject(with: data)
    }

    private func prettyJSON(_ value: Any) throws -> String {
        guard JSONSerialization.isValidJSONObject(value) else {
            return String(describing: value)
        }
        let data = try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }

    private func requiredString(_ key: String, in arguments: [String: Any]) throws -> String {
        guard let value = arguments[key] as? String, !value.isEmpty else {
            throw ToolInputError("缺少字符串参数 \(key)")
        }
        return value
    }

    private func optionalString(_ key: String, in arguments: [String: Any]) -> String? {
        arguments[key] as? String
    }

    private func requiredBool(_ key: String, in arguments: [String: Any]) throws -> Bool {
        guard let value = arguments[key] as? Bool else {
            throw ToolInputError("缺少布尔参数 \(key)")
        }
        return value
    }

    private func optionalBool(_ key: String, in arguments: [String: Any]) -> Bool? {
        if let value = arguments[key] as? Bool { return value }
        if let value = arguments[key] as? NSNumber { return value.boolValue }
        return nil
    }

    private func optionalInt(_ key: String, in arguments: [String: Any]) -> Int? {
        if let value = arguments[key] as? Int { return value }
        if let value = arguments[key] as? NSNumber { return value.intValue }
        if let value = arguments[key] as? String { return Int(value) }
        return nil
    }

    private func requiredUUID(_ key: String, in arguments: [String: Any]) throws -> UUID {
        guard let raw = arguments[key] as? String, let uuid = UUID(uuidString: raw) else {
            throw ToolInputError("\(key) 必须是合法的 UUID")
        }
        return uuid
    }

    private func optionalUUID(_ key: String, in arguments: [String: Any]) throws -> UUID? {
        guard let value = arguments[key], !(value is NSNull) else { return nil }
        guard let raw = value as? String, let uuid = UUID(uuidString: raw) else {
            throw ToolInputError("\(key) 必须是合法的 UUID")
        }
        return uuid
    }

    private func requireValue<T>(_ value: T?, _ message: String) throws -> T {
        guard let value else { throw ToolInputError(message) }
        return value
    }

    private func orNull<T>(_ value: T?) -> Any {
        if let value { return value }
        return NSNull()
    }

    private func stringifyJSONScalar(_ value: Any?) -> String {
        guard let value else { return "" }
        if value is NSNull { return "" }
        if let string = value as? String { return string }
        if let boolean = value as? Bool { return boolean ? "true" : "false" }
        if let int = value as? Int { return String(int) }
        if let number = value as? NSNumber { return number.stringValue }
        return String(describing: value)
    }
}

private struct CaptureStatsBucket {
    var count: Int = 0
    var requestBytes: Int = 0
    var responseBytes: Int = 0
    var fields: [String: Any] = [:]
}

private struct ToolInputError: LocalizedError {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? { message }
}
