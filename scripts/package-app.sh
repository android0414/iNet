#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h:h}"
cd "$ROOT"

CONFIGURATION="${CONFIGURATION:-release}"
swift build -c "$CONFIGURATION" --product PacketLens

BIN_DIR="$(swift build -c "$CONFIGURATION" --show-bin-path)"
BIN="$BIN_DIR/PacketLens"

if [[ ! -x "$BIN" ]]; then
    echo "error: 找不到可执行文件 $BIN" >&2
    exit 1
fi

APP="${OUTPUT_APP:-$ROOT/dist/iNet.app}"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BIN" "$APP/Contents/MacOS/iNet"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
if [[ -f "$ROOT/Resources/AppIcon.icns" ]]; then
    cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi

if [[ -d "$ROOT/plugin-examples" ]]; then
    cp -R "$ROOT/plugin-examples" "$APP/Contents/Resources/plugin-examples"
fi

if [[ -f "$ROOT/LICENSE" ]]; then
    cp "$ROOT/LICENSE" "$APP/Contents/Resources/LICENSE"
fi

if [[ -d "$ROOT/docs" ]]; then
    mkdir -p "$APP/Contents/Resources/docs"
    for doc in mcp-mock.md plugin-sdk.md 使用说明.md 说明文档.md 架构文档.md; do
        if [[ -f "$ROOT/docs/$doc" ]]; then
            cp "$ROOT/docs/$doc" "$APP/Contents/Resources/docs/$doc"
        fi
    done
fi

codesign --force --deep --sign - "$APP"

echo "已生成: $APP"
echo "运行方式: open \"$APP\""
