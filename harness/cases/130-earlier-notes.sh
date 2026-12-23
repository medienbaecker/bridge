#!/bin/bash
source "$(dirname "$0")/../lib.sh"
export BRIDGE_SERVE_PORT=$((36500 + RANDOM % 400))
export BRIDGE_OWNER="thomas@example.com" BRIDGE_OWNER_NAME="Thomas Example"
door=$((BRIDGE_SERVE_PORT + 500))
page="$CASE_DIR/pages/section.html"
write() { printf '<!doctype html><title>Lorem</title><style>body{margin:0;font:16px/1.5 system-ui} h2,p{margin:16px}</style>%s<h1>Lorem ipsum</h1><p>Dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor.</p>' "$1" > "$page"; }
write '<h2 id="one">Abschnitt</h2><h3 id="two">Donaudampfschifffahrtsgesellschaftskapitänswitwenrente</h3>'
repo
(cd "$CASE_DIR/pages" && bridge section.html 2>/dev/null); wait_ready
bridge --share "$page" >/dev/null
python3 "$ROOT/harness/tailnet.py" $door $BRIDGE_SERVE_PORT "yoshie@example.com" "Yoshie" & proxy=$!
settle 0.4
browser() { command playwright-cli -s="$CASE_NAME" "$@"; }
yoshie() { browser eval "() => { $1 }" 2>/dev/null | sed -n '/### Result/{n;p;}' | jq -r .; }
mac() { bridge --js "$page" "@bridge $1" | jq -r .; }
trap 'browser close >/dev/null 2>&1; kill $proxy 2>/dev/null; bridge --quit >/dev/null 2>&1' EXIT
browser open "http://127.0.0.1:$door/p$page" >/dev/null 2>&1; browser resize 390 760 >/dev/null 2>&1; settle 1
marker="const m = document.querySelector('.bridge-earlier:popover-open'); return m ? m.textContent : 'none'"
rows="return [...document.querySelectorAll('.bridge-earlier-list > div')].map((row) => row.querySelector('p').textContent.slice(0, 12) + ' / ' + row.querySelector('small').textContent.slice(0, 30)).join('; ')"

bridge --do point >/dev/null; settle 0.3
page_mark "$page" "#one"; page_note "$page" "Vom Besitzer"
for n in 1 2; do
  browser run-code "async page => { const on = page.locator('.bridge-visitor [data-act=comment]'); if (await on.getAttribute('aria-pressed') !== 'true') await on.click(); await page.locator('#two').click({ timeout: 5000, position: { x: $((n * 90)), y: 10 } }); await page.locator('.bridge-composer:popover-open textarea').fill('Von Yoshie $n, sed do eiusmod tempor incididunt ut labore'); await page.keyboard.press('Enter'); }" > "$CASE_DIR/pin-$n" 2>&1; settle 0.5
done
check "1 three notes, no marker while their spots are there" "$(bridge --pins "$page" | jq length) $(mac "$marker") $(yoshie "$marker")" "3 none none"
write ''; settle 1.5
check "2 a rewrite takes the spots away: one marker for the owner and one for the visitor" "$(mac "$marker"), $(yoshie "$marker")" "3 earlier notes, 3 earlier notes"
check "   the owner's list says whose they are and what they were on" "$(mac "$rows")" "Vom Besitzer / was on “Abschnitt”; Von Yoshie 1 / Yoshie, was on “Donaudampfschi; Von Yoshie 2 / Yoshie, was on “Donaudampfschi"
check "   the visitor's too, from her side" "$(yoshie "$rows")" "Vom Besitzer / Thomas, was on “Abschnitt”; Von Yoshie 1 / was on “Donaudampfschifffahrts; Von Yoshie 2 / was on “Donaudampfschifffahrts"
browser run-code "async page => { await page.locator('.bridge-earlier').click(); await page.waitForTimeout(300); await page.screenshot({ path: '$CASE_DIR/shots/visitor.png' }); await page.locator('.bridge-earlier-list button').first().click(); }" > "$CASE_DIR/done" 2>&1; settle 0.8
check "3 the visitor's Done takes the owner's note off for both, and for the agent" "$(yoshie "$marker"), $(mac "$marker"), $(bridge --pins "$page" | jq length)" "2 earlier notes, 2 earlier notes, 2"
check "   her list stays open for the next one" "$(yoshie "return String(document.querySelector('.bridge-earlier-list').matches(':popover-open'))")" "true"
mac "document.querySelector('.bridge-earlier').click()" >/dev/null; settle 0.3
shot owner >/dev/null
mac "document.querySelector('.bridge-earlier-list button').click()" >/dev/null; settle 0.8
check "4 the owner's Done takes the visitor's note off for both" "$(yoshie "$marker"), $(mac "$marker"), $(bridge --pins "$page" | jq length)" "1 earlier note, 1 earlier note, 1"
write '<h3 id="two">Donaudampfschifffahrtsgesellschaftskapitänswitwenrente</h3>'; settle 1.5
check "5 when the spot comes back, so does the pin" "$(mac "$marker") $(mac "return getComputedStyle(document.querySelector('.bridge-pin')).display")" "none block"

