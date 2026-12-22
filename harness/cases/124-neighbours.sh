#!/bin/bash
source "$(dirname "$0")/../lib.sh"
export BRIDGE_SERVE_PORT=$((52000 + RANDOM % 900))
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
check "3 Yoshie opens it with the bar for visitors" "$(wait_for true theirs "return !!document.querySelector('.bridge-visitor')")" "true"
check_json "   and the toolbar leaves Send and Share to the page" "$(yoshie --state)" '[.toolbar[] | select(.id == "send" or .id == "share") | .enabled] | any' "false"
theirs "document.querySelector('[data-value=grid]').click(); document.querySelector('.bridge-visitor [data-act=send]').click(); return 1" >/dev/null
check "   an answer sent there reaches Thomas's agent" "$(inbox "$BRIDGE_SESSION" | grep -c 'Yoshie answered')" "1"
check "   and the page stops waiting on Yoshie" "$(wait_for sent eval 'row | jq -r ".[0][1]"')" "sent"
yoshie --shot "$CASE_DIR/shots/yoshie.png" >/dev/null 2>&1; bridge --shot "$CASE_DIR/shots/thomas.png" >/dev/null 2>&1

kill $proxy; wait $proxy 2>/dev/null
asleep() { theirs "return document.body.textContent.trim()"; }
check "4 while Thomas's Mac sleeps the page says so" "$(wait_for "Thomas’s Mac is asleep. The page opens again when it wakes." asleep)" "Thomas’s Mac is asleep. The page opens again when it wakes."
check_json "   and so does its row" "$(yoshie --state)" '.sidebar[] | select(.project == "person:Thomas") | .bridges[0].subtitle' "Thomas · asleep"
yoshie --shot "$CASE_DIR/shots/asleep.png" >/dev/null 2>&1
python3 "$ROOT/harness/tailnet.py" $door $BRIDGE_SERVE_PORT "yoshie@example.com" "Yoshie" & proxy=$!
check "   and opens again when it wakes" "$(wait_for true theirs "return !!document.querySelector('.bridge-visitor')")" "true"
check "   with Yoshie's pick" "$(wait_for true theirs "return document.querySelector('[data-value=grid]').hasAttribute('data-selected')")" "true"
check "   --share prints the same link for the agent" "$(bridge --share "$page")" "http://localhost:$BRIDGE_SERVE_PORT/p$page"
bridge --do unshare-page >/dev/null
check "5 when Thomas stops sharing it leaves Yoshie's list" "$(wait_for '[]' row)" "[]"
finish
