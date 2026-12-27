# PacketLens 插件开发规范（API v1）

## 1. 插件类型

PacketLens 提供两种扩展方式：

1. **内置 Swift 插件**：随应用一起编译，实现 `PacketLensPlugin` 协议，适合高性能、需要访问核心能力的官方能力。
2. **外置进程插件**：放在插件目录中的独立目录，包含 `plugin.json` 和可执行入口。主程序通过 stdin/stdout JSON 协议调用，单个插件超时或崩溃不会阻塞或终止主程序。

API v1 是只读分析接口：插件接收“已完成流量”的快照并返回标注（Annotation）。请求改写、Mock 响应和断点控制将在 API v2 中通过新的生命周期事件提供。活跃连接和等待响应的中间状态不会触发插件，只有连接结束或响应完整接收后才调用 `flow.completed`。

## 2. 插件目录

应用默认扫描：

```text
~/Library/Application Support/PacketLens/Plugins/
```

开发时可以通过环境变量追加优先扫描目录：

```bash
PACKETLENS_PLUGIN_DIR=/path/to/my-plugins ./.build/debug/PacketLens
```

每个插件占一个子目录：

```text
Plugins/
└── json-audit/
    ├── plugin.json       # 必需：清单
    ├── run.sh            # 必需：可执行入口
    └── main.js           # 插件自己的实现文件
```

要求：

- 入口路径必须是插件目录内的相对路径，不能使用绝对路径或 `..` 跳出目录。
- 入口文件必须具有可执行权限：`chmod +x run.sh`。
- `identifier` 全局唯一；与内置插件或其他外置插件冲突时会出现在插件中心的“加载问题”中。

### 2.1 在应用内安装插件

打开「工具 → 插件中心」，在「已安装插件」右侧的「添加插件」菜单中可以直接：

| 入口 | 作用 |
| --- | --- |
| 从文件夹安装插件… | 选择一个插件目录，校验 ' + bt + 'plugin.json' + bt + ' 与可执行入口后复制到插件目录并自动重新加载 |
| 安装示例插件 json-audit | 把随应用打包的 ' + bt + 'plugin-examples/json-audit' + bt + ' 复制到插件目录，安装后即可启用 |
| 新建插件模板（my-plugin） | 在插件目录生成 ' + bt + 'my-plugin/plugin.json' + bt + ' 与可执行的 ' + bt + 'run.sh' + bt + ' 骨架 |
| 打开插件目录 | 在 Finder 中打开 ' + bt + '~/Library/Application Support/PacketLens/Plugins' + bt + ' |

也可以手动把插件目录拖入该文件夹，再点击插件中心右下角的「重新加载」。

## 3. plugin.json

```json
{
  "apiVersion": 1,
  "identifier": "com.example.my-plugin",
  "name": "我的请求检查器",
  "version": "1.0.0",
  "description": "检查响应 JSON 并给出提示。",
  "author": "Your Name",
  "entrypoint": "run.sh",
  "events": ["flow.completed"],
  "capabilities": ["analysis"]
}
```

| 字段 | 类型 | 必需 | 说明 |
| --- | --- | --- | --- |
| `apiVersion` | 整数 | 是 | 当前只能为 `1` |
| `identifier` | 字符串 | 是 | 反向域名风格的唯一标识 |
| `name` | 字符串 | 是 | 插件中心展示名称 |
| `version` | 字符串 | 是 | 插件版本 |
| `description` | 字符串 | 是 | 能力说明 |
| `author` | 字符串 | 否 | 作者或团队 |
| `entrypoint` | 字符串 | 是 | 插件目录内的可执行文件路径 |
| `events` | 字符串数组 | 否 | 当前支持 `flow.completed` |
| `capabilities` | 字符串数组 | 否 | 插件能力声明，例如 `mcp`、`mock`、`analysis`，用于插件中心识别与展示 |

## 3.1 MCP 能力插件

