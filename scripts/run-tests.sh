#!/bin/zsh
set -euo pipefail

cd "$(dirname "$0")/.."

CLT_FRAMEWORKS="/Library/Developer/CommandLineTools/Library/Developer/Frameworks"
CLT_PLUGINS="/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing"
XCODE_DEVELOPER_DIR="$(xcode-select -p 2>/dev/null || true)"

if [[ -d "$CLT_FRAMEWORKS/Testing.framework" && ! -d "$XCODE_DEVELOPER_DIR/Platforms/MacOSX.platform/Developer/Library/Frameworks/XCTest.framework" ]]; then
    echo "Detected CommandLineTools-only Swift toolchain; running Swift Testing with framework search paths."
    exec swift test \
        --enable-swift-testing \
        --disable-xctest \
        -Xswiftc -F -Xswiftc "$CLT_FRAMEWORKS" \
        -Xswiftc -plugin-path -Xswiftc "$CLT_PLUGINS" \
        -Xlinker -rpath -Xlinker "$CLT_FRAMEWORKS" \
        "$@"
fi

exec swift test "$@"
