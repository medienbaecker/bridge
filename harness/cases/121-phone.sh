#!/bin/bash
source "$(dirname "$0")/../lib.sh"
export BRIDGE_SERVE_PORT=$((48000 + RANDOM % 1000))
export BRIDGE_OWNER="thomas@example.com"
base="http://localhost:$BRIDGE_SERVE_PORT"
page="$CASE_DIR/pages/phone.html"
python3 -c 'import base64,sys; open(sys.argv[1],"wb").write(base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="))' "$CASE_DIR/pages/shot.png"
echo "sibling" > "$CASE_DIR/pages/sibling.txt"
mkdir -p "$CASE_DIR/elsewhere"
cp "$CASE_DIR/pages/shot.png" "$CASE_DIR/elsewhere/back.png"
echo "secret" > "$CASE_DIR/elsewhere/secret.txt"
cat > "$page" <<'HTML'
<!doctype html><html><head><title>Phone</title><style>body { background: url("ELSEWHERE/back.png") no-repeat -10px -10px; }</style></head><body>
<h1>Phone</h1>
<img src="shot.png" alt="">
<div class="options"><div data-record="where" data-value="pool" id="pool">Pool</div><div data-record="where" data-value="page" id="pg">Page</div></div>
</body></html>
HTML
sed -i '' "s|ELSEWHERE|$CASE_DIR/elsewhere|" "$page"
repo
claude_session "$BRIDGE_SESSION"
(cd "$CASE_DIR/pages" && bridge phone.html 2>/dev/null); wait_ready; settle 0.4
path=$(python3 -c 'import sys,urllib.parse; print(urllib.parse.quote(sys.argv[1]))' "$page")
post() { curl -s -X POST -H 'Content-Type: application/json' --data "$2" "$base/message?page=$(python3 -c 'import sys,urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$page")&client=$1"; }
js() { bridge --js "$page" "$1"; }

check "1 the app's list names the page by its path" "$(curl -s "$base/list.json" | jq -r --arg p "$page" '[.pages[] | select(.page == $p)] | length')" "1"
doc=$(curl -s "$base/p$path")
check "2 the page arrives with the runtime" "$(printf '%s' "$doc" | grep -c 'src="/bridge/runtime.js?v=')" "1"
check "   its image is linked by absolute path" "$(printf '%s' "$doc" | grep -o "src=\"$CASE_DIR/pages/shot.png\"" | head -1)" "src=\"$CASE_DIR/pages/shot.png\""
check "   and served" "$(curl -s -o /dev/null -w '%{http_code}' "$base$CASE_DIR/pages/shot.png")" "200"
check "   a byte range of it is served" "$(curl -s -o /dev/null -w '%{http_code} %{size_download}' -H 'Range: bytes=0-1' "$base$CASE_DIR/pages/shot.png")" "206 2"
check "   an empty suffix range gets the whole file" "$(curl -s -o /dev/null -w '%{http_code}' -H 'Range: bytes=-0' "$base$CASE_DIR/pages/shot.png")" "200"
check "   the runtime is served" "$(curl -s "$base/bridge/runtime.js" | grep -q 'globalThis.__bridgeRemote = ' && echo yes)" "yes"

check "3 a file beside the page is served, as a script or srcset may load it" "$(curl -s -o /dev/null -w '%{http_code}' "$base/p$CASE_DIR/pages/sibling.txt")" "200"
check "   a file elsewhere that the page's CSS names is served" "$(curl -s -o /dev/null -w '%{http_code}' "$base$CASE_DIR/elsewhere/back.png")" "200"
check "   a file elsewhere that the page never names is not" "$(curl -s -o /dev/null -w '%{http_code}' "$base$CASE_DIR/elsewhere/secret.txt")" "404"
check "   nor one outside it" "$(curl -s -o /dev/null -w '%{http_code}' "$base/etc/hosts")" "404"
check "   nor one reached through .." "$(curl -s -o /dev/null -w '%{http_code}' --path-as-is "$base$CASE_DIR/pages/../../../../../../etc/hosts")" "404"
check "   a Tailscale host is served" "$(curl -s -o /dev/null -w '%{http_code}' -H 'Host: mac.tail1234.ts.net:8443' -H 'Tailscale-User-Login: thomas@example.com' "$base/list.json")" "200"
check "   another Host is refused" "$(curl -s -o /dev/null -w '%{http_code}' -H 'Host: evil.example' "$base/list.json")" "421"
check "   a stream for a page the phone may not open is refused" "$(curl -s -o /dev/null -w '%{http_code}' "$base/events?page=/etc/hosts&client=x")" "400"
check "   a message that is not JSON is refused" "$(curl -s -o /dev/null -w '%{http_code}' -X POST --data '{"type":"send"}' "$base/message?page=$path&client=x")" "400"

curl -sN "$base/events?page=$(python3 -c 'import sys,urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$page")&client=phone" > "$CASE_DIR/events" & events=$!
settle 0.3
post phone '{"type":"record","key":"where","value":"page"}' >/dev/null; settle 0.4
check "4 a pick on the phone is recorded" "$(bridge --read "$page" | jq -r '.answers.where')" "page"
check "   and shows in the Mac's window" "$(js "return document.querySelector('#pg').hasAttribute('data-selected')")" "true"
check "   the phone that picked is not told its own pick" "$(grep -c 'apply' "$CASE_DIR/events")" "0"

js "document.querySelector('#pool').click(); return 1" >/dev/null; settle 0.6
check "5 a pick on the Mac reaches the phone" "$(grep 'apply' "$CASE_DIR/events" | tail -1 | sed 's/^data: //' | jq -r '.args.payload.answers.where')" "pool"

