#!/bin/bash
source "$(dirname "$0")/../lib.sh"
P="$CASE_DIR/pages"
cat > "$P/cards.html" <<'HTML'
<!doctype html><title>Card layout</title><h1>Card layout</h1>
<div class="options">
<div data-record="layout" data-value="grid"><strong>Grid</strong> Three columns at desktop.</div>
<div data-record="layout" data-value="list"><strong>List</strong> One entry per row.</div>
<div data-record="layout" data-value="masonry"><strong>Masonry with a rather long name that keeps going</strong> Lorem ipsum.</div>
</div>
HTML
cat > "$P/radios.html" <<'HTML'
<!doctype html><title>Radios</title>
<fieldset class="options"><legend>Pick</legend>
<div><input type="radio" name="c" id="a" value="a" data-record="choice"><label for="a">Option A</label><span>Lorem.</span></div>
<div><input type="radio" name="c" id="b" value="b" data-record="choice"><label for="b">Option B</label><span>Ipsum.</span></div>
</fieldset>
HTML
cat > "$P/two.html" <<'HTML'
<!doctype html><title>Two questions</title>
<div data-record="x" data-value="1"><strong>One</strong></div><div data-record="x" data-value="2"><strong>Two</strong></div>
<div data-record="y" data-value="1"><strong>One</strong></div><div data-record="y" data-value="2"><strong>Two</strong></div>
HTML
{ echo '<!doctype html><title>Seven</title>'; for n in 1 2 3 4 5 6 7; do echo "<div data-record=\"n\" data-value=\"$n\"><strong>N$n</strong></div>"; done; } > "$P/seven.html"
printf '<!doctype html><title>Text</title><textarea data-record="text"></textarea>' > "$P/text.html"
repo
offers() { (cd "$P" && bridge "$1"); bridge --do select "$P/$1" >/dev/null; wait_ready; settle 0.8; bridge --state | jq -c '.offers'; }

check "option cards offer their headings, long ones cut" "$(offers cards.html)" '[["grid","Grid"],["list","List"],["masonry","Masonry with a rather long name that kee"]]'
check "radios offer their labels" "$(offers radios.html)" '[["a","Option A"],["b","Option B"]]'
check "two questions offer nothing" "$(offers two.html)" '[]'
check "seven options offer nothing" "$(offers seven.html)" '[]'
check "a text field offers nothing" "$(offers text.html)" '[]'

offers cards.html >/dev/null
unread() { bridge --state | jq -r '[.sidebar[].bridges[] | select(.location | endswith("cards.html")) | .unread][0]'; }
bridge --do menu "Mark as Unread" >/dev/null; settle 0.3
check "unread before the button" "$(unread)" "true"
bridge --do banner-answer list >/dev/null; settle 0.6
read=$(bridge --read "$P/cards.html")
check_json "the button records its option" "$read" '.answers.layout' "list"
check_json "and sends" "$read" '.status' "sent"
check_json "the page shows it chosen" "$(bridge --js "$P/cards.html" "return document.querySelector('[data-value=list]').hasAttribute('data-selected')")" '.' "true"
check "and it is read" "$(unread)" "false"
finish
