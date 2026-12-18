#!/bin/bash
source "$(dirname "$0")/../lib.sh"
a=$(fixture decision.html); b=$(fixture plan.html); c=$(fixture umlaut.html)
repo
(cd "$CASE_DIR/pages" && bridge decision.html plan.html umlaut.html)
wait_ready
state=$(bridge --do rowmenu "$b")
check_json "a row has a context menu" "$state" '.rowMenu | join(" / ")' "Open in New Window / Mark as Read / Cross Off / Reveal in Finder / Remove from List"
bridge --do select "$b" >/dev/null; bridge --do cross >/dev/null
check_json "a crossed row offers Uncross" "$(bridge --do rowmenu "$b")" '.rowMenu[2]' "Uncross"
bridge --do uncross >/dev/null
bridge --do select "$a" >/dev/null; bridge --do select-add "$b" >/dev/null
check_json "the menu names the count" "$(bridge --do rowmenu "$b")" '.rowMenu[0:3] | join(" / ")' "Open 2 Bridges in New Windows / Mark as Unread / Cross Off 2 Bridges"
state=$(bridge --do cross)
check_json "Cross Off acts on every selected row and leaves the third alone" "$state" '[.sidebar[].bridges[] | select(.crossed | not) | .title] | join(" / ")' "Umlaute — Test"
snap crossed "Two rows crossed in one go"
bridge --do select "$c" >/dev/null
state=$(bridge --do remove)
check_json "remove acts on the selected row" "$state" '[.sidebar[].bridges[].location] | index("'"$c"'")' "null"

# The seam: a right-click NSEvent at a row's location, through the override
# AppKit calls, targets the row under the cursor, not the selection; and empty
# space below the rows yields no menu.
(cd "$CASE_DIR/pages" && bridge umlaut.html); wait_ready
bridge --do select "$a" >/dev/null
state=$(bridge --do rowmenu-at "$b")
check_json "a right-click event on an unselected row targets that row and offers its menu" "$state" '"\(.rowMenuTargets[0]) \(.rowMenu | length > 0)"' "$b true"
check_json "a right-click in empty space yields no menu" "$(bridge --do rowmenu-at empty)" '.rowMenu | length' "0"
finish
