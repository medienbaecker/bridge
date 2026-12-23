#!/bin/sh
# BRIDGE_PREFIX replaces $HOME for every install path; BRIDGE_RELEASE_URL
# replaces the release zip (a URL or a file path).
root="$(cd "$(dirname "$0")/.." && pwd)"
version="$(plutil -extract version raw -o - "$root/.claude-plugin/plugin.json" 2>/dev/null)" || exit 0
prefix="${BRIDGE_PREFIX:-$HOME}"
share="$prefix/.local/share/bridge"

app="$prefix/Applications/Bridge.app"
link="$prefix/.local/bin/bridge"
helper="$app/Contents/Helpers/bridge"

current() {
  [ -x "$helper" ] && [ "$(readlink "$link")" = "$helper" ] || return 1
  installed="$(plutil -extract CFBundleVersion raw -o - "$app/Contents/Info.plist" 2>/dev/null)" || return 1
  [ "$(printf '%s\n' "$version" "$installed" | sort -V | tail -1)" = "$installed" ]
}
current && exit 0

mkdir -p "$share" || exit 0
# Sessions that start together must not swap the same app at once. A lock
# older than ten minutes belongs to a run that was killed.
lock="$share/.ensure.lock"
find "$lock" -maxdepth 0 -mmin +10 -exec rmdir {} \; 2>/dev/null
mkdir "$lock" 2>/dev/null || exit 0
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"; rmdir "$lock"' EXIT
trap 'exit 0' INT TERM HUP

update() {
  set -e
  url="${BRIDGE_RELEASE_URL:-https://github.com/medienbaecker/bridge/releases/download/v$version/bridge.zip}"
  echo "installing Bridge $version from $url"
  if [ -f "$url" ]; then cp "$url" "$tmp/bridge.zip"; else curl -fsSL -o "$tmp/bridge.zip" "$url"; fi
  ditto -x -k "$tmp/bridge.zip" "$tmp"
  new="$tmp/Bridge.app"
  [ "$(plutil -extract CFBundleVersion raw -o - "$new/Contents/Info.plist")" = "$version" ] || { echo "the zip does not hold $version"; exit 1; }
  codesign --verify --deep "$new"
  "$new/Contents/Helpers/bridge" --help >/dev/null

  mkdir -p "$prefix/Applications" "$prefix/.local/bin"
  rm -rf "$app.new" "$app.old"
  cp -R "$new" "$app.new"
  [ -d "$app" ] && mv "$app" "$app.old"
  mv "$app.new" "$app"
  rm -rf "$app.old"
  ln -sfn "$helper" "$link"
  echo "done"
}

( update ) > "$share/ensure.log" 2>&1
exit 0
