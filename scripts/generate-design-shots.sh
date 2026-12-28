#!/bin/zsh
set -euo pipefail

# 统一重新生成 docs/design/ 下的全部界面设计图（离屏 SwiftUI 渲染）。
# 用法：./scripts/generate-design-shots.sh [--only name1,name2]
# 依赖：先执行 swift build（使用 .build/debug/PacketLens）。

ROOT="${0:A:h:h}"
cd "$ROOT"

BIN="$ROOT/.build/debug/PacketLens"
if [[ ! -x "$BIN" ]]; then
    echo "未找到 $BIN，请先执行 swift build" >&2
    exit 1
fi

OUT_DIR="$ROOT/docs/design"
mkdir -p "$OUT_DIR"

ONLY_LIST=""
if [[ "${1:-}" == "--only" && -n "${2:-}" ]]; then
    ONLY_LIST="${2//,/ }"
fi

want() {
    [[ -z "$ONLY_LIST" ]] && return 0
    for name in ${=ONLY_LIST}; do
        [[ "$name" == "$1" ]] && return 0
    done
    return 1
}

shot() {
    local name="$1"; shift
    if ! want "$name"; then return 0; fi
    local out="$OUT_DIR/$name.png"
    env PACKETLENS_DEMO_DATA=1 PACKETLENS_OFFSCREEN_SNAPSHOT_PATH="$out" "$@" "$BIN"
    echo "  ✓ $name.png"
}

echo "正在生成界面设计图 → $OUT_DIR"

# 工作台整窗（带标题栏、图注）
shot ui-mockup PACKETLENS_SNAPSHOT_CHROME=1
shot ui-mockup-light PACKETLENS_SNAPSHOT_CHROME=1 PACKETLENS_SNAPSHOT_LIGHT=1
shot traffic-multiselect PACKETLENS_SNAPSHOT_CHROME=1 PACKETLENS_SNAPSHOT_MULTISELECT=1

# 中间栏 / 侧栏 / 详情
shot traffic-summary-split PACKETLENS_SNAPSHOT_SCOPE=traffic
shot detail-summary PACKETLENS_SNAPSHOT_SCOPE=detail PACKETLENS_SNAPSHOT_FLOW_SEQUENCE=230 PACKETLENS_SNAPSHOT_DETAIL=1
shot sidebar-pinned PACKETLENS_SNAPSHOT_SCOPE=sidebar
shot sidebar-domain-tree PACKETLENS_SNAPSHOT_SCOPE=sidebar PACKETLENS_SNAPSHOT_EXPAND_DOMAINS=1
shot sidebar-domain-filter PACKETLENS_SNAPSHOT_SCOPE=sidebar PACKETLENS_SNAPSHOT_DOMAIN_FILTER=video

# Request / Response 检查器
shot inspector-treeview PACKETLENS_SNAPSHOT_SCOPE=detail PACKETLENS_SNAPSHOT_FLOW_SEQUENCE=230 PACKETLENS_SNAPSHOT_RESPONSE_TAB=tree
shot inspector-treeview-filter PACKETLENS_SNAPSHOT_SCOPE=detail PACKETLENS_SNAPSHOT_FLOW_SEQUENCE=230 PACKETLENS_SNAPSHOT_RESPONSE_TAB=tree PACKETLENS_SNAPSHOT_BODY_FILTER=title
shot json-body-editor PACKETLENS_SNAPSHOT_SCOPE=detail PACKETLENS_SNAPSHOT_FLOW_SEQUENCE=230 PACKETLENS_SNAPSHOT_RESPONSE_TAB=body PACKETLENS_SNAPSHOT_BODY_FILTER=抓包
shot request-body-format-filter PACKETLENS_SNAPSHOT_SCOPE=detail PACKETLENS_SNAPSHOT_FLOW_SEQUENCE=230 PACKETLENS_SNAPSHOT_REQUEST_TAB=body
shot request-body-treeview PACKETLENS_SNAPSHOT_SCOPE=detail PACKETLENS_SNAPSHOT_FLOW_SEQUENCE=225 PACKETLENS_SNAPSHOT_REQUEST_TAB=tree

# 插件中心与指南窗口
shot mcp-plugin PACKETLENS_SNAPSHOT_SCOPE=plugins PACKETLENS_SNAPSHOT_HEIGHT=1200
shot mcp-guide PACKETLENS_SNAPSHOT_SCOPE=mcpGuide
shot plugin-extension-guide PACKETLENS_SNAPSHOT_SCOPE=pluginExtensionGuide
shot proxy-port PACKETLENS_SNAPSHOT_SCOPE=proxyPort

# 设置 / 证书
shot settings-appearance PACKETLENS_SNAPSHOT_SCOPE=settings
shot settings-lan PACKETLENS_SNAPSHOT_SCOPE=settings
shot certificate-portal PACKETLENS_SNAPSHOT_SCOPE=certificate

# 映射 / 网络条件
shot map-local PACKETLENS_SNAPSHOT_SCOPE=mapLocal
shot map-local-editor PACKETLENS_SNAPSHOT_SCOPE=mapLocalEditor
shot map-local-editor-inline PACKETLENS_SNAPSHOT_SCOPE=mapLocalEditorInline
shot map-remote PACKETLENS_SNAPSHOT_SCOPE=mapRemote
shot map-remote-editor PACKETLENS_SNAPSHOT_SCOPE=mapRemoteEditor
shot network-conditions PACKETLENS_SNAPSHOT_SCOPE=networkConditions
shot network-condition-editor PACKETLENS_SNAPSHOT_SCOPE=networkConditionEditor
shot network-condition-custom PACKETLENS_SNAPSHOT_SCOPE=networkConditionEditor PACKETLENS_SNAPSHOT_NETWORK_CUSTOM=1

# 撰写与断点
shot replay-editor PACKETLENS_SNAPSHOT_SCOPE=replayEditor
shot replay-editor-response PACKETLENS_SNAPSHOT_SCOPE=replayEditor PACKETLENS_SNAPSHOT_REPLAY_RESPONSE=1
shot replay-editor-body PACKETLENS_SNAPSHOT_SCOPE=replayEditor PACKETLENS_SNAPSHOT_REPLAY_TAB=body
shot replay-editor-raw PACKETLENS_SNAPSHOT_SCOPE=replayEditor PACKETLENS_SNAPSHOT_REPLAY_TAB=raw
shot breakpoint-manager PACKETLENS_SNAPSHOT_SCOPE=breakpointManager
shot breakpoint-editor PACKETLENS_SNAPSHOT_SCOPE=breakpointEditor
shot breakpoint-window-request PACKETLENS_SNAPSHOT_SCOPE=breakpointWindowRequest
shot breakpoint-window-response PACKETLENS_SNAPSHOT_SCOPE=breakpointWindowResponse

echo "完成。"
