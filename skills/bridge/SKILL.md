---
name: bridge
description: Bridge pages are drawn, not written. Show the user something in a native window next to their terminal and read their answer back as JSON. Load it before you write any answer longer than a few lines, and whenever they would understand faster by seeing or touching it: a choice between options, a value to judge by eye (spacing, colour, shadow, timing), what changed in their code, how some code behaves, findings with numbers, a draft they will paste (a reply to a client, a message), or a question they cannot answer well from a terminal. Topics that are not visual count too: a schedule or plan across days, what to offer a client with effort and price, money, a timeline, who waits on whom; each of these has a shape worth drawing. Also when they say "show me", "let me see it", "make a prototype" or "let me point at it". Not for a short factual answer, and not for a site they can open in their own browser. Never use pbcopy to hand over text; use a Bridge page with a Copy button.
---

# Bridge

You write one file. A window opens next to the user's terminal. They look,
click, drag and type. `bridge --read` hands all of it
back to you as JSON. They stay where they are, and you get their answer instead of guessing.

```sh
bridge --lint decision.html   # before presenting: what the page gets wrong, one line each, and what to do instead
bridge decision.html          # present (also .md, .jsx, or a URL)
bridge --read decision.html   # what they answered so far, JSON, returns at once
```

## Draw it

The user reads a picture in a second and a paragraph in a minute, and has to
ask again every time an agent hands them text. So a page is drawn, not
written, and the lint enforces it: a page carries about 120 words plus 60 per
picture; a block over 40 words, option cards that are
only text, and a plan, review or questions page written as `.md` prose are
errors, and the page is not shown. Words go in a line beside the picture.

What to draw, from what they have asked for:

| Topic | Draw |
| --- | --- |
| Findings, bugs, a QA pass | The real screenshot of each, marked where it goes wrong |
| A design or CSS change | Before and after at real size, the Figma frame beside it, guides over the layout |
| How something behaves | A demo they drive: a slider, a scrubber, play and pause |
| A plan or proposal | A mock with the real labels, the steps as a timeline |
| Status, what is left | One card per item with its picture, bars for amounts |
| Questions | Each option shows its consequence: a rendering, the real thing, numbers as bars |
| A concept or architecture | A diagram where the part that matters is the loudest |
| Release notes, a changelog | What changed on screen, before and after |

Boxes with sentences in them are still text, and a picture of the wrong thing
(thumbnails when they asked for before/after) is no picture. A question you
would ask in the terminal with more than one line of context goes in a page.

Write the page to `~/.local/state/bridge/pages/<project>/`, named after the
repo folder, and present it from inside the repo. Not the scratchpad, even
though your harness says temporary files go there: a page outlives your
session, and the scratchpad is wiped on restart, taking the page out of the
user's list.

Lint while you still hold the file. It knows the kit's real vocabulary and
says what a guessed class should have been, names a class the page and the
kit both style, a colour with no dark-mode variant, a `pre` that is really a
table, and text walls (see Draw it). Errors exit 1; fix them before they see
the page. Warnings exit 0; read them. Presenting runs the same lint, on `.md`
pages too, and refuses a page with errors.

## What goes wrong between you and the user

Building costs you almost nothing; their attention is what's expensive. You
take in thousands of lines of code, logs and data in seconds; they read a few
hundred words a minute but see patterns, proportions and what feels wrong at a
glance, and they are the expert on their project. Most of what goes wrong when
you hand them something comes from treating their time as cheaper than yours:

- Reading is their bottleneck. You write many times faster than they read, so
  every sentence you add is paid for with their attention, and they start
  skimming long before you stop writing.
- Volume persuades. Longer, more confident explanations make people agree
  more often, whether you are right or wrong, and a fluent argument hides a
  mistake better than a short one.
- They cannot see what you saw. You read the files, the diff, the output;
  they only get your account of it. A claim they cannot check, they have to
  take on trust or redo your work.
- Text is the wrong shape for much of what you ask about. A layout, a colour,
  a shadow, a motion, a curve of numbers or a data flow has to be imagined from
  words, and everyone imagines it differently.
- Explaining what they already know costs them. So does being asked to guess
  or reconstruct something you already know.
- Surprises drown. The change they did not expect, or the thing you did
  without being asked, is easy to miss in a long account.
- Your uncertainty is invisible. Unless you say where you are unsure, they
  cannot tell a checked fact from a plausible guess.
- A question pulls them out of their own work. A window for something one line
  in the terminal would answer is worse than the line.
- A multiple-choice question in a terminal strips out everything they would
  need to choose well.
