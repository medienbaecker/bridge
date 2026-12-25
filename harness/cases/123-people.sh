#!/bin/bash
source "$(dirname "$0")/../lib.sh"
export BRIDGE_SERVE_PORT=$((30000 + RANDOM % 900))
export BRIDGE_OWNER="thomas@example.com" BRIDGE_OWNER_NAME="Thomas Example"
door=$((BRIDGE_SERVE_PORT + 1000))
page=$(fixture decision.html)
repo
claude_session "$BRIDGE_SESSION"
(cd "$CASE_DIR/pages" && bridge decision.html 2>/dev/null); wait_ready
bridge --share "$page" >/dev/null
python3 "$ROOT/harness/tailnet.py" $door $BRIDGE_SERVE_PORT "yoshie@example.com" "=?utf-8?q?Yoshie_=C3=9Cmlaut?=" & proxy=$!
settle 0.4
visitor() { command playwright-cli -s="$CASE_NAME" "$@"; }
ask() { visitor eval "$1" 2>/dev/null | sed -n '/### Result/{n;p;}' | jq -r 'if type == "string" then . else tojson end'; }
js() { bridge --js "$page" "$1" | jq -r 'if type == "string" then . else tojson end'; }
until_true() { local i; for i in $(seq 1 40); do [ "$("$@")" = true ] && return; sleep 0.1; done; }
trap 'visitor close >/dev/null 2>&1; kill $proxy 2>/dev/null; bridge --quit >/dev/null 2>&1' EXIT
visitor open "http://127.0.0.1:$door/p$page" >/dev/null 2>&1
visitor resize 900 700 >/dev/null 2>&1
until_true ask "() => !!document.querySelector('.bridge-visitor')"

visitor eval "() => document.querySelector('[data-value=grid]').click()" >/dev/null 2>&1; settle 0.5
check "1 the visitor's pick is theirs, not the owner's" "$(bridge --read "$page" | jq -c '[.answers, .people]')" '[{},{"Yoshie":{"answers":{"layout":"grid"},"status":"open"}}]'
check "   the owner's page shows it with the name" "$(js "return document.querySelector('[data-value=grid] > .bridge-pick').dataset.name")" "Yoshie"
check "   with an outline in their colour" "$(js "const pick = document.querySelector('[data-value=grid] > .bridge-pick'), [ring, card] = [pick, pick.parentElement].map((el) => el.getBoundingClientRect()); return getComputedStyle(pick).outlineWidth + ' ' + (ring.width === card.width && ring.height === card.height)")" "2px true"
check "   without selecting it for the owner" "$(js "return document.querySelector('[data-value=grid]').hasAttribute('data-selected')")" "false"
js "document.querySelector('[data-value=list]').click(); return 1" >/dev/null; settle 0.5
check "2 the owner's pick shows on the visitor's page" "$(ask "() => document.querySelector('[data-value=list] > .bridge-pick').dataset.name")" "Thomas"
check "   and leaves the visitor's own standing" "$(ask "() => document.querySelector('[data-value=grid]').hasAttribute('data-selected')")" "true"
face() { visitor eval "() => [...document.querySelectorAll('.bridge-face')].map((face) => face.textContent + ' ' + face.title).join()" 2>/dev/null | sed -n '/### Result/{n;p;}' | jq -r .; }
check "   the toolbar shows who is here" "$(bridge --state | jq -c '.people')" '["Yoshie"]'
check "   and the visitor's bar the owner" "$(face)" "T Thomas"
check "   a pick carries only the initial" "$(js "return getComputedStyle(document.querySelector('[data-value=grid] > .bridge-pick'), '::after').content")" '"Y"'
snap picks "Both picks, on the owner's page"
visitor screenshot --filename="$CASE_DIR/shots/visitor-picks.png" >/dev/null 2>&1

visitor eval "() => document.querySelector('.bridge-visitor [data-act=send]').click()" >/dev/null 2>&1; settle 0.6
told=$(inbox "$BRIDGE_SESSION")
check "3 the visitor's Send reaches the agent once, by name" "$(printf '%s\n' "$told" | grep -c 'Yoshie answered .*decision.html (version 1): {"layout":"grid"}')" "1"
check "   with what the owner picked" "$(printf '%s\n' "$told" | grep -c 'Thomas has picked {"layout":"list"}')" "1"
check "   the owner's page stays open" "$(bridge --read "$page" | jq -r '[.status, .people.Yoshie.status] | join(" ")')" "open sent"
check "   the visitor's button says so" "$(ask "() => document.querySelector('.bridge-visitor [data-act=send]').textContent")" "Sent"

visitor eval "async () => { const real = window.fetch; window.fetch = async (url, options) => { if (options?.body?.includes('\"record\"')) await new Promise((done) => setTimeout(done, 400)); return real(url, options); }; document.querySelector('[data-value=list]').click(); await new Promise((done) => setTimeout(done, 50)); document.querySelector('.bridge-visitor [data-act=send]').click(); }" >/dev/null 2>&1; settle 1.2
check "   a pick on a slow connection still arrives before its Send" "$(inbox "$BRIDGE_SESSION" | grep 'Yoshie answered' | tail -1 | grep -o '(version 1): {[^}]*}')" '(version 1): {"layout":"list"}'
check "   and stays sent" "$(bridge --read "$page" | jq -r '.people.Yoshie.status')" "sent"
visitor eval "() => document.querySelector('[data-value=grid]').click()" >/dev/null 2>&1; settle 0.7

