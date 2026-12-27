// coop 0.1.0 6ad74d1
var coop = (() => {
  var __defProp = Object.defineProperty;
  var __getOwnPropDesc = Object.getOwnPropertyDescriptor;
  var __getOwnPropNames = Object.getOwnPropertyNames;
  var __hasOwnProp = Object.prototype.hasOwnProperty;
  var __export = (target, all) => {
    for (var name in all)
      __defProp(target, name, { get: all[name], enumerable: true });
  };
  var __copyProps = (to, from, except, desc) => {
    if (from && typeof from === "object" || typeof from === "function") {
      for (let key of __getOwnPropNames(from))
        if (!__hasOwnProp.call(to, key) && key !== except)
          __defProp(to, key, { get: () => from[key], enumerable: !(desc = __getOwnPropDesc(from, key)) || desc.enumerable });
    }
    return to;
  };
  var __toCommonJS = (mod) => __copyProps(__defProp({}, "__esModule", { value: true }), mod);

  // <stdin>
  var stdin_exports = {};
  __export(stdin_exports, {
    BARE: () => BARE,
    COUNTED: () => COUNTED,
    NAME: () => NAME,
    NAME_HEIGHT: () => NAME_HEIGHT,
    advance: () => advance,
    arrowSvg: () => arrowSvg,
    boxNode: () => boxNode,
    colourOf: () => colourOf,
    hasArrived: () => hasArrived,
    important: () => important,
    nameNode: () => nameNode,
    nameWidth: () => nameWidth,
    play: () => play,
    receive: () => receive,
    setImportant: () => setImportant,
    settle: () => settle,
    startPlayback: () => startPlayback
  });

  // src/playback.js
  var GAP = 40;
  var DRIFT = 600;
  var DELAY = { first: 70, least: 45, most: 150, spare: 12, calm: 0.06, remembered: 1e4, oneLateIn: 128 };
  var STRETCH = 1500;
  var SOFT = 55;
  var LATE = 1e3;
  var KEPT = 5e3;
  var MOST = 1e3;
  var MISSING = 300;
  var TOGETHER = 5;
  var FRAME = 17;
  var EASE = { least: 28, most: 118, slope: 4 };
  var HERE = 0.05;
  var mix = (from, to, share) => from + (to - from) * share;
  var still = () => ({ x: [0, 0, 0], y: [0, 0, 0] });
  var isStill = (one, other) => one.x === other.x && one.y === other.y && one.key === other.key;
  var isRest = ([from, to]) => isStill(from, to) && from.rest === to.rest;
  var startPlayback = (carried = (last, spot) => ({ x: spot.x - last.x, y: spot.y - last.y })) => ({ moment: null, carried, pointers: /* @__PURE__ */ new Map(), trail: [], arrived: -Infinity, offset: Infinity, delay: DELAY.first, waits: [], head: null, time: null, paused: 0, skips: 0, leaps: 0 });
  function receive(playback, steps, now) {
    const { trail } = playback;
    const newest = trail.at(-1)?.at ?? -Infinity;
    const news = [];
    for (const step of steps) if (step.at > (news.at(-1)?.at ?? newest)) news.push(step);
    if (!news.length) return;
    leaveOutPause(playback, now, 0);
    if (news[0].at - newest <= GAP) adapt(playback, now - playback.offset - newest + DELAY.spare, now);
    for (const step of news) {
      const last = trail.at(-1);
      const gap = last && step.x === last.x && step.y === last.y ? DRIFT : GAP;
      if (last && step.at - last.at > gap) trail.push({ ...last, at: step.at - gap / 2 });
      trail.push({ ...step, key: step.thing && JSON.stringify(step.thing), rest: JSON.stringify([step.place, step.view]) });
    }
    const { at } = news.at(-1);
    while (trail.length > MOST || trail[1]?.at < at - KEPT) trail.shift();
    const hasRested = now - playback.arrived > 1e3;
    playback.arrived = now;
    playback.offset = Math.min(hasRested ? Infinity : playback.offset, now - at);
  }
  function leaveOutPause(playback, now, most) {
    if (playback.time !== null && hasArrived(playback)) playback.paused += Math.max(0, now - playback.paused - playback.time - most);
  }
  function adapt(playback, needed, now) {
    const { waits, arrived } = playback;
    if (now - arrived < TOGETHER) return;
    waits.push({ needed, at: now });
    while (waits[0].at < now - DELAY.remembered) waits.shift();
    const longest = waits.map((wait) => wait.needed).sort((one, other) => other - one);
    const late = Math.max(1, Math.floor(waits.length / DELAY.oneLateIn));
    const goal = Math.min(DELAY.most, Math.max(DELAY.least, longest[late] ?? playback.delay));
    playback.delay = Math.max(goal, playback.delay + (goal - playback.delay) * DELAY.calm);
  }
  function advance(playback, now) {
    const { trail, pointers } = playback;
    if (!trail.length) return;
    leaveOutPause(playback, now, FRAME);
    const time = now - playback.paused;
    const passed = time - (playback.time ?? time);
    for (const [name, { played }] of pointers) if (time - played >= MISSING) pointers.delete(name);
    const due = now - playback.offset - playback.delay;
    const behind = due - passed - (playback.head ?? due - passed);
    playback.time = time;
    playback.head = due - behind * Math.exp(-passed / STRETCH);
    while (trail.length > 1 && (trail[1].at <= playback.head || trail[1].at <= due && isRest(trail))) {
      playback.head = Math.max(playback.head, trail[1].at);
      trail.shift();
    }
    if (trail[1]?.at <= due && due - playback.head > LATE) {
      playback.skips++;
      playback.head = due;
      while (trail[1]?.at <= due) trail.shift();
    }
    const [from, to = from] = trail;
    if (to === from) playback.head = Math.min(playback.head, from.at);
    const share = to === from ? 1 : Math.max(0, (playback.head - from.at) / (to.at - from.at));
    playback.moment = { from, to, share, at: to === from ? Math.max(due, from.at) : playback.head };
  }
  function play(playback, locate, name = "pointer") {
    const { moment, time, skips, carried, pointers } = playback;
    if (!moment) return null;
    const { from, to, share } = moment;
    if (!pointers.has(name)) pointers.set(name, { glide: still(), drawn: null, place: null, seen: time, played: time, moved: { x: 0, y: 0 }, passed: 0, settled: null, skips, leaps: playback.leaps++ });
    const pointer = pointers.get(name);
    const { drawn, place, seen, played } = pointer;
    const isRecent = time - seen < MISSING;
    pointer.played = time;
    soften(pointer.glide, time - played);
    Object.assign(pointer, { moved: { x: 0, y: 0 }, passed: time - played, settled: pointer.settled?.at === played ? pointer.settled : null });
    const spot = to.thing && locate(to);
    if (!spot) return isRecent ? drawn : pointer.drawn = null;
    const before = drawn?.step;
    const isMoving = before && before.kind === to.kind && isRecent;
    if (before && !isMoving) pointer.leaps = playback.leaps++;
    if (!isMoving) Object.assign(pointer, { glide: still(), settled: null });
    const { glide, leaps } = pointer;
    const held = isMoving && (before === to ? spot : locate(before) ?? place);
    const here = from === to ? spot : (from.thing && locate(from)) ?? (held || spot);
    const start = startOf(from, to, here, spot);
    const way = from.key && from.kind === to.kind ? share : 1;
    const along = (side) => mix(start[side], spot[side], way);
    if (isMoving) {
      pointer.moved = carried(place, held);
      const skipped = startOf(before, from, held, here);
      for (const side of ["x", "y"]) {
        shift(glide, side, place[side] + pointer.moved[side] - held[side]);
        if (before !== to) shift(glide, side, held[side] - skipped[side] + here[side] - start[side]);
      }
    }
    if (isMoving && (seen < played || pointer.skips !== skips)) for (const side of ["x", "y"]) shift(glide, side, drawn[side] - along(side) - glide[side][0]);
    Object.assign(pointer, { seen: time, place: spot, skips });
    return pointer.drawn = { ...spot, x: along("x") + glide.x[0], y: along("y") + glide.y[0], step: to, leaps };
  }
  function startOf(from, to, here, spot) {
    if (isStill(from, to)) return here;
    const back = (side) => spot[side] - shared(to[side] - from[side], spot[side] - here[side]);
    return { x: back("x"), y: back("y") };
  }
  var shared = (one, other) => one * other > 0 ? Math.sign(one) * Math.min(Math.abs(one), Math.abs(other)) : 0;
  function settle(playback, goal, by, name = "pointer") {
    const pointer = playback.pointers.get(name);
    const { settled, moved, passed, played: at } = pointer;
    const { near, drawn } = settled ?? { near: goal, drawn: goal };
    const { x, y } = by ?? moved;
    const [start, last] = [near, drawn].map((spot) => ({ x: spot.x + x, y: spot.y + y }));
    const far = Math.hypot(goal.x - start.x, goal.y - start.y);
    const first = towards(start, goal, passed / Math.min(EASE.most, EASE.least + far / EASE.slope));
    const next = settled ? { near: first, drawn: towards(last, first, passed / EASE.least), goal, at } : { near: goal, drawn: goal, goal, at };
    pointer.settled = next;
    return next.drawn;
  }
  var towards = (from, to, time) => ({ x: mix(from.x, to.x, 1 - Math.exp(-time)), y: mix(from.y, to.y, 1 - Math.exp(-time)) });
  var isAt = ({ goal, near, drawn }) => [near, drawn].every(({ x, y }) => Math.abs(goal.x - x) < HERE && Math.abs(goal.y - y) < HERE);
  var hasArrived = ({ trail, pointers }) => trail.length < 2 && [...pointers.values()].every(({ glide, seen, played, drawn, settled }) => (!settled || isAt(settled)) && (drawn ? seen === played : true) && [...glide.x, ...glide.y].every((value) => Math.abs(value) < HERE));
  function shift(glide, side, by) {
    glide[side] = glide[side].map((value) => value + by);
  }
  function soften(glide, passed) {
    const time = passed / SOFT;
    const fade = Math.exp(-time);
    for (const side of ["x", "y"]) {
      const [first, second, third] = glide[side];
      glide[side] = [(first + second * time + third * time * time / 2) * fade, (second + third * time) * fade, third * fade];
    }
  }

  // src/look.js
  var COUNTED = 1e3;
  var TURN = 137.508;
  var SHADES = ["0.62 0.19", "0.42 0.15", "0.54 0.13"];
  var SAME_SHADE = 8;
  var FIRST = 20;
  var ARROW = "M1.5.4 15.3 5.6c1.1.4 1.1 1.9 0 2.3L10 9.9 8 15.2c-.4 1.1-1.9 1.1-2.3 0L.5 1.4C.2.7.8.1 1.5.4Z";
  var NAME_HEIGHT = 22;
  var NAME_FONT = "600 12px system-ui, sans-serif";
  var NAME_PADDING = 8;
  var LONGEST_NAME = 240;
  var WIDEST_NAME = 0.45;
  var BARE = { all: "unset" };
  var BOX = {
    display: "block",
    width: "max-content",
    height: "auto",
    margin: "0",
    padding: "0",
    border: "0",
    float: "none",
    background: "none",
    "font-style": "normal",
    visibility: "inherit",
    "color-scheme": "inherit"
  };
  var LINE = { transform: "none", opacity: "1", filter: "none" };
  var NAME = {
    padding: `0 ${NAME_PADDING}px`,
    "box-sizing": "border-box",
    height: `${NAME_HEIGHT}px`,
    "max-width": `min(${LONGEST_NAME}px, ${WIDEST_NAME * 100}vw)`,
    overflow: "hidden",
    "border-radius": `${NAME_HEIGHT / 2}px`,
    font: NAME_FONT,
    "line-height": `${NAME_HEIGHT}px`,
    "letter-spacing": "normal",
    "text-transform": "none",
    "white-space": "nowrap",
    "text-overflow": "ellipsis",
    "-webkit-font-smoothing": "antialiased",
    color: "light-dark(#000, #fff)",
    background: "light-dark(rgb(255 255 255/.72), rgb(40 40 39/.72))",
    "backdrop-filter": "blur(12px) saturate(1.5)",
    "box-shadow": "inset 0 .75px .5px light-dark(rgb(255 255 255/.9), rgb(255 255 255/.25)), inset 0 -.75px .5px light-dark(rgb(255 255 255/.5), rgb(255 255 255/.14)), 0 0 0 .5px rgb(0 0 0/.12), 0 1px 2px rgb(0 0 0/.08)"
  };
  function colourOf(id) {
    const index = (id - 1) % COUNTED;
    return `oklch(${SHADES[Math.floor(index / SAME_SHADE) % SHADES.length]} ${(FIRST + index * TURN) % 360})`;
  }
  function setImportant(node, look) {
    for (const [property, value] of Object.entries(look)) node.style.setProperty(property, value, "important");
  }
  var important = (look) => Object.entries(look).map(([property, value]) => `${property}:${value}!important`).join(";");
  function boxNode(page, look) {
    const node = page.createElement("i");
    node.ariaHidden = "true";
    node.style.all = "initial";
    setImportant(node, { ...BOX, ...look });
    return node;
  }
  var arrowSvg = (colour) => `<svg viewBox="0 0 18 18" aria-hidden="true" style='${important({ ...BARE, display: "block", width: "19px", height: "19px", overflow: "visible", filter: "drop-shadow(0 1px 1px rgb(0 0 0/.22))" })}'><path d="${ARROW}" style='${important({ ...LINE, fill: colour, stroke: "#fff", "stroke-width": "2.75px", "stroke-linejoin": "round", "paint-order": "stroke" })}'/></svg>`;
  var nameNode = (page, look) => boxNode(page, { ...NAME, ...look });
  var ruler;
  function nameWidth(page, name) {
    if (!ruler) {
      ruler = document.createElement("canvas").getContext("2d");
      ruler.font = NAME_FONT;
    }
    return Math.min(LONGEST_NAME, page.defaultView.innerWidth * WIDEST_NAME, ruler.measureText(name).width + 2 * NAME_PADDING);
  }
  return __toCommonJS(stdin_exports);
})();
