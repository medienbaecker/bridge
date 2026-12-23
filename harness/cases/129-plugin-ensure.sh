#!/bin/bash
source "$(dirname "$0")/../lib.sh"
export BRIDGE_PREFIX="$CASE_DIR/home"
app="$BRIDGE_PREFIX/Applications/Bridge.app"
share="$BRIDGE_PREFIX/.local/share/bridge"
root="$CASE_DIR/plugin"
mkdir -p "$root/scripts" "$root/.claude-plugin" "$share/toolkit"
cp "$ROOT/scripts/plugin-ensure.sh" "$root/scripts/"
echo old > "$share/cli-stable"; echo 0.1.0 > "$share/VERSION"
release() {
  local new="$CASE_DIR/$1/Bridge.app"
  mkdir -p "$new/Contents/MacOS" "$new/Contents/Helpers"
  cp "$ROOT/build.noindex/bridge-dev" "$new/Contents/Helpers/bridge"; cp /usr/bin/true "$new/Contents/MacOS/Bridge"
  printf '<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleExecutable</key><string>Bridge</string><key>CFBundleIdentifier</key><string>test.bridge</string><key>CFBundleVersion</key><string>%s</string></dict></plist>' "$1" > "$new/Contents/Info.plist"
  codesign --force --deep --sign - "$new" 2>/dev/null
  ditto -c -k --keepParent "$new" "$CASE_DIR/$1.zip"
}
ensure() { printf '{"version":"%s"}' "$1" > "$root/.claude-plugin/plugin.json"; BRIDGE_RELEASE_URL="$CASE_DIR/$1.zip" sh "$root/scripts/plugin-ensure.sh"; }
version() { plutil -extract CFBundleVersion raw "$app/Contents/Info.plist"; }
release 0.9.0; release 0.10.0
ensure 0.9.0
check "a first start installs the app, its command linked into it" "$(version) $(readlink "$BRIDGE_PREFIX/.local/bin/bridge")" "0.9.0 $app/Contents/Helpers/bridge"
check "and leaves the parts an older, still running version uses" "$(ls "$share" | paste -sd, -)" "cli-stable,ensure.log,toolkit,VERSION"
ensure 0.10.0
check "a newer plugin brings a newer app" "$(version)" "0.10.0"
ensure 0.9.0
check "an older plugin leaves a newer app alone" "$(version)" "0.10.0"
rm "$BRIDGE_PREFIX/.local/bin/bridge"; ensure 0.10.0
check "a lost command comes back" "$(readlink "$BRIDGE_PREFIX/.local/bin/bridge")" "$app/Contents/Helpers/bridge"
finish
