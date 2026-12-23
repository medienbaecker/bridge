#!/bin/bash
source "$(dirname "$0")/../lib.sh"
export BRIDGE_SERVE_PORT=$((32000 + RANDOM % 900))
export BRIDGE_OWNER="thomas@example.com" BRIDGE_OWNER_NAME="Thomas"
door=$((BRIDGE_SERVE_PORT + 1000))
page=$(fixture decision.html)
repo
claude_session "$BRIDGE_SESSION"
mkdir -p "$CASE_DIR/yoshie/state" "$CASE_DIR/yoshie/pages"
echo "<!doctype html><html><head><title>Yoshie's own</title></head><body><h1>Own</h1></body></html>" > "$CASE_DIR/yoshie/pages/own.html"
yoshie() {
  XDG_STATE_HOME="$CASE_DIR/yoshie/state" BRIDGE_CLAUDE_SESSIONS="$CASE_DIR/yoshie/claude" BRIDGE_SERVE_PORT=$((BRIDGE_SERVE_PORT + 2000)) \
    BRIDGE_OWNER="yoshie@example.com" BRIDGE_OWNER_NAME="Yoshie" BRIDGE_NEIGHBOURS="http://127.0.0.1:$door" BRIDGE_SESSION="yoshie-$CASE_NAME" bridge "$@"
}
trap 'kill $proxy 2>/dev/null; yoshie --quit >/dev/null 2>&1; bridge --quit >/dev/null 2>&1' EXIT
(cd "$CASE_DIR/pages" && bridge decision.html 2>/dev/null); wait_ready
python3 "$ROOT/harness/tailnet.py" $door $BRIDGE_SERVE_PORT "yoshie@example.com" "Yoshie" & proxy=$!
(cd "$CASE_DIR/yoshie/pages" && yoshie own.html 2>/dev/null)
settle 0.8
row() { yoshie --state | jq -c '[.sidebar[] | select(.project == "person:Thomas") | .bridges[] | [.title, .status, .subtitle, .unread]]'; }
wait_for() { local want="$1" i; shift; for i in $(seq 1 80); do [ "$("$@")" = "$want" ] && break; sleep 0.1; done; "$@"; }
check "1 nothing of Thomas's shows before the page is shared" "$(row)" "[]"
bridge --do share >/dev/null; settle 0.2
check "2 Share marks the page and copies its link" "$(bridge --state | jq -r .shareLink)" "http://localhost:$BRIDGE_SERVE_PORT/p$page"
check "   it appears in Yoshie's Bridge by itself" "$(wait_for '[["Card layout for the archive","open","Thomas",true]]' row)" '[["Card layout for the archive","open","Thomas",true]]'
check_json "   under Thomas in the left column" "$(yoshie --state)" '[.projects.rows[] | select(.name == "Thomas")] | length' "1"
check_json "   as one waiting on Yoshie, beside the own page" "$(yoshie --state)" '.projects.rows[] | select(.key == "waiting") | .count' "2"
check "   and is not passed on to Yoshie's own visitors" "$(curl -s "http://localhost:$((BRIDGE_SERVE_PORT + 2000))/list.json" | jq -c '[.pages[].title]')" "[\"Yoshie's own\"]"

