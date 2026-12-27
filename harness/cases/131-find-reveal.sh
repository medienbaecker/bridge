#!/bin/bash
source "$(dirname "$0")/../lib.sh"
cat > "$CASE_DIR/pages/find.html" <<'HTML'
<!doctype html><title>Lorem</title>
<style>
  .clamp { display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 2; overflow: hidden; width: 200px; }
  .ellipsis { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; width: 200px; }
  .scroller { height: 100px; overflow: auto; }
  .none { display: none; }
  .label { position: absolute; width: 1px; height: 1px; overflow: hidden; clip-path: inset(50%); }
  .unclamped { display: -webkit-box; -webkit-box-orient: vertical; overflow: hidden; }
  .boxed { max-height: 40px; }
  .fixed { position: fixed; top: 5px; right: 0; }
  .tall { height: 1600px; }
</style>
<section id="found" hidden="until-found"><p>Lorem alpha ipsum <span class="none">alpha</span></p></section>
<p id="plain">Lorem alpha ipsum</p>
<p id="first" class="clamp">Lorem alpha ipsum</p>
<p id="clamp" class="clamp">Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor incididunt ut labore et dolore alpha aliqua.</p>
<p id="ellipsis" class="ellipsis">Lorem ipsum dolor sit amet, consectetur adipiscing alpha elit</p>
<div class="tall"></div>
<details id="details"><summary>More</summary><p>Lorem alpha ipsum</p></details>
<div id="scroller" class="scroller"><div class="tall"></div><p>Lorem alpha ipsum</p></div>
<p>Lorem <span class="label">alpha</span> <span style="visibility: hidden">alpha</span></p>
<div id="rewritten" hidden="until-found"><p>Lorem omega ipsum</p></div>
<p id="unclamped" class="unclamped">Lorem kappa ipsum</p>
<div id="fixed" class="fixed">Lorem sigma ipsum</div>
<div id="boxed" class="clamp boxed">Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor incididunt ut labore theta et dolore.</div>
<p id="before" class="none">Lorem delta ipsum</p>
<div id="shows" hidden="until-found"><p>Lorem delta ipsum</p></div>
<div id="replaced" hidden="until-found"><p>Lorem gamma ipsum</p></div>
<div id="later" hidden="until-found"><p>Lorem zeta ipsum</p></div>
<script>
  window.matches = [];
  document.addEventListener('beforematch', ({ target }) => {
    matches.push(target.id);
    if (target.id === 'rewritten') target.innerHTML = '<p>Lorem ipsum <b>omega</b></p>';
    if (target.id === 'shows') before.className = '';
    if (target.id === 'replaced' && matches.filter((id) => id === 'replaced').length === 1) target.outerHTML = target.outerHTML;
    if (target.id === 'later') Promise.resolve().then(() => { target.innerHTML = '<p>Lorem ipsum <b>zeta</b></p>'; });
  });
</script>
HTML
repo
page="$CASE_DIR/pages/find.html"
(cd "$CASE_DIR/pages" && bridge find.html); wait_ready; settle 0.4
status() { bridge --state | jq -r '.find.status'; }
next() { bridge --do menu find-next >/dev/null; settle 0.3; }
seen() {
  local at; at=$(bridge --js "$page" "
    const [range] = CSS.highlights.get('bridge-find-current'), word = range.getBoundingClientRect();
    return [range.startContainer.parentElement.closest('[id]').id, word.left, word.top, word.right, word.bottom].join(' ')" | jq -r .)
  bridge --shot "$CASE_DIR/shots/${at%% *}.png" >/dev/null
  echo "${at%% *} $(python3 -I - "$CASE_DIR/shots/${at%% *}.png" "$(bridge --state | jq -r '"\(.backingScale) \(.pageX) \(.pageY)"')" "${at#* }" <<'PY'
import sys
from PIL import Image
scale, page_x, page_y = map(float, sys.argv[2].split())
left, top, right, bottom = map(float, sys.argv[3].split())
box = [round(v * scale) for v in (page_x + left, page_y + top, page_x + right, page_y + bottom)]
image = Image.open(sys.argv[1]).convert("RGB")
pixels = [image.getpixel((x, y)) for x in range(box[0], box[2]) for y in range(box[1], box[3])]
yellow = sum(1 for r, g, b in pixels if r > 235 and 195 < g < 230 and b < 60)
print("yellow" if pixels and yellow > len(pixels) * 0.4 else "plain")
PY
)"
}

bridge --do find-page alpha >/dev/null; settle 0.5
check "hidden and closed text is counted, invisible text is not, and typing starts at the first visible hit" "$(status)" "2 of 7"
check_json "typing reveals nothing while a visible hit exists" "$(bridge --js "$page" "return matches.length + ',' + found.hidden")" '.' "0,until-found"
next; check "a hit on the visible lines of a clamp lights up" "$(status), $(seen)" "3 of 7, first yellow"
next; check "a hit below a line clamp is in view" "$(status), $(seen)" "4 of 7, clamp yellow"
next; check "a hit behind an ellipsis is in view" "$(status), $(seen)" "5 of 7, ellipsis yellow"
check_json "and the clamp before it is back" "$(bridge --js "$page" "return document.getElementById('clamp').scrollHeight > document.getElementById('clamp').clientHeight")" '.' "true"
next; check "closed details open for their hit" "$(status), $(seen)" "6 of 7, details yellow"
next; check "a scroll box scrolls to its hit" "$(status), $(seen)" "7 of 7, scroller yellow"
next; check "until-found text is revealed for its hit" "$(status), $(seen)" "1 of 7, found yellow"
check_json "after one beforematch from the hidden element" "$(bridge --js "$page" "return matches.join() + ',' + found.hasAttribute('hidden')")" '.' "found,false"
next; next; bridge --do find-page omega >/dev/null; settle 0.5
check "a page that redraws in answer to beforematch keeps the hit" "$(status), $(seen)" "1 of 1, rewritten yellow"
hit() { bridge --do find-page "$1" >/dev/null; settle 0.5; }
hit kappa; check "a -webkit-box without a clamp lights up" "$(seen)" "unclamped yellow"
hit delta; check "a page that shows an earlier hit in answer keeps the one it was asked for" "$(status), $(seen)" "2 of 2, shows yellow"
hit gamma; check "a hidden element that replaces itself is still revealed" "$(status), $(seen)" "1 of 1, replaced yellow"
hit zeta; check "a page that redraws a moment later keeps the hit" "$(status), $(seen)" "1 of 1, later yellow"
hit theta; check "a clamp with a height of its own scrolls to its hit" "$(seen)" "boxed yellow"
bridge --js "$page" "scrollTo(0, 700)" >/dev/null; hit sigma
check_json "a hit in a fixed box leaves the page where it is, and the clamp scrolls back" "$(bridge --js "$page" "return scrollY + ',' + document.getElementById('boxed').scrollTop")" '.' "700,0"
bridge --do find-page zzzz >/dev/null; settle 0.3; next
check "a missing word stays not found on the next step" "$(status)" "Not found"
bridge --do find-page alpha >/dev/null; settle 0.3; next
other=$(fixture "$(ls "$ROOT/harness/fixtures" | grep -m1 '\.html$')"); bridge "$other" >/dev/null; settle 0.4; bridge --do select "$other" >/dev/null; settle 0.4
check_json "closing the bar leaves nothing behind in the page" "$(bridge --js "$page" "return document.querySelectorAll('[data-bridge-find]').length + CSS.highlights.size")" '.' "0"
finish
