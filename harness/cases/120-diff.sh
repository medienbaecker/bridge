#!/bin/bash
# A .diff or .patch file, and a language-diff block in a page, render as a diff:
# files with counts, line numbers, changed words marked where lines pair up, a
# long changed line once with its changes inline and the rest folded, commits as
# headings, and lines that are not part of the diff kept apart.
source "$(dirname "$0")/../lib.sh"

pages="$CASE_DIR/pages"
work="$CASE_DIR/work"
mkdir -p "$work" && cd "$work" && git init -q . && git config user.name t && git config user.email t@t
lorem="Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor incididunt ut labore et dolore magna aliqua. Ut enim ad minim veniam, quis nostrud exercitation ullamco laboris nisi ut aliquip ex ea commodo consequat. Duis aute irure dolor in reprehenderit in voluptate velit esse cillum dolore eu fugiat nulla pariatur."
printf 'Title: Lorem ipsum\n\n----\n\nText: %s %s %s\n\n----\n\nUuid: lorem' "$lorem" "$lorem" "$lorem" > article.txt
printf '# Lorem ipsum\n\n%s\n\nSed ut perspiciatis unde omnis iste natus error sit voluptatem.\n\nNemo enim ipsam voluptatem quia voluptas sit aspernatur aut odit aut fugit.\n' "$lorem" > notes.md
cat > list.php <<'PHP'
<?php

$items = $page->children();
foreach ($items as $item) {
    echo $item->title();
}
$limit = 10;
$offset = 0;
PHP
printf 'body {\n  margin: 0;\n  font: 16px/1.5 system-ui;\n  color: #222;\n}' > old.css
printf '#!/bin/bash\necho lorem\n' > run.sh
seq 1 1400 | sed 's/^/Lorem ipsum dolor sit amet /' > long.txt
git add -A && git commit -qm "Lorem ipsum dolor sit amet"

sed -i '' 's/sed do eiusmod tempor incididunt/sed do Donaudampfschifffahrtsgesellschaft tempor/; s/Uuid: lorem/Uuid: ipsum/' article.txt
sed -i '' 's/^\$items = \$page->children();/$items = $page->children()->listed();/; s/^\$limit = 10;/return snippet("pagination");/' list.php
printf '\nNeque porro quisquam est.\n' >> notes.md
git mv old.css new.css && printf 'body {\n  margin: 0;\n  font: 16px/1.5 system-ui;\n  color: #111;\n}\n' > new.css
chmod +x run.sh
cp ~/Test/test-1.jpg cover.jpg
sed -i '' 's/^\(.*[02468]\)$/\1 changed/' long.txt
git add -A
git diff --cached -M > "$pages/worktree.diff"
git status --short >> "$pages/worktree.diff"
git -c user.name="Jörg Müller" commit -qm "Größere Überschriften für Lorem" -m "Ut enim ad minim veniam, quis nostrud exercitation."
git log -p -2 > "$pages/history.diff"
git format-patch -1 --stdout > "$pages/change.patch"
git diff HEAD~1 -- long.txt > "$pages/long.diff"
git diff -M HEAD~1 -- list.php old.css new.css notes.md run.sh > "$pages/code.diff"
cd "$pages"

cat > page.html <<'HTML'
<!doctype html><html lang="en"><head><meta charset="utf-8"><title>Lorem</title></head><body>
<h1>Lorem ipsum</h1>
<pre><code class="language-diff">- $items = $page->children();
+ $items = $page->children()->listed();</code></pre>
</body></html>
HTML
printf '# Lorem\n\n```diff\n-lorem ipsum dolor\n+lorem ipsum dolor sit\n```\n' > fence.md
repo
bridge worktree.diff history.diff change.patch long.diff page.html fence.md >/dev/null
wait_ready; settle 0.4
js() { bridge --js "$1" "$2" | jq -r .; }
w="$pages/worktree.diff"
bridge --do select "$w" >/dev/null; settle 0.4

