#!/bin/bash
source "$(dirname "$0")/../lib.sh"
export BRIDGE_SERVE_PORT=$((35000 + RANDOM % 900))
export BRIDGE_OWNER="thomas@example.com" BRIDGE_OWNER_NAME="Thomas"
door=$((BRIDGE_SERVE_PORT + 1000))
page="$CASE_DIR/pages/long.html"
python3 - "$page" <<'P'
import sys
rows = "".join(f'<p id="row{n}" style="height: 40px"></p>' for n in range(120))
open(sys.argv[1], "w").write(f'''<!doctype html><html><head><title>Long</title></head><body><h1>Long</h1>
<div class="options"><div data-record="pick" data-value="a" id="a"><strong>Donaudampfschifffahrtsgesellschaft</strong></div><div data-record="pick" data-value="b"><strong>B</strong></div></div>
<label>Radius <input type="range" data-record="radius" min="0" max="24" value="8"></label><textarea data-record="words"></textarea>{rows}</body></html>''')
P
repo
claude_session "$BRIDGE_SESSION"
(cd "$CASE_DIR/pages" && bridge long.html); wait_ready
bridge --share "$page" >/dev/null
people=(yoshie:Yoshie:1 mika:Mika:2)
proxies=()
for person in "${people[@]}"; do
  IFS=: read -r login name n <<< "$person"
  python3 "$ROOT/harness/tailnet.py" $((door + n)) $BRIDGE_SERVE_PORT "$login@example.com" "$name" & proxies+=($!)
