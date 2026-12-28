<div align="center">

<img src="docs/design/app-icon.png" width="160" alt="iNet icon" />

# iNet

### Native macOS Packet Capture & Network Debugging Proxy

**Built natively with SwiftUI, with a built-in MCP server and plugin system**

**Free & Open Source**

[![Platform](https://img.shields.io/badge/Platform-macOS%2014%2B-000000?logo=apple&logoColor=white)](https://www.apple.com/macos/)
[![Language](https://img.shields.io/badge/Language-Swift%205.10-F05138?logo=swift&logoColor=white)](https://swift.org)
[![UI](https://img.shields.io/badge/UI-SwiftUI%20%2B%20AppKit-2F73BD)](https://developer.apple.com/swiftui/)
[![Version](https://img.shields.io/badge/Version-0.3.53-blue)](https://github.com/android0414/iNet)
[![Free & Open Source](https://img.shields.io/badge/Free%20%26%20Open%20Source-2EA44F?logo=opensourceinitiative&logoColor=white)](./LICENSE)
[![Tests](https://img.shields.io/badge/Tests-125%20passing-brightgreen)](https://github.com/android0414/iNet)

[中文](./README.md) · **English** · [日本語](./README.ja.md) · [한국어](./README.ko.md) · [Deutsch](./README.de.md) · [Français](./README.fr.md)

[User Guide](docs/使用说明.md) · [Specification](docs/说明文档.md) · [Architecture](docs/架构文档.md) · [MCP Guide](docs/mcp-mock.md) · [Plugin SDK](docs/plugin-sdk.md)

</div>

---

## What is iNet

iNet is a **local network debugging proxy for macOS developers**. In one native window you can capture traffic, decrypt HTTPS, inspect requests and responses, map local or remote endpoints, serve mocks, debug with breakpoints, replay/edit requests, and extend everything with plugins. It also ships a **built-in MCP server**, so agents like Claude Code or Codex can read captured traffic and configure or switch mock data.

- 🖥 **Truly native**: SwiftUI + AppKit, no Electron, no third-party runtime dependencies
- 🆓 **Free & open source**: MIT licensed — completely free, no in-app purchases, subscriptions or accounts; full source and installers are public
- 🧭 **Draggable workbench**: three-pane layout plus draggable inspectors, default 21.6% / 25.7% / 52.7%
- 🔒 **HTTPS MITM decryption**: auto-generated Root CA, dynamic per-host certificates, in-app QR code for phone certificate install
- 📱 **Phone capture out of the box**: listens on `0.0.0.0:9090`; plain HTTP capture needs no certificate
- 🧪 **Complete debugging toolchain**: Map Local / Map Remote / network conditions / breakpoints / compose & replay / HAR import & export
- 🤖 **MCP × Mock**: built-in Streamable HTTP MCP server lets agents query captured traffic, export request/response files, and drive parameter switches, per-case selection and combined scenarios
- 🔌 **Two-track plugin system**: built-in Swift plugins + external process plugins (`plugin.json` + stdin/stdout JSON), with one-click example and template install
- 🎨 **Dark / follow-system appearance**: dark by default; refined JSON code view with gutter, folding, search and JSONPath

---

## Preview

| Workbench (Dark) | Workbench (Light) |
| --- | --- |
| ![Dark](docs/design/ui-mockup.png) | ![Light](docs/design/ui-mockup-light.png) |

| Request / Response Inspector | JSON Code View |
| --- | --- |
| ![Detail](docs/design/detail-summary.png) | ![JSON](docs/design/json-body-editor.png) |

| Plugin Center & MCP | MCP Guide | Plugin Extension Guide |
| --- | --- | --- |
| ![Plugins](docs/design/mcp-plugin.png) | ![MCP Guide](docs/design/mcp-guide.png) | ![Plugin Guide](docs/design/plugin-extension-guide.png) |

All 36 screenshots live in [`docs/design/`](docs/design/).

---

## Features

### Proxy & Capture

- Local HTTP/HTTPS proxy; LAN listening `0.0.0.0:9090` by default, switchable to `127.0.0.1` or a custom port (Tools → Change Proxy Port… supports live switching)
- HTTPS MITM: generates PacketLens Root CA on first run, issues per-host certificates dynamically
- Upstream TLS validates against the system trust chain — **certificate verification is never disabled**
- HTTP/1.1 persistent connections with upstream connection reuse
- Streaming body forwarding with `Content-Length` / `Chunked` / `Connection-Close` and bounded preview (512 KB default)
- gzip / deflate decoding for display and plugin input
- CONNECT tunnel passthrough and an SSL-bypass list (wildcards like `*.example.com`)
- WebSocket handshake capture and bidirectional byte relay after 101
- Client app resolution via `lsof`, client address and upstream remote IP recorded
- Multi-dimensional filters: app, domain/IP, path, content type, status code

### Workbench & Inspector

- Draggable three-pane layout: sidebar / flow list + selection summary / detail inspector
- Flows grouped by host; columns: status dot · ID · path · client · method · state · status · time · duration · Request · Response
- Click any column header to sort (newest first by default); the path column shows only the path and adapts width, with horizontal scrolling when narrow
- **Auto-select newest flow**: follows the newest request until you pick one, locks on manual selection, and resumes after clearing, filtering or deletion
- **Multi-select & batch operations**: `⌘` click, `Shift` range, `⌘A` select all, `⌘⌫` delete, `Esc` exit; right-click to export or delete
- Selection summary: method/status/scheme badges, host:port, URL, quick actions, duration/size/client/IP chips and a field grid
- Request inspector: `Header` / `Query` / `Body` / `Form` / `Raw` / `TreeView` / `Summary` / `Comment`
- Response inspector defaults to **Body**, switchable to `Header` / `Raw` / `TreeView` / `Summary`
- Form and multipart bodies rendered with standard boundary formatting; TreeView switches to a key-value table for form types
- **JSON code view**: line numbers, syntax highlighting, fully expanded by default, collapsible, incremental rendering, free cross-line selection with `⌘C`, field/value search with jump, and a live JSONPath bar at the bottom
- Key-value tables and TreeView: right-click to copy key or value; objects/arrays copy the subtree JSON
- Sidebar **Pinned** supports pinned hosts/IPs and pinned URLs; pinned URLs appear as standalone entries with collapsed subpaths
- Sidebar domain/IP filter bar accepts domains, IPv4/IPv6, ports and full URLs
- Compose & Replay window: method + URL, Header/Query/Body/Form/Raw with two-way sync, template menu, `⌘↩` to send

### Mapping, Mock & Breakpoints

- **Map Local**: file / HTTP message / directory / inline body; directory mapping blocks `..`, URL-encoded traversal and symlink escapes
- **Map Remote**: rewrite scheme, host, port, path and query; rewrites Host by default, with an option to keep the original Host header
- **Network conditions**: 100% packet loss, bad/slow/medium networks, 2G/3G/4G/Wi-Fi presets plus custom bandwidth, latency and loss
- **Breakpoints**: Request / Response phases, wildcard matching, editable request or response; `Continue ⌘.` / `Abort ⌘\` / `Execute ⌘↩`
- **HAR import & export**: export all, multi-selected or path-scoped flows; built-in HAR 1.2 importer compatible with iNet and common formats such as Chrome / Safari / Charles; registers the `.har` document type so Finder can open files with iNet

### MCP (Model Context Protocol)

The built-in `MCP Server` plugin exposes Streamable HTTP MCP at `http://127.0.0.1:9100/mcp`:

| Category | Tools |
| --- | --- |
| Capture data (4) | `capture_search`, `capture_stats`, `capture_get`, `capture_export` |
| Mock config (17) | `mock_status`, `mock_get_config`, `mock_set_enabled`, `mock_import_config`, `mock_upsert_endpoint`, `mock_delete_endpoint`, `mock_set_endpoint_enabled`, `mock_set_selection`, `mock_upsert_case`, `mock_delete_case`, `mock_upsert_parameter_route`, `mock_delete_parameter_route`, `mock_upsert_scenario`, `mock_activate_scenario`, `mock_delete_scenario`, `mock_reset_cycle`, `mock_preview_match` |

- Agents can search by rule, read full request/response details, export `request.txt` + `response.txt` grouped as `<sequence>_<date>/<endpoint-path>`, and read them back as MCP Resources
- Three typical mock patterns: **parameter switch between old and new payloads**, **multi-case fixed / cycle / random / conditional**, and **combined scenarios** (multiple endpoints mocked together)
- Bound to `127.0.0.1` only and tied to the plugin lifecycle; override the port with `PACKETLENS_MCP_PORT`

Connect an agent:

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

### Plugin System

| Type | Integration | Best for |
| --- | --- | --- |
| Built-in Swift plugin | Implement `PacketLensPlugin`, register in `BuiltinPluginCatalog` | High performance, core capability access |
| External process plugin | `Plugins/<name>/plugin.json` + executable entrypoint, stdin/stdout JSON | Fast iteration without recompiling |

- Built-in plugins: MCP Server, Performance & State Audit, Sensitive Data Audit, Security Header Audit
- External protocol: `flow.completed` event → `annotations` JSON on stdout; 5 s timeout, 1 MB output cap
- Plugin Center “Add Plugin” supports installing from a folder, installing the `json-audit` example, creating the `my-plugin` template, and opening the plugin directory
- Two dedicated guide windows in Plugin Center — “MCP Usage & Examples” and “Extend Plugins: Built-in & External” — with one-click copy

---

## Install

### Download the DMG (recommended)

1. Download `iNet-0.3.53.dmg` from [`releases/0.3.53/`](releases/0.3.53/) (or use the same installer at the repository root)
2. Open it and drag **iNet.app** into **Applications**
3. If Gatekeeper blocks the first launch: **System Settings → Privacy & Security → Open Anyway**

> Historical installers are archived by version under [`releases/`](releases/), e.g. `releases/0.3.53/iNet-0.3.53.dmg`.

### Build from source

Requires macOS 14+ and Xcode Command Line Tools (Swift 5.10+).

```bash
git clone https://github.com/<your-org>/iNet.git
cd iNet

make build          # debug build
make test           # run all tests (125)
make app            # build dist/iNet.app
make dmg            # build dist/iNet-<version>.dmg
```

---

## Quick Start

1. **Launch**: iNet starts in dark mode, listens on `0.0.0.0:9090` and begins capturing automatically
2. **Capture Mac traffic**: click the network icon in the toolbar to enable the system proxy, or point your client to `127.0.0.1:9090`
3. **Capture HTTPS**: click the shield icon → “Install and Trust Root Certificate”
4. **Capture a phone**: put it on the same Wi-Fi and set the Wi-Fi proxy to the `IP:9090` shown in the status pill; for HTTPS open `http://<IP>:9090/ssl` on the phone to install the certificate
5. **Configure mocks**: Tools → Plugin Center → enable Mock responses, or let an agent configure them over MCP
6. **Extend with plugins**: Plugin Center → Add Plugin → install from folder, create a template, or install the example

---

## Documentation

| Document | Contents |
| --- | --- |
| [User Guide](docs/使用说明.md) | Manual: install, capture, multi-select, HAR, mapping, breakpoints, phone capture, MCP, plugins |
| [Specification](docs/说明文档.md) | Positioning, feature specs, security boundaries, limitations |
| [Architecture](docs/架构文档.md) | Layering, module responsibilities, concurrency, data flows, extension points, release process |
| [Design Notes](docs/design.md) | Per-version implementation scope and changelog |
| [MCP Guide](docs/mcp-mock.md) | Tool list, filter rules and full mock examples |
| [Plugin SDK](docs/plugin-sdk.md) | External plugin protocol API v1, built-in plugin development and examples |
| [Mobile Capture](docs/mobile-capture.md) | LAN capture, iOS / Android certificate setup and troubleshooting |
| [Network Conditions](docs/network-conditions.md) | Throttling presets and custom parameters |
| [Breakpoints](docs/breakpoints.md) | Breakpoint rules, window and actions |
| [UI Screenshots](docs/design/) | 36 offscreen-rendered screenshots |

> Most detailed docs are written in Chinese; this page and the repository metadata are bilingual.

---

## Tech Stack

| Area | Technology |
| --- | --- |
| Language | Swift 5.10 (Swift Package Manager) |
| UI | SwiftUI + AppKit (`NSTextView`, `NSSplitView`, `NSWindow`) |
| Networking | POSIX sockets, SecureTransport, hand-written HTTP/1.1 parser |
| Concurrency | GCD, Swift Concurrency, Combine, Actors |
| MCP | Hand-rolled Streamable HTTP + JSON-RPC 2.0 server (no third-party dependencies) |
| Tests | Swift Testing (125 tests / 20 suites) |

Repository layout:

```text
Sources/
├── PacketLensCore/              # Core library (proxy, TLS, mapping, mock, MCP, export, models)
├── PacketLensBuiltinPlugins/    # Built-in plugins
└── PacketLensApp/               # SwiftUI / AppKit UI and AppModel
Tests/PacketLensCoreTests/       # Unit and integration tests
plugin-examples/json-audit/      # External plugin example
scripts/                         # Packaging, tests, screenshot generation
docs/                            # Docs and screenshots
```

---

## Current Limitations

- macOS 14+ only (arm64)
- Phone LAN capture is IPv4 only; some Android 7+ apps do not trust user CAs
- Undecrypted CONNECT tunnels only record target and byte counts
- WebSocket captures the handshake only; frames are not parsed structurally yet
- HTTP/2 frame-level parsing and scripted response rewriting are not implemented yet
- External plugins run with your user privileges and no sandbox — install only trusted plugins

---

## Contributing

Issues and PRs are welcome!

1. Fork the repo and create a feature branch
2. Run `make test` before submitting (all 125 tests must pass)
3. If you change the UI, run `./scripts/generate-design-shots.sh` to refresh screenshots
4. Open a PR describing the motivation and how it was verified

---

## Author

| Field | Info |
| --- | --- |
| Name | 王文旭 (Wang Wenxu) |
| Nationality | China |
| Email | [wwx2mail@163.com](mailto:wwx2mail@163.com) |
| Repository | [android0414/iNet](https://github.com/android0414/iNet) |

---

## License

This project is **free and open source** under the [MIT License](./LICENSE):

- Copyright (c) 2026 王文旭 (Wang Wenxu)
- Use, modify, distribute and commercial use are permitted with attribution and this notice retained

---

## Acknowledgements

- Icon and branding: iNet
- Thanks to all contributors and users
