#!/bin/bash
source "$(dirname "$0")/../lib.sh"
export BRIDGE_SERVE_PORT=$((40000 + RANDOM % 900))
export BRIDGE_OWNER="thomas@example.com" BRIDGE_OWNER_NAME="Thomas Example"
door=$((BRIDGE_SERVE_PORT + 1000))
page=$(fixture live.html)
repo
(cd "$CASE_DIR/pages" && bridge live.html 2>/dev/null); wait_ready
bridge --share "$page" >/dev/null
python3 "$ROOT/harness/tailnet.py" $door $BRIDGE_SERVE_PORT "yoshie@example.com" "Yoshie" & proxy=$!
settle 0.4
browser() { local name=$1; shift; command playwright-cli -s="$CASE_NAME-$name" "$@"; }
look() { browser $1 eval "() => look()" 2>/dev/null | sed -n '/### Result/{n;p;}' | jq -r .; }
mac() { bridge --js "$page" "$1" | jq -r 'if type == "string" then . else tojson end'; }
trap 'for name in phone late yoshie; do browser $name close >/dev/null 2>&1; done; kill $proxy 2>/dev/null; bridge --quit >/dev/null 2>&1' EXIT
browser phone open "http://localhost:$BRIDGE_SERVE_PORT/p$page" >/dev/null 2>&1; browser phone resize 390 760 >/dev/null 2>&1
browser yoshie open "http://127.0.0.1:$door/p$page" >/dev/null 2>&1; browser yoshie resize 900 760 >/dev/null 2>&1; settle 1

browser phone run-code "async page => {
  await page.locator('#count').focus(); await page.keyboard.press('ArrowRight'); await page.keyboard.press('ArrowRight');
  await page.locator('#screen').focus(); await page.keyboard.press('p');
  await page.locator('#dark').click();
  await page.locator('#name').pressSequentially('Mia');
  await page.locator('#more').click(); await page.waitForTimeout(150);
  await page.locator('.piece').nth(1).click();
  await page.locator('summary').click();
  await page.locator('#inner').click();
  const box = await page.locator('#track').boundingBox();
  await page.mouse.move(box.x + 10, box.y + 10); await page.mouse.down(); await page.mouse.move(box.x + 60, box.y + 10, { steps: 4 }); await page.mouse.move(box.x + 140, box.y + 10, { steps: 8 }); await page.mouse.up();
  await page.locator('#strip').evaluate((el) => { el.scrollLeft = 300; });
}" >/dev/null 2>&1; settle 1.2
all="7 Phone true Mia narrow+wide 7 3 true on"
check "1 what the phone did" "$(look phone)" "$all"
check "   happens on the Mac" "$(mac "return look()")" "$all"
check "   and at Yoshie's" "$(look yoshie)" "$all"
check "2 the pick is the owner's" "$(bridge --read "$page" | jq -c '.answers')" '{"layout":"grid"}'
check "   and nobody else's" "$(bridge --read "$page" | jq -c '.people.Yoshie.answers // {}')" '{}'
browser late open "http://localhost:$BRIDGE_SERVE_PORT/p$page" >/dev/null 2>&1; settle 1.5
check "3 a device that comes later catches up" "$(look late)" "$all"
browser yoshie run-code "async page => { await page.locator('.piece').first().click(); await page.locator('#dark').click(); await page.locator('#more').click(); }" >/dev/null 2>&1; settle 0.8
all="7 Phone false Mia wide+wide+narrow 7 3 true on"
check "4 what Yoshie does happens on the Mac" "$(mac "return look()")" "$all"
check "   on the phone" "$(look phone)" "$all"
check "   and at the latecomer's" "$(look late)" "$all"
check "   once at Yoshie's own" "$(look yoshie)" "$all"
check "   without becoming the owner's answer" "$(bridge --read "$page" | jq -c '.answers')" '{"layout":"grid"}'

spot=$(mac "document.querySelector('.piece').scrollIntoView({ block: 'center' }); const box = document.querySelector('.piece').getBoundingClientRect(); return [box.left + box.width / 2, box.top + box.height / 2].map(Math.round).join(' ')")
bridge --do click "$spot" >/dev/null; settle 0.8
all="7 Phone false Mia narrow+wide+narrow 7 3 true on"
check "5 a click in the Mac's window happens there" "$(mac "return look()")" "$all"
check "   and on the phone" "$(look phone)" "$all"

browser phone run-code "async page => {
  const spot = async (n) => { const box = await page.locator('#sorted > div').nth(n).boundingBox(); return [box.x + 60, box.y + box.height / 2]; };
  for (const pass of [1, 2]) { const from = await spot(0), to = await spot(2); await page.mouse.move(...from); await page.mouse.down(); await page.mouse.move(...from.map((value, index) => value + (to[index] - value) / 2), { steps: 4 }); await page.mouse.move(...to, { steps: 4 }); await page.waitForTimeout(150); await page.mouse.up(); }
  for (const word of ['a', 'b']) { await page.locator('#word').fill(word); await page.locator('#keep').click(); }
}" >/dev/null 2>&1; settle 1
all=$(browser phone eval "() => sorted()" 2>/dev/null | sed -n 2p | tr -d '"')
check "6 dragging in a list sorts it" "$all" "Green Red Blue ab"
check "   on the Mac too" "$(mac "return sorted()")" "$all"
browser late goto "http://localhost:$BRIDGE_SERVE_PORT/p$page" >/dev/null 2>&1; settle 1.5
check "   and for a device that comes later, step by step" "$(browser late eval "() => sorted()" 2>/dev/null | sed -n 2p | tr -d '"')" "$all"

mantine=$(fixture controls.jsx); cp "$ROOT/harness/fixtures/controls.data.json" "$CASE_DIR/pages/"
(cd "$CASE_DIR/pages" && bridge controls.jsx 2>/dev/null); bridge --do select "$mantine" >/dev/null; wait_ready
browser late goto "http://localhost:$BRIDGE_SERVE_PORT/p$mantine" >/dev/null 2>&1; settle 2
browser late run-code "async page => {
  page.setDefaultTimeout(3000); await page.getByRole('switch').click({ force: true }); await page.getByText('list', { exact: true }).click({ force: true });
  await page.getByRole('slider').first().focus(); await page.keyboard.press('ArrowRight');
  await page.getByRole('textbox', { name: 'Name' }).pressSequentially('Mia');
}" >/dev/null 2>&1; settle 1
state="return [document.querySelector('[role=switch]').checked, document.querySelector('input[value=list]').checked, document.querySelector('[role=slider]').getAttribute('aria-valuenow'), document.querySelector('[data-record=name]').value ?? document.querySelector('[data-record=name] input').value].join(' ')"
check "7 a Mantine page keeps up too" "$(bridge --js "$mantine" "$state" | jq -r .)" "true true 13 Mia"
check "   and records each answer once" "$(bridge --read "$mantine" | jq -c '[.answers.dark, .answers.view, .answers.size, .answers.name]')" '[true,"list",13,"Mia"]'
finish
