#!/usr/bin/env bash
set -euo pipefail

APP_NAME="${1:?APP_NAME required}"
CLI_BIN="${2:?CLI_BIN required}"
INCLUDE_GUI="${3:-no}"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

sign_bin() {
    local bin="$1"
    strip "$bin"
    # Required on macOS arm64: strip invalidates the linker's ad-hoc signature (exit 137 without re-sign).
    codesign --force --sign - "$bin"
    codesign --verify --strict "$bin"
}

echo ">>> Packaging CLI: dist/${CLI_BIN}"
sign_bin "dist/${CLI_BIN}"

if [[ "$INCLUDE_GUI" == "yes" ]]; then
    echo ">>> Packaging macOS Demo bundle: dist/${APP_NAME}.app"
    APP_STAGE="dist/.${APP_NAME}.app.staging"
    rm -rf "$APP_STAGE" "dist/${APP_NAME}.app"
    mkdir -p "$APP_STAGE/Contents/MacOS" "$APP_STAGE/Contents/Resources"

    cp "dist/${CLI_BIN}-demo" "$APP_STAGE/Contents/MacOS/${CLI_BIN}-demo"
    strip "$APP_STAGE/Contents/MacOS/${CLI_BIN}-demo"

    cp "macos/Info.plist" "$APP_STAGE/Contents/Info.plist"
    plutil -lint "$APP_STAGE/Contents/Info.plist" >/dev/null

    codesign --force --sign - "$APP_STAGE/Contents/MacOS/${CLI_BIN}-demo"
    codesign --force --sign - "$APP_STAGE"
    codesign --verify --strict "$APP_STAGE"

    mv "$APP_STAGE" "dist/${APP_NAME}.app"
fi