done
trap 'kill "${proxies[@]}" 2>/dev/null; bridge --quit >/dev/null 2>&1' EXIT
settle 0.4
quoted=$(python3 -c 'import sys,urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$page")
for n in 1 2; do curl -sN --retry 5 --retry-connrefused "http://127.0.0.1:$((door + n))/events?page=$quoted&client=c$n" >/dev/null & proxies+=($!); done
settle 0.5
post() { curl -s -m 5 -X POST -H 'Content-Type: application/json' --data "$(jq -c '.at = (now * 1000) | if .anchor then .anchor.from = [.anchor.x * 1000, (.anchor.selector | gsub("[^0-9]"; "") | tonumber? // 0) * 40] else . end' <<< "$2")" "http://127.0.0.1:$((door + $1))/message?page=$quoted&client=c$1" >/dev/null; }
js() { bridge --js "$page" "$1" | jq -r 'if type == "string" then . else tojson end'; }
pointer() { post "$1" "{\"type\":\"cursor\",\"anchor\":{\"selector\":\"#$2\",\"tag\":\"${3:-p}\",\"classes\":[],\"index\":0,\"text\":\"\",\"x\":0.5,\"y\":0.5,\"size\":[1000,40],\"dx\":0,\"dy\":0,\"width\":1000},\"selection\":null}"; settle 0.3; }
arrows() { js "@bridge return [...document.querySelectorAll('.bridge-cursor')].map((c) => c.textContent + ':' + (c.hidden ? 'hidden' : c.dataset.off || 'here')).sort().join(' ')"; }

js "@bridge window.__first = null; new MutationObserver((_, watch) => { const c = document.querySelector('.bridge-cursor'); if (!c?.style.translate) return; watch.disconnect(); requestAnimationFrame(() => { __first = Math.round(c.getBoundingClientRect().left) > 20; }); }).observe(document.documentElement, { childList: true, subtree: true, attributes: true }); return 1" >/dev/null
pointer 1 row3; pointer 2 row110
check "0 someone new appears in place, not flying in from the corner" "$(js "@bridge return __first")" "true"
check "1 a cursor in view is an arrow, one further down waits at the edge" "$(arrows)" "Mika:down Yoshie:here"
snap edge "Mika is further down the page"
check "   each in their own colour" "$(js "@bridge return new Set([...document.querySelectorAll('.bridge-cursor')].map((c) => c.style.getPropertyValue('--bridge-person'))).size")" "2"
framed() { js "@bridge const f = document.querySelector('.bridge-following'), mika = [...document.querySelectorAll('.bridge-cursor')].find((c) => c.textContent === 'Mika'), box = f?.getBoundingClientRect(); return !!box?.width && box.width === document.documentElement.clientWidth && f.style.getPropertyValue('--bridge-person') === mika.style.getPropertyValue('--bridge-person')"; }
check "   and no frame while you follow nobody" "$(framed)" "false"
js "@bridge [...document.querySelectorAll('.bridge-cursor')].find((c) => c.textContent === 'Mika').click(); return 1" >/dev/null; settle 1
check "2 clicking the edge arrow goes there" "$(arrows)" "Mika:here Yoshie:up"
pointer 2 row40; settle 0.8
check "   with a frame in their colour" "$(framed)" "true"
snap following "Following Mika"
label() { js "@bridge const l = document.querySelector('.bridge-following button'), box = l.getBoundingClientRect(); return [l.textContent, innerHeight - box.bottom, document.elementFromPoint(box.left + box.width / 2, box.top + 5) === l].join()"; }
check "   whose label says who, at the bottom edge" "$(label)" "Following Mika,3,true"
js "@bridge __bridge.point({ id: 'below', name: 'Below', colour: 5, anchor: { selector: '#row115', tag: 'p', classes: [], index: 0, text: '', x: 0.5, y: 0.5, size: [1000, 40], dx: 0, dy: 0, width: 1000, from: [500, 4600] }, selection: null, at: Date.now() }); return 1" >/dev/null; settle 0.6
check "   a name waiting at the bottom stands above the label" "$(js "@bridge const [name, label] = [[...document.querySelectorAll('.bridge-cursor')].find((c) => c.textContent === 'Below'), document.querySelector('.bridge-following button')]; return [name.dataset.off, name.getBoundingClientRect().bottom < label.getBoundingClientRect().top].join()")" "down,true"
js "@bridge __bridge.point({ id: 'below', gone: true }); return 1" >/dev/null
check "   and follows from then on" "$(arrows | grep -o 'Mika:here')" "Mika:here"
js "dispatchEvent(new WheelEvent('wheel', { deltaY: 10 })); return 1" >/dev/null
check "   until you scroll yourself" "$(js "@bridge return __bridge.following()")" "null"
check "   and the frame goes" "$(framed)" "false"
js "scrollTo(0, 0); return 1" >/dev/null; settle 0.5
js "@bridge __bridge.visit(__bridge.here().find((person) => person.name === 'Mika').devices); return 1" >/dev/null; settle 1
check "   clicking someone's avatar goes there too" "$(arrows | grep -o 'Mika:here')" "Mika:here"
js "@bridge document.querySelector('.bridge-following button').click(); return 1" >/dev/null
check "   a click on the label ends it" "$(js "@bridge return __bridge.following()") $(framed)" "null false"
js "scrollTo(0, 0); return 1" >/dev/null
js "@bridge const box = (id) => ({ selector: id, tag: 'p', classes: [], index: 0, text: '', x: 0.5, y: 0.5, size: [1000, 40], dx: 0, dy: 0, width: 1000, from: [500, id.slice(4) * 40] }), start = Date.now();
  const say = (at, id, step = at) => __bridge.point({ id: 'late', name: 'Late', colour: 3, anchor: box(id), selection: null, at, trail: [{ anchor: box(id), at: step }] });
  say(start, '#row1'); await new Promise((done) => setTimeout(done, 1200)); say(start + 100, '#row2'); await new Promise((done) => setTimeout(done, 10)); say(start + 180, '#row6', start + 130); return 1" >/dev/null; settle 1
check "   after a stall it still ends where the person is" "$(js "@bridge const top = [...document.querySelectorAll('.bridge-cursor')].find((c) => c.textContent === 'Late').style.translate.split(' ').map(parseFloat)[1], row = document.querySelector('#row6').getBoundingClientRect(); return Math.abs(top - row.top - row.height / 2) < 2")" "true"
js "@bridge __bridge.point({ id: 'late', gone: true }); return 1" >/dev/null
js "@bridge __bridge.point({ id: '', name: 'Mac', colour: 0, anchor: { selector: '#row110', tag: 'p', classes: [], index: 0, text: '', x: 0.5, y: 0.5, size: [1000, 40], dx: 0, dy: 0, width: 1000, from: [500, 4400] }, selection: null, at: Date.now() }); __bridge.visit(['']); return 1" >/dev/null; settle 1
frame() { js "@bridge const f = document.querySelector('.bridge-following'); return !!f && !f.hidden"; }
check "   following your own Mac shows the frame too" "$(frame)" "true"
js "dispatchEvent(new WheelEvent('wheel', { deltaY: 10 })); return 1" >/dev/null
check "   and it goes once you scroll" "$(frame)" "false"
js "@bridge __bridge.point({ id: '', gone: true }); scrollTo(0, 0); return 1" >/dev/null; settle 0.5
pointer 1 gone aside
settle 0.5
check "3 pointing at something this page lacks hides the arrow" "$(arrows | grep -o 'Yoshie:[a-z]*')" "Yoshie:hidden"

for n in 1 2; do post $n '{"type":"record","key":"pick","value":"a"}'; done
post 1 '{"type":"record","key":"radius","value":17}'
post 1 "{\"type\":\"record\",\"key\":\"words\",\"value\":\"$(printf 'Geschwindigkeitsbegrenzung %.0s' $(seq 20))\"}"
js "document.querySelector('#a').click(); return 1" >/dev/null; settle 0.5
check "4 two people on one option both show" "$(js "return [...document.querySelectorAll('#a > .bridge-pick')].map((p) => p.dataset.name).sort().join(' ')")" "Mika Yoshie"
check "   their tags overlap no more than the white rims" "$(js "const [a, b] = [...document.querySelectorAll('#a > .bridge-pick')].map((p) => { const tag = getComputedStyle(p, '::after'), right = p.getBoundingClientRect().right - parseFloat(tag.right), rim = parseFloat(tag.borderLeftWidth); return { left: right - parseFloat(tag.width) + rim, right: right - rim }; }); return a.right <= b.left || b.right <= a.left")" "true"
check "   a slider and a text show their value" "$(js "return [...document.querySelectorAll('.bridge-pick-value')].map((p) => p.dataset.name + ' ' + p.dataset.value.slice(0, 12)).join(' | ')")" "Yoshie 17 | Yoshie Geschwindigk"
check "   and nothing runs wider than the page" "$(js "return document.documentElement.scrollWidth <= innerWidth")" "true"
check "   the option's own words stay its own" "$(js "return document.querySelector('#a').textContent.trim()")" "Donaudampfschifffahrtsgesellschaft"
snap tags "Two picks on one card, values beside controls"

touch() { post "$1" "{\"type\":\"cursor\",\"anchor\":{\"selector\":\"#$2\",\"tag\":\"p\",\"classes\":[],\"index\":0,\"text\":\"\",\"x\":$3,\"y\":0.5,\"size\":[1000,40],\"dx\":0,\"dy\":0,\"width\":1000},\"selection\":null,\"touch\":true,\"tapped\":$4}"; settle 0.3; }
dot() { js "@bridge const c = [...document.querySelectorAll('.bridge-cursor')].find((c) => c.textContent === '$1'); return [c.hasAttribute('data-touch'), c.dataset.off, c.querySelector('i').offsetWidth].join(' ')"; }
touch 1 row4 0.4 true
check "5 a tap on a phone lands as a dot" "$(dot Yoshie)" "true  28"
snap tap "Yoshie's fingertip dot"
settle 1.7
check "   then nothing stays at the edge while you see the same part" "$(arrows | grep -o 'Yoshie:[a-z]*')" "Yoshie:hidden"
touch 1 row110 0.5 false; touch 2 row110 0.5 false
check "   and further down it points there" "$(arrows)" "Mika:down Yoshie:down"
check "   two phones further down don't cover each other" "$(js "@bridge const [a, b] = [...document.querySelectorAll('.bridge-cursor')].map((c) => c.getBoundingClientRect()); return a.height > 0 && b.height > 0 && (a.bottom <= b.top || b.bottom <= a.top)")" "true"
snap phones "Two phones further down the page"
js "document.querySelector('#row110').scrollIntoView({ block: 'center' }); return 1" >/dev/null; settle 0.6
check "   and goes once you scroll there yourself" "$(arrows)" "Mika:hidden Yoshie:hidden"
js "scrollTo(0, 0); return 1" >/dev/null; settle 0.4
pointer 1 row4
check "   a mouse brings the arrow back" "$(dot Yoshie)" "false  19"
post 1 '{"type":"cursor","anchor":{"selector":"#row4","tag":"p","classes":[],"index":0,"text":"","x":1,"y":0.5,"size":[1000,40],"dx":0,"dy":0,"width":1000},"selection":null}'; settle 0.3
check "   a name near the right edge flips inwards" "$(js "@bridge const c = [...document.querySelectorAll('.bridge-cursor')].find((c) => c.textContent === 'Yoshie'); return c.hasAttribute('data-flip') && c.querySelector('span').getBoundingClientRect().right <= innerWidth")" "true"

curl -sN "http://127.0.0.1:$((door + 1))/events?page=$quoted&client=watching" > "$CASE_DIR/visitor-events" & proxies+=($!)
curl -sN "http://127.0.0.1:$BRIDGE_SERVE_PORT/events?page=$quoted&client=phone" > "$CASE_DIR/phone-events" & phone=$!; proxies+=($phone)
settle 0.3
curl -s -m 5 -X POST -H 'Content-Type: application/json' --data '{"type":"cursor","anchor":{"selector":"#row4","tag":"p","classes":[],"index":0,"text":"","x":0.6,"y":0.5,"size":[1000,40],"dx":0,"dy":0,"width":1000,"from":[600,160]},"selection":null,"touch":true,"tapped":true}' "http://127.0.0.1:$BRIDGE_SERVE_PORT/message?page=$quoted&client=phone" >/dev/null; settle 0.3
check "   your own phone shows on your Mac as Phone" "$(dot Phone)" "true  28"
check "   while visitors see it under your name" "$(sed -n 's/^data: //p' "$CASE_DIR/visitor-events" | jq -r '.args.cursor.name // empty' | sort -u)" "Thomas"
js "@bridge document.dispatchEvent(new PointerEvent('pointermove', { bubbles: true, clientX: 200, clientY: 120 })); return 1" >/dev/null; settle 0.4
check "   and your phone shows your Mac's pointer" "$(sed -n 's/^data: //p' "$CASE_DIR/phone-events" | jq -r '.args.cursor.name // empty' | sort -u)" "Mac"
kill $phone; settle 0.5
check "   closing it on the phone takes the dot away" "$(js "@bridge return [...document.querySelectorAll('.bridge-cursor')].some((c) => c.textContent === 'Phone')")" "false"

sed -i '' 's/data-value="b"/data-value="c"/' "$page"; settle 1
check "6 a new version puts everyone's answers into history" "$(bridge --read "$page" | jq -c '[.version, .answers, .people.Yoshie.answers]')" "[2,{},{}]"
check "   and the tags go" "$(js "return document.querySelectorAll('.bridge-pick').length")" "0"
check "   what they said is kept" "$(jq -c '.history[0].people["yoshie@example.com"].answers.radius' "$(sidecar "$page")")" "17"
bridge --unshare "$page"; settle 0.4
check "7 when sharing stops, no arrow is left" "$(arrows)" ""

private="$CASE_DIR/pages/private.html"
echo '<!doctype html><html><head><title>Private</title></head><body><h1 id="top">Private</h1><p id="below" style="margin-top:60px">Lorem ipsum</p></body></html>' > "$private"
(cd "$CASE_DIR/pages" && bridge private.html 2>/dev/null); bridge --do select "$private" >/dev/null; wait_ready; settle 0.3
alone() { bridge --js "$private" "$1" | jq -r 'if type == "string" then . else tojson end'; }
own=$(python3 -c 'import sys,urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$private")
move="@bridge document.dispatchEvent(new PointerEvent('pointermove', { bubbles: true, clientX: 200, clientY: 60 })); return 1"
check "8 a page open only here sends no cursor" "$(alone "@bridge return __bridge.together()")" "false"
curl -sN "http://127.0.0.1:$BRIDGE_SERVE_PORT/events?page=$own&client=mine" > "$CASE_DIR/own-events" & phone=$!; proxies+=($phone); settle 0.4
curl -s -m 5 -X POST -H 'Content-Type: application/json' --data '{"type":"cursor","anchor":{"selector":"#top","tag":"h1","classes":[],"index":0,"text":"","x":0.5,"y":0.5,"size":[1000,40],"dx":0,"dy":0,"width":1000,"from":[500,0]},"selection":null,"touch":true,"tapped":true}' "http://127.0.0.1:$BRIDGE_SERVE_PORT/message?page=$own&client=mine" >/dev/null; settle 0.3
check "   open on your phone too, its taps show without sharing" "$(alone "@bridge return document.querySelector('.bridge-cursor')?.textContent")" "Phone"
alone "$move" >/dev/null; settle 0.4
check "   and the phone gets the Mac's pointer" "$(sed -n 's/^data: //p' "$CASE_DIR/own-events" | jq -r '.args.cursor.name // empty' | sort -u)" "Mac"
alone "@bridge const [a, b] = ['#top', '#below'].map((id) => document.querySelector(id).getBoundingClientRect()); document.dispatchEvent(new PointerEvent('pointermove', { bubbles: true, clientX: a.left + 30, clientY: (a.bottom + b.top) / 2 })); return 1" >/dev/null; settle 0.4
check "   in a gap it is held by the closest thing, not by the page" "$(sed -n 's/^data: //p' "$CASE_DIR/own-events" | jq -c 'select(.args.cursor.name == "Mac") | .args.cursor.anchor.tag' | tail -1)" '"h1"'
alone "document.body.style.paddingBottom = '3000px'; scrollTo(0, 40); return 1" >/dev/null; settle 0.5
check "   scrolling under a resting mouse moves what it points at" "$(sed -n 's/^data: //p' "$CASE_DIR/own-events" | jq -c 'select(.args.cursor.name == "Mac") | .args.cursor.anchor.from[1]' | tail -2 | jq -s '.[1] - .[0] | round')" "40"
bridge --do select "$page" >/dev/null; settle 0.4
check "   the phone stops sending once the Mac shows another page" "$(sed -n 's/^data: //p' "$CASE_DIR/own-events" | jq -c 'select(.code | contains("meet")) | .args.together' | tail -1)" "false"
bridge --do select "$private" >/dev/null; settle 0.4
check "   and starts again when it comes back" "$(sed -n 's/^data: //p' "$CASE_DIR/own-events" | jq -c 'select(.code | contains("meet")) | .args.together' | tail -1)" "true"
kill $phone; settle 0.5
check "   closed on the phone, the Mac stops too" "$(alone "@bridge return [__bridge.together(), document.querySelectorAll('.bridge-cursor').length].join(' ')")" "false 0"

join() { curl -sN "http://127.0.0.1:$BRIDGE_SERVE_PORT/events?page=$own&client=$1&device=$2" >/dev/null & proxies+=($!); settle 0.3; }
touch() { curl -s -m 5 -X POST -H 'Content-Type: application/json' --data '{"type":"cursor","anchor":{"selector":"#top","tag":"h1","classes":[],"index":0,"text":"","x":0.5,"y":0.5,"size":[1000,40],"dx":0,"dy":0,"width":390,"from":[195,0]},"selection":null,"touch":true,"tapped":false,"at":1}' "http://127.0.0.1:$BRIDGE_SERVE_PORT/message?page=$own&client=$1" >/dev/null; settle 0.4; }
dots() { alone "@bridge return document.querySelectorAll('.bridge-cursor').length"; }
alone "@bridge scrollTo(0, 0); window.__flash = []; new MutationObserver((records) => { for (const el of records.flatMap((r) => [...r.addedNodes])) if (el.classList?.contains('bridge-cursor')) setTimeout(() => __flash.push(getComputedStyle(el).display), 40); }).observe(document.documentElement, { childList: true, subtree: true }); return 1" >/dev/null
join first pocket; touch first; settle 0.2
check "9 a phone that joins on the same part doesn't flash up" "$(alone "@bridge return __flash.join()")" "none"
join second pocket; touch second
check "   one that reloads while its old connection lingers shows once" "$(dots)" "1"
touch first; touch second
check "   also when both copies are alive" "$(dots)" "1"
join third tablet; touch third
check "   a second device shows beside it" "$(dots)" "2"
finish
