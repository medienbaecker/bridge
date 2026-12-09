#!/bin/bash
source "$(dirname "$0")/../lib.sh"

pages="$CASE_DIR/pages"
cat > "$pages/reply.mail.md" <<'MAIL'
---
to: Lorem Ipsum <lorem@example.com>
subject: Re: Donaudampfschifffahrtsgesellschaftskapitänswitwenrentenantrag
---
Hallo Lorem,

> Lorem ipsum dolor sit amet, consectetur adipiscing elit?
> Sed do eiusmod tempor.

Ja, genau so. Ut enim ad minim veniam, quis nostrud exercitation ullamco laboris.

Viele Grüße
Thomas
**Medienbäcker**
MAIL
printf 'Hallo Lorem,\n\nlorem ipsum.\n' > "$pages/bare.mail.md"
repo
(cd "$pages" && bridge reply.mail.md bare.mail.md)
wait_ready
js() { bridge --js "$1" "$2"; }
m="$pages/reply.mail.md"

check_json "the title is the subject" "$(bridge --do select "$m")" '.title' "Re: Donaudampfschifffahrtsgesellschaftskapitänswitwenrentenantrag"
check_json "To and Subject head the draft" "$(js "$m" "return [...document.querySelectorAll('.doc-mail-head dt, .doc-mail-head dd')].map(e => e.textContent).join('|')")" '.' "To|Lorem Ipsum <lorem@example.com>|Subject|Re: Donaudampfschifffahrtsgesellschaftskapitänswitwenrentenantrag"
check_json "the front matter is not in the body" "$(js "$m" "return document.querySelector('.doc-mail-body').textContent.includes('subject:')")" '.' "false"
check_json "a quote is a blockquote, its lines kept" "$(js "$m" "return document.querySelector('.doc-mail-body blockquote').innerText")" '.' $'Lorem ipsum dolor sit amet, consectetur adipiscing elit?\nSed do eiusmod tempor.'
check_json "the signature keeps its lines and its bold" "$(js "$m" "const p = document.querySelector('.doc-mail-body > p:last-child'); return p.innerText + '|' + p.querySelector('strong')?.textContent")" '.' $'Viele Grüße\nThomas\nMedienbäcker|Medienbäcker'
check_json "the head fits a narrow window" "$(js "$m" "return document.documentElement.scrollWidth <= innerWidth")" '.' "true"
check_json "a lint has nothing to say about a draft" "$(bridge --lint "$m" 2>&1; echo $?)" '.' "0"
snap mail "A mail draft"

b="$pages/bare.mail.md"
check_json "without front matter the title is the file name" "$(bridge --do select "$b")" '.title' "bare"
check_json "and the head has only the Copy button" "$(js "$b" "return document.querySelectorAll('.doc-mail-head dt').length + ' ' + !!document.querySelector('.doc-mail-head button')")" '.' "0 true"

printf -- '---\nto: Lorem Ipsum\nsubject: "Re: Kurz"\n---\nNeu.\n' > "$m"; settle 0.4
check_json "a rewrite patches the draft, and a quoted value loses its quotes" "$(js "$m" "return document.querySelector('.doc-mail-body').textContent.trim() + '|' + document.title + '|' + document.querySelectorAll('.doc-mail-head dd')[1].textContent")" '.' "Neu.|Re: Kurz|Re: Kurz"
finish
