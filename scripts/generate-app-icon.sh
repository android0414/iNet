#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h:h}"
cd "$ROOT"

MASTER_1024="$(mktemp -t packetlens-icon).png"
ICONSET="$(mktemp -d -t packetlens-icon).iconset"
trap 'rm -f "$MASTER_1024"; rm -rf "$ICONSET"' EXIT

swift scripts/generate-app-icon.swift "$MASTER_1024" >/dev/null

mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$MASTER_1024" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z "$double" "$double" "$MASTER_1024" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done

cp "$MASTER_1024" Resources/AppIcon.png
iconutil -c icns "$ICONSET" -o Resources/AppIcon.icns
echo "已生成 Resources/AppIcon.icns 与 Resources/AppIcon.png"