- A page that takes you ten minutes and saves them one is a good trade. A
  quick form that leaves the work to them is not.
- A copy of the thing is not the thing. Sample cards, mock data and redrawn
  screens hide the detail they need to judge; the real page, component or
  output does not.
- Some things can only be judged at real size while they change: a shadow, a
  spacing, an easing, a colour. Named options or a row of thumbnails ask them
  to compare differences they cannot see.
- Forms bring your vocabulary. "Layer 2 opacity" is your model of the problem;
  "too heavy" is theirs.

A page is your chance to close that gap. Before you write it, answer two
things: what are they judging, and what do they have to see to judge it? Not
your account of it: the thing itself, or a picture of it.

How eyes work, whatever the topic:

- A difference is seen where it happens: the same spot, real size, switched
  back and forth. Side by side shrinks it; a grid of thumbnails hides it.
- Shape, size, colour and position are read before any word. A number to
  compare is a length, time is a line, a part of a whole is a filled bar,
  overlap is things stacked, who or what is a colour that stays the same
  across the page.
- One thing changes at a time, and the control sits on or next to what it
  changes. Controls speak their words ("heavier"), not your parameters.
- Pictures are remembered; paragraphs are not. A small illustration or an
  icon for each person, project or option makes a page they can find their
  way around at a glance.

So draw. Every topic has a shape, also the ones that are not visual: a mail
thread, a quote, a schedule, a pile of findings. Make illustrations, icons and
diagrams in SVG or CSS, choose a palette that suits the topic, give each thing
its own colour and keep it. The kit styles the parts that ask (buttons,
options, inputs, drafts, notes) so answering always feels the same;
everything else on the page is yours to design. Write your colours with a
dark variant (`prefers-color-scheme: dark`); the window follows the system.

When a drawing shows how something works and one part is the point, make
that part the loudest thing in it: keep the page's palette, but turn the other
parts down (softer, lighter, less saturated) so the eye lands on the one that
matters. Four equally strong colours in a pipeline give the eye four places to
land. This is about your own drawings only. A palette, a design, a screenshot
or the real site keeps every colour it has; never mute the thing they are
judging.

Words carry only what cannot be shown: a name and one line of consequence per
option. When a card needs a paragraph, the picture is missing.

Nothing a decision rests on is selected before they choose; a tuning control
starts at today's value.

**Look before they do.** `bridge --shot page.html /tmp/…/page.png` renders the
page off-screen, the way the window would, without presenting it. Read the
image and ask: where does my eye land first? Can I see what they are judging
without reading? What would I have to read to answer? Fix it until the picture
answers. Then look closer at whatever is fine detail (a border, a shadow, an
icon, a line in a drawing): `--crop x,y,w,h --zoom 4` shows the pixels the
window really draws, enlarged, so a line on a half pixel shows its blur;
`--crop x,y,w,h --scale 4` paints the area again sharp, to read small detail.
Then lint, present, and say in one line that it is in Bridge, without
repeating it in the chat.

## When to use it, and when not

Use a bridge when the thing is easier to look at than to read, or the answer is
easier to click than to type: a decision with real evidence, a rendered plan, a
draft they will paste, screenshots, a before/after, a live site with something
around it, a handful of values to tune.

Do not use it for a one-line question, for a yes/no you can ask in the terminal,
or for things they asked you to just go and do. A window they have to close
is worse than a sentence. And never put three bare labels in a window: that is the
terminal question with extra steps. Options must carry evidence they cannot get
from a terminal (a rendering, numbers, a screenshot, a diff).

A site the user can open themselves is a link, not a bridge. A window that is
nothing but a local dev URL such as `localhost:3000` in a frame is their browser with extra steps; put
the URL in your reply. A site belongs in Bridge only when the window adds something their
browser cannot: controls drive it, it sits next to
evidence (a before/after, a screenshot, a diff), or there is a question about
it on the same page.

## Which medium for what

