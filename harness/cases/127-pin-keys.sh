#!/bin/bash
source "$(dirname "$0")/../lib.sh"
page="$CASE_DIR/pages/options.html"
printf '<!doctype html><title>Lorem ipsum</title><div class="options"><div data-record="layout" data-value="a"><strong>Lorem</strong></div><div data-record="layout" data-value="b"><strong>Dolor</strong></div></div><p id="text">Ut enim ad minim veniam, quis nostrud exercitation.</p>' > "$page"
repo
(cd "$CASE_DIR/pages" && bridge options.html); wait_ready; settle 0.3
js() { bridge --js "$page" "@bridge $1" | jq -r .; }
pins() { js "return document.querySelectorAll('.bridge-pin').length"; }
key() { js "return !document.activeElement.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', metaKey: $1, bubbles: true, cancelable: true }))"; }

js "document.querySelector('[data-value=a]').focus()" >/dev/null
bridge --do point >/dev/null; settle 0.3
page_mark "$page" "#text"; page_note "$page" "Lorem ipsum"
check "after a note is saved the option focused before has the keyboard again" "$(js "return document.activeElement.dataset.value") $(pins)" "a 1"
check "Command-Return there is left to Send, and drops no pin" "$(key true) $(pins) $(js "return document.querySelectorAll('[data-selected]').length")" "false 1 0"
check "Return picks the option, and drops no pin either" "$(key false) $(pins) $(js "return document.querySelector('[data-selected]')?.dataset.value")" "true 1 a"
page_mark "$page" "#text"
check "a click with the pointer still does" "$(pins) $(js "return !!document.querySelector('.bridge-composer:popover-open')")" "2 true"
finish
