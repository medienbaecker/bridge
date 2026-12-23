#!/bin/bash
source "$(dirname "$0")/../lib.sh"
# serial
export BRIDGE_SERVE_PORT=$((38000 + RANDOM % 900))
feed_port=$((BRIDGE_SERVE_PORT + 1000))
feed="$CASE_DIR/feed"
built="$BRIDGE_DEV_APP"
id="com.medienbaecker.bridge-dev.update$BRIDGE_SERVE_PORT"
version() { plutil -extract CFBundleVersion raw "$1/Contents/Info.plist"; }
copy() {
  mkdir -p "$1"; ditto "$built" "$1/Bridge Dev.app"
  plutil -replace CFBundleVersion -string "$2" "$1/Bridge Dev.app/Contents/Info.plist"
  plutil -replace CFBundleIdentifier -string "$id" "$1/Bridge Dev.app/Contents/Info.plist"
  codesign --force --sign "$(codesign -dvv "$built" 2>&1 | sed -n 's/^Authority=\(Apple Development.*\)/\1/p')" "$1/Bridge Dev.app" 2>/dev/null
}
copy "$CASE_DIR/new" 0.2.0; copy "$CASE_DIR/apps" 0.1.0
mkdir -p "$feed"
ditto -c -k --norsrc --noextattr --keepParent "$CASE_DIR/new/Bridge Dev.app" "$feed/Bridge-0.2.0.zip"
"$ROOT/.build/artifacts/sparkle/Sparkle/bin/generate_appcast" --account pochi --download-url-prefix "http://127.0.0.1:$feed_port/" "$feed" >/dev/null
check "0 the appcast is signed" "$(grep -c 'sparkle:edSignature' "$feed/appcast.xml")" "1"
python3 -m http.server "$feed_port" --bind 127.0.0.1 --directory "$feed" >"$CASE_DIR/feed.log" 2>&1 & server=$!
export BRIDGE_DEV_APP="$CASE_DIR/apps/Bridge Dev.app" BRIDGE_FEED_URL="http://127.0.0.1:$feed_port/appcast.xml"
trap 'kill $server $phone 2>/dev/null; bridge --quit >/dev/null 2>&1; defaults delete $id 2>/dev/null; rm -rf "$HOME/Library/Caches/$id" "$HOME/Library/WebKit/$id" "$HOME/Library/HTTPStorages/$id"' EXIT

page=$(fixture decision.html); repo
(cd "$CASE_DIR/pages" && bridge decision.html 2>/dev/null); wait_ready; settle 1.2
state() { bridge --state 2>/dev/null | jq -r ".$1"; }
wait_for() { local want="$1" i; shift; for i in $(seq 1 150); do [ "$("$@")" = "$want" ] && break; sleep 0.1; done; "$@"; }
running() { pgrep -f "$BRIDGE_DEV_APP/Contents/MacOS" >/dev/null && echo running || echo quit; }
asked() { jq -r "if .updatedHidden == null then \"waits\" else \"restarts\" end" "$XDG_STATE_HOME/bridge-dev/ui.json"; }
windows() {
  swift -e 'import CoreGraphics
let all = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as! [[String: Any]]
print(all.filter { "\($0[kCGWindowOwnerPID as String]!)" == CommandLine.arguments[1] && $0[kCGWindowLayer as String] as? Int == 0 && $0[kCGWindowIsOnscreen as String] != nil }.count)' "$(pgrep -f "$BRIDGE_DEV_APP/Contents/MacOS")"
}
tick() { bridge --do tick >/dev/null; settle 2; }

bridge --do point >/dev/null; settle 0.3
page_mark "$page" h1
bridge --js "$page" "@bridge document.querySelector('.bridge-composer:popover-open textarea').value = 'Lorem'" >/dev/null
before=$(windows)
bridge --do look >/dev/null
check "1 a new version downloads by itself and the row says so" "$(wait_for "Update ready" state updateText)" "Update ready"
check "   without a window asking" "$(windows) $(version "$BRIDGE_DEV_APP") $(running)" "$before 0.1.0 running"
tick
check "2 it doesn't restart over a note being written" "$(asked)" "waits"
quoted=$(python3 -c 'import sys,urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$page")
curl -sSN "http://127.0.0.1:$BRIDGE_SERVE_PORT/events?page=$quoted&client=phone" >"$CASE_DIR/phone" 2>&1 & phone=$!
settle 0.4; page_note "$page" "Lorem"; tick
check "3 nor while a page is open on another device" "$(asked) $(kill -0 $phone 2>/dev/null && echo connected)" "waits connected"
bridge --do freeze >/dev/null; settle 1
curl -s -H 'Content-Type: application/json' -d '{"type":"visible","visible":false}' "http://127.0.0.1:$BRIDGE_SERVE_PORT/message?page=$quoted&client=phone" >/dev/null; tick
check "4 nor while someone points at the screen" "$(asked)" "waits"
bridge --do freeze-cancel >/dev/null; settle 0.5
bridge --do tick >/dev/null
check "5 once unused it quits by itself, the other device's page loaded but out of sight" "$(wait_for quit running) $(asked)" "quit restarts"
check "   and installs the new version on the way" "$(wait_for 0.2.0 version "$BRIDGE_DEV_APP")" "0.2.0"
check "   which still verifies" "$(codesign --verify --deep "$BRIDGE_DEV_APP" 2>&1 && echo ok)" "ok"
settle 1
(cd "$CASE_DIR/pages" && bridge decision.html 2>/dev/null); wait_ready
check "   and comes back on the same page, its note still there" "$(basename "$(state selected)") $(bridge --pins "$page" | jq -r '.[0].text') $(state updateReady)" "decision.html Lorem false"
finish
