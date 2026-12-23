#!/bin/bash
source "$(dirname "$0")/../lib.sh"
export BRIDGE_SERVE_PORT=$((29000 + RANDOM % 900))
export BRIDGE_OWNER="thomas@example.com"
base="http://localhost:$BRIDGE_SERVE_PORT"
page="$CASE_DIR/pages/shared.html"
private="$CASE_DIR/pages/private.html"
mkdir -p "$CASE_DIR/elsewhere"
for f in shown.png styled.png drawn.png; do echo picture > "$CASE_DIR/elsewhere/$f"; done
for f in mentioned.txt quoted.txt linked.txt; do echo secret > "$CASE_DIR/elsewhere/$f"; done
echo neighbour > "$CASE_DIR/pages/neighbour.txt"
cat > "$page" <<HTML
<!doctype html><html><head><title>Shared</title><style>body { background: url("$CASE_DIR/elsewhere/styled.png"); }</style></head><body>
<h1>Shared</h1>
<img src="$CASE_DIR/elsewhere/shown.png" alt=""><img src="beside.png" alt=""><svg><image href="$CASE_DIR/elsewhere/drawn.png"/></svg><image-card href="$CASE_DIR/elsewhere/linked.txt"></image-card>
<p>See $CASE_DIR/elsewhere/mentioned.txt and <code>cat "$CASE_DIR/elsewhere/quoted.txt"</code>, <a href="$CASE_DIR/elsewhere/linked.txt">linked</a>.</p>
<div class="options"><div data-record="where" data-value="pool" id="pool">Pool</div><div data-record="where" data-value="page" id="pg">Page</div></div>
</body></html>
HTML
echo '<!doctype html><html><head><title>Private</title></head><body><h1>Private</h1></body></html>' > "$private"
cp "$CASE_DIR/elsewhere/shown.png" "$CASE_DIR/pages/beside.png"
printf '# Notes\n\n![A](beside.png)\n' > "$CASE_DIR/pages/notes.md"
repo
claude_session "$BRIDGE_SESSION"
(cd "$CASE_DIR/pages" && bridge private.html 2>/dev/null; bridge shared.html 2>/dev/null); wait_ready; settle 0.4

