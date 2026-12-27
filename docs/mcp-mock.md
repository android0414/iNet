# iNet 内置 MCP 使用指南与示例

PacketLens 通过内置插件 `MCP Server` 提供本地 Streamable HTTP MCP 服务。智能体既可以按规则搜索、统计、读取和导出当前抓包会话中的请求与响应，也可以创建和调整 Mock 接口、响应 case、参数路由与组合场景。

## 1. 启用与接入

1. 启动 PacketLens。
2. 打开「工具 → 插件中心」，确认 `MCP Server` 已启用。
3. 插件中心会显示当前 MCP 地址，默认是 `http://127.0.0.1:9100/mcp`。
4. 在插件中心或「工具」菜单中切换「启用 Mock 响应」并管理组合场景。
5. 插件中心已内置「MCP 使用说明与示例」区块，可直接复制接入命令、抓包/导出示例和 Mock 示例；点击「复制完整指南」可复制本节要点。

Claude Code 示例：

```bash
claude mcp add --transport http packetlens http://127.0.0.1:9100/mcp
```

通用 MCP 客户端配置示例：

```json
{
  "mcpServers": {
    "packetlens": {
      "type": "http",
      "url": "http://127.0.0.1:9100/mcp"
    }
  }
}
```

可通过环境变量修改端口：

```bash
PACKETLENS_MCP_PORT=9200 open dist/PacketLens.app
```

MCP 服务只监听 `127.0.0.1`，不会暴露到局域网。该服务随 PacketLens 启动，退出应用或在插件中心停用 `MCP Server` 时关闭。

## 1.1 使用流程速览与完整示例

典型协作流程：

1. 用户启动 iNet 并抓取手机 / 本机流量；
2. 智能体通过 MCP 用 capture_search / capture_stats 观察流量，用 capture_get 读取完整请求与响应；
3. 需要离线分析或留存时用 capture_export 导出 request.txt + response.txt 双文件；
4. 需要联调或复现时用 mock_* 工具创建接口规则、响应 case、参数路由与组合场景；
5. 在插件中心启用「Mock 响应」或激活场景后，客户端再次请求即可命中 Mock。

### 示例 1：找出失败接口并导出

```json
// 1) 统计最近抓到的流量
{ "tool": "capture_stats", "arguments": { "hosts": ["api.example.com"] } }

// 2) 搜索 4xx/5xx 请求
{ "tool": "capture_search", "arguments": { "hosts": ["api.example.com"], "statusMin": 400, "order": "newest", "limit": 20 } }

// 3) 读取最近一条失败请求的完整请求与响应
{ "tool": "capture_get", "arguments": { "sequences": [225], "includeBodies": true } }

// 4) 按接口路径导出双文件
{ "tool": "capture_export", "arguments": { "sequences": [225], "outputDirectory": "/tmp/inet-agent", "folderName": "failed-requests", "includeFileContents": true } }
```

### 示例 2：按参数开关切换新旧数据结构

```json
// 1) 启用 Mock 总开关
{ "tool": "mock_set_enabled", "arguments": { "enabled": true } }

// 2) 建接口规则（返回的 endpointId 用于后续调用）
{ "tool": "mock_upsert_endpoint", "arguments": { "name": "items_list", "method": "POST", "matchPattern": "api.example.com/v1/items" } }

// 3) 建两个 case
{ "tool": "mock_upsert_case", "arguments": { "endpointId": "<endpointId>", "name": "new-style", "body": { "style": "new", "items": [{ "id": 1 }] } } }
{ "tool": "mock_upsert_case", "arguments": { "endpointId": "<endpointId>", "name": "old-style", "body": { "style": "old", "items": [] } } }

// 4) 参数路由：新参数 view_style=1 返回新版，0 返回旧版
{ "tool": "mock_upsert_parameter_route", "arguments": { "endpointId": "<endpointId>", "source": "body_json", "key": "view_style", "routes": { "1": "<newCaseId>", "0": "<oldCaseId>" }, "fallbackCaseId": "<oldCaseId>" } }

// 5) 预览验证（不消费循环游标）
{ "tool": "mock_preview_match", "arguments": { "method": "POST", "url": "https://api.example.com/v1/items", "body": { "view_style": 1 } } }
```

### 示例 3：多结构数据固定 / 循环切换