check "every file in the diff gets a header" "$(js "$w" "return [...document.querySelectorAll('.bridge-diff-path')].map(e => e.textContent).join('|')")" "article.txt|cover.jpg|list.php|long.txt|old.css → new.css|notes.md|run.sh"
check "the source is hidden once drawn" "$(js "$w" "return getComputedStyle(document.querySelector('pre')).display")" "none"
check "git status lines stay out of the last hunk" "$(js "$w" "const o = document.querySelector('.bridge-diff-other'); return o.querySelector('small').textContent + ': ' + o.querySelector('pre').textContent.split('\n').length")" "After the diff: 7"
check "badges for a new binary, a rename and a mode change" "$(js "$w" "return [...document.querySelectorAll('.bridge-diff-badge')].map(e => e.textContent).join('|')")" "new|binary|renamed|now executable"
check "a binary file says so" "$(js "$w" "return document.querySelectorAll('.bridge-diff-file')[1].querySelector('.bridge-diff-empty').textContent")" "Binary file, not shown"
check "the long prose line is one line, changes inline" "$(js "$w" "const l = document.querySelector('.bridge-diff-file .bridge-diff-line[data-type=both]'); return [l.dataset.old, l.dataset.new, [...l.querySelectorAll('del')].map(e => e.textContent.trim()).join(' '), [...l.querySelectorAll('ins')].map(e => e.textContent).join(' ')].join('|')")" "5|5|eiusmod incididunt|Donaudampfschifffahrtsgesellschaft"
check "its unchanged rest is folded" "$(js "$w" "return document.querySelector('[data-type=both]').querySelectorAll('.bridge-diff-fold').length")" "1"
check "a fold opens on click" "$(js "$w" "const f = document.querySelector('.bridge-diff-fold'); const n = f.nextElementSibling; f.click(); return String(!n.hidden && !document.contains(f))")" "true"
check "a short pair marks only the changed words" "$(js "$w" "const f = document.querySelectorAll('.bridge-diff-file')[2]; return [...f.querySelectorAll('[data-type=add] ins')].map(e => e.textContent).join('')")" "->listed()"
check "an unrelated replacement is not marked word by word" "$(js "$w" "const f = document.querySelectorAll('.bridge-diff-file')[2]; const l = [...f.querySelectorAll('[data-type=add]')].find(e => e.textContent.includes('snippet')); return l.querySelectorAll('ins').length + ' ' + l.dataset.new")" "0 7"
check "code is highlighted by file type" "$(js "$w" "return String(document.querySelectorAll('.bridge-diff-file')[2].querySelectorAll('.token.variable').length > 3)")" "true"
check "a last line that only gained its newline is unchanged, and says so" "$(js "$w" "const l = document.querySelectorAll('.bridge-diff-file')[4].querySelector('[data-old=\"5\"]'); return [l.dataset.type, l.dataset.new, l.querySelector('.bridge-diff-eof').textContent].join(' ')")" "same 5 newline added"
check "line numbers are not copied with the text" "$(js "$w" "const r = document.createRange(); r.selectNodeContents(document.querySelectorAll('.bridge-diff-file')[2]); getSelection().removeAllRanges(); getSelection().addRange(r); return String(getSelection().toString().includes('listed()') && !/^\\s*\\d/m.test(getSelection().toString().split('listed()')[0].split('\n').pop()))")" "true"
check "Copy copies the file as written" "$(js "$w" "return document.getElementById('text-source').content.textContent.length")" "$(python3 -I -c "import sys; print(len(open(sys.argv[1], encoding='utf-8').read()))" "$w")"
check "the window never scrolls sideways" "$(js "$w" "return String(document.documentElement.scrollWidth <= innerWidth)")" "true"
snap worktree
bridge --shot "$pages/code.diff" "$CASE_DIR/shots/code.png" --width 760 >/dev/null

h="$pages/history.diff"
bridge --do select "$h" >/dev/null; settle 0.4
check "each commit in a log is a heading with its message" "$(js "$h" "return [...document.querySelectorAll('.bridge-diff-commit')].map(e => e.querySelector('strong').textContent + (e.querySelector('.bridge-diff-message')?.textContent ? ' +message' : '')).join('|')")" "Größere Überschriften für Lorem +message|Lorem ipsum dolor sit amet"
check "and nothing of the log is left over as stray text" "$(js "$h" "return document.querySelectorAll('.bridge-diff-other').length")" "0"
snap history

p="$pages/change.patch"
bridge --do select "$p" >/dev/null; settle 0.4
check "a format-patch mail is a heading without [PATCH], umlauts decoded, its stat left out" "$(js "$p" "return [document.querySelector('.bridge-diff-commit strong').textContent, document.querySelector('.bridge-diff-commit small').textContent.split(' · ')[0], document.querySelectorAll('.bridge-diff-other').length].join('|')")" "Größere Überschriften für Lorem|Jörg Müller|0"

l="$pages/long.diff"
bridge --do select "$l" >/dev/null; settle 0.4
check "700 paired lines in one block all get their word marked" "$(js "$l" "return document.querySelectorAll('[data-type=add] ins').length")" "700"
check "and render fast" "$(js "$l" "@bridge const t = performance.now(); BridgeDiff.render(document.querySelector('pre').textContent); return String(performance.now() - t < 300)")" "true"

g="$pages/page.html"
bridge --do select "$g" >/dev/null; settle 0.4
check "a language-diff block in a page uses the same view, without line numbers" "$(js "$g" "const l = [...document.querySelectorAll('.bridge-diff-line')]; return l.map(e => e.dataset.type + (e.dataset.old || e.dataset.new ? '#' : '')).join() + ' ' + document.querySelector('.bridge-diff ins')?.textContent")" "del,add ->listed()"
cat > page.html <<'HTML'
<!doctype html><html lang="en"><head><meta charset="utf-8"><title>Lorem</title></head><body>
<h1>Lorem ipsum</h1>
<pre><code class="language-diff">- $items = $page->children();
+ $items = $page->children()->listed()->flip();</code></pre>
</body></html>
HTML
settle 0.8
check "rewriting the page redraws the diff" "$(js "$g" "return document.querySelectorAll('.bridge-diff').length + ' ' + document.querySelector('.bridge-diff ins').textContent")" "1 ->listed()->flip()"

f="$pages/fence.md"
bridge --do select "$f" >/dev/null; settle 0.4
check "a diff fence in Markdown too" "$(js "$f" "return document.querySelector('.bridge-diff ins')?.textContent")" "sit"

bridge --do select "$w" >/dev/null; bridge --do resize "880 600" >/dev/null; bridge --do sidebarwidth 180 >/dev/null; settle 0.5
check "narrow, still no sideways scrolling" "$(js "$w" "return String(document.documentElement.scrollWidth <= innerWidth)")" "true"
snap narrow

bridge --quit >/dev/null 2>&1; sleep 0.5
export BRIDGE_APPEARANCE=dark
bridge worktree.diff >/dev/null; wait_ready; settle 0.4
snap dark
finish