yoshie=(-H 'Host: mac.tail1234.ts.net:8443' -H 'X-Forwarded-For: 100.64.0.2' -H 'Tailscale-User-Login: yoshie@example.com')
nobody=(-H 'Host: mac.tail1234.ts.net:8443' -H 'X-Forwarded-For: 100.64.0.3')
owner=(-H 'Host: mac.tail1234.ts.net:8443' -H 'X-Forwarded-For: 100.64.0.1' -H 'Tailscale-User-Login: thomas@example.com')
quoted() { python3 -c 'import sys,urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$1"; }
code() { curl -s -m 2 -o /dev/null -w '%{http_code}' "$@"; }
as_yoshie() { code "${yoshie[@]}" "$base$1"; }
pages() { curl -s "$@" "$base/list.json" | jq -r '[.pages[].title] | sort | join(" ")'; }
post() { curl -s -X POST -H 'Content-Type: application/json' "${yoshie[@]}" --data "$1" "$base/message?page=$(quoted "$page")&client=y"; }

check "1 with nothing shared, a visitor's list is empty" "[$(pages "${yoshie[@]}")]" "[]"
check "   and no page opens" "$(as_yoshie "/p$page") $(as_yoshie "/p$private")" "404 404"
check "   nor its event stream" "$(as_yoshie "/events?page=$(quoted "$page")&client=y")" "400"
check "   the owner's phone still sees both" "$(pages "${owner[@]}")" "Private Shared"
check "   someone Tailscale does not name is refused" "$(code "${nobody[@]}" "$base/list.json")" "403"
check "   so is a visitor who says localhost" "$(curl -s -H 'X-Forwarded-For: 100.64.0.2' -H 'Tailscale-User-Login: yoshie@example.com' "$base/list.json" | jq '.pages | length')" "0"

bridge --share "$page"; settle 0.3
check "2 shared, the visitor's list names that page only" "$(pages "${yoshie[@]}")" "Shared"
check "   with nothing about agents or projects" "$(curl -s "${yoshie[@]}" "$base/list.json" | jq -c '[keys, (.pages[0] | keys)]')" '[["owner","pages"],["page","presented","sent","title"]]'
check "   it opens and the other does not" "$(as_yoshie "/p$page") $(as_yoshie "/p$private")" "200 404"
curl -s "$base/p$page" >/dev/null; curl -s "$base/p$private" >/dev/null
check "3 pictures the page shows are served" "$(as_yoshie "$CASE_DIR/elsewhere/shown.png") $(as_yoshie "$CASE_DIR/elsewhere/styled.png")" "200 200"
check "   and one inside an SVG" "$(as_yoshie "$CASE_DIR/elsewhere/drawn.png")" "200"
check "   also one named from the page's own folder" "$(as_yoshie "$CASE_DIR/pages/beside.png")" "200"
check "   a file in the same folder is not" "$(as_yoshie "$CASE_DIR/pages/neighbour.txt") $(as_yoshie "$private")" "404 404"
check "   while the owner gets it" "$(code "$base$CASE_DIR/pages/neighbour.txt")" "200"
check "   nor one the text mentions, quotes or links to" "$(as_yoshie "$CASE_DIR/elsewhere/mentioned.txt") $(as_yoshie "$CASE_DIR/elsewhere/quoted.txt") $(as_yoshie "$CASE_DIR/elsewhere/linked.txt")" "404 404 404"

manage() { code -X POST -H 'Content-Type: application/json' "${yoshie[@]}" --data "$(jq -cn --arg p "$page" '{page: $p, crossed: true}')" "$base/$1"; }
check "4 a visitor can't cross, read, remove or restore" "$(manage cross) $(manage read) $(manage remove) $(manage restore)" "403 403 403 403"
post '{"type":"record","key":"where","value":"page"}' >/dev/null; settle 0.3
check "   nor overwrite the owner's answer" "$(bridge --read "$page" | jq -c '.answers')" "{}"
version=$(bridge --read "$page" | jq .version)
post '{"type":"shape","shape":"[]","questions":["other"]}' >/dev/null; settle 0.3
check "   nor start a new version" "$(bridge --read "$page" | jq .version)" "$version"

curl -sN "${yoshie[@]}" "$base/events?page=$(quoted "$page")&client=y" > "$CASE_DIR/events" & stream=$!
settle 0.4
sed -i '' 's/<h1>Shared<\/h1>/<h1>Shared, rewritten<\/h1>/' "$page"; settle 1
check "5 a rewrite reaches the visitor" "$(grep -c 'Shared, rewritten' "$CASE_DIR/events")" "1"
bridge --unshare "$page"; settle 0.5
check "6 unsharing hangs up on the visitor" "$(kill -0 $stream 2>/dev/null && echo open || echo closed)" "closed"
check "   and closes the page" "$(as_yoshie "/p$page") [$(pages "${yoshie[@]}")]" "404 []"
kill $stream 2>/dev/null
(cd "$CASE_DIR/pages" && bridge notes.md 2>/dev/null); bridge --unshare "$page"; bridge --share "$CASE_DIR/pages/notes.md" >/dev/null; settle 0.3
as_yoshie "/p$CASE_DIR/pages/notes.md" >/dev/null
check "7 a Markdown page's picture is served too" "$(as_yoshie "$CASE_DIR/pages/beside.png")" "200"

bridge --share "$page" >/dev/null; settle 0.2
curl -sN "${yoshie[@]}" "$base/events?page=$(quoted "$page")&client=y2" > "$CASE_DIR/events-reset" & stream=$!
settle 0.4; bridge --reset "$page"; (cd "$CASE_DIR/pages" && bridge shared.html 2>/dev/null); settle 0.4
bridge --js "$page" "document.querySelector('#pool').click(); return 1" >/dev/null; settle 0.4
check "8 a page reset and presented again tells its old visitor nothing" "$(grep '__bridge\.' "$CASE_DIR/events-reset" | grep -vc '__bridge\.meet')" "0"
kill $stream 2>/dev/null
check "   and a site can't be shared" "$(bridge http://localhost:9 >/dev/null 2>&1; bridge --share http://localhost:9 2>&1)" "only a page made from a file can be shared"
finish
