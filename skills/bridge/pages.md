# Plain pages

A plain page is one `.html` file. Bridge injects a stylesheet that makes
semantic HTML look like a macOS panel in light and dark, following the system
accent. The kit owns the parts that ask: buttons, option cards, inputs,
drafts, notes. Leave those alone, so answering feels the same on every page.

What the page shows is yours to design: write a `<style>`, draw in SVG or CSS,
make illustrations and icons, pick a palette for the topic. Give every colour
you choose a dark variant (`@media (prefers-color-scheme: dark)`). The shapes
below show how each kit part is written, not what a page should look like.

## How recording works

- `data-record="key"` on an element makes it a question.
- Clickable options: elements with `data-record` **and** `data-value`. Clicking
  records the value and marks the chosen one (`data-selected`). Siblings with
  the same key are one question. Put `data-multiple` on their wrapper to let
  the user pick several: each click toggles, and the record is a list.
- Form controls: `<input>`, `<select>`, `<textarea>` with `data-record` record
  their value (`type=range`/`number` as numbers, checkbox as boolean,
  `select multiple` as an array). Radio and checkbox groups: put `data-record`
  on the wrapper; radios record the chosen value, checkboxes an array.
- `contenteditable` inside a `data-record` element records its text.
- Send is in the toolbar; do not add a Send button to the page. `data-send`
  on an option (`data-record` + `data-value`) records the value and sends in
  one click, for answers that need nothing else.
- `data-copy="#selector"` on a button copies that element's text (or a
  textarea's value) and shows "Copied".
- Two rewrites with the same keys and offered values are the same version.
  A rewrite that changes them is a new version: the user's answers move to
  `history` in `--read`, every control shows the page's own value again, and
  a "Last time" hint under each control says what they answered before.

### Recording from a script: an editor

A page where the user works on content rather than picks an option (a script
they write, a list they reorder) has state that no control owns. The page's
scripts get `window.bridge`:

```html
<textarea id="script"></textarea>
<script>
  const box = document.getElementById("script");
  bridge.ready(() => { box.value = bridge.get("script", { own: true }) || ""; });
  box.addEventListener("input", () => bridge.set("script", box.value));
</script>
```

- `bridge.set(key, value)` records like a `data-record` control (debounced;
  `--read` shows it under `answers`). A third argument is accepted and
  ignored.
- `bridge.clear(key)` takes the user's answer back, as if they had never
  answered. Use it for a "reset" control rather than setting a value that
  means "nothing chosen".