at() { js "@bridge const c = document.querySelector('.bridge-cursor'); return !c ? 'none' : c.hidden ? 'hidden' : c.textContent + ' ' + c.style.translate"; }
centre="const r = document.querySelector('[data-value=grid]').getBoundingClientRect();"
read -r x y <<< "$(ask "() => { $centre return Math.round(r.left + r.width / 2) + ' ' + Math.round(r.top + r.height / 2) }")"
visitor mousemove "$x" "$y" >/dev/null 2>&1; settle 0.4
near() { js "@bridge const c = document.querySelector('.bridge-cursor'); if (!c || c.hidden) return 'no cursor'; $centre const [x, y] = c.style.translate.split(' ').map(parseFloat); return Math.abs(x - r.left - r.width / 2) < 3 && Math.abs(y - r.top - r.height / 2) < 3"; }
check "4 the visitor's cursor sits on the same spot of the same element" "$(near)" "true"
check "   with the name" "$(at | cut -d' ' -f1)" "Yoshie"
check "   in the colour of the pick" "$(js "@bridge return document.querySelector('.bridge-cursor').style.getPropertyValue('--bridge-person') === document.querySelector('.bridge-pick').style.getPropertyValue('--bridge-person')")" "true"
snap cursor "Yoshie's cursor on the owner's page"
js "@bridge document.dispatchEvent(new PointerEvent('pointermove', { bubbles: true, clientX: 200, clientY: 120 })); return 1" >/dev/null; settle 0.4
check "   the owner's cursor shows on the visitor's page" "$(ask "() => document.querySelector('.bridge-cursor')?.textContent")" "Thomas"
visitor screenshot --filename="$CASE_DIR/shots/visitor-cursor.png" >/dev/null 2>&1

curl -sN "http://127.0.0.1:$BRIDGE_SERVE_PORT/events?page=$(python3 -c 'import sys,urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$page")&client=watching" >> "$CASE_DIR/cursor-events" & watching=$!; settle 0.4
wander() {
  : > "$CASE_DIR/cursor-events"
  visitor eval "async () => {
    const real = window.__fetch ||= window.fetch; let posts = 0;
    window.__tries = [];
    window.fetch = async (url, options) => { if (!options?.body?.includes('\"cursor\"')) return real(url, options); const n = posts++; $1 return real(url, options); };
    const move = (x, y) => document.dispatchEvent(new PointerEvent('pointermove', { bubbles: true, clientX: x, clientY: y, pointerType: 'mouse' }));
    for (let i = 0; i < 90; i++) { move(100 + i * 4, 100 + i * 2); await new Promise((done) => setTimeout(done, 16)); }
    $2
    await new Promise((done) => setTimeout(done, 1500));
    window.fetch = real;
  }" >/dev/null 2>&1; settle 0.6
}
longest_gap() { sed -n 's/^data: //p' "$CASE_DIR/cursor-events" | jq -s '[.[].args.cursor | select(.name == "Yoshie" and .trail)] | reduce .[] as $c ({ at: 0, steps: [] }; if $c.at < .at then . else { at: $c.at, steps: (.steps + [$c.trail[].at]) } end) | .steps | unique | [.[1:], .[:-1]] | transpose | map(.[0] - .[1]) | [length > 60, max < 200] | @csv'; }
wander "await new Promise((done) => setTimeout(done, 500));" ""
check "   a slow connection loses none of the movement" "$(longest_gap)" '"true,true"'
wander "if (n > 2 && n < 6) await new Promise((done) => setTimeout(done, n === 3 ? 900 : 500));" ""
check "   nor do reports that later ones overtake" "$(longest_gap)" '"true,true"'
wander "if (performance.now() < window.__back) throw new TypeError('offline');" "window.__back = performance.now() + 300; move($x, $y);"
check "   and when the last reports fail, the cursor still arrives" "$(sed -n 's/^data: //p' "$CASE_DIR/cursor-events" | jq -c '.args.cursor | select(.name == "Yoshie") | .anchor.from | map(round)' | tail -1)" "[$x,$y]"
wander "window.__tries.push(performance.now()); throw new TypeError('offline');" "window.__still = performance.now();"
check "   a connection that is down is tried about once a second" "$(ask "() => { const tries = window.__tries.filter((at) => at > window.__still + 300).length; return tries > 0 && tries < 4; }")" "true"
kill $watching
visitor eval "() => { const t = document.querySelector('h1').firstChild; getSelection().setBaseAndExtent(t, 2, t, 8); }" >/dev/null 2>&1; settle 0.4
check "   a selection is painted on the same words" "$(js "@bridge return [...CSS.highlights.get('bridge-selection-0')][0].toString() === document.querySelector('h1').textContent.slice(2, 8)")" "true"

visitor eval "() => document.querySelector('.bridge-visitor [data-act=comment]').click()" >/dev/null 2>&1
visitor mousemove "$x" "$y" >/dev/null 2>&1; visitor mousedown >/dev/null 2>&1; visitor mouseup >/dev/null 2>&1; settle 0.2
visitor type "too heavy" >/dev/null 2>&1; visitor press Enter >/dev/null 2>&1; settle 0.6
check "5 the visitor's note carries the name" "$(bridge --pins "$page" | jq -c '[.[] | [.by, .text]]')" '[["Yoshie","too heavy"]]'
check "   and its pin is on the owner's page" "$(js "return document.querySelector('.bridge-pin').title")" "Yoshie: too heavy"
bridge --shot "$CASE_DIR/shots/owner-window.png" >/dev/null 2>&1

visitor close >/dev/null 2>&1; settle 0.8
check "6 when the visitor leaves, the cursor goes" "$(at)" "none"
check "   and the avatar" "$(bridge --state | jq -c '.people')" '[]'
check "   but the pick stays" "$(js "return document.querySelectorAll('.bridge-pick').length")" "1"
finish
