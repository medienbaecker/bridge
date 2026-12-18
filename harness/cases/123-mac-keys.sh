#!/bin/bash
source "$(dirname "$0")/../lib.sh"
for n in 1 2 3; do printf '<!doctype html><title>Lorem %s</title><h1>Lorem %s</h1><p>Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor.</p><p>Ut enim ad minim veniam quisnostrud.</p>' $n $n > "$CASE_DIR/pages/p$n.html"; done
repo
(cd "$CASE_DIR/pages" && bridge p1.html && bridge p2.html && bridge p3.html); wait_ready; settle 0.4
p1="$CASE_DIR/pages/p1.html"; p2="$CASE_DIR/pages/p2.html"; p3="$CASE_DIR/pages/p3.html"

bridge --do gesture "$p2 60 hold" >/dev/null; settle 0.3
shot swipe-partway >/dev/null || true
bridge --do gesture "$p2 0 release" >/dev/null; settle 0.6
bridge --do gesture "$p2 140" >/dev/null; settle 0.6
shot swipe-trailing >/dev/null || true
check_json "a swipe left opens Cross Off and Remove on the row" "$(bridge --do swipeopen)" '.rowMenu | join(",")' "Remove,Cross Off"
bridge --do gesture "$p2 -100" >/dev/null; settle 0.6
check_json "swiping back closes it" "$(bridge --do swipeopen)" '.rowMenu | join(",")' ""
bridge --do gesture "$p2 -100" >/dev/null; settle 0.6
shot swipe-leading >/dev/null || true
check_json "a swipe right on an unread row opens Read" "$(bridge --do swipeopen)" '.rowMenu | join(",")' "Read"
bridge --do gesture "$p2 100" >/dev/null; settle 0.6
bridge --do gesture "$p1 90" >/dev/null; settle 0.6
shot swipe-selected >/dev/null || true
bridge --do gesture "$p1 -90" >/dev/null; settle 0.6
bridge --do gesture "$p3 -100" >/dev/null; settle 0.6
bridge --do swipeclick 0 >/dev/null; settle 0.5
check_json "clicking Read in the open swipe marks the row read" "$(bridge --state)" '[.sidebar[].bridges[] | select(.location | endswith("p3.html")) | .unread][0]' "false"
check_json "and closes the swipe" "$(bridge --do swipeopen)" '.rowMenu | join(",")' ""
bridge --do select "$p3" >/dev/null; bridge --do menu toggle-unread >/dev/null; settle 0.3
s=$(bridge --state)
check_json "after the app menu come File, Edit, View, Page, Window, Help" "$s" '[.menu[].menu] | reduce .[] as $m ([]; if index($m) then . else . + [$m] end) | map(select(. != "" and . != "Find")) | join(",")' "File,Edit,View,Page,Window,Help"
check_json "Close sits in File" "$s" '[.menu[] | select(.title == "Close") | .menu][0]' "File"
check_json "zoom sits in View" "$s" '[.menu[] | select(.command == "zoom-in") | .menu][0]' "View"
check_json "the Dock shows the waiting count" "$s" '.badge' "3"

bridge --do menu scope-all >/dev/null; settle 0.2
check_json "⌘2 goes to All" "$(bridge --state)" '.projects.scope' "all"
bridge --do menu scope-waiting >/dev/null; settle 0.2
check_json "⌘1 goes back to Waiting" "$(bridge --state)" '.projects.scope' "waiting"

bridge --do select "$p3" >/dev/null; settle 0.2
bridge --do menu next-page >/dev/null; settle 0.2
check_json "Next Page moves down the list" "$(bridge --state)" '.selected | split("/") | last' "p2.html"
bridge --do menu previous-page >/dev/null; settle 0.2
check_json "Previous Page moves back up" "$(bridge --state)" '.selected | split("/") | last' "p3.html"

bridge --do menu toggle-unread >/dev/null; settle 0.2
s=$(bridge --state)
check_json "Mark as Unread brings the dot back without moving the row" "$s" '[.sidebar[].bridges[] | select(.location | endswith("p3.html")) | .unread][0]' "true"
check_json "and the item now offers Mark as Read" "$s" '[.menu[] | select(.command == "toggle-unread") | .title][0]' "Mark as Read"
check_json "the row stays where it was" "$s" '[.bridgesColumn[] | split("/") | last] | join(",")' "p3.html,p2.html,p1.html"
bridge --do menu toggle-unread >/dev/null; settle 0.2