- `bridge.get(key)` returns their answer, or else the page's own value; call it
  inside `bridge.ready`. A page that restores its state must ask for the user's
  values only:
  `bridge.get(key, { own: true })` is `undefined` for a value the page itself
  proposed (a checked radio, a range's value) and they never touched, and
  `bridge.isDefault(key)` says which it is. Restoring a default as if they had
  chosen it puts back a proposal the page may have stopped making.
- `bridge.ready(fn)` runs `fn` once the user's answers are available, before
  the page is hashed, so keys read there are its questions from the start.

A key the page touches this way is one of its questions from then on, on
every later open too. A page declaring a key by its own action is not a new
version; a rewrite that adds or drops a
`data-record` question still is. A rewrite that simply stops calling `get`
for a key is not detected: the key stays a question until the sidecar is
removed.

## The same page on several screens

What someone does on a page (clicks, typing, sliders, drags, keys, scrolling
inside a box) is repeated on every device that has it open: the user's phone,
and the people a page is shared with. Nothing to add. It works because every
copy runs the same script on the same actions, so keep the script predictable:

- Build the page from its data and the user's actions, never from
  `Math.random()`, the time, or the window's width. Use CSS for narrow screens.
- Repeated actions never record an answer for somebody else.
- Playing media, embedded sites and password or file fields are not repeated.

## Shapes

### Decision

```html
<!doctype html>
<html lang="en">
<head><meta charset="utf-8"><title>Card layout for the archive</title></head>
<body>
<h1>Card layout for the archive</h1>
<p class="muted">The archive has 140 entries. Two layouts survive the content; pick one.</p>

<section id="layout">
<h2>Layout</h2>
<div class="options">
  <div data-record="layout" data-value="grid">
    <img src="/Users/you/Projects/site/shots/grid.png" alt="">
    <strong>Grid</strong>
    Three columns at desktop. Titles wrap to two lines on 12 of 140 entries.
  </div>
  <div data-record="layout" data-value="list">
    <img src="/Users/you/Projects/site/shots/list.png" alt="">
    <strong>List</strong>
    One entry per row. Nothing wraps; the page is 4.5 screens tall.
  </div>
</div>
</section>

<section id="corner-radius">
<h2>Corner radius</h2>
<label>Radius <input type="range" data-record="radius" min="0" max="24" value="8"></label>
</section>
</body>
</html>
```

`.options.stack` stacks options in one column. Put `<strong>` first in an
option: it becomes the option's name in "last time" hints. The kit makes
every option card reachable by keyboard (`tabindex="0"`, `role="button"`,
Enter or Space picks it), so do not add a `tabindex` yourself.

Options can also be radios, which is the right shape when the page is a
`<fieldset>` with a `<legend>` question, or when the options need a real
form control for assistive tech. Each card is a block with the radio first,
a `<label for>` as its title, and a `<span>` as its description; the chosen
card is marked by the browser:

```html
<fieldset class="options">
  <legend>Question 1?</legend>
  <div>
    <input type="radio" name="choice" id="c-a" value="a" data-record="choice">
    <label for="c-a">Option A</label>
    <span>Lorem ipsum dolor sit amet.</span>
  </div>
</fieldset>
```

Both shapes record the `value`; do not switch a page from one to the other
after the user has answered it (that changes what the page asks).

Do not pre-check an option. A `checked` radio or checkbox looks like a choice
even with the "default" tag the window gives it, and `--read` shows it under
`defaults`, not `answers`, until they change it. An unchecked checkbox
proposes nothing: it has no tag and is in neither list until they tick it. A range or select starts at
today's value, so what they leave alone means "keep it". A second click on a
chosen card or radio takes the answer back.

### Key and value

Numbers with names, as a list rather than prose. Use `.bars` when the numbers
compare; use `.metrics` when they are just facts:

```html
<dl class="metrics">
  <div><dt>bridges in your list</dt><dd>14</dd></div>
  <div><dt>waiting on you</dt><dd>3</dd></div>
</dl>
```

A bar can carry a tone: `data-tone="warn"` or `data-tone="bad"` on `.bar`.

A label with a value at the right, one per row, is `.row.between`: the label
takes the width, the value is a `.num` on the label's first baseline, so a
column of them lines up whatever the labels' lengths. A bordered `.card`
groups such rows:

```html
<div class="card">
  <div class="row between"><span><strong>Item 1</strong> · detail<br><span class="muted">Lorem ipsum</span></span><span class="num">2 h</span></div>
  <hr>
  <div class="row between"><span><strong>Item 2</strong></span><span class="num">1 h</span></div>
</div>
```

### Swatches

A handful of colours to pick from, with a hex field for one that is not
offered. Buttons carry `data-color`; the group records the hex and can drive
a property. For tuning a colour by feel use `.color` instead.

```html
<div class="swatches" data-record="tint" data-drive="--tint" data-target="#preview">
  <button type="button" data-color="#2f6feb"></button>
  <button type="button" data-color="#1a7f4b"></button>
  <input type="text" value="#2f6feb" spellcheck="false" aria-label="Hex">
</div>
```

### Draft with a Copy button

```html
<h1>Reply to Alex</h1>
<p class="muted">Short reply, informal.</p>
<pre class="draft" id="draft">Hi Alex,

lorem ipsum dolor sit amet …</pre>
<div class="actions">
  <button data-copy="#draft" class="primary">Copy</button>
  <button data-record="verdict" data-value="send">Send as is</button>
  <button data-record="verdict" data-value="rework">Rework</button>
</div>
<textarea data-record="changes" placeholder="What to change"></textarea>
```

A `<button>` with `data-record` and `data-value` stays a button, and the
chosen one is outlined in the accent. Never also print the draft in the chat.

### Screenshots: stacked and before/after

```html
<h2>All four breakpoints</h2>
<div class="shots">
  <figure><img src="/abs/path/320.png" alt=""><figcaption>320</figcaption></figure>
  <figure><img src="/abs/path/768.png" alt=""><figcaption>768</figcaption></figure>
</div>

<h2>Before / after</h2>
<div class="wipe">
  <img src="/abs/path/before.png" alt="">
  <img src="/abs/path/after.png" alt="">
  <input type="range" min="0" max="100" value="50" aria-label="Wipe">
</div>
```

The user drags across the wipe.

Screenshots always take the full width, one under another: never side by
side in `.compare` or a grid of your own, where each shrinks until nothing
in it can be read. Crop each to the part that matters: a dialog in a whole
window is still small at full width.

### Evidence: code, diffs, bars

`pre` and `language-*` are for source code and command output, nothing
else: a `pre` says "this is code" to the user, and columns spaced with
literal spaces break the first time a value gets longer. Aligned data is a table
(next section). Code blocks with a `language-` class are highlighted (html,
css, js, php, bash, json, yaml). A diff in `language-diff` is drawn as a
review: files with their counts, line numbers, changed words marked, a long
changed line shown once with the rest folded. Paste `git diff`, `git show` or
bare `-`/`+` lines as they are. A diff with nothing around it is a `.diff` file.

```html
<pre><code class="language-php">&lt;?php return $page->children()->listed();</code></pre>
<pre><code class="language-diff">- $items = $page->children();
+ $items = $page->children()->listed();</code></pre>
```

Numbers the user should compare get bars, no library: `--v` is the length in
percent of the widest.

```html
<div class="bars">
  <div class="bar" style="--v: 100"><span>Grid</span><b>1.9 s</b></div>
  <div class="bar" style="--v: 63"><span>List</span><b>1.2 s</b></div>
  <div class="bar" style="--v: 41" data-muted><span>Today</span><b>0.8 s</b></div>
</div>
```

### Diagrams: Mermaid

Never compute boxes, coordinates or arrows yourself. Write a `mermaid` block
and Bridge draws it (with [Pele](https://pele.run), every Mermaid diagram
type) in the window's colours, light and dark. In Markdown it is a fenced
block; in HTML, `<pre><code class="language-mermaid">`.

```mermaid
flowchart LR
  A([Agent writes page]) --> B[Bridge] --> C{Answered?}
  C -->|yes| L[Agent's inbox]:::hot
  C -.->|no| S[Waits]
  B --> D[(list.json)]
```

- `:::hot` makes a node the loud part. Mark the one or two that are the
  point, not more; leave colours to Bridge instead of `style` or `classDef`.

A block Pele cannot read is printed when you present the page, with the line;
fix it there.

### Aligned data: the annotated table

Rows of things with a few facts each (an id, its current value, where it
came from) are a `table.data`: the cells align, an optional `.remark` cell
trails quietly, and a `tbody` per group breaks the rows apart. This is the
shape for what would otherwise be a hand-spaced `pre`.

```html
<table class="data">
  <tbody>
    <tr><td><code>#item-1</code></td><td>"Lorem ipsum dolor"</td><td class="remark">fallback</td></tr>
    <tr><td><code>#item-2</code></td><td>…</td><td class="remark">fallback</td></tr>
  </tbody>
  <tbody>
    <tr><td><code>#item-1</code></td><td>"Sit amet consectetur"</td><td class="remark">the original</td></tr>
    <tr><td><code>#item-3</code></td><td>"Adipiscing elit"</td><td></td></tr>
  </tbody>
</table>
```

A `table.data` counts as one picture, however many rows it has: its cells
are data, not prose. Only its `.remark` cells count toward the page's words.
Keep the rows in the markup so the page patches in place.

### Tuning by feel: dials and colour

Numbers the user tunes by feel are dials, not sliders: one filled row per
value, draggable anywhere across the row, label left, readout right. Underneath
is a real range input, so keyboard and screen readers work.

Name a dial in their words, not the property's: "Weight" for a shadow, not
offset, blur and opacity. When several properties move together, one dial
drives one custom property and your CSS derives the rest from it
(`box-shadow: 0 calc(var(--weight) * 8px) calc(var(--weight) * 24px) rgb(0 0 0 / calc(var(--weight) * .35))`).
A dial per raw property is for when they asked for the numbers.

```html
<div class="dials">
  <label class="dial"><span>Radius</span><input type="range" data-record="radius" data-drive="--radius" data-unit="px" data-target=".preview" min="0" max="24" step="0.5" value="8"><output></output></label>
  <label class="dial"><span>Ease</span><input type="range" data-record="ease" data-drive="--ease" min="0" max="1" step="0.001" value="0.35"><output></output></label>
</div>
```

A dial with `data-record` is a question and wears the accent; one with only
`data-drive` moves the preview, answers nothing and is grey. The user sees
which is which before they touch either, and a control holding their answer is marked at
the control. So a key means "this is a question": a dial that only drives a
preview must not carry one "to be safe".

**Set `step` an order of magnitude finer than seems necessary.** A step the
user can feel but not land on is worse than no control: 0.05 over 0 to 1 gives them
twenty positions and they wanted the one between two of them. The readout
carries the precision; `data-unit` is appended to it.

A colour is a `.color` element, never `<input type="color">` (WebKit opens
the system picker at the bottom of the window, detached from the thing being
recoloured). It is three OKLCH dials with a swatch, a hex field and a gamut
readout (sRGB, P3, out of gamut); it records the colour as an `oklch()`
string and drives a custom property with it, so a colour can be tuned against
a live site like any number:

```html
<div class="color" data-record="accent" data-drive="--accent" value="oklch(0.62 0.19 250)"></div>
```

### Controls that drive the preview

A control that only records is decoration. Give it `data-drive` and it sets a
CSS custom property as it moves, on the elements it names in this page and,
if the page embeds a live site, on that site's root as well:

```html
<style>.preview { border-radius: var(--radius, 4px); padding: var(--pad, 8px) }</style>
<label>Radius <input type="range" data-record="radius" data-drive="--radius" data-unit="px" data-target=".preview" min="0" max="24" value="4"></label>
<label>Padding <input type="range" data-record="pad" data-drive="--pad" data-unit="px" min="0" max="48" value="10"></label>
<div class="preview">The thing being decided</div>
<iframe src="https://site.test/archive" style="width:100%;height:520px"></iframe>
```

- `data-drive="--prop"` names the property; `data-unit` is appended
  (`px`, `rem`, `ms`, `%`, or nothing for colours and keywords).
- `data-target` is a selector in this page (default `:root`).
  `data-frame-target` is a selector inside the embedded site (default its
  `:root`, so `var(--pad)` anywhere in the site follows the slider).
- The user's recorded values are applied again when the page is reopened, so
  what they see matches what `--read` returns.
- The site must use the property: `padding: var(--pad, 10px)` in its CSS. For
  a site you are editing that is the point: wire the property into the real
  stylesheet, present the page, and let the user tune it in place.

In a `.jsx` page use an inline style for your own tree
(`style={{ '--radius': radius + 'px' }}`) and `drive('--pad', pad + 'px')`
from `@bridge` to reach an embedded site.

### Code as evidence

Code from a file is quoted, never retyped: name the file and the lines and
Bridge reads them in, with the path and range shown above. A path is relative
to the page's folder, or absolute. Leave the block empty.

```html
<pre><code class="language-php" data-quote="site/templates/article.php:12-30"></code></pre>
```

In Markdown: a fence with `quote=site/templates/article.php:12-30` after the
language. A path that cannot be read is printed when you present the page.

A `pre` is already a panel. Never wrap it in `.evidence`: the kit paints
nothing for a surface inside a surface, so the doubled box cannot appear,
but the padding you meant is lost too. `.evidence` is for a factual line or
two (a number, a measurement, a quote), not a container.

```html
<p>The template puts the language switch inside the nav:</p>
<pre><code class="language-html">&lt;nav&gt;…&lt;/nav&gt;</code></pre>
```

### A finding that needs explaining

The common hard case: a complicated finding that has to be understood before
it can be decided. Lead with the decision, put under it only the evidence
that decides it, and keep the page to about a screen and a half. Two long
code blocks, a table, an iframe and eleven paragraphs before the first
question make a page four windows tall, and a good analysis does not save it.
If the analysis genuinely needs more,
the rest goes in a `<details>` they can open, or in chat. One question per
page; two at most, and never three.

### Explorable

How a piece of code works, shown by running it and letting the user move it:

- Run the real code: import the project's module directly, by a path
  relative to the page or an absolute file path, as below. For a look, embed
  the real site in a frame instead.
- One step per heading: a heading that states the point, one line that
  starts with a verb, then a big visual.
- The finding stands in one line at the top; the controls let them see it
  happen.
- Next to a slider, show key states at once: a row of small multiples, the
  result at three settings side by side.
- Slow down what is too fast to see: record one cycle, then a step button
  and a scrubber over it, not autoplay.
- One function turns the state into everything shown: the picture, the
  readouts and the text for screen readers. Each control changes the state
  and calls it, so a readout can never disagree with the picture.
- Labels and readouts sit next to what they describe, axes are labelled.
- Silent by default; any sound starts only after a click.
- Anything they drag gets `user-select: none` and `preventDefault()` on
  `pointerdown`, or a real mouse selects the page's text instead.

A module whose own imports are bare package names (`from 'three'`) needs
bundling first: `npx esbuild src/rope.js --bundle --format=esm --outfile=rope.js`.

### Live site next to evidence

```html
<h2>The page as it is now</h2>
<iframe src="http://site.test/archive" style="width:100%;height:520px;border:1px solid var(--bridge-line);border-radius:8px"></iframe>
```

A page that explains a site's code should run the site's real modules. Present
it with `bridge learn.html --site http://site.test`: the page then has the
site's origin, so `import … from '/assets/js/menu.js'` loads from the site and
a frame of the site is same-origin, its document yours to reach into. Files
beside the page (`helper.js`, `shot.png`) and paths on disk still load from
disk; any other path is the site's. Never write your own proxy for this.
Check it first with `bridge --shot learn.html out.png --site http://site.test`.
After changing the site's CSS or templates, `bridge --reload learn.html`: the
window does not reload a frame on its own.

The frame earns its place by what is around it. For a site the user should
only look at, give them the URL in your reply.

A link clicked in the frame stays in the frame when it goes to the same host
and opens in the user's browser when it goes elsewhere. Set
`data-links="window"` on the iframe to keep every link in the frame, or
`data-links="browser"` to send every link out. A `target="_blank"` link always
opens in the browser.

Any site loads in a frame unless it refuses to be framed with
`X-Frame-Options` or CSP `frame-ancestors`, which every browser obeys.
Presenting the page names a frame that refuses on stderr, and the page says
so above the blank frame. Then present the URL on its own (it loads as the
page), or put a local proxy in front of it that drops
those two headers. A proxy that passes them through is still refused.

### Plan

Write `plan.html`, never `plan.md`. A plan exists to settle something, so
put that thing on the page: a mock of the window or page with the real labels,
screenshots of the peers your research looked at, the steps as a timeline,
the choice as a Decision. Research findings become those pictures, not bullets
under bullets. Keep prose to what no picture carries. Before presenting,
`--shot` it and look at it as the user will. Nothing to answer: the user
crosses it when they have read it.

### Sound

A page is a `file://` document. Workers, `import()` and `fetch()` from blob
URLs work. An AudioWorklet module from a blob URL is refused by some WebKit
versions ("Cross-origin script load denied") and loaded by others, so write
the processor to a file beside the page and load that; it works on every
version, no local server needed:

```js
const ctx = new AudioContext();
await ctx.audioWorklet.addModule('synth-processor.js'); // a file next to the page
```

## Pages written for another kit

A page that styles itself with variables from elsewhere (`--ink`, `--paper`,
`--rule`, `--accent`, `--surface`) renders here with those rules silently
resolving to nothing. The kit defines only `--bridge-accent`,
`--bridge-muted`, `--bridge-line`, `--bridge-panel` and `--bridge-radius`;
use those, or `Canvas`/`CanvasText` for surface and text.

## What the base stylesheet gives you

Blocks on the page, in a `.card` and in an option card are spaced by one
rule: each gets `margin-top: var(--bridge-flow)` (12px) from the one before.
Give your own elements no outer margins; set `--bridge-flow` on one if it
needs more or less room above it. That rule is for text and cards. A drawing
built from positioned pieces goes in a plain `div` of its own, never a
`.card`: positioned children of the page or a card get the margin too and
move down by it. To space a column of your own pieces, use `.stack` (a flex
column with `gap`; set `--bridge-gap` on it, 12px by default).

Long words wrap and, when the page names its language (`<html lang="de">`),
hyphenate, so a German compound stays inside its card. A table too wide for
the page scrolls sideways in its own box; the page itself never does. A
`disabled` button or input is dimmed.

The kit's look (type, spacing, tables, panels, bars) sits in a cascade layer,
so any rule the page writes wins over it, whatever its specificity. The parts
that ask (inputs, buttons, option cards, dials) stay outside the layer, so
answering looks the same on every page.

`h1 h2 h3 p ul ol table pre code img figure figcaption hr small .muted`,
`.options` (grid of option cards), `.options.stack`, `.stack` (flex column with gap), `.row` (flex row),
`.row.between` with `.num` (label and value on one line), `.card` (bordered
box), `.actions` (button row with top margin), `.compare` (two columns),
`.evidence` (quiet panel for a factual line or two), `.draft` (pre-wrapped
text panel), `.shots` (screenshots, full width, one under another), `.wipe` (before/after), `.bars` and
`.bar` (compared numbers), `.metrics` (key and value), `.data` with `.remark`
(annotated table), `.swatches` (a few colours to pick from), `.dials` and `.dial` (tuning by feel), `.color` (OKLCH colour),
`.language-*` on `code` (highlighting; `.language-diff` for diffs),
`.primary` and `[data-send]` (accent button), `.button` (a link that looks
like one). Colours: `var(--bridge-accent)`, `var(--bridge-muted)`,
`var(--bridge-line)`, `var(--bridge-panel)`; your own palette goes in your
`<style>` next to its dark variant.

Nothing else exists. A class the kit does not define and the page does not
define in its own `<style>` styles nothing, and the CLI says so on stderr
when it presents the page (`bridge: unknown classes: …`); write the style or
use a shape from this list.