```json
// 固定返回某个 case
{ "tool": "mock_set_selection", "arguments": { "endpointId": "<endpointId>", "strategy": "fixed", "defaultCaseId": "<caseId>" } }

// 每次刷新自动按顺序循环
{ "tool": "mock_set_selection", "arguments": { "endpointId": "<endpointId>", "strategy": "cycle" } }

// 随机返回
{ "tool": "mock_set_selection", "arguments": { "endpointId": "<endpointId>", "strategy": "random" } }

// 重置循环游标（回到第一个 case）
{ "tool": "mock_reset_cycle", "arguments": { "endpointId": "<endpointId>" } }
```

### 示例 4：组合场景（多个接口联动）

```json
{ "tool": "mock_upsert_scenario", "arguments": { "name": "列表空态联调", "description": "列表使用新版样式，账户返回空态", "activate": true, "bindings": [ { "endpointId": "<itemsEndpointId>", "caseId": "<newStyleCaseId>" }, { "endpointId": "<accountEndpointId>", "caseId": "<emptyAccountCaseId>" } ] } }

// 切换场景（传 null 取消激活）
{ "tool": "mock_activate_scenario", "arguments": { "scenarioId": "<scenarioId>" } }
{ "tool": "mock_activate_scenario", "arguments": { "scenarioId": null } }
```

## 2. 抓包数据开放

### 2.1 抓包工具

| 工具 | 用途 |
| --- | --- |
| `capture_search` | 按规则筛选抓包流量，返回摘要列表、匹配总数和分页信息 |
| `capture_stats` | 按域名/IP、接口路径、方法、状态码和内容类型聚合统计数量和字节数 |
| `capture_get` | 获取指定记录的完整请求和响应详情，包含 Header、Query、正文、状态、耗时、远端 IP 和插件标注 |
| `capture_export` | 按规则导出，每条记录生成 `request.txt` 和 `response.txt`，返回文件夹、文件路径和 MCP Resource URI |

`capture_search` 默认按抓包序号倒序返回最新 100 条。Agent 可以先调用 `capture_stats` 或 `capture_search` 观察数据，再调用 `capture_get` 查看完整内容，最后调用 `capture_export` 导出指定规则的数据。

### 2.2 筛选规则

所有抓包工具共用一套筛选条件。条件可以直接放在参数顶层，也可以放在 `filter` 对象中；顶层字段优先。

| 字段 | 说明 |
| --- | --- |
| `sequences` | 抓包序号数组，例如 `[271, 272]` |
| `hosts` | 域名或 IP 精确值或通配符，例如 `api.example.com`、`*.example.com`、`192.0.2.10` |
| `hostContains` | 域名/IP 包含的字符串列表 |
| `ips` | 匹配远端 IP 或主机 IP，支持部分 IP |
| `pathPatterns` | 接口路径精确值或通配符，例如 `/v1/items/*` |
| `pathContains` | 接口路径包含的字符串列表 |
| `urlContains` | 完整 URL 包含的字符串列表 |
| `methods` | HTTP 方法列表，例如 `["POST"]` |
| `kinds` | 流量类型：`http`、`https`、`websocket`、`tunnel` |
| `statusCodes`、`statusMin`、`statusMax` | 状态码列表或范围 |
| `startedAfter`、`startedBefore` | 时间范围，支持 ISO8601 字符串或 Unix 时间戳 |
| `contentTypes` | Content-Type 包含的字符串列表 |
| `clientApps` | 客户端应用名称包含的字符串列表 |
| `queryContains` | Query 参数包含的字符串，例如 `itemId=2048` |
| `requestHeaderContains` | 请求 Header 包含的字符串列表 |
| `responseHeaderContains` | 响应 Header 包含的字符串列表 |
| `headerContains` | 同时匹配请求 Header 和响应 Header |
| `keywords`、`matchAllKeywords` | 在 URL、Header、正文、应用、远端 IP 和插件标注中搜索；默认所有关键字都要命中 |
| `requestBodyContains`、`responseBodyContains` | 请求或响应解码后的正文包含字符串 |
| `minDurationMs`、`maxDurationMs` | 请求耗时范围 |
| `minRequestBytes`、`maxRequestBytes` | 请求字节数范围 |
| `minResponseBytes`、`maxResponseBytes` | 响应字节数范围 |
| `onlyErrors`、`onlyFavorites`、`onlyMapped` | 仅错误请求、仅收藏、仅映射/Mock 命中 |
| `includeActive` | 是否包含仍在进行中的请求，默认 `true` |

分页和排序参数：