post phone '{"type":"send"}' >/dev/null; settle 0.3
check "6 Send on the phone sends" "$(bridge --read "$page" | jq -r '.status')" "sent"
check "   and the agent is told" "$(inbox "$BRIDGE_SESSION" 50 | grep -c "answered $page")" "1"

sed -i '' 's/<h1>Phone<\/h1>/<h1>Phone, rewritten<\/h1>/' "$page"; settle 1
check "7 a rewrite reaches the phone as a patch" "$(grep '__bridge.patch' "$CASE_DIR/events" | tail -1 | sed 's/^data: //' | jq -r '.args.html' | grep -c 'Phone, rewritten')" "1"

cp "$CASE_DIR/elsewhere/back.png" "$CASE_DIR/pages/shot.png"; touch "$CASE_DIR/pages/shot.png"; settle 1
check "   a rewritten image reaches the phone as a refresh" "$(grep 'refreshMedia' "$CASE_DIR/events" | tail -1 | sed 's/^data: //' | jq -r --arg p "$CASE_DIR/pages/shot.png" '.args.changed | has($p)')" "true"

check "8 a message only the Mac handles is answered with nothing" "$(post phone '{"type":"quote","spec":"/etc/hosts"}')" '{"value":null}'
check "   a length below zero is not a crash" "$(printf 'POST /message HTTP/1.1\r\nHost: localhost:%s\r\nContent-Length: -1\r\n\r\n' "$BRIDGE_SERVE_PORT" | nc -w 1 localhost "$BRIDGE_SERVE_PORT"; curl -s -o /dev/null -w '%{http_code}' "$base/list.json")" "200"

in_scope() { curl -s "$base/list.json" | jq -r --arg p "$page" --arg s "$1" '[.scopes[] | select(.id == $s) | .pages[] | select(. == $p)] | length'; }
state() { curl -s "$base/list.json" | jq -r --arg p "$page" '.pages[] | select(.page == $p) | .state'; }
check "9 an open page is listed in All and in its project, not in Earlier" "$(in_scope all) $(in_scope "project:$CASE_DIR/pages") $(in_scope earlier)" "1 1 0"
check "   its project is a list" "$(curl -s "$base/list.json" | jq -r --arg s "project:$CASE_DIR/pages" '[.scopes[] | select(.id == $s) | .name] | join(" ")')" "Pages"
bridge --cross "$page" >/dev/null; settle 0.4
check "   crossed, it stays in All and moves to Earlier" "$(state) $(in_scope all) $(in_scope earlier)" "crossed 1 1"
check "   and still opens" "$(curl -s -o /dev/null -w '%{http_code}' "$base/p$path")" "200"
cross() { curl -s -o /dev/null -w '%{http_code}' -X POST -H 'Content-Type: application/json' --data "$(jq -cn --arg p "$1" --argjson c "$2" '{page: $p, crossed: $c}')" "$base/cross"; }
check "10 the phone uncrosses it" "$(cross "$page" false) $(state) $(in_scope earlier)" "200 sent 0"
check "   and crosses it again" "$(cross "$page" true) $(state)" "200 crossed"
check "   a page Bridge doesn't list is refused" "$(cross /etc/hosts true)" "400"
check "   so is a form post" "$(curl -s -o /dev/null -w '%{http_code}' -X POST --data 'page=x&crossed=true' "$base/cross")" "400"
send() { curl -s -o /dev/null -w '%{http_code}' -X POST -H 'Content-Type: application/json' --data "$(jq -cn --arg p "$2" '{page: $p}')" "$base/$1"; }
check "11 the phone removes it from the list, leaving its file" "$(send remove "$page") $(in_scope all) $(test -f "$page" && echo kept)" "200 0 kept"
check "   Undo puts it back" "$(send restore "$page") $(in_scope all)" "200 1"
check "   only once" "$(send restore "$page")" "400"
check "   a page Bridge doesn't list can't be removed" "$(send remove /etc/hosts)" "400"
check "12 the web app is gone: no list page, service worker, manifest or icon" "$(for f in '' sw.js manifest.webmanifest bridge/icon.png; do curl -s -o /dev/null -w '%{http_code} ' "$base/$f"; done)" "404 404 404 404 "
check "   the pin styles are still served" "$(curl -s -o /dev/null -w '%{http_code}' "$base/bridge/phone.css")" "200"
list=$(curl -s "$base/list.json")
check "13 the app's list names each page once, with its state" "$(printf '%s' "$list" | jq -r --arg p "$page" '[.pages[] | select(.page == $p)] | length, .[0].title, .[0].state, .[0].project' | tr '\n' ' ')" "1 Phone crossed Pages "
check "   its lists point at it by path, a crossed one in All and Earlier" "$(printf '%s' "$list" | jq -r --arg p "$page" '[.scopes[] | select(.pages | index($p)) | .id] | join(" ")')" "all earlier"
check "   the scopes come in sidebar order" "$(printf '%s' "$list" | jq -r '[.scopes[0:3][] | .id] | join(" ")')" "waiting all earlier"
check "   a page's time is ISO 8601" "$(printf '%s' "$list" | jq -r '.pages[0].presented' | grep -cE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$')" "1"
check "14 the app marks a page read when it opens it" "$(curl -s -o /dev/null -w '%{http_code}' -X POST -H 'Content-Type: application/json' --data "$(jq -cn --arg p "$page" '{page: $p}')" "$base/read")" "200"
check "   but not a page it does not serve" "$(curl -s -o /dev/null -w '%{http_code}' -X POST -H 'Content-Type: application/json' --data '{"page":"/etc/hosts"}' "$base/read")" "400"
kill $events 2>/dev/null
finish