mac "document.querySelector('.bridge-earlier-list').hidePopover()" >/dev/null
write '<h2 id="one">Abschnitt</h2>'; settle 1
page_mark "$page" "#one"; page_note "$page" "Eigene"; settle 0.3
mac "document.querySelector('.bridge-pin:not([data-away])').click()" >/dev/null; settle 0.3
mac "document.querySelector('.bridge-composer:popover-open textarea').value = 'Eigene, weitergeschrieben'" >/dev/null
write ''; settle 1.2
check "6 a note being written stays open when its spot goes" "$(mac "return document.querySelector('.bridge-composer:popover-open textarea')?.value ?? 'closed'") / $(mac "$marker")" "Eigene, weitergeschrieben / 1 earlier note"
mac "document.querySelector('.bridge-composer:popover-open').hidePopover()" >/dev/null; settle 0.5
check "   closed unsaved, its pin stays in reach instead of going behind the marker" "$(mac "$marker") $(mac "return [...document.querySelectorAll('.bridge-pin')].filter((pin) => getComputedStyle(pin).display !== 'none').length")" "1 earlier note 1"
own=$(bridge --pins "$page" | jq -r '.[] | select(.text == "Eigene") | .id')
mac "document.querySelector('.bridge-pin:not([data-away])').click()" >/dev/null; settle 0.3
yoshie "return fetch('/message?page=' + encodeURIComponent('$page') + '&client=test', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ type: 'note', id: '$own', action: 'done' }) }).then(() => 'sent')" >/dev/null; settle 0.6
check "7 somebody else's Done doesn't take away what is being typed" "$(mac "return document.querySelector('.bridge-composer:popover-open textarea')?.value ?? 'closed'") $(bridge --pins "$page" | jq length)" "Eigene, weitergeschrieben 1"
mac "document.querySelector('.bridge-composer:popover-open [data-act=save]').click()" >/dev/null; settle 0.6
check "   saving it puts the note back for the agent, behind the marker" "$(bridge --pins "$page" | jq -r '.[1].text') / $(mac "$marker") / $(mac "return String(__bridge.writing())")" "Eigene, weitergeschrieben / 2 earlier notes / false"
mac "const late = document.createElement('h2'); late.id = 'one'; late.textContent = 'Abschnitt'; document.body.append(late)" >/dev/null; settle 0.8
check "8 a spot that a script draws later takes its note back" "$(mac "$marker")" "1 earlier note"
mac "document.querySelector('#one').remove()" >/dev/null; settle 0.8
browser run-code "async page => { if (await page.locator('.bridge-earlier-list').isVisible()) await page.keyboard.press('Escape'); await page.locator('.bridge-earlier').click(); await page.keyboard.press('Escape'); }" > "$CASE_DIR/escape" 2>&1; settle 0.3
closed="String(document.querySelector('.bridge-earlier-list').matches(':popover-open')) + ' ' + document.documentElement.hasAttribute('data-bridge-pinning') + ' ' + !!document.querySelector('.bridge-composer:popover-open')"
check "9 while pinning, Escape closes the list and nothing else" "$(yoshie "return $closed")" "false true false"
browser run-code "async page => { await page.locator('.bridge-earlier').click(); await page.mouse.click(30, 600); }" > "$CASE_DIR/outside" 2>&1; settle 0.3
check "   and a click beside it only closes it" "$(yoshie "return $closed")" "false true false"
browser run-code "async page => { await page.locator('.bridge-visitor [data-act=comment]').click(); await page.locator('.bridge-earlier').click(); await page.locator('.bridge-earlier-list button').first().focus(); await page.locator('.bridge-earlier-list button').first().dblclick(); }" > "$CASE_DIR/twice" 2>&1; settle 0.8
check "10 a double click on Done takes one note, and the next Done has the focus" "$(yoshie "$marker") $(yoshie "return document.activeElement.textContent")" "1 earlier note Done"

for n in 1 2 3 4 5 6 7 8 9 10 11 12 13 14; do bridge --js "$page" "@bridge return webkit.messageHandlers.bridge.postMessage({ type: 'pin', anchor: { selector: '#gone', tag: 'h6', classes: [], index: 0, text: 'Abschnitt $n', x: 0, y: 0 }, target: '', text: 'Sed do eiusmod tempor incididunt ut labore et dolore magna aliqua' })" >/dev/null; done
bridge --js "$page" "@bridge return webkit.messageHandlers.bridge.postMessage({ type: 'pin', anchor: { selector: 'button', tag: 'button', classes: [], index: 0, text: 'Done', x: 0, y: 0 }, target: '', text: 'Auf einem Knopf' })" >/dev/null
write '<style>button,div{margin:16px;width:100%%;min-height:60px;text-transform:uppercase} small{display:none} p{color:red;max-width:40px}</style>'; settle 1.5
browser run-code "async page => { await page.emulateMedia({ colorScheme: 'dark' }); if (!await page.locator('.bridge-earlier-list').isVisible()) await page.locator('.bridge-earlier').click({ timeout: 5000 }); await page.waitForTimeout(300); await page.screenshot({ path: '$CASE_DIR/shots/long.png' }); }" > "$CASE_DIR/long" 2>&1
check "11 a long list scrolls inside the window, whatever the page's own styles" "$(yoshie "const l = document.querySelector('.bridge-earlier-list'), r = l.getBoundingClientRect(), m = document.querySelector('.bridge-earlier'); return [l.children.length, l.scrollHeight > l.clientHeight, r.bottom <= innerHeight, l.scrollWidth <= l.clientWidth, m.offsetHeight, getComputedStyle(l.querySelector('small')).display, getComputedStyle(l.querySelector('button')).textTransform].join(' ')")" "16 true true true 28 block none"
finish
