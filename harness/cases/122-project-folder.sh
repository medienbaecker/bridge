#!/bin/bash
source "$(dirname "$0")/../lib.sh"
work="$CASE_DIR/work"; mkdir -p "$work/site"
(cd "$work/site" && git init -q . && printf '<!doctype html><title>Site</title><p>s</p>' > s.html && git add -A && git -c user.name=t -c user.email=t@t commit -qm s)
(cd "$work/site" && bridge s.html); wait_ready; settle 0.3
pages="$XDG_STATE_HOME/bridge/pages"; mkdir -p "$pages/Client"
printf '<!doctype html><title>Client offer</title><p>c</p>' > "$pages/Client/offer.html"
(cd "$work" && bridge "$pages/Client/offer.html"); settle 0.4
project() { bridge --state | jq -r --arg l "$1" '.sidebar[] | select(any(.bridges[]; .location == $l)) | .project | split("/") | last' | head -1; }
check "a page from a folder of projects is filed under its pages folder" "$(project "$pages/Client/offer.html")" "Client"
check "projects are listed by name" "$(bridge --state | jq -r '[.projects.rows[] | select(.key|startswith("project:")) | .name] | join(" ")')" "Client Site"
finish