- `limit`、`offset` 控制分页大小和偏移。
- `order` 支持 `newest` 和 `oldest`，按抓包序号排序。
- `capture_search` 的 `limit` 默认 100，最大 1000；`capture_get` 默认 20，最大 200；`capture_export` 默认 200，最大 1000。

搜索示例：

```json
{
  "hosts": ["api.example.com"],
  "pathPatterns": ["/v1/items/*"],
  "methods": ["POST"],
  "responseHeaderContains": ["application/json"],
  "responseBodyContains": ["\"ok\":true"],
  "order": "newest",
  "limit": 20
}
```

### 2.3 获取完整请求与响应详情

使用 `capture_get` 按序号或规则读取完整数据：

```json
{
  "sequences": [271, 272],
  "includeBodies": true,
  "includeHeaders": true
}
```

返回的每条记录包含：

- 基本信息：`sequence`、`startedAt`、`method`、`url`、`host`、`port`、`path`、`statusCode`、`durationMs`、`requestBytes`、`responseBytes`、`remoteAddress`、`clientApp`、`state`。
- `request`：协议版本、按原始顺序排列的 `headers`、`body`。
- `response`：协议版本、状态码、`headers`、`body`；没有响应时返回 `null`。
- `query`：解码后的 Query 参数数组。
- `mappingKind`、`mappedRuleName`、`note`、`annotations`、`errorMessage`。
- 正文字段包含 `encoding`（`utf8` 或 `base64`）、`text` 或 `base64`、`byteCount`、`capturedBytes`、`isTruncated`、`decoded`。

对于 gzip / deflate 响应，`body` 默认返回解码后的可读内容，并标记 `decoded: true`。设置 `includeRawBody=true` 可同时获取未解码的原始正文。设置 `maxBodyLength` 可限制单个正文的返回大小。

### 2.4 双文件导出与目录结构

`capture_export` 会为每条匹配记录生成两个文件：

- `request.txt`：完整请求起始行、请求 Header 和请求正文。
- `response.txt`：完整响应状态行、响应 Header 和响应正文；没有响应时写入 `HTTP/1.1 0 No Response Captured` 和错误说明。

导出目录遵循以下规则：

1. 每条记录的捕获文件夹使用「序号 + 日期时间」命名，例如 `000271_20261226-091500`。
2. 只导出 1 条时，捕获文件夹直接放在导出根目录下。
3. 导出多条时，自动在导出根目录和目标捕获文件夹之间增加一层接口路径文件夹。路径中的 `/` 会转换为 `_`，例如 `/v1/items` 变为 `v1_items`。
4. 不同接口路径清洗后发生重名时，会自动追加稳定短哈希避免冲突。
5. 如果传入 `groupByPath`，则按显式值执行；省略时在导出多条时自动开启。
6. `capture_export` 的 `outputDirectory` 必须是绝对路径或 `~` 开头。省略时默认写入 `~/Library/Application Support/PacketLens/Exports/export_<时间>`。可传 `folderName` 在根目录下创建批次文件夹。

目录示例：

```text
<exportRoot>/
├── 000271_20261226-091500/
│   ├── request.txt
│   └── response.txt
└── v1_items/
    ├── 000271_20261226-091500/
    │   ├── request.txt
    │   └── response.txt
    └── 000272_20261226-091503/
        ├── request.txt
        └── response.txt
```

多条导出示例：

```json
{
  "hosts": ["api.example.com"],
  "pathPatterns": ["/v1/items/*"],
  "outputDirectory": "/tmp/packetlens-agent",
  "folderName": "items-list",
  "groupByPath": true
}
```

返回值包含 `exportRoot`、`exportRootUri`、`groupByPath`、`matchedCount`、`exportedCount`、`hasMore` 和 `items`。每个 item 包含：

- `sequence`、`startedAt`、`method`、`url`、`host`、`path`、`statusCode`。
- `folder`、`relativeFolder`。
- `requestFile`、`responseFile`。
- `requestUri`、`responseUri`，均为 `file://` URI。
- `requestFileBytes`、`responseFileBytes`。

导出文件是可读的 HTTP 检查快照：正文在可解压时会使用解码后的内容，并添加 `X-PacketLens-Capture-Body-Decoded: true`；同时附加 `X-PacketLens-Capture-Sequence`、`X-PacketLens-Capture-Started-At`、`X-PacketLens-Capture-URL` 等元数据头。二进制正文会保留原始字节。

