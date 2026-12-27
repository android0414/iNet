#!/bin/zsh
set -euo pipefail

# 把 dist/iNet.app 封装为 DMG 安装包：dist/iNet-<version>.dmg
# 用法：./scripts/package-dmg.sh [--skip-build]
# 依赖：macOS 自带 hdiutil / codesign

ROOT="${0:A:h:h}"
cd "$ROOT"

SKIP_BUILD=0
if [[ "${1:-}" == "--skip-build" ]]; then
    SKIP_BUILD=1
fi

if [[ $SKIP_BUILD -eq 0 ]]; then
    ./scripts/package-app.sh
fi

APP="$ROOT/dist/iNet.app"
if [[ ! -d "$APP" ]]; then
    echo "未找到 $APP，请先执行 ./scripts/package-app.sh" >&2
    exit 1
fi

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP/Contents/Info.plist")
DMG_NAME="iNet-${VERSION}.dmg"
DMG_PATH="$ROOT/dist/$DMG_NAME"
STAGING="$(mktemp -d -t inet-dmg-staging)"
trap 'rm -rf "$STAGING"' EXIT

# 1. 准备 DMG 内容：iNet.app + Applications 符号链接
cp -R "$APP" "$STAGING/iNet.app"
ln -s /Applications "$STAGING/Applications"

# 2. 打包一份文档到 DMG 根目录，方便离线查看
mkdir -p "$STAGING/文档"
for doc in 使用说明.md 说明文档.md 架构文档.md mcp-mock.md plugin-sdk.md; do
    if [[ -f "$ROOT/docs/$doc" ]]; then
        cp "$ROOT/docs/$doc" "$STAGING/文档/$doc"
    fi
done
if [[ -f "$ROOT/LICENSE" ]]; then
    cp "$ROOT/LICENSE" "$STAGING/文档/LICENSE"
fi

# 3. 创建可写 DMG 并挂载，写入 .DS_Store 布局
RW_DMG="$STAGING.iNet-rw.dmg"
rm -f "$RW_DMG" "$DMG_PATH"
hdiutil create -volname "iNet $VERSION" -srcfolder "$STAGING" -ov -format UDRW "$RW_DMG" >/dev/null
MOUNT_DIR="$(mktemp -d -t inet-dmg-mount)"
trap 'hdiutil detach "$MOUNT_DIR" -force >/dev/null 2>&1 || true; rm -rf "$MOUNT_DIR" "$STAGING" "$RW_DMG"' EXIT
hdiutil attach "$RW_DMG" -noautoopen -mountpoint "$MOUNT_DIR" >/dev/null

# 4. 设置窗口样式（图标视图、窗口大小与图标位置）
osascript "$MOUNT_DIR" <<'APPLESCRIPT' >/dev/null 2>&1 || true
on run argv
    set mountPath to item 1 of argv
    tell application "Finder"
        open (POSIX file mountPath as alias)
        set win to front window
        set current view of win to icon view
        set toolbar visible of win to false
        set statusbar visible of win to false
        set bounds of win to {200, 200, 900, 620}
        set viewOptions to the icon view options of win
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 96
        set position of item "iNet.app" of win to {160, 200}
        set position of item "Applications" of win to {560, 200}
        set position of item "文档" of win to {360, 430}
        close win
        open (POSIX file mountPath as alias)
        delay 1
        close front window
    end tell
end run
APPLESCRIPT

# 5. 压缩为只读压缩 DMG
hdiutil detach "$MOUNT_DIR" >/dev/null
hdiutil convert "$RW_DMG" -format UDZO -imagekey zlib-level=9 -o "$DMG_PATH" >/dev/null

# 6. 校验
hdiutil verify "$DMG_PATH" >/dev/null
SIZE=$(du -h "$DMG_PATH" | awk '{print $1}')
echo "已生成: $DMG_PATH ($SIZE) 版本 $VERSION (build $BUILD)"

# 7. 同步到 releases/<version>/ 归档目录（保留历史版本安装包）
if [[ "${SKIP_RELEASE_ARCHIVE:-0}" != "1" ]]; then
    RELEASE_DIR="$ROOT/releases/$VERSION"
    mkdir -p "$RELEASE_DIR"
    cp -f "$DMG_PATH" "$RELEASE_DIR/$DMG_NAME"
    echo "已归档: $RELEASE_DIR/$DMG_NAME"
fi