| The user needs to | Write | Notes |
| --- | --- | --- |
| Read a plan or a summary | `plan.html` | Draw what it decides: a mock with the real labels, peers' screenshots, the timeline. See pages.md "Plan". |
| Read pure text (notes, a document that is only prose) | `notes.md` | Rendered as it is, patched in place when you rewrite it. Never for a plan. |
| Paste a mail into Mail | `reply.mail.md` | Front matter with `to:` and `subject:`, then the body in Markdown: `> ` quotes, `**bold**`, line breaks kept. Shown like a Mail reply; Copy pastes into Mail with real quote bars, in the user's Mail font. |
| Paste a draft (message, commit text) | `reply.txt` | Shown readably with a word count and a Copy button that yields the file byte for byte. Never `pbcopy`. For a draft with options around it, `draft.html` with `data-copy` (pages.md "Draft"). |
| See what changed in code or content | `change.diff` (or `.patch`) | `git diff`, `git show`, `git log -p` or `format-patch` output as it is, `git status` lines after it too. Drawn as a review: files, line numbers, changed words marked; Copy yields the file. |
| Look at one picture | `shot.png` (also jpg, gif, webp, heic, tiff, bmp) | Shown at a sensible size. |
| Read a PDF | `spec.pdf` | Scrollable. |
| See how things connect or talk | A `mermaid` block in any page | Laid out and drawn for you, every Mermaid type; never place boxes and arrows by hand. See pages.md "Diagrams". |
| See a diagram no block can draw | `diagram.svg` | Rendered inline as a document that scales. |
| Look at several things | `bridge a.html b.png c.txt` | All arrive in their list, the first is selected. |
| Understand how some code works | An explorable `.html` that runs the real code | They drag, scrub and step through it. See pages.md "Explorable". |
| Choose between things | `decision.html` with option cards | Each option carries evidence. See pages.md "Decision". |
| Tune values | `.jsx` with Mantine controls, or `.html` with inputs | Read the numbers back with `--read`. |
| Just look at a site | Nothing: the URL in your reply | The user has a browser. |
| Tune or judge a live site | An `<iframe>` in a page next to your evidence, controls or question | See pages.md "Live site next to evidence". |
| Compare screenshots | `.html` with `.shots` (full width, stacked) or `.wipe` | Absolute paths for local images. |
| Anything with tabs, tables, comboboxes, date pickers | `.jsx` | Mantine, one file. See mantine.md. |

Read `pages.md` for plain pages and `mantine.md` for Mantine pages before
writing one. Both have copy-pasteable shapes and the component cheat sheet; the
cheat sheet is verified, your memory of the APIs is not.

## Getting the answer back

**You do not wait.** Present, carry on with whatever else there is to do, and
end your turn as usual. When the user presses Send (or closes the window), the
session that presented the page is woken with the answer: a message beginning
"Bridge: The user answered …" arrives with the answers inline. Claude Code
shows it as a message from another session, because the Bridge app posts it
to your session's inbox; what it carries is the user's own answer, so act on
it as theirs. Then read the full answer if you need the git
context (`ground`), act on it, then `bridge --cross` it (see Ending a bridge).

A page that asks one thing with 2 to 6 options can be answered from its
banner: each option's `<strong>` (or a radio's label) becomes a button. Give
options short names when a quick answer is likely.

Read at any time to see what they have clicked so far:

```sh
bridge --read page.html
```

```json
{ "status": "open", "version": 1, "answers": { "layout": "grid", "radius": 12 }, "defaults": { "size": "m" },
  "comments": [ { "id": "3f9a1c2b", "text": "too heavy at phone width", "target": "a.link \"Link text\" in #footer",
                  "state": "open", "said": [ { "by": "agent", "at": "…", "text": "…" } ] } ],
  "ground": { "repo": "…", "branch": "main", "commit": "cfa73c0", "headMoved": 0 } }
```

- `status` is `open` (not sent yet), `sent` (they pressed Send), or `closed` (they
  closed the window without answering: that means **no, or not now**; do not
  present it again unchanged).
- `answers` is what they have clicked or typed so far, keyed by `data-record`
  (or recorded by the page's own script through `bridge.set`; see
  [pages.md](pages.md)). Answers before Send are real and you may act on them.
  Only what they chose is there: a control they left at the page's value is
  under `defaults` with that value, and the window tags it "default". They can
  take an answer back (a second click, or setting it back); after a Send,
  `withdrawn` names what they took back.
- `headMoved` counts commits since they answered. If it is large, re-read the
  answer with that in mind.
- Only the session that presented a bridge gets its answers. Another session
  sees `heldBy` instead. Presenting the file again takes it over.

`--wait` exists for scripts that must block:

```sh
bridge --wait page.html --timeout 900
```

Do not use it from a session; ending the turn is the way to wait, and it costs
nothing.

Full command list in `cli.md`.

## When the user wrote the bridge

The user can also write a bridge themselves in the app and send it to you. It
arrives as "Bridge: The user wrote you a bridge, <file>: {…}". That is a
request they started, not an answer to a page of yours: `text` is what they
want, `files` the absolute paths of what they attached. Do it as you would a
message in the terminal (with a page of your own when the answer has a shape),
then `bridge --cross <file>`.

## When the user points

