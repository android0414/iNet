<div align="center">

<img src="docs/design/app-icon.png" width="160" alt="iNet icon" />

# iNet

### 原生 macOS 抓包与网络调试代理

**原生 SwiftUI 打造，内置 MCP 与插件系统的高效抓包体验**

**免费开源 · Free & Open Source**

> 抓包 / HTTPS 解密 / Mock / 断点 / 限速一应俱全，内置 MCP 让 Claude Code、Codex 等智能体直接读写抓包数据并编排参数开关、多 case 循环与组合场景，插件系统支持内置 Swift 与外置进程两种扩展方式。

[![Platform](https://img.shields.io/badge/Platform-macOS%2014%2B-000000?logo=apple&logoColor=white)](https://www.apple.com/macos/)
[![Language](https://img.shields.io/badge/Language-Swift%205.10-F05138?logo=swift&logoColor=white)](https://swift.org)
[![UI](https://img.shields.io/badge/UI-SwiftUI%20%2B%20AppKit-2F73BD)](https://developer.apple.com/swiftui/)
[![Version](https://img.shields.io/badge/Version-0.3.53-blue)](https://github.com/android0414/iNet)
[![Free & Open Source](https://img.shields.io/badge/Free%20%26%20Open%20Source-2EA44F?logo=opensourceinitiative&logoColor=white)](./LICENSE)
[![Tests](https://img.shields.io/badge/Tests-125%20passing-brightgreen)](https://github.com/android0414/iNet)

**中文** · [English](./README.en.md) · [日本語](./README.ja.md) · [한국어](./README.ko.md) · [Deutsch](./README.de.md) · [Français](./README.fr.md)

[使用说明](docs/使用说明.md) · [说明文档](docs/说明文档.md) · [架构文档](docs/架构文档.md) · [MCP 指南](docs/mcp-mock.md) · [插件 SDK](docs/plugin-sdk.md)

</div>

---

## 什么是 iNet

iNet 是一款面向 macOS 开发者的**本地网络调试代理**。你可以用它在一处完成流量抓取、HTTPS 中间人解密、请求与响应分析、本地/远程映射、Mock 数据、断点调试、重复请求与插件扩展；并且**内置 MCP 服务**，可以让 Claude Code、Codex 等智能体直接读取抓包数据、生成与切换 Mock 数据。

- 🖥 **原生体验**：SwiftUI + AppKit，无 Electron，无第三方运行时依赖
- 🆓 **免费开源**：MIT 许可，完全免费无内购、无订阅、无账号，源码与安装包全部公开
- 🧭 **可拖拽工作台**：三栏 + 可拖拽检查器，默认 21.6% / 25.7% / 52.7% 比例
- 🔒 **HTTPS 中间人解密**：自动生成 Root CA，按域名动态签发站点证书，应用内二维码一键让手机装证书
- 📱 **手机抓包开箱即用**：默认监听 `0.0.0.0:9090`，手机填上 IP 与端口即可抓包；HTTP 免证书
- 🧪 **完整调试工具链**：Map Local / Map Remote / 网络条件限速 / 断点 / 编辑并重复 / HAR 导入导出
- 🤖 **MCP × Mock**：内置 Streamable HTTP MCP 服务，智能体可查询抓包、导出双文件、按参数开关/循环/场景配置 Mock
- 🔌 **双通道插件系统**：内置 Swift 插件 + 外置进程插件（`plugin.json` + stdin/stdout JSON），支持一键安装示例与模板
- 🎨 **黑色风格 / 跟随系统**：默认暗色，可切换；细腻的 JSON 代码视图带行号、折叠、搜索与 JSONPath

---

## 界面预览

| 主工作台（暗色） | 主工作台（浅色） |
| --- | --- |
| ![Dark](docs/design/ui-mockup.png) | ![Light](docs/design/ui-mockup-light.png) |

| 请求 / 响应检查器 | JSON 代码视图 |
| --- | --- |
| ![Detail](docs/design/detail-summary.png) | ![JSON](docs/design/json-body-editor.png) |

| 插件中心与 MCP | MCP 使用指南 | 扩展插件指南 |
| --- | --- | --- |
| ![Plugins](docs/design/mcp-plugin.png) | ![MCP Guide](docs/design/mcp-guide.png) | ![Plugin Guide](docs/design/plugin-extension-guide.png) |

更多界面设计图（共 36 张）见 [`docs/design/`](docs/design/)。

---

## 功能特性

### 代理与采集

- 本地 HTTP/HTTPS 代理，默认局域网监听 `0.0.0.0:9090`，可切换仅本机 `127.0.0.1` 或自定义端口（工具 → 更改代理端口… 支持热切换）
- HTTPS 中间人解密：首次运行生成 PacketLens Root CA，按 CONNECT 主机动态签发站点证书
- 上游 TLS 使用系统信任链校验，**不关闭服务器证书校验**
- HTTP/1.1 持久连接与上游连接复用
- 流式转发正文，支持 `Content-Length` / `Chunked` / `Connection-Close`，有界预览（默认 512 KB）
- gzip / deflate 自动解压用于展示与插件输入
- CONNECT 隧道透传与「SSL 不拦截域名」白名单（支持 `*.example.com`）
- WebSocket 握手捕获与 101 后的双向字节转发
- 通过 `lsof` 识别客户端应用，记录客户端地址与上游远端 IP
- 客户端应用、域名/IP、路径、内容类型、状态码多维筛选

### 工作台与检查器

- 可拖拽三栏布局：侧栏 / 请求列表+选中摘要 / 详情检查器
- 请求列表按域名分组，列顺序：状态点 · ID · 路径 · 客户端 · 方法 · 状态 · 响应 · 时间 · 持续时间 · Request · Response
- 点击任意列头排序，默认最新在前；路径列只显示 path 并自适应宽度，窄栏横向滚动
- **自动选中最新请求**：未手动选中时跟随最新，手动点选锁定，清空/筛选/删除后恢复跟随
- **多选与批量操作**：`⌘` 点击、`Shift` 连选、`⌘A` 全选、`⌘⌫` 删除、`Esc` 退出；右键导出/删除
- 选中请求摘要：方法/状态/协议徽标、主机端口、URL、快捷操作、耗时/大小/客户端/IP 标签与字段网格
- Request 检查器：`Header` / `Query` / `Body` / `Form` / `Raw` / `TreeView` / `Summary` / `Comment`
- Response 检查器默认显示 **Body**，可切换 `Header` / `Raw` / `TreeView` / `Summary`
- 表单与 multipart 正文按标准分界线格式展示；TreeView 对表单类型改为键值表
- **JSON 代码视图**：行号、语法高亮、默认全展开、可折叠、增量渲染、跨行自由选择与 `⌘C` 复制、字段/值搜索与跳转、底部实时 JSONPath 悬停栏
- 键值表与 TreeView 右键「复制 Key / 复制 Value」，对象/数组复制子树 JSON
- 侧栏「固定」支持固定域名/IP 与固定 URL：固定 URL 作为独立条目，子路径默认折叠
- 侧栏底部域名/IP 筛选框，支持域名、IPv4/IPv6、端口与完整 URL
- 编辑并重复（撰写）窗口：方法与 URL、Header/Query/Body/Form/Raw、双向同步、模板菜单、`⌘↩` 发送

### 映射、Mock 与断点

- **Map Local**：文件 / HTTP 消息 / 目录 / 内联内容；目录映射拒绝 `..`、URL 编码穿越与符号链接逃逸
- **Map Remote**：改写协议、主机、端口、路径与查询参数；默认改写 Host，可保留原始 Host Header
- **网络条件**：100% 丢包、糟糕/慢速/中型网络、2G/3G/4G/Wi-Fi 预设与自定义带宽、延迟、丢包率
- **断点**：Request / Response 阶段、通配符匹配、可编辑请求或响应，`Continue ⌘.` / `Abort ⌘\` / `Execute ⌘↩`
- **HAR 导入导出**：支持全部/多选/路径范围导出；内置 HAR 1.2 解析器兼容 iNet 与 Chrome / Safari / Charles 等常见格式；注册 `.har` 文档类型，Finder 双击或「打开方式」直接打开

### MCP（Model Context Protocol）

内置 `MCP Server` 插件在 `http://127.0.0.1:9100/mcp` 提供 Streamable HTTP MCP 服务：

| 类别 | 工具 |
| --- | --- |
| 抓包数据（4） | `capture_search`、`capture_stats`、`capture_get`、`capture_export` |
| Mock 配置（17） | `mock_status`、`mock_get_config`、`mock_set_enabled`、`mock_import_config`、`mock_upsert_endpoint`、`mock_delete_endpoint`、`mock_set_endpoint_enabled`、`mock_set_selection`、`mock_upsert_case`、`mock_delete_case`、`mock_upsert_parameter_route`、`mock_delete_parameter_route`、`mock_upsert_scenario`、`mock_activate_scenario`、`mock_delete_scenario`、`mock_reset_cycle`、`mock_preview_match` |

- 智能体可按规则搜索、读取完整请求响应、把 `request.txt` + `response.txt` 双文件按「序号_日期 / 接口路径」导出，并作为 MCP Resources 读取
- Mock 支持三种典型用法：**参数开关切换新旧数据**、**多 case 固定/循环/随机/条件**、**组合场景**（多个接口一起 Mock）
- 仅监听 `127.0.0.1`，随插件启停；端口可用 `PACKETLENS_MCP_PORT` 覆盖

接入示例：

```bash
# Claude Code
claude mcp add --transport http inet http://127.0.0.1:9100/mcp
```

```json
{
  "mcpServers": {
    "inet": { "type": "http", "url": "http://127.0.0.1:9100/mcp" }
  }
}
```

### 插件系统

| 类型 | 接入方式 | 适用 |
| --- | --- | --- |
| 内置 Swift 插件 | 实现 `PacketLensPlugin`，注册到 `BuiltinPluginCatalog` | 高性能、需访问核心能力 |
| 外置进程插件 | `Plugins/<name>/plugin.json` + 可执行入口，stdin/stdout JSON | 快速迭代，无需重新编译 |

- 当前内置插件：MCP Server、性能与状态检查、敏感信息检测、安全响应头审计
- 外置协议：`flow.completed` 事件 → stdout 返回 `annotations`；超时 5 秒、输出上限 1 MB
- 插件中心「添加插件」支持：从文件夹安装、安装示例 `json-audit`、新建插件模板 `my-plugin`、打开插件目录
- 插件中心内提供「MCP 使用说明与示例」与「扩展插件：内置与外置」两个独立指南窗口，可一键复制示例

---

## 安装

### 下载 DMG（推荐）

1. 从 [`releases/0.3.53/`](releases/0.3.53/) 下载 `iNet-0.3.53.dmg`（或使用仓库根目录的同一安装包）
2. 双击打开，把 **iNet.app** 拖入 **Applications**
3. 首次运行若被 Gatekeeper 拦截：**系统设置 → 隐私与安全性 → 仍要打开**

> 历史版本安装包按版本号归档在 [`releases/`](releases/) 目录，例如 `releases/0.3.53/iNet-0.3.53.dmg`。

### 从源码构建

需要 macOS 14+ 与 Xcode Command Line Tools（Swift 5.10+）。

```bash
git clone https://github.com/<your-org>/iNet.git
cd iNet

make build          # 调试构建
make test           # 运行全部测试（125 项）
make app            # 生成 dist/iNet.app
make dmg            # 生成 dist/iNet-<版本>.dmg
```

---

## 快速开始

1. **启动**：打开 iNet，默认暗色主题、自动开启局域网监听（`0.0.0.0:9090`）并开始抓包
2. **抓 Mac 流量**：点击工具栏网络图标启用系统代理（或把客户端代理指向 `127.0.0.1:9090`）
3. **抓 HTTPS**：点击工具栏盾牌 → 「安装并信任根证书」
4. **抓手机**：手机与 Mac 同 Wi-Fi，Wi-Fi 代理填写状态胶囊显示的 `IP:9090`；需要 HTTPS 时手机访问 `http://<IP>:9090/ssl` 扫码/下载证书
5. **配置 Mock**：工具 → 插件中心 → 启用 Mock 响应，或直接用 MCP 让智能体配置
6. **扩展插件**：插件中心 → 添加插件 → 从文件夹安装 / 新建模板 / 安装示例

---

## 文档

| 文档 | 内容 |
| --- | --- |
| [使用说明](docs/使用说明.md) | 操作手册：安装、抓包、多选、HAR、映射、断点、手机抓包、MCP、插件 |
| [说明文档](docs/说明文档.md) | 产品定位、功能规格、安全边界、已知限制 |
| [架构文档](docs/架构文档.md) | 分层架构、模块职责、并发模型、数据流、扩展机制、构建发布 |
| [设计方案](docs/design.md) | 逐版本实现范围与变更记录 |
| [MCP 指南](docs/mcp-mock.md) | MCP 工具清单、筛选规则与完整 Mock 示例 |
| [插件 SDK](docs/plugin-sdk.md) | 外置插件协议 API v1、内置插件开发与示例 |
| [手机抓包](docs/mobile-capture.md) | 局域网抓包、iOS / Android 证书安装与排错 |
| [网络条件](docs/network-conditions.md) | 限速预设与自定义参数 |
| [断点调试](docs/breakpoints.md) | 断点规则、窗口与动作说明 |
| [界面设计图](docs/design/) | 36 张离屏渲染的界面截图 |

---

## 技术栈

| 部分 | 技术 |
| --- | --- |
| 语言 | Swift 5.10（Swift Package Manager） |
| 界面 | SwiftUI + AppKit（`NSTextView`、`NSSplitView`、`NSWindow`） |
| 网络 | POSIX Socket、SecureTransport、原生 HTTP/1.1 解析 |
| 并发 | GCD、Swift Concurrency、Combine、Actor |
| MCP | 自研 Streamable HTTP + JSON-RPC 2.0 服务端（无第三方依赖） |
| 测试 | Swift Testing（125 项 / 20 个套件） |

仓库结构：

```text
Sources/
├── PacketLensCore/              # 核心库（代理、TLS、映射、Mock、MCP、导出、模型）
├── PacketLensBuiltinPlugins/    # 内置插件
└── PacketLensApp/               # SwiftUI / AppKit 界面与 AppModel
Tests/PacketLensCoreTests/       # 单元与集成测试
plugin-examples/json-audit/      # 外置插件示例
scripts/                         # 打包、测试、设计图生成
docs/                            # 文档与设计图
```

---

## 当前边界

- 仅支持 macOS 14+（arm64）
- 手机局域网监听仅 IPv4；Android 7+ 部分 App 默认不信任用户 CA
- 未解密的 CONNECT 隧道只记录目标与字节数
- WebSocket 只捕获握手，暂未结构化解析数据帧
- 暂不支持 HTTP/2 帧级解析与脚本化改写响应
- 外置插件以当前用户权限运行，无沙箱，请只安装可信插件

---

## 参与贡献

欢迎 Issue 与 PR！

1. Fork 本仓库并创建功能分支
2. 提交前运行 `make test`（125 项测试需全部通过）
3. 如修改界面，请运行 `./scripts/generate-design-shots.sh` 更新设计图
4. 提交 PR 并描述改动动机与验证方式

---

## 作者

| 项目 | 信息 |
| --- | --- |
| 姓名 | 王文旭（Wang Wenxu） |
| 国籍 | 中国 |
| 邮箱 | [wwx2mail@163.com](mailto:wwx2mail@163.com) |
| 仓库 | [android0414/iNet](https://github.com/android0414/iNet) |

---

## License

本项目基于 [MIT License](./LICENSE) **免费开源**：

- Copyright (c) 2026 王文旭 (Wang Wenxu)
- 保留署名与许可声明即可自由使用、修改、分发与商用

---

## 致谢

- 图标与品牌：iNet
- 感谢所有贡献者与使用者