设置 `includeFileContents=true` 时，导出文件总大小不超过 10 MB 的情况下会同时作为 MCP Embedded Resources 放在工具结果中；超过限制时会跳过内嵌并在结果中给出原因，文件仍可通过路径或 Resource URI 读取。

### 2.5 MCP Resources

每次 `capture_export` 写出的 `request.txt` 和 `response.txt` 都会注册到 MCP Resources，URI 为对应文件的 `file://` 地址。

列举资源：

```json
{
  "jsonrpc": "2.0",
  "id": 10,
  "method": "resources/list",
  "params": {}
}
```

读取资源：

```json
{
  "jsonrpc": "2.0",
  "id": 11,
  "method": "resources/read",
  "params": {
    "uri": "file:///tmp/packetlens-agent/000271_20261226-091500/request.txt"
  }
}
```

文本文件返回 `text`，无法按 UTF-8 解码的文件返回 `blob` Base64。资源注册表位于内存中，随 PacketLens 进程退出清空；磁盘文件本身会保留。

## 3. Mock 数据模型

Mock 配置保存在：

```text
~/Library/Application Support/PacketLens/Mocks/mocks.json
```

主要对象：

- **Mock Endpoint**：匹配一个接口，例如 `api.example.com/v1/items`，支持与 Map Local 相同的通配符、精确匹配、方法和子路径匹配。
- **Response Case**：一份完整响应，包含状态码、响应头、内容类型、正文与可选条件。
- **Parameter Route**：把 Query、Header、JSON 路径或 URL 路径的值映射到 case，例如 `view_style=1` 返回新版数据，`view_style=0` 返回旧版数据。
- **Selection Strategy**：没有参数路由或场景覆盖时的默认选择方式，支持 `fixed`、`cycle`、`random`、`conditional`。
- **Scenario**：组合场景，可同时把多个接口绑定到指定 case，激活后一起生效。

选择优先级从高到低：

1. 当前激活的组合场景绑定。
2. 接口的参数路由。
3. 接口的默认选择策略。

Mock 总开关开启且命中接口时，Mock 响应优先于 Map Local、Map Remote 和上游请求。

## 4. 三种典型 Mock 用法

### 4.1 参数开关控制新旧样式

接口 `items_list` 有两个 case：`new-style` 和 `old-style`。通过 Query 参数 `view_style` 决定返回数据：

- `view_style=1` 返回新版样式。
- `view_style=0` 或其他值返回旧版数据。

智能体工具调用顺序：

1. `mock_set_enabled`，`enabled=true`。
2. `mock_upsert_endpoint`，创建规则：

```json
{
  "name": "items_list",
  "method": "GET",
  "matchPattern": "api.example.com/v1/items",
  "strategy": "fixed"
}
```

3. 调用两次 `mock_upsert_case`，分别创建 `new-style` 和 `old-style` 的完整响应正文。
4. `mock_upsert_parameter_route`：

```json
{
  "endpointId": "<endpoint-id>",
  "source": "query",
  "key": "view_style",
  "routes": {
    "1": "<new-style-case-id>",
    "0": "<old-style-case-id>"
  },
  "fallbackCaseId": "<old-style-case-id>"
}
```

5. `mock_preview_match` 验证：

```json
{
  "method": "GET",
  "url": "https://api.example.com/v1/items?view_style=1"
}
```

`source` 还支持 `header`、`body_json` 和 `path`。`body_json` 的 `key` 支持点路径与数组下标，例如 `feature.enabled`、`items[0].type`。

### 4.2 多 case 固定、循环和随机返回

当服务端有多种结构的数据，每个结构保存为一个 case 后，通过 `mock_set_selection` 配置返回方式：

- 固定某个 case：

```json
{
  "endpointId": "<endpoint-id>",
  "strategy": "fixed",
  "defaultCaseId": "<case-id>"
}
```

- 每次刷新自动切换，按顺序循环：

```json
{
  "endpointId": "<endpoint-id>",
  "strategy": "cycle"
}
```

- 每次随机返回：

```json
{
  "endpointId": "<endpoint-id>",
  "strategy": "random"
}
```

- 按条件匹配：

```json
{
  "endpointId": "<endpoint-id>",
  "strategy": "conditional"
}
```

`conditional` 会依次检查 case 的 `conditions`，全部满足时返回该 case，否则回落到 `defaultCaseId` 或第一个启用的 case。条件支持 `equals`、`not_equals`、`contains`、`exists`、`not_exists`、`regex`。

循环游标在内存中维护，可以用 `mock_reset_cycle` 重置全部接口或指定接口。

