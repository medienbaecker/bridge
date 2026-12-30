#!/bin/bash
source "$(dirname "$0")/../lib.sh"
export BRIDGE_SERVE_PORT=$((37100 + RANDOM % 400))
export BRIDGE_OWNER="thomas@example.com" BRIDGE_OWNER_NAME="Thomas Example"
door=$((BRIDGE_SERVE_PORT + 500))
page="$CASE_DIR/pages/long.html"
other="$CASE_DIR/pages/other.html"
cp "$HOME/Test/test-tiny.jpg" "$CASE_DIR/pages/picture.jpg" 2>/dev/null || cp "$ROOT"/harness/fixtures/*.png "$CASE_DIR/pages/picture.jpg"
write() {  # write <python expression changing the list "text"> [script]
  python3 - "$page" "$1" "${2-}" <<'PY'
import sys
text = [f"Lorem {n}." for n in range(40)]
picture = "picture.jpg"
exec(sys.argv[2])
out = ["<!doctype html><html lang='en'><head><title>Long</title><style>p{min-height:300px}</style></head><body><h1>Long</h1><p id='readout'>0 px</p>"]
for n, line in enumerate(text): out.append(f"<h2>S {n}</h2><p id='p{n}'>{line}</p>" + (f"<figure><img src='{picture}' alt=''></figure><svg id='drawing' width='40' height='40'><circle r='{len(text[5])}'/></svg>" if n == 5 else ""))
out.append("<details><summary>More</summary><p>" + text[0] + " hidden</p></details>")
out.append("<script>document.querySelector('#readout').textContent = innerWidth + ' px';" + sys.argv[3] + "</script></body></html>")
open(sys.argv[1], "w").write("\n".join(out))
PY
}
write ''
echo '<!doctype html><html><head><title>Other</title></head><body><h1>Other</h1></body></html>' > "$other"
repo
(cd "$CASE_DIR/pages" && bridge long.html); wait_ready
mac() { bridge --js "$page" "@bridge $1" | jq -r .; }
marks="const jump = document.querySelector('.bridge-change-jump'); const on = document.querySelectorAll('.bridge-changes span:not([data-seen])').length; return on + ' ' + (!jump || jump.hasAttribute('data-off') ? 'none' : jump.textContent + (jump.hasAttribute('data-up') ? ' up' : ' down'))"
top="scrollTo({ top: 0, behavior: 'instant' })"
seen() { jq "$1" "$(sidecar "$page")"; }
unread() { bridge --state | jq -r --arg l "$page" '[.. | objects | select(.location? == $l and has("unread")) | .unread] | first'; }

check "1 a page nobody looked at has nothing seen and no marks" "$(seen .seen) $(mac "$marks")" "null 0 none"
write 'text[3] = "Before the first look."'; settle 0.8
bridge --do front on >/dev/null; settle 0.8
check "2 the first look takes it all as seen, whatever was rewritten before" "$(seen '.seen | length > 40') $(mac "$marks")" "true 0 none"

bridge --do front off >/dev/null; settle 0.3
write 'text[3] = "Before the first look."; text[10] = "Changed ten."'; settle 0.8
write 'text[3] = "Before the first look."; text[10] = "Changed ten."; text[30] = "Changed thirty."'; settle 0.8
check "3 two rewrites while away add up, below the window" "$(mac "$marks")" "2 2 changes down"
settle 2.6
check "   and wait while Bridge is not in front" "$(mac "$marks")" "2 2 changes down"
check "   the dot is back in the list" "$(unread)" "true"
write 'text[3] = "Before the first look."; text[10] = "Changed ten."; text[30] = "Changed thirty."' 'window.again = 1;'; settle 1; wait_ready
check "4 a reload keeps them" "$(mac "$marks")" "2 2 changes down"
bridge --quit >/dev/null; settle 0.6; bridge "$page" 2>/dev/null; wait_ready; settle 0.5
check "   and so does a restart" "$(mac "$marks")" "2 2 changes down"
shot marks >/dev/null

bridge --do front on >/dev/null; settle 0.3
mac "document.querySelector('.bridge-change-jump').click()" >/dev/null; settle 1.2
check "5 the button brings the next one on screen" "$(mac "const r = document.querySelector('#p10').getBoundingClientRect(); return String(r.top >= 0 && r.bottom <= innerHeight)")" "true"
settle 2.4
check "   two seconds there and it is seen" "$(mac "$marks")" "1 1 change down"
mac "scrollTo({ top: document.documentElement.scrollHeight, behavior: 'instant' })" >/dev/null; settle 0.5
check "   from below, the arrow points up" "$(mac "$marks")" "1 1 change up"
mac "document.querySelector('.bridge-change-map button:not([data-seen])').click()" >/dev/null; settle 3.8
check "   the map leads there too, and then nothing is left" "$(mac "$marks") $(mac "return document.querySelectorAll('.bridge-changes span, .bridge-change-map button').length")" "0 none 0"

bridge --do front off >/dev/null; settle 0.2; mac "$top" >/dev/null
base='text[3] = "Before the first look."; text[10] = "Changed ten."; text[30] = "Changed thirty."'
printf 'x' >> "$CASE_DIR/pages/picture.jpg"; settle 1
check "6 a picture replaced under the same name is a change" "$(mac "$marks")" "1 1 change down"
write "$base; text[5] = 'A longer line, so the drawing beside it changes.'"; settle 1; wait_ready
check "   with the drawing and text beside it, it is one change" "$(mac "$marks")" "1 1 change down"
write "$base; text[0] = 'Changed, and in the closed part.'; text[5] = 'A longer line, so the drawing beside it changes.'"; settle 1
check "7 a closed part has no mark until it opens" "$(mac "$marks")" "2 2 changes down"
mac "document.querySelector('details').open = true" >/dev/null; settle 0.6
check "   then it has" "$(mac "$marks")" "3 3 changes down"
write "text = ['New ' + line for line in text]"; settle 1
check "8 a large rewrite is marked by section" "$(mac "$marks")" "40 40 changes down"
bridge --do point >/dev/null; settle 0.3
check "9 pointing hides the marks" "$(mac "return ['.bridge-changes', '.bridge-change-map', '.bridge-change-jump'].map((name) => getComputedStyle(document.querySelector(name)).visibility).join(' ')")" "hidden hidden hidden"
bridge --do point >/dev/null

cards="$CASE_DIR/pages/cards.html"
card() { echo "<!doctype html><html><head><title>Cards</title></head><body><h1>Cards</h1><div class='options'><div data-record='a' data-value='x' id='x'>Lorem</div><div data-record='a' data-value='y' id='y'>Ipsum$1</div></div><div class='card' id='below'><p>Dolor$1</p></div></body></html>" > "$cards"; }
card ''; bridge --do front on >/dev/null; (cd "$CASE_DIR/pages" && bridge cards.html); bridge --do select "$cards" >/dev/null; wait_ready; settle 0.8; bridge --do front off >/dev/null
card ' neu'; settle 0.8
check "   changes in different columns get a line each, beside their own" "$(bridge --js "$cards" "@bridge const lines = [...document.querySelectorAll('.bridge-changes i')].map((line) => line.getBoundingClientRect()); const at = (id) => document.querySelector(id).getBoundingClientRect(); return lines.length + ' ' + lines.every((line) => line.right <= at('#x').left || line.left >= at('#x').right || line.top >= at('#x').bottom)" | jq -r .)" "2 true"
bridge --do select "$page" >/dev/null; settle 0.4

bridge --share "$page" >/dev/null
python3 "$ROOT/harness/tailnet.py" $door $BRIDGE_SERVE_PORT "yoshie@example.com" "Yoshie" & proxy=$!
browser() { command playwright-cli -s="$CASE_NAME-$who" "$@"; }
at() { who=$1; browser eval "() => { $2 }" 2>/dev/null | sed -n '/### Result/{n;p;}' | jq -r .; }
trap 'who=visitor browser close >/dev/null 2>&1; who=owner browser close >/dev/null 2>&1; kill $proxy 2>/dev/null; bridge --quit >/dev/null 2>&1' EXIT
settle 0.4
who=visitor browser open "http://127.0.0.1:$door/p$page" >/dev/null 2>&1; who=owner browser open "http://127.0.0.1:$BRIDGE_SERVE_PORT/p$page" >/dev/null 2>&1; settle 1.5
check "10 a visitor's first look has no marks, the owner's browser has the owner's" "$(at visitor "$marks") / $(at owner "$marks" | sed 's/.* \(changes\)/\1/')" "0 none / changes down"
settle 2.6
check "   what the owner reads there is seen on the Mac, and is not the visitor's" "$(mac "return String(document.querySelectorAll('.bridge-changes span:not([data-seen])').length < 40)") $(seen '.people["yoshie@example.com"].seen | length > 40')" "true true"
write "text = ['New ' + line for line in text]; text[20] = 'For both.'"; settle 1.2
check "11 a rewrite marks it for the visitor alone too" "$(at visitor "$marks")" "1 1 change down"
before=$(seen '.people["yoshie@example.com"].seen | length')
who=visitor browser run-code "async page => { await page.locator('.bridge-change-jump').click(); await page.waitForTimeout(3600); }" >/dev/null 2>&1
check "   she reads it, the owner's mark stays" "$(at visitor "$marks") $(($(seen '.people["yoshie@example.com"].seen | length') - before)) $(mac "const r = document.querySelector('#p20').getBoundingClientRect(); return String([...document.querySelectorAll('.bridge-changes span:not([data-seen])')].some((bar) => Math.abs(bar.firstChild.getBoundingClientRect().bottom - r.bottom) < 2))")" "0 none 1 true"
printf 'y' >> "$CASE_DIR/pages/picture.jpg"; settle 1.2
check "12 a picture replaced under the same name is marked in a browser too" "$(at visitor "$marks")" "1 1 change up"
write "text = ['New ' + line for line in text]; text[20] = 'For both.'; picture = 'picture.jpg?2'; text[21] = 'Unseen.'" 'window.third = 1;'; printf 'z' >> "$CASE_DIR/pages/picture.jpg"; settle 1.2
check "   a rewrite that reloads, with a new picture, takes nothing as seen" "$(mac "return document.querySelector('.bridge-changes span:not([data-seen])') && String([...document.querySelectorAll('.bridge-change-map button:not([data-seen])')].filter((tick) => ['S 5', 'S 21'].includes(tick.dataset.name)).length)")" "2"

box="$CASE_DIR/pages/box.html"
boxed() { echo "<!doctype html><html><head><title>Box</title><style>div { padding: 20px; border: 5px solid red } span, i { margin: 50px; opacity: 0.4 }</style></head><body><h1>Box</h1><div style='height:200px;overflow:auto'><p style='height:1500px'>Tall$1</p></div><details><summary>More</summary><p>Closed$1</p></details><svg width='90' height='40'><g data-record='c' data-value='l'><circle r='1$2'/></g></svg></body></html>" > "$box"; }
boxed '' 0; bridge --do front on >/dev/null; (cd "$CASE_DIR/pages" && bridge box.html); bridge --do select "$box" >/dev/null; wait_ready; settle 0.8; bridge --do front off >/dev/null
boxed_page() { bridge --js "$box" "@bridge $1" | jq -r .; }
boxed ' neu' 5; settle 0.8
check "13 a tall part in a scrolling box and a drawing with a choice are marked" "$(boxed_page "return String(document.querySelectorAll('.bridge-changes i').length)")" "2"
check "   whatever the page's own styles" "$(boxed_page "const line = document.querySelector('.bridge-changes i').getBoundingClientRect(); const p = document.querySelector('p').getBoundingClientRect(); return [line.width, Math.round(p.left - line.left), getComputedStyle(document.querySelector('.bridge-changes i')).opacity, getComputedStyle(document.querySelector('.bridge-change-map')).borderTopWidth].join(' ')")" "3 10 1 0px"
bridge --do front on >/dev/null; settle 3.6
check "   both can be read, and with only a closed part left nothing keeps running" "$(boxed_page "return document.querySelectorAll('.bridge-changes i').length + ' ' + __bridge.state.watching")" "0 false"
bridge --do front off >/dev/null
check "14 the agent's record has none of this" "$(bridge --read "$page" | jq -c '[has("seen"), (.people // {} | tostring | contains("seen"))]')" "[false,false]"
finish