check_json "a row swipes to Unread one way, Remove and Cross Off the other" "$(bridge --do swipe "$p2")" '.rowMenu | join(",")' "Unread,Remove,Cross Off"
check_json "the context menu has no shortcuts, and offers Mark as Unread" "$(bridge --do rowmenu "$p3")" '.rowMenu | join(" / ")' "Open in New Window / Mark as Unread / Cross Off / Reveal in Finder / Remove from List"

bridge --do find-page "quisnostrud" >/dev/null; settle 0.5
s=$(bridge --state)
check_json "⌘F opens a find bar over the page and finds the word" "$s" '[.find.shown, .find.found] | map(tostring) | join(",")' "true,true"
bridge --do find-page "lorem" >/dev/null; settle 0.5
check_json "it counts every match" "$(bridge --state)" '.find.status' "1 of 2"
bridge --do menu find-next >/dev/null; settle 0.3
check_json "⌘G moves to the next" "$(bridge --state)" '.find.status' "2 of 2"
bridge --do menu find-next >/dev/null; settle 0.3
check_json "and wraps to the first" "$(bridge --state)" '.find.status' "1 of 2"
check_json "every match is highlighted in the page" "$(bridge --js "$p3" "return CSS.highlights.get('bridge-find').size + ',' + CSS.highlights.get('bridge-find-current').size")" '.' "2,1"
bridge --do find-page "zzzz" >/dev/null; settle 0.5
check_json "a missing word is not found" "$(bridge --state)" '.find.found' "false"
bridge --do select "$p2" >/dev/null; settle 0.3
check_json "another page closes the find bar" "$(bridge --state)" '.find.shown' "false"

bridge --do search "quisnostrud" >/dev/null; settle 0.3
check_json "searching pages reads their text, not only titles" "$(bridge --state)" '.bridgesColumn | length' "3"
bridge --do searchdown >/dev/null; settle 0.2
check_json "↓ in the search field moves into the results" "$(bridge --state)" '.searchFocused' "false"
bridge --do search "" >/dev/null; settle 0.2

bridge --do select "$p2" >/dev/null; settle 0.2
bridge --do listkey delete >/dev/null; settle 0.3
check_json "Delete in the list crosses off" "$(bridge --state)" '[.sidebar[].bridges[] | select(.location | endswith("p2.html")) | .crossed][0]' "true"
check_json "and the badge counts one fewer" "$(bridge --state)" '.badge' "2"
bridge --do uncross >/dev/null; settle 0.2

bridge --do listkey return >/dev/null; settle 0.5
check_json "Return opens the row in its own window" "$(bridge --state)" '[.pageWindows[] | .location | split("/") | last] | join(",")' "p2.html"
bridge --do closewindow "$p2" >/dev/null; settle 0.3

bridge --do listwidth 300 >/dev/null; settle 0.4
exe="$BRIDGE_DEV_APP/Contents/MacOS/$(ls "$BRIDGE_DEV_APP/Contents/MacOS" | head -1)"
bridge --quit >/dev/null 2>&1; sleep 0.5; "$exe" >/dev/null 2>&1 & sleep 0.3; wait_ready; settle 0.8
check_json "the list column keeps its width across a relaunch" "$(bridge --state)" '.columnWidths[1] | round' "300"

for p in "$p1" "$p2" "$p3"; do bridge --remove "$p" >/dev/null; done; settle 0.4
s=$(bridge --state)
check_json "with nothing selected the page pane says so" "$s" '.emptyPane' "true"
bridge --shot "$CASE_DIR/shots/empty.png" >/dev/null
check "and the last page leaves the pane" "$(python3 -I -c 'import sys
from PIL import Image
im = Image.open(sys.argv[1]).convert("L"); w, h = im.size
print("yes" if min(im.crop((w * 2 // 3, 100, w, h // 3)).getdata()) > 150 else "no")' "$CASE_DIR/shots/empty.png")" "yes"
check_json "and the Dock badge goes away" "$s" '.badge' ""
finish
