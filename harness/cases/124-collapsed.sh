#!/bin/bash
source "$(dirname "$0")/../lib.sh"
for n in 1 2 3; do printf '<!doctype html><title>Lorem ipsum %s</title><h1>Lorem ipsum %s</h1><p>Lorem ipsum dolor sit amet.</p>' $n $n > "$CASE_DIR/pages/p$n.html"; done
repo
(cd "$CASE_DIR/pages" && bridge p1.html && bridge p2.html && bridge p3.html); wait_ready; settle 0.4

bridge --do sidebar >/dev/null
for i in 1 2 3 4 5 6; do bridge --shot "$CASE_DIR/shots/hiding-$i.png" >/dev/null; done
settle 0.6
s=$(bridge --state)
check_json "with the sidebar hidden the search field keeps room for its placeholder" "$s" '.searchWidth >= 150' "true"
check_json "and the list column widens to hold search and compose" "$s" '.columnWidths[1] >= 360' "true"
check_json "the title still starts over the page column" "$s" '.documentTitleX >= .pageX' "true"

bridge --do sidebar >/dev/null
for i in 1 2 3 4 5 6; do bridge --shot "$CASE_DIR/shots/showing-$i.png" >/dev/null; done
settle 0.6
check_json "with the sidebar back the search still ends before the compose button's room" "$(bridge --state)" '.searchWidth >= 150' "true"
finish