### 4.3 组合场景

一个功能需要多个接口同时返回指定数据时，创建场景并绑定每个接口的 case：

```json
{
  "name": "列表空态联调",
  "description": "列表使用新版样式，账户返回空态",
  "activate": true,
  "bindings": [
    {
      "endpointId": "<item_cache-hot-endpoint-id>",
      "caseId": "<new-style-case-id>"
    },
    {
      "endpointId": "<account-endpoint-id>",
      "caseId": "<empty-account-case-id>"
    }
  ]
}
```

`mock_upsert_scenario` 或 `mock_activate_scenario` 激活后，请求命中这些接口时优先使用场景绑定的 case。调用 `mock_activate_scenario` 并传 `null` 会取消激活，各接口恢复自己的参数路由或策略。

## 5. MCP 工具清单

| 工具 | 用途 |
| --- | --- |
| `capture_search` | 按规则搜索抓包摘要、总数和分页 |
| `capture_stats` | 汇总抓包数量、字节数和多个维度分组 |
| `capture_get` | 获取完整请求与响应详情 |
| `capture_export` | 按规则导出 `request.txt` 和 `response.txt`，注册 Resources |
| `mock_status` | 查看总开关、当前场景、接口/case/场景数量 |
| `mock_get_config` | 导出完整 Mock 配置 |
| `mock_set_enabled` | 打开或关闭 Mock 总开关 |
| `mock_upsert_endpoint` | 新建或更新接口规则 |
| `mock_delete_endpoint` | 删除接口规则 |
| `mock_set_endpoint_enabled` | 启用或停用单个接口规则 |
| `mock_set_selection` | 设置固定、循环、随机或条件策略 |
| `mock_upsert_case` | 新建或更新响应 case |
| `mock_delete_case` | 删除响应 case 并清理引用 |
| `mock_upsert_parameter_route` | 新增或更新参数到 case 的路由 |
| `mock_delete_parameter_route` | 删除参数路由 |
| `mock_upsert_scenario` | 新建或更新组合场景 |
| `mock_activate_scenario` | 激活场景或传入 `null` 取消激活 |
| `mock_delete_scenario` | 删除组合场景 |
| `mock_reset_cycle` | 重置循环游标 |
| `mock_preview_match` | 预览命中结果，不消费循环游标 |
| `mock_import_config` | 整体导入 Mock 配置 JSON |

`mock_upsert_case` 的 `body` 可以直接传 JSON 对象或数组，PacketLens 会序列化正文并设置为 `application/json; charset=utf-8`。二进制正文可使用 Base64，并设置 `bodyBase64=true`。

## 6. 响应标记与排错

命中 Mock 的响应会附加以下调试头：

- `X-PacketLens-Mock`：命中的接口规则名称。
- `X-PacketLens-Mock-Case`：命中的 case UUID。
- `X-PacketLens-Mock-Mode`：`scenario`、`parameter`、`fixed`、`cycle`、`random` 或 `conditional`。
- `X-PacketLens-Mock-Scenario`：命中场景时返回场景名称。

流量列表和请求详情会把命中的 Mock 标记为「Mock 响应」，记录名称为 `场景 · 接口 · case` 或 `接口 · case`。

如果智能体配置完成后请求没有命中，可以先调用 `mock_preview_match` 检查：

1. `mockEnabled` 是否为 `true`。
2. 接口 `isEnabled` 是否为 `true`。
3. `method` 与 `matchPattern` 是否匹配。
4. HTTPS 请求是否已开启 MITM 并在客户端信任 PacketLens Root CA。
5. 是否有激活的组合场景覆盖了接口选择。

## 7. 传输与安全

MCP 传输使用 JSON-RPC 2.0 over HTTP `POST /mcp`，支持 `initialize`、`ping`、`tools/list`、`tools/call`、`resources/list` 和 `resources/read`。当前不提供旧的 SSE 长连接模式。

- MCP 服务只绑定 `127.0.0.1`，不暴露到局域网。
- 抓包数据默认按捕获内容返回，不做脱敏；请只在可信本机环境中使用。
- `capture_get` 和 `capture_export` 默认最多返回有限条数，防止一次调用产生过大的响应。
- `capture_export` 允许写入 Agent 指定的绝对目录或 `~` 目录；路径文件夹和批次名称会做文件名清洗，避免路径穿越。
- 导出文件中的请求/响应正文可能包含敏感 Header 和业务数据，请按实际安全要求管理导出目录。