当前内置插件 `MCP Server`（`com.packetlens.mcp-mock`）声明 `capabilities: ["mcp", "capture", "mock"]`，通过 `127.0.0.1:9100/mcp` 提供 Streamable HTTP MCP 服务。它不属于 `flow.completed` 分析事件，而是由 PacketLens 应用生命周期管理：插件启用时启动，插件停用或应用退出时关闭。

MCP 工具和示例见 `docs/mcp-mock.md`。后续 API v2 计划允许外置插件声明 `mcp` 能力并注册常驻 MCP 工具，由插件中心统一启停与展示。

## 4. 执行模型

当一条 HTTP 请求或 CONNECT 隧道完成、插件已启用时，PacketLens 会为外置插件启动一个独立进程：

- 工作目录：该插件的目录。
- 环境变量：
  - `PACKETLENS_PLUGIN_API=1`
  - `PACKETLENS_PLUGIN_ID=<identifier>`
- stdin：写入一次完整 JSON 请求后关闭。
- stdout：入口必须只输出一个 JSON 响应对象；不要输出日志。
- stderr：用于错误信息，最多保留 16 KB。
- 超时：默认 5 秒，超时后发送终止信号。
- 输出大小：最大 1 MB。
- 非零退出码、超时、空输出或无效 JSON 会显示为一条“插件执行失败”标注，不会影响抓包主流程。

当前实现对每条流量按插件顺序依次执行。未来会在 API v2 中为外置插件增加常驻进程模式，以降低频繁启动进程的开销。

## 5. 输入事件 JSON

PacketLens 通过 stdin 发送：

```json
{
  "apiVersion": 1,
  "pluginID": "com.example.my-plugin",
  "event": "flow.completed",
  "flow": {
    "id": "D4F1FCB0-7E9B-4AD9-A56E-6D3929C46111",
    "method": "GET",
    "url": "https://api.example.com/v1/items?limit=20&token=demo",
    "scheme": "https",
    "host": "api.example.com",
    "path": "/v1/items?limit=20&token=demo",
    "statusCode": 200,
    "durationMs": 42.5,
    "kind": "https",
    "state": "completed",
    "errorMessage": null,
    "clientAppName": "Google Chrome Helper",
    "clientPID": 4321,
    "remoteAddress": "203.0.113.20",
    "contentType": "application/json; charset=utf-8",
    "contentCategory": "json",
    "mappedRuleName": null,
    "mappedRuleKind": null,
    "queryParameters": {
      "limit": "20",
      "token": "demo"
    },
    "requestHeaders": {
      "Host": "api.example.com",
      "Accept": "application/json"
    },
    "responseHeaders": {
      "Content-Type": "application/json"
    },
    "requestBodyText": null,
    "responseBodyText": "{\"items\":[]}",
    "requestBodyBase64": null,
    "responseBodyBase64": null,
    "requestBodyByteCount": 0,
    "responseBodyByteCount": 12,
    "requestBodyTruncated": false,
    "responseBodyTruncated": false
  }
}
```

字段说明：

| 字段 | 说明 |
| --- | --- |
| `flow.kind` | `http`、`https`、`websocket` 或 `tunnel`。`https` 为已解密的 HTTPS 明文请求，`tunnel` 表示未解密的 CONNECT 隧道 |
| `flow.scheme` / `flow.state` | 协议方案与最终状态；插件只接收终态记录（`completed` / `failed`） |
| `flow.statusCode` | 可能为 `null`（连接失败或异常请求） |
| `flow.clientAppName` / `clientPID` | 发起请求的本地应用名称与进程 ID，可能为 `null` |
| `flow.remoteAddress` | 上游服务器 IP 地址，可能为 `null` |
| `flow.contentType` / `contentCategory` | 主内容类型与归类（json、form、xml、javascript、css、graphql、document、media、other） |
| `flow.mappedRuleName` | 命中的映射规则名称，未命中时为 `null` |
| `flow.mappedRuleKind` | `map_local`、`map_remote` 或 `null`，用于区分本地映射与远程映射 |
| `flow.queryParameters` | 从 URL 查询串解析出的键值对象 |
| `flow.requestHeaders` / `responseHeaders` | 小写或原始大小写均可，重复 Header 以 `, ` 合并 |
| `requestBodyText` / `responseBodyText` | 已对 gzip/deflate 解压；可解码为 UTF-8 时提供文本，否则为 `null` |
| `requestBodyBase64` / `responseBodyBase64` | 非 UTF-8 或二进制正文提供 Base64，否则为 `null` |
| `*BodyByteCount` | 原始正文大小，不受预览截断影响 |
| `*BodyTruncated` | 正文是否因 `captureBodyLimit` 被截断 |