remote="http://127.0.0.1:$door/p$page"
yoshie --do select "$remote" >/dev/null
theirs() { yoshie --js "$remote" "$1" 2>/dev/null | jq -r 'if type == "string" then . else tojson end'; }
button() { yoshie --state | jq -r ".toolbar[] | select(.id == \"$1\") | .$2"; }
check "3 Yoshie opens it and the toolbar's Send works" "$(wait_for true button send enabled)" "true"
check "   Share does not" "$(button share enabled)" "false"
check "   and the page brings no bar of its own" "$(theirs "return !!document.querySelector('.bridge-visitor')")" "false"
yoshie --do point >/dev/null
pinning() { theirs "return document.documentElement.hasAttribute('data-bridge-pinning')"; }
check "   Point pins on the page" "$(wait_for true pinning) $(button point toolTip)" "true Stop pinning notes on this page"
theirs "const el = document.querySelector('h1'), r = el.getBoundingClientRect(), at = { bubbles: true, cancelable: true, clientX: r.left + 20, clientY: r.top + r.height / 2, button: 0, buttons: 1 }; el.dispatchEvent(new PointerEvent('pointerdown', at)); el.dispatchEvent(new PointerEvent('pointerup', at)); el.dispatchEvent(new MouseEvent('click', at)); return 1" >/dev/null; settle 0.3
theirs "const box = document.querySelector('.bridge-composer:popover-open textarea'); box.value = 'Lorem ipsum'; box.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true })); return 1" >/dev/null; settle 0.5
check "   a note written there reaches Thomas's page" "$(bridge --pins "$page" | jq -c 'map([.element, .text])')" '[["h1","Lorem ipsum"]]'
theirs "document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true, cancelable: true })); return 1" >/dev/null
check "   and Escape in the page releases the button" "$(wait_for "Pin notes on this page" button point toolTip)" "Pin notes on this page"
check "   Thomas's face is in the toolbar" "$(yoshie --state | jq -c .people)" '["Thomas"]'
yoshie --do select "$CASE_DIR/yoshie/pages/own.html" >/dev/null; settle 0.4
yoshie --do select "$remote" >/dev/null; settle 0.4
check "   and is still there after a look at another page" "$(yoshie --state | jq -c .people)" '["Thomas"]'
theirs "document.querySelector('[data-value=grid]').click(); return 1" >/dev/null; settle 0.3
yoshie --do send >/dev/null
check "   Send shows as sent" "$(wait_for Sent button send label) $(button send toolTip)" "Sent Sent"
check "   an answer sent there reaches Thomas's agent" "$(inbox "$BRIDGE_SESSION" | grep -c 'Yoshie answered')" "1"
check "   and the page stops waiting on Yoshie" "$(wait_for sent eval 'row | jq -r ".[0][1]"')" "sent"
theirs "webkit.messageHandlers.toolbar.postMessage({ here: [{ name: 'Lorem', index: -1, devices: [] }] }); return 1" >/dev/null; settle 0.3
check "   a colour that does not exist shows no face" "$(yoshie --state | jq -c .people)" "[]"
yoshie --js "$remote" "location.reload(); return 1" >/dev/null 2>&1
check "   and a reload brings the toolbar back" "$(wait_for '["Thomas"]' eval 'yoshie --state | jq -c .people') $(wait_for Sent button send label)" '["Thomas"] Sent'
yoshie --shot "$CASE_DIR/shots/yoshie.png" >/dev/null 2>&1; bridge --shot "$CASE_DIR/shots/thomas.png" >/dev/null 2>&1

kill $proxy; wait $proxy 2>/dev/null
asleep() { theirs "return document.body.textContent.trim()"; }
check "4 while Thomas's Mac sleeps the page says so" "$(wait_for "Thomas’s Mac is asleep. The page opens again when it wakes." asleep)" "Thomas’s Mac is asleep. The page opens again when it wakes."
check_json "   and so does its row" "$(yoshie --state)" '.sidebar[] | select(.project == "person:Thomas") | .bridges[0].subtitle' "Thomas · asleep"
yoshie --shot "$CASE_DIR/shots/asleep.png" >/dev/null 2>&1
python3 "$ROOT/harness/tailnet.py" $door $BRIDGE_SERVE_PORT "yoshie@example.com" "Yoshie" & proxy=$!
check "   and opens again when it wakes" "$(wait_for true button send enabled)" "true"
check "   with Yoshie's pick" "$(wait_for true theirs "return document.querySelector('[data-value=grid]').hasAttribute('data-selected')")" "true"
check "   --share prints the same link for the agent" "$(bridge --share "$page")" "http://localhost:$BRIDGE_SERVE_PORT/p$page"
bridge --do unshare-page >/dev/null
check "5 when Thomas stops sharing it leaves Yoshie's list" "$(wait_for '[]' row)" "[]"
finish