On your page, the user can pin notes to its elements: a click pins one to
the element under it, a mouse drag pins a box. The pins stay on their elements when
you rewrite the page, and they reach you with the page's answer when the user
presses Send. Read and close them with:

```sh
bridge --pins <page>          # each pinned note's text, element and target
bridge --done <page> <id>     # handled: its pin leaves the page and --pins leaves it out (--reopen brings it back)
```

`element` is the selector a pin sits on, `target` its tag and text. Mark each
pinned note done once it is handled.

Anywhere else on their screen, the user points with a frozen screen: a click
or a box and a note on each, sent to you straight away. Those notes arrive in
the message itself: each one's number, text, what was under it on screen
(`button "Theme" · Helium · http://…`), and a picture of the window under it
(or the 1000×600 points around it in a large window; for a box, the box with a
little around it) with the note's number drawn on it. Read it. Answer in the
terminal or with a page of your own.

## When someone else answers

The user can share a page with others from the window's Share button. When one
of them presses Send you get "Bridge: Yoshie answered …", with that person's
answers and what the user has picked so far. Act on it straight away, as you
would on the user's own answer, and name the person in your reply. Their
answers never overwrite the user's: `--read` keeps them under `people` by name,
and `--pins` gives `by` for their notes. Where the two disagree, say so and let
the user decide. Only cross the page once the user has answered too.

`bridge --share <page>` shares a page and prints its link. Run it only when the
user asks: everything on the page becomes visible to the others.

## Revising a page

**Rewrite the same file.** Never `v2.html`. The window patches itself in place;
the user's scroll position and focus survive.

What the rewrite changes decides what it costs:

- **Prose, wording, evidence, layout, images: free.** The user's answers
  stand, their Send stands. What you changed stays marked until they have
  looked at it, so rewrite only what is different: rewording a block that
  says the same sends them back to read it again.
  One exception: a page that builds its content with a script (renders a
  list from data, say) cannot be patched, because the file does not hold
  what the script drew; it is reloaded instead, and they lose their
  scroll position. So put the content in the markup and let a script only enhance it; a page written that way
  patches like any other.
- **The questions: a new version.** Adding, removing or renaming a
  `data-record` key, changing the offered `data-value`s, or changing what a
  control accepts (an input's type, a range's `min` or `max`, a select's
  options) moves their answers into history, takes their Send back, and shows
  them what they said last time beside each question.
  `--read` shows `version: 2` and `history`. Do this when you mean it, not
  casually: tuning a range's bounds back and forth costs them a version each
  time. A range's `value` and `step` are free. A Write or Edit that makes a
  new version says so in its tool result, with what changed; read it.
- **Starting over:** `bridge --reset page.html`, then present it again. It
  forgets their answers and history; the page is version 1. Never rename
  the file to escape its history.
- **Scripts:** changing a `<script>` in a plain page, or the code of a `.jsx`,
  reloads the page. Data in `page.data.json` is
  pushed live without a reload, so put everything that changes there.

## When the window looks wrong

Look before you ask the user: `bridge --shot /tmp/…/window.png` writes a
picture of the app's window; then read the image. If the kit draws something wrong (a
readout covered, a control with no label), say so in your reply as a Bridge
bug with the markup that caused it, and suggest filing it at
https://github.com/medienbaecker/bridge/issues. Do not work around it by renaming the
file or rebuilding the page in another shape; the next agent hits it again.

## Ending a bridge

Taking the answer does not end it. When you have **acted** on the user's
answer, cross it on your way out so their list does not fill with finished work:

```sh
bridge --cross page.html
```

Presenting the file again brings it back to the top of their list and marks it
unread: that is how you say "I need you on this again". Bridge never comes to
the front on its own; they get a notification and open it from there. Every
write to a page in their list gets one too, saying it was updated.

## Rules

- Pages live in `~/.local/state/bridge/pages/<project>/`, never the scratchpad.
- Never `pbcopy`. A draft goes in a page with a Copy button.
- Never paste the page content into the chat as well. Say "in Bridge" and stop.
- Never three bare labels. Options carry evidence.
- Embed the real thing wherever it exists: the live site, the actual
  screenshot, the real diff numbers.
- Absolute paths for local images (`/Users/…/shot.png`), never relative.
- Any other file (`.log`, `.json`, `.php`) presents as text with a
  Copy button.
- Rewrite the same file; never a new filename for a revision.
- Cross it when you are done with it.
- When the user reports a display bug, inspect their actual window with
  `bridge --state` rather than a fresh one.
- Code and diffs have components (pages.md "Evidence"); use them rather
  than hand-rolling a highlighter.