注意：已解密的 HTTPS 流量与明文 HTTP 使用同一输入结构。未解密的 CONNECT 隧道不会包含响应头或明文正文。WebSocket 当前只提供握手阶段的请求/响应头，后续数据帧尚未解析成结构化字段。

命中映射时，`flow.url` 仍然表示客户端请求的原始 URL。Map Local 的 `flow.remoteAddress` 为 `null`，Map Remote 的 `flow.remoteAddress` 表示实际连接到的上游 IP。插件可以通过 `mappedRuleName` 与 `mappedRuleKind` 判断当前流量是否经过映射，以及命中的规则类型。

## 6. 输出响应 JSON

stdout 必须输出：

```json
{
  "annotations": [
    {
      "title": "响应包含空数组",
      "detail": "items 字段存在但没有任何元素。",
      "severity": "info",
      "category": "json"
    }
  ]
}
```

| 字段 | 必需 | 说明 |
| --- | --- | --- |
| `annotations` | 是 | 标注数组，可以为空数组 |
| `title` | 是 | 简短标题，显示在列表和插件页签 |
| `detail` | 是 | 详细说明，建议控制在 2 KB 内 |
| `severity` | 否 | `info`、`success`、`warning`、`error`，默认 `info` |
| `category` | 否 | 分类标签，默认 `plugin` |

Plugin ID 和插件名称由 PacketLens 自动附加，不需要插件重复返回。

## 7. 最小示例

完整示例见 `plugin-examples/json-audit/`（使用 macOS 自带的 JXA 解析 JSON，无第三方依赖）。

最小 shell 插件入口：

```bash
#!/bin/sh
set -eu

# 读取并丢弃输入，然后返回固定标注。
cat >/dev/null
printf '%s' '{"annotations":[{"title":"已检查","detail":"示例插件运行成功","severity":"info","category":"demo"}]}'
```

手动试运行：

```bash
printf '%s' '{"apiVersion":1,"event":"flow.completed","flow":{"method":"GET","statusCode":200}}' \
  | plugin-examples/json-audit/run.sh
```

## 8. 内置 Swift 插件

内置插件位于 `Sources/PacketLensBuiltinPlugins`，遵循：

```swift
import PacketLensCore

public struct MyPlugin: PacketLensPlugin {
    public let manifest = PluginManifest(
        identifier: "builtin.my-plugin",
        name: "我的内置插件",
        version: "0.1.0",
        description: "检查特定响应头。",
        author: "PacketLens",
        entrypoint: "builtin",
        events: ["flow.completed"]
    )

    public init() {}

    public func analyze(flow: CaptureFlow) async -> [PluginAnnotation] {
        guard flow.response?.headers.containsHeader(named: "X-Custom") == true else {
            return []
        }
        return [
            PluginAnnotation(
                pluginID: manifest.identifier,
                pluginName: manifest.name,
                title: "检测到自定义响应头",
                detail: "X-Custom 已返回。",
                severity: .info,
                category: "custom"
            )
        ]
    }
}
```

然后在 `BuiltinPluginCatalog.makePlugins()` 中将其加入数组即可。

## 8.1 扩展示例

### 示例 A：空响应或错误状态巡检（外置 shell 插件）

目录 ' + bt + 'Plugins/response-guard/' + bt + '：

' + bt + 'plugin.json' + bt + '：

`json
{
  "apiVersion": 1,
  "identifier": "com.example.response-guard",
  "name": "响应巡检",
  "version": "1.0.0",
  "description": "标记 4xx/5xx 与空响应正文。",
  "entrypoint": "run.sh",
  "events": ["flow.completed"],
  "capabilities": ["analysis"]
}
`

' + bt + 'run.sh' + bt + '（使用系统自带的 Python 3 解析 stdin）：

`zsh
#!/bin/zsh
set -euo pipefail

exec /usr/bin/python3 - <<'PY'
import json, sys

event = json.load(sys.stdin)
flow = event.get("flow", {})
status = flow.get("statusCode")
body = flow.get("responseBodyText") or ""
notes = []

if isinstance(status, int) and status >= 400:
    notes.append({
        "title": f"响应状态 {status}",
        "detail": f"{flow.get('method', 'GET')} {flow.get('host', '')}{flow.get('path', '')}",
        "severity": "warning",
        "category": "status",
    })
if status and not body.strip():
    notes.append({
        "title": "响应正文为空",
        "detail": "状态码存在但 responseBodyText 为空字符串。",
        "severity": "info",
        "category": "body",
    })

print(json.dumps({"annotations": notes}, ensure_ascii=False))
PY
`

安装方式：插件中心「添加插件 → 从文件夹安装插件…」选择 ' + bt + 'response-guard' + bt + ' 目录，或复制到插件目录后点「重新加载」。

### 示例 B：按耗时标记慢请求（外置 Node 插件）

目录 ' + bt + 'Plugins/slow-endpoint/' + bt + '，' + bt + 'run.sh' + bt + ' 调用 ' + bt + 'node' + bt + '：

`zsh
#!/bin/zsh
set -euo pipefail
exec node "$(dirname "$0")/main.js"
`

' + bt + 'main.js' + bt + '：

`javascript
let input = '';
process.stdin.on('data', chunk => input += chunk);
process.stdin.on('end', () => {
  const event = JSON.parse(input);
  const flow = event.flow || {};
  const annotations = [];
  if ((flow.durationMs || 0) > 1000) {
    annotations.push({
      title: '慢请求',
      detail: flow.method + ' ' + flow.host + flow.path + ' 耗时 ' + Math.round(flow.durationMs) + 'ms',
      severity: 'warning',
      category: 'performance'
    });
  }
  process.stdout.write(JSON.stringify({ annotations }));
});
`

### 示例 C：内置 Swift 插件

见第 8 节。另可参考内置实现：' + bt + 'MCPMockPlugin' + bt + '（常驻 MCP 服务，不属于 ' + bt + 'flow.completed' + bt + ' 分析事件）、' + bt + 'PerformanceAuditPlugin' + bt + '、' + bt + 'SensitiveDataAuditPlugin' + bt + '、' + bt + 'SecurityHeaderAuditPlugin' + bt + '。内置插件在 ' + bt + 'BuiltinPluginCatalog.makePlugins()' + bt + ' 注册后随应用一起编译。

## 9. 调试与排错

- **插件没有出现在插件中心**：确认 `plugin.json` 格式正确、版本号为 1、`entrypoint` 在插件目录内且拥有可执行权限。
- **提示“插件执行失败”**：手动用示例输入执行入口，检查退出码和 stderr；确认 stdout 只包含一个 JSON 对象。
- **插件未被调用**：确认插件开关已开启、事件为 `flow.completed`，并触发了一条已完成请求。
- **修改后未生效**：在插件中心点击“重新加载”，或重启应用。

## 10. 安全说明

当前外置插件以当前用户权限运行，尚未启用 macOS 沙箱或权限声明。子进程隔离与超时只能防止插件直接拖垮主进程，不能限制恶意插件访问文件或网络。请只安装可信插件，并避免在插件中记录认证头、Cookie 或请求正文。

## 11. API 演进计划

API v2 计划增加：

- `request.willSend`：查看并修改即将发往上游的请求，可返回 `continue`、`mutate`、`mock`、`drop`。
- `response.received`：查看并修改即将返回客户端的响应。
- 常驻进程通道：一次握手后使用 JSON Lines 持续通信。
- 插件权限清单：`read_flows`、`rewrite_requests`、`filesystem_export` 等，由用户安装时确认。
