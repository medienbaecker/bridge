function __bridgeInit(options) {
  if (globalThis.__bridge) return;
  const handler = window.webkit?.messageHandlers?.bridge ?? globalThis.__bridgeRemote;
  const app = window.webkit?.messageHandlers?.phone;
  const post = (type, data = {}) => handler.postMessage({ type, ...data });

  // A frame from another origin cannot read its own iframe element, so it asks
  // the frame around it for its data-links.
  window.addEventListener('message', (e) => {
    if (e.data?.bridgeLinks !== '?') return;
    const frame = [...document.querySelectorAll('iframe')].find((f) => f.contentWindow === e.source);
    if (frame) e.source.postMessage({ bridgeLinks: frame.dataset.links || 'external' }, '*');
  });

  // Inside an embedded frame (a live site in an iframe) the runtime only
  // receives driven CSS properties; everything else belongs to the top page.
  if (window !== window.top) {
    window.addEventListener('message', (e) => {
      if (e.source === window.parent && e.data?.bridgeLinks && e.data.bridgeLinks !== '?') post('frame-links', { links: e.data.bridgeLinks });
    });
    window.parent.postMessage({ bridgeLinks: '?' }, '*');
    globalThis.__bridge = {
      drive(prop, value, target) {
        for (const el of document.querySelectorAll(target || ':root')) el.style.setProperty(prop, value);
      },
    };
    const announce = () => post('frame-ready', { url: location.href });
    if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', announce); else announce();
    return;
  }
  const state = { answers: {}, proposed: {}, status: 'open', readOnly: false, previous: null, timers: {}, patches: 0, watching: false, refused: {} };
  const root = document.documentElement;

  const style = document.createElement('style');
  style.className = 'bridge-style';
  style.textContent = (options.local ? __BRIDGE_CSS.page + '\n' : '') + __BRIDGE_CSS.ui;
  root.appendChild(style);

  const ours = (node) => node.nodeType === 1 && [...(node.classList || [])].some((c) => c.startsWith('bridge-'));

  const acts = { waiting: [], coming: [], busy: false, running: false, ready: false, replaying: false, replayed: -1000, touched: -1000, typed: null, held: null, dragged: null, over: null, under: null, cargo: null, scrolled: new WeakMap() };

  // ---- answers

  function valueOf(el) {
    switch (el.type) {
      case 'checkbox': return el.checked;
      case 'number': case 'range': return el.value === '' ? null : Number(el.value);
      case 'select-multiple': return [...el.selectedOptions].map((o) => o.value);
      default: return el.value;
    }
  }

  // A dial that records looks like one that only previews, so a control holding
  // an answer is marked, or a value tried in passing gets sent by mistake.
  function markAnswered(key, on) {
    const k = CSS.escape(key);
    for (const el of document.querySelectorAll(`input[data-record="${k}"]:not([type=checkbox]):not([type=radio]), select[data-record="${k}"], textarea[data-record="${k}"], .color[data-record="${k}"]`)) {
      el.toggleAttribute('data-answered', on);
      for (const label of el.labels || []) {
        if (label.classList.contains('dial')) continue;
        label.querySelector(':scope .bridge-answered-dot')?.remove();
        if (!on) continue;
        const dot = document.createElement('span');
        dot.className = 'bridge-answered-dot';
        if (el.tagName === 'TEXTAREA' && label.contains(el)) el.before(dot); else label.append(dot);
      }
      (el.closest('.dial') || el).title = on ? 'Your answer' : '';
    }
  }

  const same = (a, b) => JSON.stringify(a) === JSON.stringify(b);
  const empty = (v) => v === '' || v === null || v === undefined || (Array.isArray(v) && !v.length);

  function record(key, value, delay, fromScript) {
    if (state.readOnly) return;
    const proposed = state.proposed || {};
    if (!fromScript && (key in proposed ? same(value, proposed[key]) : empty(value) || value === false)) { clear(key); return; }
    state.answers[key] = value;
    markAnswered(key, true);
    markDefaults();
    if (state.status === 'sent') setStatus('open');
    clearTimeout(state.timers[key]);
    delete state.timers[key];
    if (delay) state.timers[key] = setTimeout(() => { delete state.timers[key]; post('record', { key, value }); }, 150);
    else post('record', { key, value });
  }

  function clear(key) {
    clearTimeout(state.timers[key]);
    delete state.timers[key];
    if (state.readOnly || !(key in state.answers)) return;
    delete state.answers[key];
    markAnswered(key, false);
    markDefaults();
    if (state.status === 'sent') setStatus('open');
    post('record', { key, clear: true });
  }

  const labelOf = (input) => (input.id && document.querySelector(`label[for="${CSS.escape(input.id)}"]`)) || input.closest('label');

  function markDefaults() {
    for (const t of document.querySelectorAll('bridge-default')) t.remove();
    for (const el of document.querySelectorAll('[data-default], [data-default-tag]')) { el.removeAttribute('data-default'); el.removeAttribute('data-default-tag'); }
    if (state.readOnly) return;
    const tag = (after, inside) => {
      if (inside) { after.setAttribute('data-default-tag', ''); return; }
      const t = document.createElement('bridge-default');
      t.className = 'bridge-default';
      t.textContent = 'default';
      t.title = "The page's value; you have not changed it";
      after.insertAdjacentElement('afterend', t);
    };
    for (const key of Object.keys(state.proposed || {})) {
      if (key in state.answers) continue;
      for (const el of document.querySelectorAll(`[data-record="${CSS.escape(key)}"]`)) {
        if (ours(el)) continue;
        const dial = el.closest('.dial');
        if (dial) dial.setAttribute('data-default', '');
        else if (el.matches('input[type=radio], input[type=checkbox]')) { if (el.checked) { const label = labelOf(el); if (label) tag(label, true); else tag(el); } }
        else if (el.matches('input, select, textarea, .color')) { el.setAttribute('data-default', ''); tag(el); }
        else {
          const radio = el.querySelector('input[type=radio]:checked');
          if (radio) { const label = labelOf(radio); if (label) tag(label, true); else tag(radio); }
          else if (el.querySelector('input[type=checkbox]')) { const legend = el.querySelector('legend'); tag(legend || el, true); }
        }
      }
    }
  }

  function unanswerRadio(radio) {
    const key = radio.dataset.record || radio.closest('[data-record]')?.dataset.record;
    if (!key || state.readOnly || !(key in state.answers)) return;
    radio.checked = false;
    const proposed = (state.proposed || {})[key];
    if (proposed !== undefined && radio.name) {
      for (const other of document.querySelectorAll(`input[type=radio][name="${CSS.escape(radio.name)}"]`)) other.checked = other.value === String(proposed);
    }
    clear(key);
  }

  function select(el, key = el.dataset.record) {
    for (const sibling of document.querySelectorAll(`[data-record="${CSS.escape(key)}"][data-value]`)) {
      const on = sibling === el;
      sibling.toggleAttribute('data-selected', on);
      sibling.setAttribute('aria-pressed', on);
    }
  }

  function resetControl(el, force) {
    if (el.type === 'checkbox' || el.type === 'radio') el.checked = el.defaultChecked;
    else if (el.matches('select')) for (const o of el.options) o.selected = o.defaultSelected;
    else if (force || document.activeElement !== el) el.value = el.defaultValue;
  }

  function resetUnanswered(answers, force) {
    const seen = new Set();
    for (const el of document.querySelectorAll('[data-record]')) {
      const key = el.dataset.record;
      if (key in answers || ours(el)) continue;
      if (!seen.has(key)) { seen.add(key); markAnswered(key, false); }
      if (el.classList.contains('color')) color.set(el, el.getAttribute('value') || color.initial);
      else if (el.dataset.value !== undefined) { if (el.hasAttribute('data-selected')) { el.removeAttribute('data-selected'); el.setAttribute('aria-pressed', 'false'); } }
      else if (el.matches('input, select, textarea')) resetControl(el, force);
      else if (!el.isContentEditable) {
        for (const input of el.querySelectorAll('input, select, textarea')) resetControl(input, force);
        swatches.mark(el);
      }
    }
  }

  function applyAnswers(answers, force) {
    resetUnanswered(answers, force);
    for (const [key, value] of Object.entries(answers)) {
      markAnswered(key, true);
      const els = document.querySelectorAll(`[data-record="${CSS.escape(key)}"]`);
      for (const el of els) {
        if (el.classList.contains('color')) color.set(el, String(value));
        else if (el.dataset.value !== undefined) {
          const on = Array.isArray(value) ? value.includes(el.dataset.value) : el.dataset.value === String(value);
          el.toggleAttribute('data-selected', on);
          el.setAttribute('aria-pressed', on);
        } else if (el.matches('input[type=checkbox]')) el.checked = value === true;
        else if (el.matches('input[type=radio]')) el.checked = el.value === String(value);
        else if (el.matches('input, select, textarea')) {
          if (el.type === 'select-multiple') for (const o of el.options) o.selected = (value || []).includes(o.value);
          else if (document.activeElement !== el) el.value = value ?? '';
        } else if (el.isContentEditable) { if (document.activeElement !== el) el.textContent = value ?? ''; }
        else {
          for (const input of el.querySelectorAll('input[type=radio], input[type=checkbox]')) {
            input.checked = Array.isArray(value) ? value.includes(input.value) : input.value === String(value);
          }
          const text = el.querySelector('input:not([type=radio]):not([type=checkbox]), textarea');
          if (text && typeof value === 'string' && document.activeElement !== text) text.value = value;
          swatches.mark(el);
        }
      }
    }
  }

  function applyPrevious(previous) {
    for (const el of document.querySelectorAll('.bridge-previous')) el.remove();
    if (!previous) return;
    for (const [key, value] of Object.entries(previous)) {
      if (key in state.answers) continue;
      const els = document.querySelectorAll(`[data-record="${CSS.escape(key)}"]`);
      if (!els.length) continue;
      const last = els[els.length - 1];
      const host = last.closest('.dial') || (last.dataset.value !== undefined && last.parentElement.classList.contains('options') ? last.parentElement : last.closest('label') || last);
      const hint = document.createElement('span');
      hint.className = 'bridge-previous';
      let text = Array.isArray(value) ? value.join(', ') : String(value);
      if (last.dataset.value !== undefined) {
        const picked = [value].flat().map(String);
        const chosen = [...els].filter((e) => picked.includes(e.dataset.value));
        if (chosen.length) text = chosen.map((e) => (e.querySelector('strong, b, h3') || e).textContent.trim().split('\n')[0]).join(', ');
      }
      hint.textContent = text;
      host.insertAdjacentElement('afterend', hint);
    }
  }

  function frameRefused(url, why) {
    if (url) state.refused[new URL(url).host] = why;
    for (const el of document.querySelectorAll('.bridge-frame-refused')) el.remove();
    for (const frame of document.querySelectorAll('iframe[src]')) {
      let host;
      try { host = new URL(frame.src).host; } catch { continue; }
      const why = state.refused[host];
      if (!why) continue;
      const notice = document.createElement('p');
      notice.className = 'bridge-frame-refused';
      notice.textContent = `${host} refuses to be shown in a frame (${why}). Present the URL on its own, or serve it through a proxy that drops that header.`;
      frame.insertAdjacentElement('beforebegin', notice);
    }
  }

  function shape() {
    const q = {};
    for (const el of document.querySelectorAll('[data-record]')) {
      const k = el.dataset.record;
      const offered = q[k] || (q[k] = []);
      if (el.classList.contains('color')) offered.push('color');
      else if (el.dataset.value !== undefined) offered.push('=' + el.dataset.value);
      else if (el.matches('select')) offered.push('select:' + [...el.options].map((o) => o.value).join('|'));
      else if (el.matches('input')) offered.push('input:' + el.type + (el.min !== '' ? `:${el.min}-${el.max}` : ''));
      else if (el.matches('textarea') || el.isContentEditable) offered.push('text');
      else offered.push('group:' + [...el.querySelectorAll('input')].map((i) => i.type + '=' + (i.type === 'radio' || i.type === 'checkbox' ? i.value : i.getAttribute('value') || '')).join('|'));
    }
    const api = [];
    let declared = [];
    try { declared = JSON.parse(root.dataset.bridgeDeclare || '[]'); } catch (e) { /* malformed */ }
    for (const k of declared) if (!(k in q)) { q[k] = ['api']; api.push(k); }
    const questions = Object.keys(q).sort();
    return { questions, api, offers: offers(questions, api), shape: JSON.stringify(questions.map((k) => [k, q[k].sort()])) };
  }

  function offers(questions, api) {
    if (questions.length !== 1 || api.length) return [];
    const els = [...document.querySelectorAll(`[data-record="${CSS.escape(questions[0])}"]`)];
    const name = (el) => (el.querySelector('strong')?.textContent || el.textContent).trim().replace(/\s+/g, ' ').slice(0, 40);
    const list = els.map((el) => {
      if (el.dataset.value !== undefined && !el.classList.contains('color') && !el.closest('[data-multiple]')) return [el.dataset.value, name(el)];
      if (el.matches('input[type=radio]')) {
        const label = el.id && document.querySelector(`label[for="${CSS.escape(el.id)}"]`);
        return [el.value, label ? name(label) : el.value];
      }
      return null;
    });
    return list.length >= 2 && list.length <= 6 && list.every((o) => o && o[1]) ? list : [];
  }

  function setStatus(status) {
    state.status = status;
    root.dataset.bridgeStatus = status;
  }

  function apply(payload) {
    const rewritten = state.version !== undefined && payload.version !== state.version;
    state.version = payload.version;
    const unsaved = rewritten ? [] : Object.keys(state.timers).filter((key) => key in state.answers).map((key) => [key, state.answers[key]]);
    state.answers = { ...payload.answers, ...Object.fromEntries(unsaved) };
    state.proposed = payload.proposed || {};
    state.readOnly = payload.readOnly;
    state.previous = payload.previous;
    setStatus(payload.status);
    root.toggleAttribute('data-bridge-readonly', payload.readOnly);
    applyAnswers(state.answers, rewritten);
    markDefaults();
    applyDials();
    applyPrevious(payload.previous);
    frameRefused();
    applyDrives();
    if (options.freeze) return;
    pins.set(payload.pins || []);
    people.set(payload.people || []);
  }

  function send() {
    if (state.readOnly) return;
    setStatus('sent');
    post('send');
  }

  document.addEventListener('click', (e) => {
    if (acts.replaying || e.button !== 0) return;
    const swatch = e.target.closest('.swatches [data-color]');
    if (swatch) { e.preventDefault(); swatches.pick(swatch); return; }
    const option = e.target.closest('[data-record][data-value]:not(.color)');
    if (option) {
      if (!state.readOnly) {
        const key = option.dataset.record;
        if (option.closest('[data-multiple]')) {
          option.toggleAttribute('data-selected');
          option.setAttribute('aria-pressed', option.hasAttribute('data-selected'));
          const picked = [...document.querySelectorAll(`[data-record="${CSS.escape(key)}"][data-value][data-selected]`)].map((el) => el.dataset.value);
          if (picked.length) record(key, picked); else clear(key);
        } else if (option.hasAttribute('data-selected') && key in state.answers && !option.matches('[data-send]')) { select(null, key); clear(key); }
        else { select(option); record(key, option.dataset.value); }
      }
      if (option.matches('[data-send]')) { e.preventDefault(); send(); }
      return;
    }
    if (e.target.closest('[data-send]')) { e.preventDefault(); send(); return; }
    const copy = e.target.closest('[data-copy]');
    if (copy) {
      e.preventDefault();
      const source = copy.dataset.copy ? document.querySelector(copy.dataset.copy) : copy.previousElementSibling;
      if (source?.matches('.doc-mail-body')) {
        navigator.clipboard.write([new ClipboardItem({
          'text/html': new Blob([mailHtml(source)], { type: 'text/html' }),
          'text/plain': new Blob([mailText(source)], { type: 'text/plain' }),
        })]).then(() => toast('Copied'));
      } else if (source) {
        const text = source.matches('template') ? source.content.textContent : source.matches('textarea, input') ? source.value : source.innerText;
        navigator.clipboard.writeText(text).then(() => toast('Copied'));
      }
    }
  });

  document.addEventListener('keydown', (e) => {
    const option = e.target.closest?.('[data-record][data-value]');
    if (!acts.replaying && option && !e.metaKey && (e.key === 'Enter' || e.key === ' ')) { e.preventDefault(); option.click(); }
  });

  // In the documented radio card the label wraps only the title, so a click
  // elsewhere on the card would do nothing. Pick the radio unless the click hit
  // a control of the card's own or ended a text selection.
  document.addEventListener('click', (e) => {
    const card = e.target.closest?.('.options > *');
    const radio = card && card.querySelector(':scope > input[type=radio]');
    if (acts.replaying || !radio || e.target === radio || e.target.closest('label, a, button, input, select, textarea, [contenteditable]')) return;
    if (getSelection()?.toString()) return;
    if (radio.checked) { unanswerRadio(radio); return; }
    radio.checked = true;
    radio.dispatchEvent(new Event('change', { bubbles: true }));
  });

  let pressedRadio = null;
  document.addEventListener('pointerdown', (e) => {
    if (acts.replaying) return;
    const label = e.target.closest?.('label');
    const radio = e.target.matches?.('input[type=radio]') ? e.target : label?.control?.type === 'radio' ? label.control : null;
    pressedRadio = radio && radio.checked ? radio : null;
  }, true);
  document.addEventListener('click', (e) => {
    if (acts.replaying || !e.target.matches?.('input[type=radio]') || e.target !== pressedRadio) return;
    pressedRadio = null;
    unanswerRadio(e.target);
  });

  function onInput(e, delayed) {
    const el = e.target;
    if (acts.replaying || ours(el) || el.closest?.('.bridge-composer, .bridge-color')) return;
    if (el.isContentEditable) {
      const host = el.closest('[data-record]');
      if (host) record(host.dataset.record, el.innerText, delayed);
      return;
    }
    if (!el.matches?.('input, select, textarea')) return;
    const own = el.dataset.record;
    if (own) {
      if (el.type === 'radio') { if (el.checked) record(own, el.value); }
      else record(own, valueOf(el), delayed && (el.type === 'text' || el.type === 'search' || el.type === 'url' || el.type === 'email' || el.tagName === 'TEXTAREA' || el.type === 'range' || el.type === 'number'));
      return;
    }
    const group = el.closest('[data-record]');
    if (!group) return;
    if (group.classList.contains('swatches')) {
      const v = el.value.trim();
      if (!/^#([0-9a-f]{3}|[0-9a-f]{6})$/i.test(v)) return;
      swatches.mark(group);
      record(group.dataset.record, v, delayed);
      if (group.dataset.drive) drive(group.dataset.drive, v, group.dataset.target, group.dataset.frameTarget);
      return;
    }
    if (el.type === 'radio') { if (el.checked) record(group.dataset.record, el.value); }
    else if (el.type === 'checkbox') {
      const boxes = [...group.querySelectorAll('input[type=checkbox]')];
      record(group.dataset.record, boxes.length === 1 ? el.checked : boxes.filter((i) => i.checked).map((i) => i.value));
    }
    else record(group.dataset.record, valueOf(el), delayed);
  }
  // ---- controls that drive the preview: data-drive="--prop" [data-unit] [data-target]

  function driveValue(el) {
    const unit = el.dataset.unit || '';
    if (!el.matches('input, select, textarea')) {
      const inner = el.querySelector('input:checked, input:not([type=radio]):not([type=checkbox]), select, textarea');
      return (inner ? inner.value : '') + unit;
    }
    return (el.type === 'checkbox' ? (el.checked ? 1 : 0) : el.value) + unit;
  }

  // ---- swatches: buttons with data-color inside a data-record group with a hex field

  const swatches = {
    paint() {
      for (const b of document.querySelectorAll('.swatches [data-color]')) {
        b.style.background = b.dataset.color;
        if (!b.title) b.title = b.dataset.color;
      }
    },
    mark(group) {
      const hex = group.querySelector('input:not([type=radio]):not([type=checkbox])');
      const current = (hex ? hex.value : '').toLowerCase();
      for (const b of group.querySelectorAll('[data-color]')) b.setAttribute('aria-pressed', b.dataset.color.toLowerCase() === current);
    },
    pick(button) {
      const group = button.closest('[data-record]');
      if (!group) return;
      const hex = group.querySelector('input:not([type=radio]):not([type=checkbox])');
      if (hex) hex.value = button.dataset.color;
      swatches.mark(group);
      record(group.dataset.record, button.dataset.color);
      if (group.dataset.drive) drive(group.dataset.drive, button.dataset.color, group.dataset.target, group.dataset.frameTarget);
    },
  };

  // target is a selector in this page; frameTarget one inside embedded sites
  // (their root by default, so the property cascades through the whole site).
  function drive(prop, value, target, frameTarget) {
    for (const el of document.querySelectorAll(target || ':root')) el.style.setProperty(prop, value);
    if (document.querySelector('iframe')) post('drive', { prop, value, target: frameTarget || null });
  }

  function applyDrives() {
    for (const el of document.querySelectorAll('[data-drive]')) {
      if (el.classList.contains('color')) { if (el.dataset.value) drive(el.dataset.drive, el.dataset.value, el.dataset.target, el.dataset.frameTarget); }
      else drive(el.dataset.drive, driveValue(el), el.dataset.target, el.dataset.frameTarget);
    }
  }

  document.addEventListener('bridge:drive', () => {
    try { const { prop, value, target, frameTarget } = JSON.parse(root.dataset.bridgeDrive); drive(prop, value, target, frameTarget); } catch (e) { /* malformed */ }
  });

  document.addEventListener('input', (e) => {
    const wipe = e.target.closest?.('.wipe');
    if (wipe && e.target.type === 'range') { wipe.style.setProperty('--wipe', e.target.value + '%'); return; }
    if (e.target.dataset?.drive) drive(e.target.dataset.drive, driveValue(e.target), e.target.dataset.target, e.target.dataset.frameTarget);
    if (e.target.closest?.('.dial')) dialFill(e.target);
    onInput(e, true);
  });

  // ---- dials: a native range that fills its whole row

  function dialFill(input) {
    const row = input.closest('.dial');
    if (!row || input.type !== 'range') return;
    const min = Number(input.min || 0), max = Number(input.max || 100), v = Number(input.value);
    row.style.setProperty('--fill', (max > min ? ((v - min) / (max - min)) * 100 : 0) + '%');
    const out = row.querySelector('output');
    if (out) out.textContent = input.value + (input.dataset.unit || '');
  }

  function applyDials() {
    for (const input of document.querySelectorAll('.dial input[type=range]')) dialFill(input);
  }

  // ---- colour: OKLCH dials, rendered by the browser, hex and gamut computed here

  const color = { initial: 'oklch(0.7 0.12 250)' };
  color.toLinear = (c) => (c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4);
  color.toGamma = (c) => (c <= 0.0031308 ? 12.92 * c : 1.055 * c ** (1 / 2.4) - 0.055);
  color.fromRgb = (r, g, b) => {
    const [lr, lg, lb] = [r, g, b].map(color.toLinear);
    const l = Math.cbrt(0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb);
    const m = Math.cbrt(0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb);
    const s = Math.cbrt(0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb);
    const L = 0.2104542553 * l + 0.793617785 * m - 0.0040720468 * s;
    const a = 1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s;
    const b2 = 0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s;
    let h = (Math.atan2(b2, a) * 180) / Math.PI; if (h < 0) h += 360;
    return { l: L, c: Math.hypot(a, b2), h };
  };
  color.toLinearRgb = ({ l: L, c, h }) => {
    const a = c * Math.cos((h * Math.PI) / 180), b2 = c * Math.sin((h * Math.PI) / 180);
    const l = (L + 0.3963377774 * a + 0.2158037573 * b2) ** 3;
    const m = (L - 0.1055613458 * a - 0.0638541728 * b2) ** 3;
    const s = (L - 0.0894841775 * a - 1.291485548 * b2) ** 3;
    return [4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s, -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s, -0.0041960863 * l - 0.7034186147 * m + 1.707614701 * s];
  };
  color.inGamut = (lin) => lin.every((v) => v >= -0.0005 && v <= 1.0005);
  color.toP3 = ([r, g, b]) => {
    const x = 0.4124564 * r + 0.3575761 * g + 0.1804375 * b, y = 0.2126729 * r + 0.7151522 * g + 0.072175 * b, z = 0.0193339 * r + 0.119192 * g + 0.9503041 * b;
    return [2.493496911941425 * x - 0.9313836179191239 * y - 0.40271078445071684 * z, -0.8294889695615747 * x + 1.7626640603183463 * y + 0.023624685841943577 * z, 0.03584583024378447 * x - 0.07617238926804182 * y + 0.9568845240076872 * z];
  };
  color.hex = (lch) => '#' + color.toLinearRgb(lch).map((v) => Math.round(color.toGamma(Math.min(1, Math.max(0, v))) * 255).toString(16).padStart(2, '0')).join('');
  color.string = ({ l, c, h }) => `oklch(${l.toFixed(3)} ${c.toFixed(3)} ${h.toFixed(1)})`;
  color.parse = (text) => {
    const t = (text || '').trim();
    let m = t.match(/^oklch\(\s*([\d.]+)%?\s+([\d.]+)\s+([\d.]+)/i);
    if (m) { let l = Number(m[1]); if (t.includes('%')) l /= 100; return { l, c: Number(m[2]), h: Number(m[3]) }; }
    m = t.match(/^#?([0-9a-f]{3}|[0-9a-f]{6})$/i);
    if (m) {
      let hx = m[1]; if (hx.length === 3) hx = [...hx].map((ch) => ch + ch).join('');
      return color.fromRgb(...[0, 2, 4].map((i) => parseInt(hx.slice(i, i + 2), 16) / 255));
    }
    return null;
  };
  color.gamut = (lch) => {
    const lin = color.toLinearRgb(lch);
    return color.inGamut(lin) ? 'sRGB' : color.inGamut(color.toP3(lin)) ? 'P3' : 'out of gamut';
  };

  color.build = function (host) {
    if (host.querySelector('.bridge-color')) return;
    const dial = (name, label, min, max, step) =>
      `<label class="dial bridge-color-dial"><span>${label}</span><input type="range" name="${name}" min="${min}" max="${max}" step="${step}"><output></output></label>`;
    host.innerHTML = `<div class="bridge-color"><div class="bridge-swatch"></div><div class="bridge-color-dials">${dial('l', 'Lightness', 0, 1, 0.001)}${dial('c', 'Chroma', 0, 0.4, 0.001)}${dial('h', 'Hue', 0, 360, 0.1)}</div><div class="bridge-color-read"><input class="bridge-hex" type="text" spellcheck="false" aria-label="Hex"><code></code><small></small></div></div>`;
    host.dataset.enhanced = '';
    host.addEventListener('input', (e) => {
      if (e.target.type !== 'range') return;
      color.render(host);
      color.commit(host);
    });
    host.querySelector('.bridge-hex').addEventListener('change', (e) => {
      const lch = color.parse(e.target.value);
      if (lch) { color.set(host, color.string(lch)); color.commit(host); }
    });
    color.set(host, host.getAttribute('value') || color.initial);
  };

  color.set = function (host, text) {
    if (!host.querySelector('.bridge-color')) color.build(host);
    const lch = color.parse(text);
    if (!lch) return;
    for (const [k, v] of Object.entries(lch)) host.querySelector(`input[name=${k}]`).value = v;
    color.render(host);
  };

  color.current = (host) => ({ l: Number(host.querySelector('input[name=l]').value), c: Number(host.querySelector('input[name=c]').value), h: Number(host.querySelector('input[name=h]').value) });

  color.render = function (host) {
    const lch = color.current(host);
    const css = color.string(lch);
    host.querySelector('.bridge-swatch').style.background = css;
    host.querySelector('.bridge-color-read code').textContent = css;
    host.querySelector('.bridge-color-read small').textContent = color.gamut(lch);
    const hex = host.querySelector('.bridge-hex');
    if (document.activeElement !== hex) hex.value = color.hex(lch);
    host.querySelector('input[name=h]').closest('.dial').style.setProperty('--dial-l', lch.l);
    host.querySelector('input[name=h]').closest('.dial').style.setProperty('--dial-c', lch.c);
    host.querySelector('input[name=c]').closest('.dial').style.setProperty('--dial-l', lch.l);
    host.querySelector('input[name=c]').closest('.dial').style.setProperty('--dial-h', lch.h);
    host.querySelector('input[name=l]').closest('.dial').style.setProperty('--dial-h', lch.h);
    host.dataset.value = css;
    for (const input of host.querySelectorAll('.dial input')) dialFill(input);
  };

  color.commit = function (host) {
    const css = host.dataset.value;
    if (host.dataset.record) record(host.dataset.record, css);
    if (host.dataset.drive) drive(host.dataset.drive, css, host.dataset.target, host.dataset.frameTarget);
  };

  function fitTables() {
    for (const table of document.querySelectorAll('table')) {
      if (ours(table)) continue;
      const wide = table.hasAttribute('data-bridge-wide');
      const box = getComputedStyle(table.parentElement);
      const room = table.parentElement.clientWidth - parseFloat(box.paddingLeft) - parseFloat(box.paddingRight);
      const overflows = wide ? table.scrollWidth > table.clientWidth : table.offsetWidth > Math.ceil(room);
      if (overflows !== wide) table.toggleAttribute('data-bridge-wide', overflows);
    }
  }
  new ResizeObserver(fitTables).observe(root);

  function enhance() {
    for (const host of document.querySelectorAll('.color')) color.build(host);
    swatches.paint();
    for (const option of document.querySelectorAll('[data-record][data-value]:not(.color, button, a[href], input, select, textarea, [tabindex])')) {
      option.tabIndex = 0;
      if (!option.hasAttribute('role')) option.setAttribute('role', 'button');
    }
    fitTables();
  }
  document.addEventListener('change', (e) => onInput(e, false));

  // ---- live patching

  function scriptSignature(doc) {
    return JSON.stringify([...doc.querySelectorAll('script')].filter((s) => !ours(s)).map((s) => s.src || s.textContent));
  }
  let currentScripts = null;

  const morphCallbacks = {
    beforeNodeRemoved: (node) => !ours(node),
    beforeNodeMorphed: (node) => !ours(node),
  };

  function highlight() {
    if (typeof Prism === 'undefined') return;
    for (const code of document.querySelectorAll('code[class*="language-"]:not(.language-diff)')) {
      if (code.dataset.highlighted === code.textContent) continue;
      const source = code.textContent;
      try { Prism.highlightElement(code, false); } catch (e) { /* an unknown grammar leaves the code plain */ }
      code.dataset.highlighted = source;
    }
  }

  function renderMarkdown() {
    const source = document.getElementById('markdown-source');
    const host = document.querySelector('.bridge-md');
    if (!source || !host || typeof marked === 'undefined') return;
    host.innerHTML = marked.parse(source.content.textContent, { renderer: quoteRenderer, breaks: host.matches('.doc-mail-body') });
  }

  // ---- mail drafts

  function mailHtml(parent) {
    const style = `${options.mailFont} line-height: normal; color: rgb(0, 0, 0);`;
    return [...parent.children].map((element, index, all) => {
      if (element.tagName === 'BLOCKQUOTE') return `<div style="${style}"><blockquote type="cite">${mailHtml(element)}</blockquote><br></div>`;
      const blank = index < all.length - 1 ? `<div style="${style}"><br></div>` : '';
      return `<div style="${style}">${element.tagName === 'P' ? element.innerHTML : element.outerHTML}</div>` + blank;
    }).join('');
  }

  function mailText(parent) {
    return [...parent.children].map((element) => element.tagName === 'BLOCKQUOTE'
      ? mailText(element).split('\n').map((line) => (line ? '> ' + line : '>')).join('\n')
      : element.innerText.trim()).join('\n\n');
  }

  // ---- quotes: code blocks that show lines from a real file

  const quoted = new Map();
  const quoteErrors = new Set();
  const quoteRenderer = typeof marked === 'undefined' ? null : Object.assign(new marked.Renderer(), {
    code(token) {
      const m = /\b(quote|quoted)=(\S+)/.exec(token.lang || '');
      if (!m) return marked.Renderer.prototype.code.call(this, token);
      const code = document.createElement('code');
      const lang = (token.lang || '').match(/^\S*/)[0];
      if (lang && !lang.includes('=')) code.className = 'language-' + lang;
      code.setAttribute(m[1] === 'quote' ? 'data-quote' : 'data-quoted', m[2]);
      code.textContent = m[1] === 'quote' ? (quoted.get(m[2]) ?? '') : token.text;
      return `<pre>${code.outerHTML}</pre>\n`;
    },
  });

  function fillQuote(code, text) {
    if (code.textContent === text) return false;
    code.textContent = text;
    return true;
  }

  function quotes() {
    const codes = [...document.querySelectorAll('code[data-quote]')];
    for (const code of codes) if (quoted.has(code.dataset.quote)) fillQuote(code, quoted.get(code.dataset.quote));
    return Promise.all(codes.map(async (code) => {
      const spec = code.dataset.quote;
      const reply = await post('quote', { spec });
      const text = reply?.error ?? reply?.text ?? '';
      if (reply?.error && !quoteErrors.has(spec + text)) { quoteErrors.add(spec + text); post('error', { text: `quote ${spec}: ${text}` }); }
      quoted.set(spec, text);
      if (fillQuote(code, text)) { highlight(); diffs(); }
    }));
  }

  // ---- diffs: unified diffs, drawn next to their source

  const renderedDiffs = new WeakMap();

  function diffs() {
    const sources = new Set();
    for (const code of document.querySelectorAll('pre > code.language-diff')) {
      const pre = code.parentElement;
      if (!ours(pre) && !pre.closest('[class*="bridge-"]:not(.bridge-md)')) sources.add(pre);
    }
    for (const view of document.querySelectorAll('.bridge-diff')) if (!sources.has(view.previousElementSibling)) view.remove();
    for (const pre of sources) {
      const source = pre.textContent;
      let view = pre.nextElementSibling;
      if (!view?.classList.contains('bridge-diff')) {
        view = document.createElement('div');
        view.className = 'bridge-diff';
        view.addEventListener('click', BridgeDiff.reveal);
        pre.after(view);
      }
      if (renderedDiffs.get(view) === source) continue;
      view.innerHTML = BridgeDiff.render(source);
      renderedDiffs.set(view, source);
    }
  }

  // ---- diagrams: mermaid blocks, drawn by Pele next to their source

  const diagramErrors = new Set();
  const mounted = new WeakMap();
  let loading;

  async function diagrams() {
    if (document.querySelector('pre > code.language-mermaid')) loading ||= post('pele').then(() => globalThis.pele);
    const sources = new Set();
    for (const code of document.querySelectorAll('pre > code.language-mermaid')) {
      const pre = code.parentElement;
      if (ours(pre) || pre.closest('[class*="bridge-"]:not(.bridge-md)')) continue;
      sources.add(pre);
    }
    for (const figure of document.querySelectorAll('.bridge-diagram')) if (!sources.has(figure.previousElementSibling)) figure.remove();
    if (!sources.size) return;
    const { mount, parse } = await loading;
    const onError = (e) => {
      const message = `diagram: ${e.message}`;
      if (!diagramErrors.has(message)) { diagramErrors.add(message); post('error', { text: message }); }
    };
    for (const pre of sources) {
      if (!pre.isConnected) continue;
      const source = pre.textContent;
      let figure = pre.nextElementSibling;
      if (!figure?.classList.contains('bridge-diagram')) {
        figure = document.createElement('figure');
        figure.className = 'bridge-diagram';
        pre.after(figure);
      }
      const diagram = mounted.get(figure);
      if (diagram?.source === source) continue;
      try { parse(source); } catch (e) { onError(e); }
      if (!diagram) mounted.set(figure, mount(figure, source, { onError, zoom: { controls: false } }));
      else diagram.update(source, { onError, zoom: { controls: false } });
    }
  }

  // Elements a page owes to its markup, not to a script: everything except the
  // runtime's furniture, Prism's tokens and rendered markdown.
  function structure(root) {
    let n = 0;
    const walk = (el) => {
      for (const child of el.children) {
        if (ours(child)) continue;
        n += 1;
        if (child.matches('code[class*="language-"]')) continue;
        walk(child);
      }
    };
    if (root) walk(root);
    return n;
  }

  // ---- media: local images re-fetched when their file changes

  const mediaAttributes = [['img, video, audio, source', 'src'], ['video', 'poster']];
  const mediaVersions = {};

  function mediaPath(url) {
    try {
      const u = new URL(url, document.baseURI);
      if (u.protocol === 'file:' || u.protocol === 'bridge-file:') return decodeURIComponent(u.pathname);
      return handler === globalThis.__bridgeRemote && u.origin === location.origin && !/^\/(p|bridge)\//.test(u.pathname) ? decodeURIComponent(u.pathname) : null;
    } catch (e) { return null; }
  }

  function eachMedia(fn) {
    for (const [selector, attr] of mediaAttributes) {
      for (const el of document.querySelectorAll(selector)) {
        const value = el.getAttribute(attr);
        const path = value && mediaPath(value);
        if (path) fn(el, attr, value, path);
      }
    }
  }

  function reportMedia() {
    const paths = new Set();
    const broken = new Set();
    eachMedia((el, attr, value, path) => {
      paths.add(path);
      if (el.localName === 'img' && el.complete && el.naturalWidth === 0) broken.add(path);
    });
    post('media', { paths: [...paths], broken: [...broken] });
  }

  function applyMediaVersions() {
    eachMedia((el, attr, value, path) => {
      const v = mediaVersions[path];
      if (!v) return;
      const u = new URL(value, document.baseURI);
      if (u.searchParams.get('bridge-v') === v) return;
      u.searchParams.set('bridge-v', v);
      el.setAttribute(attr, u.href);
      if (el.localName === 'source') el.parentElement?.load?.();
    });
  }

  async function refreshMedia(changed) {
    Object.assign(mediaVersions, changed);
    applyMediaVersions();
    if (started) changes.check(await post('changes'));
  }

  async function patch(html, previous) {
    const doc = new DOMParser().parseFromString(html, 'text/html');
    if (currentScripts === null) currentScripts = scriptSignature(document);
    if (scriptSignature(doc) !== currentScripts) return { reload: true };
    // A page that renders itself from a script has structure the file does not
    // hold; a morph would delete it and nothing would put it back.
    if (typeof previous === 'string' && document.querySelector('script:not([src])')) {
      const was = new DOMParser().parseFromString(previous, 'text/html');
      if (structure(document.body) !== structure(was.body)) return { reload: true };
    }
    Idiomorph.morph(document.head, doc.head, { morphStyle: 'innerHTML', callbacks: morphCallbacks });
    Idiomorph.morph(document.body, doc.body, { morphStyle: 'outerHTML', ignoreActiveValue: true, callbacks: morphCallbacks });
    document.title = doc.title;
    state.patches += 1;
    renderMarkdown();
    quotes();
    highlight();
    diffs();
    diagrams();
    enhance();
    applyMediaVersions();
    reportMedia();
    applyAnswers(state.answers);
    const s = shape();
    const payload = await post('shape', s);
    apply(payload);
    propose(proposals(doc));
    if (changes.source) changes.source = html;
    changes.check(await post('changes'));
    return { reload: false };
  }

  // ---- changes: blocks this person has not seen yet, marked until they have

  const inlineTags = 'a, abbr, b, bdi, bdo, cite, code, del, dfn, em, i, ins, kbd, mark, optgroup, option, q, s, samp, small, span, strong, sub, sup, td, th, time, u, var';
  const changes = { source: null, blocks: [], drawnOver: [], unseen: [], groups: [], seen: undefined, front: null, target: null, timer: null, pending: 0, marks: new Map(), layer: null, map: null, jump: null, step: 200, after: 2000, most: 24 };

  changes.print = function (text) {
    let a = 0xdeadbeef, b = 0x41c6ce57;
    for (let i = 0; i < text.length; i += 1) {
      const code = text.charCodeAt(i);
      a = Math.imul(a ^ code, 2654435761);
      b = Math.imul(b ^ code, 1597334677);
    }
    a = Math.imul(a ^ (a >>> 16), 2246822507) ^ Math.imul(b ^ (b >>> 13), 3266489909);
    b = Math.imul(b ^ (b >>> 16), 2246822507) ^ Math.imul(a ^ (a >>> 13), 3266489909);
    return (4294967296 * (2097151 & b) + (a >>> 0)).toString(36);
  };

  changes.drawing = function (svg) {
    const copy = svg.cloneNode(true);
    for (const el of [copy, ...copy.querySelectorAll('*')]) {
      for (const { name } of [...el.attributes]) if (/^(data-bridge.*|data-selected|tabindex|role|aria-pressed)$/.test(name)) el.removeAttribute(name);
      if (el.getAttribute('style')?.includes('--bridge-at-')) el.style.removeProperty('anchor-name');
      if (el.getAttribute('style') === '') el.removeAttribute('style');
    }
    return copy.outerHTML.replace(/((?:href|src)=")[^"]*\/(?=[^"/]+")/g, '$1');
  };

  changes.picture = function (el, stamps) {
    const value = el.getAttribute('src') || el.querySelector('source')?.getAttribute('src') || '';
    const path = value && mediaPath(value);
    return path ? `${path.split('/').at(-1)} ${stamps[path] ?? ''}` : value;
  };

  changes.collect = function (body, stamps) {
    const texts = new Map();
    const visit = (el, block) => {
      for (const node of el.childNodes) {
        if (node.nodeType === 3 && node.data.trim()) texts.set(block, (texts.get(block) || '') + node.data);
        if (node.nodeType !== 1 || node.matches('script, style, template, noscript, .doc-text-head') || (ours(node) && !node.matches('.bridge-md'))) continue;
        if (node.localName === 'svg') texts.set(node, changes.drawing(node));
        else if (node.matches('img, video')) texts.set(node, changes.picture(node, stamps));
        else visit(node, node.matches(inlineTags) ? block : node);
      }
    };
    visit(body, body);
    return [...texts].map(([element, text]) => ({ element, print: changes.print(text.replace(/\s+/g, ' ').trim()) }));
  };

  changes.check = function (found) {
    if (!found) return;
    const { stamps, seen } = found;
    const { source } = changes;
    const written = source && new Set(changes.collect(new DOMParser().parseFromString(source, 'text/html').body, stamps).map((block) => block.print));
    const live = changes.collect(document.body, stamps);
    const shown = new Set(live.map((block) => block.print));
    changes.drawnOver = [...written || []].filter((print) => !shown.has(print));
    changes.blocks = live.filter(({ element, print }) => !written || written.has(print) || element.querySelector('code[data-quote]'));
    for (const block of changes.blocks) block.watched = 0;
    changes.front = found.looking ?? changes.front;
    changes.seen = seen || changes.seen ? new Set([...changes.seen || [], ...seen || []]) : null;
    changes.target = null;
    changes.sift();
  };

  changes.sift = function () {
    changes.unseen = changes.seen ? changes.blocks.filter((block) => !changes.seen.has(block.print)) : [];
    changes.draw();
    changes.watch();
  };

  changes.add = function (prints) {
    if (changes.seen === undefined) return;
    changes.seen = new Set([...changes.seen || [], ...prints]);
    changes.sift();
  };

  changes.see = function (blocks) {
    const prints = [...new Set([...blocks.map((block) => block.print), ...changes.drawnOver])];
    post('seen', { prints });
    changes.add(prints);
  };

  changes.looking = () => document.visibilityState === 'visible' && (changes.front ?? (people.touch || document.hasFocus()));

  changes.watch = function () {
    const on = changes.looking() && (changes.seen === null || changes.groups.length > 0);
    if (on === !!changes.timer) return;
    clearInterval(changes.timer);
    changes.timer = on ? setInterval(changes.tick, changes.step) : null;
    state.watching = on;
  };

  changes.tick = function () {
    if (!changes.looking()) return changes.watch();
    if (!changes.seen) return changes.see(changes.blocks);
    const read = [];
    for (const block of changes.unseen) {
      block.watched = changes.onScreen(block) ? block.watched + changes.step : 0;
      if (block.watched >= changes.after) read.push(block);
    }
    if (read.length) changes.see(read); else changes.draw();
  };

  changes.boxesAround = function (block) {
    const boxes = [];
    for (let el = block.element.parentElement; el && el !== document.body; el = el.parentElement) {
      if (getComputedStyle(el).overflowY !== 'visible') boxes.push(el);
    }
    return boxes;
  };

  changes.rect = function (block) {
    const next = block.element.nextElementSibling;
    const el = next?.matches('.bridge-diff, .bridge-diagram') ? next : block.element;
    if (!el.checkVisibility({ visibilityProperty: true })) return null;
    const { left, top, bottom, height } = el.getBoundingClientRect();
    if (!height) return null;
    const list = el.localName === 'li' ? el.parentElement.getBoundingClientRect().left : left;
    block.boxes ??= changes.boxesAround(block);
    const boxes = block.boxes.map((box) => box.getBoundingClientRect());
    if (boxes.some((box) => !box.height)) return null;
    return { el, left: list, top: Math.max(top, ...boxes.map((box) => box.top)), bottom: Math.min(bottom, ...boxes.map((box) => box.bottom)), height, room: Math.min(innerHeight, ...boxes.map((box) => box.height)) };
  };

  changes.onScreen = function (block) {
    const rect = changes.rect(block);
    return !!rect && Math.min(rect.bottom, innerHeight) - Math.max(rect.top, 0) >= Math.min(rect.height * 0.6, rect.room * 0.5);
  };

  changes.group = function (bySection) {
    const unseen = new Set(changes.unseen);
    const groups = [];
    let group = null, name = '';
    for (const block of changes.blocks) {
      if (block.element.matches('h1, h2, h3')) { name = textOf(block.element); group = null; }
      if (!unseen.has(block)) { if (!bySection) group = null; continue; }
      const rect = changes.rect(block);
      if (!rect) continue;
      if (!group) groups.push(group = { name, blocks: [], lines: [], top: Infinity, bottom: -Infinity });
      group.blocks.push(block);
      const line = group.lines.at(-1);
      if (line && line.left === rect.left && line.top <= rect.top) line.bottom = Math.max(line.bottom, rect.bottom);
      else if (rect.bottom > rect.top) group.lines.push({ left: rect.left, top: rect.top, bottom: rect.bottom });
      group.top = Math.min(group.top, rect.top);
      group.bottom = Math.max(group.bottom, rect.bottom);
    }
    return !bySection && groups.length > changes.most ? changes.group(true) : groups;
  };

  changes.build = function () {
    changes.layer = document.createElement('div');
    changes.layer.className = 'bridge-changes';
    changes.map = document.createElement('div');
    changes.map.className = 'bridge-change-map';
    changes.map.setAttribute('aria-hidden', 'true');
    changes.jump = document.createElement('button');
    changes.jump.className = 'bridge-change-jump';
    changes.jump.type = 'button';
    changes.jump.innerHTML = '<span></span><svg viewBox="0 0 12 12" aria-hidden="true"><path d="M6 1v10M2 7l4 4 4-4"/></svg>';
    changes.jump.toggleAttribute('data-off', true);
    changes.jump.addEventListener('click', () => { const next = changes.next(); if (next) changes.go(next); });
    root.append(changes.layer, changes.map, changes.jump);
    const redraw = () => { changes.pending ||= requestAnimationFrame(() => { changes.pending = 0; changes.draw(); }); };
    new ResizeObserver(redraw).observe(document.body);
    for (const type of ['scroll', 'toggle', 'load', 'click']) document.addEventListener(type, redraw, { capture: true, passive: true });
    addEventListener('resize', redraw);
  };

  changes.mark = function (group) {
    const bar = document.createElement('span');
    const tick = document.createElement('button');
    tick.type = 'button';
    tick.tabIndex = -1;
    const mark = { bar, tick, group };
    tick.addEventListener('click', () => changes.go(mark.group));
    changes.layer.append(bar);
    changes.map.append(tick);
    return mark;
  };

  changes.draw = function () {
    if (!changes.unseen.length && !changes.marks.size) return;
    if (!changes.layer) changes.build();
    changes.groups = changes.group(false);
    const length = document.documentElement.scrollHeight;
    const drawn = new Map();
    for (const group of changes.groups) {
      const key = group.blocks[0].element;
      const mark = changes.marks.get(key) || changes.mark(group);
      mark.group = group;
      drawn.set(key, mark);
      const lines = group.lines.map(({ left, top, bottom }) => `<i style="left: ${Math.max(left + scrollX - 10, 3)}px; top: ${top + scrollY}px; height: ${bottom - top}px"></i>`).join('');
      if (mark.lines !== lines) mark.bar.innerHTML = mark.lines = lines;
      mark.tick.style.top = `${Math.min((group.top + group.bottom) / 2 + scrollY, length) / length * 100}%`;
      mark.tick.dataset.name = group.name;
    }
    for (const [key, { bar, tick }] of changes.marks) {
      if (drawn.has(key)) continue;
      for (const el of [bar, tick]) { el.dataset.seen = ''; setTimeout(() => el.remove(), 800); }
    }
    changes.marks = drawn;
    changes.map.toggleAttribute('data-off', length <= innerHeight);
    changes.watch();
    const next = changes.next();
    changes.jump.toggleAttribute('data-off', !next);
    if (!next) return;
    const count = changes.groups.length === 1 ? '1 change' : `${changes.groups.length} changes`;
    changes.jump.firstElementChild.textContent = count;
    changes.jump.setAttribute('aria-label', `${count}, go to the next one`);
    changes.jump.toggleAttribute('data-up', next.top < 0);
  };

  changes.next = function () {
    const away = changes.groups.filter((group) => !group.blocks.some(changes.onScreen));
    return away.find((group) => group.top > innerHeight / 2) || away[0];
  };

  changes.go = function (group) {
    const left = changes.target?.blocks.filter((block) => !changes.seen.has(block.print) && changes.onScreen(block)) || [];
    changes.target = group;
    const { el, height } = changes.rect(group.blocks[0]);
    el.scrollIntoView({ block: height > innerHeight ? 'start' : 'center', behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth' });
    if (left.length) changes.see(left);
  };

  for (const type of ['focus', 'blur']) addEventListener(type, () => changes.watch());
  document.addEventListener('visibilitychange', () => changes.watch());

  // ---- pins and their notes: over the screen in the freeze, on their elements in a page

  function cssPath(el) {
    const parts = [];
    let node = el;
    while (node && node !== document.body && node !== root && parts.length < 6) {
      if (node.id) { parts.unshift('#' + CSS.escape(node.id)); break; }
      let part = node.localName;
      const classes = [...node.classList].filter((c) => !c.startsWith('bridge-')).slice(0, 3);
      if (classes.length) part += '.' + classes.map(CSS.escape).join('.');
      const same = [...node.parentElement.children].filter((c) => c.localName === node.localName);
      if (same.length > 1) part += `:nth-of-type(${same.indexOf(node) + 1})`;
      parts.unshift(part);
      node = node.parentElement;
    }
    return parts.join(' > ') || el.localName;
  }

  const textOf = (el) => (el.innerText || el.textContent || '').trim().replace(/\s+/g, ' ');
  const sameText = (el, text) => !text || textOf(el).startsWith(text.slice(0, 30));
  const nth = (el) => (el.parentElement ? [...el.parentElement.children].filter((c) => c.localName === el.localName).indexOf(el) : 0);

  const pins = { list: [], els: new Map(), boxes: new Map(), drafts: {}, pending: null, dragging: null, mode: null };
  const furniture = (el) => !!el?.closest?.('.bridge-pin, .bridge-composer, .bridge-box, .bridge-agents, .bridge-visitor, .bridge-following, .bridge-earlier, .bridge-earlier-list');
  const within = (value, least, most) => Math.min(Math.max(value, least), most);

  pins.anchor = function (x, y) {
    let el = document.elementsFromPoint(x, y).find((e) => !ours(e)) || root;
    while (el.ownerSVGElement) el = el.ownerSVGElement;
    const rect = el.getBoundingClientRect();
    const fraction = (v) => (Number.isFinite(v) ? v : 0.5);
    const text = el === root || el === document.body ? '' : textOf(el).slice(0, 80);
    return {
      selector: cssPath(el), tag: el.localName, classes: [...el.classList].filter((c) => !c.startsWith('bridge-')), index: nth(el), text,
      x: fraction((x - rect.left) / rect.width), y: fraction((y - rect.top) / rect.height),
    };
  };

  pins.find = function (anchor) {
    try {
      const hit = document.querySelector(anchor.selector);
      if (hit && !furniture(hit) && hit.localName === anchor.tag && sameText(hit, anchor.text)) return hit;
    } catch (e) { /* selector no longer parses */ }
    const candidates = [...document.getElementsByTagName(anchor.tag)].filter((el) =>
      !ours(el) && !furniture(el) && anchor.classes.every((c) => el.classList.contains(c)) && sameText(el, anchor.text));
    return candidates.find((el) => nth(el) === anchor.index) || candidates[0] || null;
  };

  pins.add = function (id, anchor) {
    if (anchor.w) {
      const box = document.createElement('div');
      box.className = 'bridge-box';
      box.setAttribute('popover', 'manual');
      box.style.anchorName = `--bridge-box-${id}`;
      root.appendChild(box);
      box.showPopover();
      pins.boxes.set(id, box);
    }
    const pin = document.createElement('button');
    pin.className = 'bridge-pin';
    pin.setAttribute('popover', 'manual');
    pin.dataset.id = id;
    pin.style.anchorName = `--bridge-pin-${id}`;
    pin.anchor = anchor;
    const composer = document.createElement('div');
    composer.className = 'bridge-composer';
    composer.setAttribute('popover', 'auto');
    composer.dataset.id = id;
    composer.style.positionAnchor = anchor.w ? `--bridge-box-${id}` : `--bridge-pin-${id}`;
    composer.toggleAttribute('data-box', !!anchor.w);
    composer.addEventListener('beforetoggle', (e) => { if (e.newState === 'open') pins.render(id); });
    let target = null;
    composer.addEventListener('toggle', (e) => {
      pin.toggleAttribute('data-open', e.newState === 'open');
      if (e.newState === 'open') {
        target = pin.anchor.w ? null : pins.find(pin.anchor);
        target?.setAttribute('data-bridge-target', '');
        pins.mode.fit(composer);
        return;
      }
      target?.removeAttribute('data-bridge-target');
      target = null;
      pins.mode.glass();
      const box = composer.querySelector('textarea');
      if (!composer.isConnected) return;
      if (box) pins.drafts[id] = box.value;
      if (box && id === pins.pending?.id && !box.value) pins.cancelPending();
      pins.set(pins.list);
    });
    pin.popoverTargetElement = composer;
    pins.draggable(pin, id);
    root.append(pin, composer);
    pin.showPopover();
    pins.els.set(id, pin);
    pins.mode.place();
    return pin;
  };

  pins.draggable = function (pin, id) {
    let from = null;
    pin.addEventListener('pointerdown', (e) => {
      if (e.button !== 0 || pins.list.find((x) => x.id === id)?.by) return;
      from = { x: e.clientX, y: e.clientY, start: pins.mode.point(pin), moved: false };
      pin.setPointerCapture(e.pointerId);
    });
    pin.addEventListener('pointermove', (e) => {
      if (!from || (!from.moved && Math.hypot(e.clientX - from.x, e.clientY - from.y) < 4)) return;
      from.moved = true;
      const { w, h } = pins.mode.size(pin.anchor);
      const at = {
        x: within(from.start.x + e.clientX - from.x, 0, innerWidth - w),
        y: within(from.start.y + e.clientY - from.y, 0, pins.mode.bottom() - h),
        w, h,
      };
      for (const part of [pin, pins.boxes.get(id)]) {
        if (!part) continue;
        part.style.positionAnchor = 'none';
        part.style.left = `${at.x}px`;
        part.style.top = `${at.y}px`;
      }
      from.at = at;
      pins.dragging = at;
      pins.follow(id);
    });
    pin.addEventListener('pointerup', async () => {
      pins.dragging = null;
      pins.mode.dragged();
      const moved = from?.moved && from.at;
      from = moved ? { dropped: true } : null;
      if (!moved) return;
      pin.anchor = { ...pins.mode.anchor(moved.x, moved.y), ...(pin.anchor.w ? pins.mode.box(moved) : {}) };
      pins.mode.place();
      pins.follow(id);
      if (pins.pending?.id === id) { pins.pending.anchor = pin.anchor; pins.mode.mark(id, pin.anchor); return; }
      pins.set(await pins.mode.post('note', { id, action: 'move', anchor: pin.anchor, target: pins.mode.target(pin.anchor) }));
    });
    pin.addEventListener('click', (e) => {
      if (from?.dropped) { from = null; e.preventDefault(); return; }
      if (pins.composer(id).matches(':popover-open')) return;
      e.preventDefault();
      pins.open(id, pin);
    });
  };

  pins.follow = function (id) {
    requestAnimationFrame(() => {
      const composer = pins.composer(id);
      if (composer?.matches(':popover-open')) pins.mode.fit(composer);
    });
  };

  pins.unsaved = (id) => !!pins.drafts[id]?.trim() && pins.drafts[id].trim() !== pins.els.get(id)?.text;
  pins.busy = (id) => id === pins.pending?.id || pins.els.get(id).hasAttribute('data-open') || pins.unsaved(id);

  pins.drop = function (id) {
    delete pins.drafts[id];
    pins.els.get(id)?.remove();
    pins.els.delete(id);
    pins.boxes.get(id)?.remove();
    pins.boxes.delete(id);
    pins.composer(id)?.remove();
  };

  pins.set = function (list) {
    pins.list = list;
    const ids = new Set(list.map((n) => n.id));
    for (const id of [...pins.els.keys()]) if (!ids.has(id) && !pins.busy(id)) pins.drop(id);
    list.forEach((note, i) => {
      const pin = pins.els.get(note.id) || pins.add(note.id, note.anchor);
      pin.anchor = note.anchor;
      pin.text = note.text;
      pin.dataset.n = i + 1;
      pin.title = note.by ? `${note.by}: ${note.text}` : note.text;
      if (note.by) pin.style.setProperty('--bridge-person', colourOf(note.colour)); else pin.style.removeProperty('--bridge-person');
    });
    pins.mode.place();
    pins.mode.counted(list.length);
  };

  pins.composer = (id) => document.querySelector(`.bridge-composer[data-id="${CSS.escape(id)}"]`);

  pins.open = function (id, source) {
    if (app) return pins.sheet(id);
    const composer = pins.composer(id);
    if (composer.matches(':popover-open')) return;
    composer.showPopover({ source });
    const box = composer.querySelector('textarea');
    if (!box) return;
    box.focus();
    box.setSelectionRange(box.value.length, box.value.length);
  };

  pins.render = function (id) {
    const composer = pins.composer(id);
    const note = pins.list.find((x) => x.id === id);
    if (note?.by) {
      composer.innerHTML = '<div class="bridge-said"><strong></strong><p></p></div>' + (options.visitor ? '' : '<div class="bridge-bar"><button data-act="delete">Delete</button></div>');
      composer.querySelector('strong').textContent = note.by;
      composer.querySelector('p').textContent = note.text;
      composer.querySelector('button')?.addEventListener('click', () => pins.act(id, 'delete', note.text));
      return;
    }
    composer.innerHTML = (pins.els.get(id)?.hasAttribute('data-lost') ? '<div class="bridge-lost">Pointing at nothing now</div>' : '')
      + '<textarea placeholder="What about this?"></textarea><div class="bridge-bar">'
      + (note ? '<span><button data-act="delete">Delete</button> <button data-act="cancel">Cancel</button></span>' : '<button data-act="cancel">Cancel</button>')
      + '<button data-act="save" class="bridge-primary">Save <kbd>⏎</kbd></button></div>';
    const box = composer.querySelector('textarea');
    box.value = id in pins.drafts ? pins.drafts[id] : note?.text || '';
    box.addEventListener('input', () => pins.mode.fit(composer));
    box.addEventListener('keydown', async (e) => {
      if (e.key === 'Escape') { e.preventDefault(); pins.act(id, 'cancel'); }
      if (e.key !== 'Enter' || e.shiftKey || e.isComposing) return;
      e.preventDefault();
      if (await pins.act(id, 'save') && e.metaKey) pins.mode.send();
    });
    composer.querySelectorAll('button').forEach((b) => b.addEventListener('click', () => pins.act(id, b.dataset.act)));
  };

  pins.sheet = function (id) {
    const pin = pins.els.get(id);
    const note = pins.list.find((x) => x.id === id);
    pin.setAttribute('data-open', '');
    pins.target = pin.anchor.w ? null : pins.find(pin.anchor);
    pins.target?.setAttribute('data-bridge-target', '');
    const spot = (pins.boxes.get(id) || pin).getBoundingClientRect();
    app.postMessage({ type: 'compose', id, text: id in pins.drafts ? pins.drafts[id] : note?.text || '', saved: !!note, lost: pin.hasAttribute('data-lost'), top: spot.top, bottom: spot.bottom });
  };

  pins.finish = async function (id, action, text) {
    pins.els.get(id)?.removeAttribute('data-open');
    pins.target?.removeAttribute('data-bridge-target');
    pins.target = null;
    if (action !== 'close') return pins.act(id, action, text);
    pins.drafts[id] = text;
    if (id === pins.pending?.id && !text.trim()) pins.cancelPending();
    pins.set(pins.list);
    return false;
  };

  pins.act = async function (id, action, typed) {
    const composer = pins.composer(id);
    const text = (typed ?? composer.querySelector('textarea').value).trim();
    if (action === 'cancel') { delete pins.drafts[id]; composer.hidePopover(); composer.replaceChildren(); pins.cancelPending(); pins.set(pins.list); return false; }
    if (action === 'save' && !text) return false;
    const pending = pins.pending?.id === id ? pins.pending : null;
    const list = pending ? (await pins.mode.post('pin', { anchor: pending.anchor, mark: id, text, target: pins.mode.target(pending.anchor) })).notes
      : await pins.mode.post('note', { id, action: action === 'save' ? 'edit' : 'delete', text });
    delete pins.drafts[id];
    pins.els.get(id)?.removeAttribute('data-open');
    composer.hidePopover();
    composer.replaceChildren();
    if (pending) { pins.drop(id); pins.pending = null; }
    pins.set(list);
    return true;
  };

  pins.cancelPending = function () {
    if (!pins.pending) return;
    pins.drop(pins.pending.id);
    pins.pending = null;
  };

  pins.start = function (anchor) {
    pins.cancelPending();
    const id = 'new-' + Date.now();
    pins.pending = { id, anchor };
    pins.add(id, anchor).dataset.n = pins.list.length + 1;
    pins.open(id);
    pins.mode.mark(id, anchor);
  };

  pins.opened = ':is(.bridge-composer, .bridge-earlier-list):popover-open';

  let pressed = null;
  let drawing = null;
  document.addEventListener('click', (e) => {
    if (acts.replaying) return;
    if (!pressed || !pins.mode.active() || furniture(e.target)) { pressed = null; return; }
    e.preventDefault();
    e.stopPropagation();
    const { composing, drew } = pressed;
    pressed = null;
    if (composing || drew) return;
    pins.start(pins.mode.anchor(e.clientX, e.clientY));
  }, true);
  document.addEventListener('pointerdown', (e) => {
    if (acts.replaying || !pins.mode.active() || e.button !== 0 || e.ctrlKey || furniture(e.target)) return;
    pressed = { x: e.clientX, y: e.clientY, composing: !!document.querySelector(pins.opened), drew: false };
    if (!pressed.composing) e.preventDefault();
  }, true);
  document.addEventListener('pointermove', (e) => {
    if (acts.replaying || !pressed || pressed.composing || !(e.buttons & 1) || e.pointerType === 'touch') return;
    if (!drawing && Math.hypot(e.clientX - pressed.x, e.clientY - pressed.y) < 8) return;
    if (!drawing) { drawing = document.createElement('div'); drawing.className = 'bridge-box bridge-drawing'; root.appendChild(drawing); }
    Object.assign(drawing.style, { left: Math.min(e.clientX, pressed.x) + 'px', top: Math.min(e.clientY, pressed.y) + 'px', width: Math.abs(e.clientX - pressed.x) + 'px', height: Math.abs(e.clientY - pressed.y) + 'px' });
  }, true);
  document.addEventListener('pointercancel', () => {
    drawing?.remove();
    drawing = null;
    pressed = null;
  }, true);
  document.addEventListener('pointerup', () => {
    if (!drawing || !pressed) return;
    const rect = drawing.getBoundingClientRect();
    drawing.remove();
    drawing = null;
    pressed.drew = true;
    const at = { x: rect.left, y: rect.top, w: rect.width, h: rect.height };
    pins.start({ ...pins.mode.anchor(at.x, at.y), ...pins.mode.box(at) });
  }, true);

  const earlier = { marker: null, list: null, shown: '[]' };

  earlier.build = function () {
    earlier.marker = document.createElement('button');
    earlier.marker.className = 'bridge-earlier';
    earlier.marker.setAttribute('popover', 'manual');
    earlier.list = document.createElement('div');
    earlier.list.className = 'bridge-earlier-list';
    earlier.list.setAttribute('popover', 'auto');
    earlier.marker.popoverTargetElement = earlier.list;
    earlier.list.addEventListener('click', async (e) => {
      const button = e.target.closest('button');
      if (button && e.detail < 2) pins.set(await post('note', { id: button.dataset.id, action: 'done' }));
    });
    root.append(earlier.marker, earlier.list);
  };

  earlier.item = function (note) {
    const item = document.createElement('div');
    item.innerHTML = '<p></p><small></small><button>Done</button>';
    item.querySelector('p').textContent = note.text;
    item.querySelector('small').textContent = [note.by, note.anchor.text && `was on “${note.anchor.text}”`].filter(Boolean).join(', ');
    item.querySelector('button').dataset.id = note.id;
    return item;
  };

  earlier.show = function (notes) {
    const shown = JSON.stringify(notes);
    if (shown === earlier.shown) return;
    earlier.shown = shown;
    if (!earlier.marker) earlier.build();
    earlier.marker.textContent = notes.length === 1 ? '1 earlier note' : `${notes.length} earlier notes`;
    earlier.marker.style.setProperty('--bridge-person', notes[0]?.by ? colourOf(notes[0].colour) : 'AccentColor');
    const focused = [...earlier.list.children].findIndex((row) => row.contains(document.activeElement));
    earlier.list.replaceChildren(...notes.map(earlier.item));
    if (focused >= 0) earlier.list.children[Math.min(focused, notes.length - 1)]?.querySelector('button').focus();
    earlier.marker.togglePopover(notes.length > 0);
    if (!notes.length) earlier.list.hidePopover();
  };

  pins.mode = {
    pinning: false,
    active() { return this.pinning; },
    anchor: (x, y) => pins.anchor(x, y),
    box: (at) => ({ w: at.w, h: at.h }),
    size: (anchor) => ({ w: anchor.w || 0, h: anchor.h || 0 }),
    bottom: () => innerHeight,
    point(pin) {
      const el = pins.find(pin.anchor);
      if (!el) { const r = pin.getBoundingClientRect(); return { x: r.left + r.width / 2, y: r.bottom }; }
      const r = el.getBoundingClientRect();
      return { x: r.left + r.width * pin.anchor.x, y: r.top + r.height * pin.anchor.y };
    },
    target(anchor) {
      const el = pins.find(anchor);
      return el ? [el.localName, anchor.text && `"${anchor.text.slice(0, 40)}"`].filter(Boolean).join(' ') : '';
    },
    place() {
      for (const el of document.querySelectorAll('[style*="--bridge-at-"]')) if (!ours(el)) el.style.removeProperty('anchor-name');
      const anchored = new Map();
      let lost = 0;
      const stray = new Set();
      for (const [id, pin] of pins.els) {
        const anchor = pin.anchor;
        const el = pins.find(anchor);
        const away = !el && !pins.busy(id);
        if (away) stray.add(id);
        for (const part of [pin, pins.boxes.get(id)]) part?.toggleAttribute('data-away', away);
        pin.toggleAttribute('data-lost', !el);
        if (el) anchored.set(el, [...(anchored.get(el) || []), `--bridge-at-${id}`]);
        for (const part of [pin, pins.boxes.get(id)]) {
          if (!part) continue;
          part.style.positionAnchor = el ? `--bridge-at-${id}` : 'none';
          part.style.left = el ? `calc(anchor(left) + anchor-size(width) * ${anchor.x})` : 'calc(100vw - 27px)';
          part.style.top = el ? `calc(anchor(top) + anchor-size(height) * ${anchor.y})` : `${52 + lost * 30}px`;
          if (part !== pin) { part.style.width = `${anchor.w}px`; part.style.height = `${anchor.h}px`; }
        }
        if (!el && !away) lost += 1;
      }
      for (const [el, names] of anchored) el.style.anchorName = names.join(', ');
      earlier.show(pins.list.filter((note) => stray.has(note.id)));
    },
    fit() {},
    glass() {},
    mark() {},
    dragged() {},
    counted() {},
    send,
    async post(type, data) {
      const reply = await post(type, data);
      if (state.status === 'sent') setStatus('open');
      return reply;
    },
    turn(on) {
      this.pinning = on && !state.readOnly;
      root.toggleAttribute('data-bridge-pinning', this.pinning);
      if (!this.pinning) { pins.cancelPending(); document.querySelector('.bridge-composer:popover-open')?.hidePopover(); }
    },
  };

  if (!options.freeze) {
    document.addEventListener('keydown', (e) => {
      if (e.key !== 'Escape' || !pins.mode.pinning || document.querySelector(pins.opened)) return;
      e.preventDefault();
      pins.mode.turn(false);
      post('pinning', { on: false });
    });
    let placing = null;
    new MutationObserver((changes) => {
      if (placing || !pins.els.size || !changes.some((change) => document.body?.contains(change.target))) return;
      placing = setTimeout(() => { placing = null; pins.mode.place(); }, 300);
    }).observe(root, { childList: true, subtree: true });
  }

  // ---- people: the others' picks, cursors and selections

  const colourOf = (index) => __BRIDGE_COLOURS[index % __BRIDGE_COLOURS.length];
  const initial = (name) => [...name][0].toUpperCase();
  const people = { list: [], here: [], cursors: new Map(), pointers: new Map(), known: new Map(), drawing: 0, scrolled: false, els: new Map(), together: false, anchor: null, view: null, selection: null, at: null, selecting: false, seen: null, last: '', fresh: [], delivered: 0, retrying: 0, mouse: null, slow: true, resting: false, rest: 0, sampled: 0, sampling: 0, flying: 0, busy: false, waiting: false, following: null, names: [], touch: matchMedia('(pointer: coarse)').matches, tapped: false, down: null, looking: 0 };
  const highlights = new CSSStyleSheet();

  people.set = function (list) {
    people.list = list;
    people.drawPicks();
    people.paint();
    people.place();
    people.bar?.update();
  };

  people.frame = document.createElement('div');
  people.frame.className = 'bridge-following coop-following';
  people.frame.hidden = true;
  people.frame.innerHTML = '<button type="button"></button>';
  people.frame.firstChild.addEventListener('click', () => people.unfollow());

  people.meet = function (together, here) {
    people.here = here;
    people.bar?.update();
    root.dispatchEvent(new Event('bridge:here'));
    const started = together && !people.together;
    if (started && !document.adoptedStyleSheets.includes(highlights)) document.adoptedStyleSheets = [...document.adoptedStyleSheets, highlights];
    people.together = together;
    people.last = '';
    if (started) people.look();
    if (together) {
      if (people.anchor || people.selection) people.report();
      return;
    }
    people.cursors.clear();
    people.pointers.clear();
    people.paint();
    people.place();
  };

  people.drawPicks = function () {
    for (const pick of document.querySelectorAll('.bridge-pick')) pick.remove();
    for (const person of people.list) {
      for (const [key, value] of Object.entries(person.answers)) {
        const controls = [...document.querySelectorAll(`[data-record="${CSS.escape(key)}"]`)].filter((el) => !ours(el));
        if (!controls.length) continue;
        const radio = controls.flatMap((el) => (el.matches('input') ? [el] : [...el.querySelectorAll('input[type=radio]')])).find((el) => el.type === 'radio' && el.value === String(value));
        const card = controls.find((el) => el.dataset.value !== undefined && el.dataset.value === String(value)) || radio?.parentElement;
        const pick = document.createElement('span');
        pick.className = 'bridge-pick';
        pick.dataset.name = person.name;
        pick.dataset.initial = initial(person.name);
        pick.setAttribute('role', 'img');
        pick.setAttribute('aria-label', `${person.name} picked this`);
        pick.style.setProperty('--bridge-person', colourOf(person.colour));
        if (card) {
          card.appendChild(pick);
          continue;
        }
        pick.classList.add('bridge-pick-value');
        pick.dataset.value = `${[value].flat().map((v) => (typeof v === 'object' ? JSON.stringify(v) : v)).join(', ')}`;
        controls.at(-1).insertAdjacentElement('afterend', pick);
      }
    }
  };

  people.things = function () {
    if (people.seen && performance.now() - people.seen.at < 400 && Math.abs(scrollY - people.seen.scroll) < innerHeight / 2) return people.seen.list;
    const list = [];
    const visit = (el) => {
      if (ours(el)) return;
      const box = el.getBoundingClientRect();
      if (box.height && (box.bottom < -innerHeight || box.top > 2 * innerHeight)) return;
      if (!el.checkVisibility()) return;
      const whole = el.matches('[data-value], button, input, select, textarea, label, img, video, audio, canvas, svg, iframe, pre, hr')
        || [...el.childNodes].some((node) => node.nodeType === Node.TEXT_NODE && node.data.trim());
      if (!whole || (box.height > innerHeight && el.childElementCount > 3)) { for (const child of el.children) visit(child); return; }
      if (box.width && box.height) list.push({ el, left: box.left + scrollX, top: box.top + scrollY, width: box.width, height: box.height });
    };
    visit(document.body);
    people.seen = { at: performance.now(), scroll: scrollY, list };
    return list;
  };

  const round = (value) => Math.round(value * 10000) / 10000;

  people.smallest = function (el, x, y) {
    const inside = document.elementsFromPoint(x, y).filter((each) => {
      const box = each.getBoundingClientRect();
      return el.contains(each) && !ours(each) && box.width && box.height && x >= box.left && x <= box.right && y >= box.top && y <= box.bottom && getComputedStyle(each).display !== 'inline';
    });
    const area = (each) => each.getBoundingClientRect().width * each.getBoundingClientRect().height;
    return inside.sort((a, b) => area(a) - area(b))[0] || el;
  };

  people.letter = function (texts, at) {
    for (const text of texts) {
      if (at > text.length) { at -= text.length; continue; }
      if (!text.length) return null;
      const range = document.createRange(), start = Math.min(at, text.length - 1);
      range.setStart(text, start);
      range.setEnd(text, start + 1);
      const box = range.getClientRects()[0];
      return box && { x: at < text.length ? box.left : box.right, y: box.top, height: box.height };
    }
    return null;
  };

  people.word = function (el, x, y) {
    const caret = document.caretPositionFromPoint?.(x, y), range = !caret && document.caretRangeFromPoint?.(x, y);
    const node = caret?.offsetNode || range?.startContainer, offset = caret ? caret.offset : range?.startOffset;
    const texts = people.texts(el), index = texts.indexOf(node);
    if (index < 0) return null;
    const at = texts.slice(0, index).reduce((sum, text) => sum + text.length, 0) + offset, letter = people.letter([node], offset);
    if (!letter || Math.abs(x - letter.x) > 48 || y < letter.y - 8 || y > letter.y + letter.height + 8) return null;
    return { at, dx: round(x - letter.x), dy: round(y - letter.y) };
  };

  people.over = function (x, y, exact) {
    const measure = (el, box) => {
      const dx = x - within(x, box.left, box.left + box.width), dy = y - within(y, box.top, box.top + box.height);
      return { el, box, dx, dy, distance: Math.hypot(dx < 0 ? dx * 2 : dx, dy < 0 ? dy * 2 : dy) };
    };
    const closest = (list) => list.sort((a, b) => a.distance - b.distance);
    const near = closest(people.things().map(({ el, left, top, width, height }) => measure(el, { left: left - scrollX, top: top - scrollY, width, height }))).slice(0, 5);
    let found = closest(near.filter(({ el }) => el.isConnected).map(({ el }) => measure(el, el.getBoundingClientRect())))[0];
    if (!found) return null;
    if (!found.distance && found.el.childElementCount) { const el = people.smallest(found.el, x, y); found = measure(el, el.getBoundingClientRect()); }
    const { el, box, dx, dy, distance } = found;
    return {
      path: acts.path(el), tag: el.localName, size: [box.width, box.height].map(round),
      x: round((x - dx - box.left) / (box.width || 1)), y: round((y - dy - box.top) / (box.height || 1)), dx: round(dx), dy: round(dy),
      word: exact && !distance ? people.word(el, x, y) : null, width: innerWidth, from: [x + scrollX, y + scrollY],
    };
  };

  people.sample = function () {
    clearTimeout(people.sampling);
    people.sampling = 0;
    if (!people.at) return;
    const over = document.elementFromPoint(...people.at);
    const now = performance.timeOrigin + performance.now(), first = people.fresh.find((sample) => now - sample.at < 120);
    const pace = first ? Math.hypot(people.at[0] + scrollX - first.anchor.from[0], people.at[1] + scrollY - first.anchor.from[1]) / Math.max(now - first.at, 1) : 0;
    people.slow = people.resting || pace < (people.slow ? 0.1 : 0.05);
    people.resting = false;
    clearTimeout(people.rest);
    if (!people.slow) people.rest = setTimeout(() => { if (!people.mouse) return; people.resting = true; people.at = people.mouse; people.moved(); }, 50);
    people.anchor = furniture(over) ? null : people.over(...people.at, people.slow);
    people.view = people.touch ? [1, innerHeight - 1].map((y) => people.over(innerWidth / 2, y)) : null;
    people.at = null;
    people.sampled = performance.now();
    const at = performance.timeOrigin + people.sampled;
    people.fresh = people.fresh.filter((sample) => at - sample.at < (sample.at > people.delivered ? 5000 : 120));
    const { anchor, view } = people, last = people.fresh.at(-1);
    if (!anchor) people.fresh = [];
    else if (JSON.stringify([anchor, view]) !== JSON.stringify([last?.anchor, last?.view])) people.fresh.push({ anchor, view, at });
  };

  people.moved = function () {
    if (performance.now() - people.sampled >= 14) { people.sample(); people.report(); }
    else people.sampling ||= setTimeout(() => { people.sample(); people.report(); }, 16);
  };

  people.carried = function () {
    if (!people.together || people.touch || !people.mouse) return;
    people.at = people.mouse;
    people.moved();
  };

  people.report = async function () {
    if (people.busy || people.flying > 2) { people.waiting = true; return; }
    people.sample();
    if (people.selecting) people.selection = people.selected();
    people.selecting = false;
    const message = JSON.stringify([people.anchor, people.selection, people.touch, people.view]);
    const tapped = people.tapped;
    if (message === people.last && !tapped) return;
    people.tapped = false;
    people.last = message;
    people.busy = true;
    people.flying++;
    const newest = people.fresh.at(-1)?.at ?? 0;
    const retry = () => { if (!people.together) return; people.last = ''; people.report(); };
    const again = () => { if (people.waiting && !people.busy && people.flying <= 2) { people.waiting = false; people.report(); } };
    post('cursor', { anchor: people.anchor, selection: people.selection, touch: people.touch, tapped, view: people.view, trail: people.fresh, at: performance.timeOrigin + performance.now() })
      .then(() => { people.delivered = Math.max(people.delivered, newest); }, () => { clearTimeout(people.retrying); people.retrying = setTimeout(retry, 1000); })
      .then(() => { people.flying--; again(); });
    setTimeout(() => { people.busy = false; again(); }, 33);
  };

  document.addEventListener('pointermove', (e) => {
    if (acts.replaying || !people.together || e.pointerType === 'touch') return;
    people.touch = false;
    people.at = people.mouse = [e.clientX, e.clientY];
    people.moved();
  }, { capture: true, passive: true });
  document.addEventListener('pointerdown', (e) => {
    if (acts.replaying) return;
    people.down = e.pointerType === 'touch' && e.isPrimary ? [e.clientX, e.clientY] : null;
  }, { capture: true, passive: true });
  document.addEventListener('pointerup', (e) => {
    if (acts.replaying) return;
    const down = people.down;
    people.down = null;
    if (!people.together || !down || Math.hypot(e.clientX - down[0], e.clientY - down[1]) > 10) return;
    if (furniture(e.target)) return;
    people.touch = true;
    people.tapped = true;
    people.at = [e.clientX, e.clientY];
    people.report();
  }, { capture: true, passive: true });
  people.look = function () {
    if (!people.together || !people.touch || people.looking) return;
    people.looking = setTimeout(() => {
      people.looking = 0;
      if (!people.together || !people.touch || document.hidden) return;
      people.at = [innerWidth / 2, innerHeight / 2];
      people.report();
    }, 33);
  };
  document.addEventListener('dragover', (e) => {
    if (acts.replaying || !people.together || (people.mouse?.[0] === e.clientX && people.mouse[1] === e.clientY)) return;
    people.at = people.mouse = [e.clientX, e.clientY];
    people.moved();
  }, { capture: true, passive: true });
  new MutationObserver(() => people.known.clear()).observe(root, { childList: true, subtree: true });
  root.addEventListener('pointerleave', (e) => {
    if (!people.together || e.pointerType === 'touch' || acts.dragged) return;
    people.hide();
  });
  people.hide = function () {
    people.mouse = null;
    people.fresh = [];
    people.at = null;
    people.anchor = null;
    people.report();
  };
  document.addEventListener('visibilitychange', () => {
    if (!people.together) return;
    if (document.hidden) people.hide(); else people.look();
  });
  document.addEventListener('selectionchange', () => {
    if (!people.together) return;
    people.selecting = true;
    people.report();
  });

  people.texts = function (el) {
    const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT, { acceptNode: (node) => (ours(node.parentElement) ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT) });
    const texts = [];
    while (walker.nextNode()) texts.push(walker.currentNode);
    return texts;
  };

  people.selected = function () {
    const selection = getSelection();
    if (!selection.rangeCount || selection.isCollapsed) return null;
    const range = selection.getRangeAt(0);
    const common = range.commonAncestorContainer;
    const el = common.nodeType === Node.ELEMENT_NODE ? common : common.parentElement;
    if (!el?.parentElement || ours(el)) return null;
    const before = document.createRange();
    const offset = (node, at) => {
      before.setStart(el, 0);
      before.setEnd(node, at);
      return people.texts(el).reduce((sum, text) => sum + (text === node ? at : before.comparePoint(text, text.length) <= 0 ? text.length : 0), 0);
    };
    const start = offset(range.startContainer, range.startOffset), end = offset(range.endContainer, range.endOffset);
    return end > start ? { anchor: { selector: cssPath(el), tag: el.localName, classes: [], index: nth(el), text: textOf(el).slice(0, 80) }, start, end } : null;
  };

  people.range = function (selection) {
    const el = selection && pins.find(selection.anchor);
    if (!el) return null;
    const range = document.createRange();
    let passed = 0, started = false;
    for (const text of people.texts(el)) {
      if (!started && selection.start < passed + text.length) { range.setStart(text, selection.start - passed); started = true; }
      if (started && selection.end <= passed + text.length) { range.setEnd(text, selection.end - passed); return range; }
      passed += text.length;
    }
    return null;
  };

  people.carry = (last, spot) => (people.scrolled ? { x: spot.x - last.x, y: spot.y - last.y } : { x: 0, y: 0 });

  people.stepsOf = function (cursor, pointer) {
    const samples = [...(cursor.trail || [])];
    if (!cursor.anchor || !samples.length) samples.push(cursor);
    return samples.filter(({ at }) => at > (pointer.newest?.at ?? -Infinity)).map(({ anchor, view, at }) => {
      const last = pointer.newest;
      if (!anchor) return (pointer.newest = { ...last, at, x: last?.x ?? 0, y: last?.y ?? 0, thing: null });
      const { from } = anchor, before = last?.from || from, scale = [innerWidth / anchor.width, 1];
      const [x, y] = [last?.x ?? 0, last?.y ?? 0].map((value, index) => value + (from[index] - before[index]) * scale[index]);
      return (pointer.newest = { at, view, kind: cursor.touch ? 'touch' : 'mouse', place: anchor, thing: [anchor.path, anchor.selector, anchor.tag, anchor.word?.at], x, y, from });
    });
  };

  people.receive = function (cursor) {
    const known = people.pointers.get(cursor.id), isGoingOn = known?.newest.thing && cursor.at >= known.sent;
    const pointer = isGoingOn ? known : { playback: coop.startPlayback(people.carry), newest: null, shape: null, name: null, spot: null, drawn: null, leaps: 0 };
    pointer.sent = cursor.at;
    people.pointers.set(cursor.id, pointer);
    coop.receive(pointer.playback, people.stepsOf(cursor, pointer), performance.now());
  };

  people.playedAt = function (cursor, { playback, leaps }) {
    const place = (anchor) => { const spot = people.spot(anchor); return spot && { x: spot[0], y: spot[1] }; };
    if (cursor.tapped) { const spot = place(cursor.anchor); return spot && { ...spot, leaps }; }
    const played = coop.play(playback, (step) => place(step.place));
    return playback.moment.to.thing && cursor.anchor ? played : null;
  };

  people.sideOf = function (cursor, { playback, shape }, spot) {
    if (!cursor.touch || cursor.tapped) return people.edge(spot, shape?.side);
    const { from, to, share } = playback.moment;
    const [top, bottom] = [0, 1].map((side) => {
      const [start, end] = [from, to].map(({ view }) => people.spot(view?.[side])?.[1] ?? spot[1]);
      return start + (end - start) * share;
    }).sort((a, b) => a - b);
    return bottom < 24 ? 'up' : top > innerHeight - 24 ? 'down' : null;
  };

  people.edge = function ([x, y], off) {
    const inset = off ? 24 : 0;
    return y < inset ? 'up' : y > innerHeight - inset ? 'down' : x < inset ? 'left' : x > innerWidth - inset ? 'right' : '';
  };

  people.origin = function () {
    if (!people.corner) {
      people.corner = document.createElement('div');
      people.corner.className = 'bridge-corner';
      root.appendChild(people.corner);
    }
    return people.corner.getBoundingClientRect().top;
  };

  people.draw = function (now) {
    const corner = people.origin(), tags = [];
    for (const [id, cursor] of people.cursors) {
      const el = people.els.get(id), pointer = people.pointers.get(id);
      coop.advance(pointer.playback, now);
      const played = people.playedAt(cursor, pointer), spot = played && [played.x, played.y];
      const side = spot && people.sideOf(cursor, pointer, spot);
      pointer.spot = spot;
      el.hidden = !spot || side === null;
      if (el.hidden || played.leaps !== pointer.leaps) pointer.shape = null;
      if (el.hidden) continue;
      pointer.leaps = played.leaps;
      people.drawArrow(el, cursor, pointer, side, { corner, tags });
    }
    const moving = [...people.pointers.values()].some(({ playback }) => !coop.hasArrived(playback));
    people.scrolled = false;
    people.drawing = moving ? requestAnimationFrame(people.draw) : 0;
  };

  people.drawArrow = function (el, cursor, pointer, side, { corner, tags }) {
    const label = el.querySelector('span'), before = pointer.shape, isRenamed = pointer.name !== cursor.name, isCalm = matchMedia('(prefers-reduced-motion: reduce)').matches;
    const ceiling = people.frame.firstChild.offsetHeight + 12, floor = innerHeight - (people.bar ? 76 : 12);
    if (isRenamed) {
      people.wear(el, cursor, { side: '', isTouch: !!cursor.touch, isFlipped: false });
      pointer.label = [label.offsetWidth, label.offsetHeight];
      pointer.name = cursor.name;
    }
    const isFlipped = !side && pointer.spot[0] + 24 + pointer.label[0] > innerWidth - (before?.isFlipped ? 24 : 0);
    const shape = pointer.shape = { side, isTouch: !!cursor.touch, isFlipped }, isSwitched = before && !before.side !== !side;
    const put = ({ x, y }) => {
      el.style.translate = `${x}px ${y - corner}px`;
      label.style.translate = side || cursor.touch ? '' : `0 ${Math.min(0, floor - 16 - pointer.label[1] - y)}px`;
    };
    const turn = () => {
      const from = label.getBoundingClientRect();
      people.wear(el, cursor, shape);
      pointer.size = [el.offsetWidth, el.offsetHeight];
      if (pointer.drawn) put(pointer.drawn);
      const to = label.getBoundingClientRect();
      return { x: from.left - to.left, y: from.top - to.top };
    };
    let by = side ? { x: 0, y: 0 } : undefined;
    if (!before || isRenamed) turn();
    else if (isSwitched) by = turn();
    const goal = side ? people.besideEdge(pointer, tags, ceiling, floor) : { x: pointer.spot[0], y: pointer.spot[1] };
    pointer.drawn = isCalm || cursor.tapped ? goal : coop.settle(pointer.playback, goal, by);
    put(pointer.drawn);
    if (!before) el.animate([{ opacity: 0, scale: 0.8 }, { opacity: 1, scale: 1 }], { duration: 220, easing: 'cubic-bezier(0.22, 1, 0.36, 1)' });
    else if (!isSwitched && Object.keys(shape).some((key) => shape[key] !== before[key])) {
      const { x, y } = turn();
      if (!isCalm && !side) label.animate([{ translate: `${x}px ${y}px` }, { translate: '0 0' }], { duration: 220, easing: 'ease-in-out', composite: 'add' });
    }
  };

  people.wear = function (el, cursor, { side, isTouch, isFlipped }) {
    el.dataset.off = side;
    el.toggleAttribute('data-touch', isTouch);
    el.toggleAttribute('data-flip', isFlipped);
    el.title = side ? `Follow ${cursor.name}` : '';
  };

  people.besideEdge = function (pointer, tags, ceiling, floor) {
    const [width, height] = pointer.size, right = innerWidth - width - 12;
    const x = pointer.shape.isTouch ? right : within(pointer.spot[0], 12, right), step = height + 4;
    let y = { up: ceiling, down: floor - height }[pointer.shape.side] ?? within(pointer.spot[1], ceiling, floor - height);
    const inwards = y > innerHeight / 2 ? -step : step;
    while (tags.some((tag) => Math.abs(tag.x - x) < width + 4 && Math.abs(tag.y - y) < step)) y += inwards;
    tags.push({ x, y });
    return { x, y };
  };

  people.point = function (cursor) {
    const late = people.pointers.get(cursor.id)?.sent - cursor.at;
    if (late > 0 && late < 5000) return;
    const before = people.cursors.get(cursor.id);
    if (cursor.gone) { people.cursors.delete(cursor.id); people.pointers.delete(cursor.id); }
    else { people.receive(cursor); people.cursors.set(cursor.id, cursor); }
    if (JSON.stringify(before?.selection) !== JSON.stringify(cursor.selection)) people.paint();
    people.place();
    const spot = people.spot(cursor.anchor);
    if (people.following === cursor.id && spot && people.edge(spot)) people.follow(cursor);
    if (cursor.tapped) people.tap(cursor);
  };

  people.tap = function (cursor) {
    const dot = people.els.get(cursor.id).querySelector('i');
    for (const running of dot.getAnimations({ subtree: true })) running.cancel();
    if (!matchMedia('(prefers-reduced-motion: reduce)').matches) {
      dot.animate([{ scale: 0.3 }, { scale: 1 }], { duration: 380, easing: 'linear(0, 0.35 12%, 0.95 30%, 1.12 42%, 1.06 58%, 0.99 76%, 1)' });
      dot.animate([{ scale: 0.6, opacity: 0.7 }, { scale: 2.4, opacity: 0 }], { duration: 750, easing: 'cubic-bezier(0.16, 1, 0.3, 1)', pseudoElement: '::after' });
    }
    dot.animate([{ opacity: 1 }, { opacity: 1, offset: 0.7 }, { opacity: 0 }], { duration: 1300 }).onfinish = () => {
      cursor.tapped = false;
      people.place();
    };
  };

  people.held = function (part) {
    if (!part.path) return pins.find({ classes: [], index: 0, text: '', ...part });
    const key = part.path.join(), known = people.known.get(key);
    if (known?.isConnected) return known;
    const el = acts.reach(part);
    if (el) people.known.set(key, el);
    return el;
  };

  people.stretch = function (share, from, to) {
    const distance = share * from, edge = Math.min(40, from / 2, to / 2);
    if (distance <= edge) return distance;
    if (from - distance <= edge) return to - (from - distance);
    return edge + ((distance - edge) * (to - 2 * edge)) / (from - 2 * edge);
  };

  people.spot = function (anchor) {
    const el = anchor && people.held(anchor), box = el?.getBoundingClientRect();
    if (!box?.width) return null;
    const letter = anchor.word && people.letter(people.texts(el), anchor.word.at);
    if (letter) return [letter.x + anchor.word.dx, letter.y + anchor.word.dy];
    const x = box.left + people.stretch(anchor.x, anchor.size[0], box.width), y = box.top + people.stretch(anchor.y, anchor.size[1], box.height);
    const moved = x + anchor.dx * Math.min(1, innerWidth / anchor.width);
    return [x >= 0 && x <= innerWidth ? within(moved, 0, innerWidth) : moved, y + anchor.dy];
  };

  people.follow = function (cursor) {
    const spot = people.spot(cursor.anchor);
    if (!spot) return;
    const behavior = matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth';
    scrollBy({ left: spot[0] < 0 || spot[0] > innerWidth ? spot[0] - innerWidth / 2 : 0, top: spot[1] - innerHeight / 2, behavior });
  };

  people.visit = function (devices) {
    const cursor = [...people.cursors.values()].filter((one) => devices.includes(one.id)).sort((a, b) => b.at - a.at)[0];
    if (!cursor) return;
    people.following = cursor.id;
    people.place();
    people.follow(cursor);
  };

  people.unfollow = function () {
    if (people.following === null) return;
    people.following = null;
    people.place();
  };

  people.paint = function () {
    for (const name of people.names) CSS.highlights.delete(name);
    people.names = [];
    const rules = [];
    for (const cursor of people.cursors.values()) {
      const range = people.range(cursor.selection);
      if (!range) continue;
      const name = `bridge-selection-${people.names.length}`;
      CSS.highlights.set(name, new Highlight(range));
      people.names.push(name);
      rules.push(`::highlight(${name}) { background-color: color-mix(in srgb, ${colourOf(cursor.colour)} 32%, transparent); }`);
    }
    highlights.replaceSync(rules.join('\n'));
  };

  people.place = function () {
    for (const [id, el] of people.els) if (!people.cursors.has(id)) {
      people.els.delete(id);
      el.animate([{ opacity: 1, scale: 1 }, { opacity: 0, scale: 0.8 }], { duration: 180, easing: 'ease-out', fill: 'forwards' }).onfinish = () => el.remove();
    }
    for (const [id, cursor] of people.cursors) {
      const el = people.els.get(id) || people.arrow(id);
      el.style.setProperty('--bridge-person', colourOf(cursor.colour));
      el.querySelector('span').textContent = cursor.name;
    }
    const leader = people.cursors.get(people.following);
    people.frame.hidden = !leader;
    if (leader) {
      people.frame.style.setProperty('--bridge-person', colourOf(leader.colour));
      people.frame.firstChild.textContent = `Following ${leader.name}`;
      if (!people.frame.isConnected) root.appendChild(people.frame);
    }
    const waiting = [...people.cursors].some(([id, cursor]) => cursor.tapped || !people.pointers.get(id).shape);
    if (!waiting && !document.hidden) { people.drawing ||= requestAnimationFrame(people.draw); return; }
    cancelAnimationFrame(people.drawing);
    people.draw(performance.now());
  };

  people.arrow = function (id) {
    const el = document.createElement('div');
    el.className = 'bridge-cursor';
    el.hidden = true;
    el.innerHTML = `<i><b>${coop.arrowSvg('var(--bridge-person)')}</b></i><span></span>`;
    coop.setImportant(el.lastChild, coop.NAME);
    el.addEventListener('click', () => people.visit([id]));
    root.appendChild(el);
    people.els.set(id, el);
    return el;
  };

  for (const type of ['scroll', 'resize']) addEventListener(type, () => { people.scrolled = true; if (people.cursors.size) people.place(); people.look(); people.carried(); }, { capture: true, passive: true });
  addEventListener('wheel', () => people.unfollow(), { capture: true, passive: true });
  for (const type of ['touchmove', 'keydown']) addEventListener(type, (e) => { if (!people.frame.contains(e.target)) people.unfollow(); }, { capture: true, passive: true });

  if (options.visitor && !app && !window.webkit?.messageHandlers?.toolbar) {
    people.bar = document.createElement('div');
    people.bar.className = 'bridge-visitor';
    people.bar.innerHTML = '<button data-act="comment">Comment</button><button data-act="send">Send</button>';
    const [comment, sending] = people.bar.children;
    people.bar.update = () => {
      for (const face of people.bar.querySelectorAll('.bridge-face')) face.remove();
      comment.before(...people.here.map((person) => {
        const face = document.createElement('button');
        face.className = 'bridge-face coop-face';
        face.textContent = initial(person.name);
        face.title = person.name;
        face.setAttribute('aria-label', `Go to ${person.name}`);
        face.style.setProperty('--bridge-person', colourOf(person.colour));
        face.addEventListener('click', () => people.visit(person.devices));
        return face;
      }));
      comment.setAttribute('aria-pressed', pins.mode.pinning);
      sending.textContent = state.status === 'sent' ? 'Sent' : 'Send';
      sending.disabled = state.status === 'sent' || state.readOnly;
    };
    comment.addEventListener('click', () => { pins.mode.turn(!pins.mode.pinning); people.bar.update(); });
    sending.addEventListener('click', () => { pins.mode.turn(false); send(); });
    new MutationObserver(people.bar.update).observe(root, { attributeFilter: ['data-bridge-status', 'data-bridge-pinning'] });
    const show = () => root.appendChild(people.bar);
    if (document.body) show(); else document.addEventListener('DOMContentLoaded', show, { once: true });
  }

  // ---- acts: what someone does on the page, repeated on every device that has it open

  acts.path = function (el) {
    const path = [];
    for (let node = el; node !== document.body; node = node.parentElement) {
      if (!node?.parentElement || ours(node)) return null;
      path.unshift([...node.parentElement.children].filter((child) => !ours(child)).indexOf(node));
    }
    return path;
  };

  acts.reach = (act) => {
    const el = act.path.reduce((node, index) => node && [...node.children].filter((child) => !ours(child))[index], document.body);
    return el?.localName === act.tag ? el : null;
  };

  acts.add = function (kind, el, data = {}) {
    if (state.readOnly || options.freeze || window !== window.top || root.hasAttribute('data-bridge-pinning')) return;
    const path = el?.nodeType === 1 && acts.path(el);
    if (!path) return;
    acts.touched = performance.now();
    const act = { kind, path, tag: el.localName, ...data }, last = acts.waiting.at(-1);
    if (last && last.kind === kind && ['field', 'scroll', 'move', 'dragover'].includes(kind) && String(last.path) === String(path)) {
      acts.waiting.pop();
      act.done ||= last.done;
    }
    acts.waiting.push(act);
    acts.flush();
  };

  acts.flush = async function () {
    if (acts.busy) return;
    acts.busy = true;
    while (acts.waiting.length) {
      const pause = new Promise((resolve) => setTimeout(resolve, 33));
      await post('act', { acts: acts.waiting.splice(0) }).catch(() => {});
      await pause;
    }
    acts.busy = false;
  };

  acts.echo = () => acts.replaying || (performance.now() - acts.replayed < 400 && acts.touched < acts.replayed);

  acts.spot = (e, el) => {
    const box = el.getBoundingClientRect();
    return { x: (e.clientX - box.left) / (box.width || 1), y: (e.clientY - box.top) / (box.height || 1) };
  };

  acts.isSwitch = (el) => el.matches?.('input[type=checkbox], input[type=radio]');
  acts.isField = (el) => el.matches?.('input, select, textarea') || el.isContentEditable;
  acts.isPrivate = (el) => el.matches?.('input[type=password], input[type=file]');

  acts.value = (el) => {
    if (acts.isSwitch(el)) return el.checked;
    if (el.type === 'select-multiple') return [...el.selectedOptions].map((option) => option.index);
    return el.isContentEditable ? el.innerText : el.value;
  };

  for (const type of ['input', 'change']) window.addEventListener(type, (e) => {
    if (!e.isTrusted || !acts.isField(e.target) || acts.isPrivate(e.target)) return;
    if (type === 'input' && acts.isSwitch(e.target)) return;
    acts.typed = { el: e.target, at: performance.now() };
    acts.add('field', e.target, { value: acts.value(e.target), done: type === 'change' });
  }, true);

  window.addEventListener('click', (e) => {
    if (!e.isTrusted || e.button !== 0 || acts.isSwitch(e.target) || acts.isPrivate(e.target)) return;
    if (e.target.closest?.('select, a[href]:not([href^="#"])')) return;
    const label = e.target.closest?.('label');
    if (label?.control && !label.control.contains(e.target)) return;
    acts.add('click', e.target, { ...acts.spot(e, e.target), detail: e.detail });
  }, true);

  window.addEventListener('pointerdown', (e) => {
    acts.held = null;
    if (!e.isTrusted || !e.isPrimary || e.button !== 0 || acts.isField(e.target)) return;
    acts.held = e.target;
    acts.add('down', e.target, acts.spot(e, e.target));
  }, { capture: true, passive: true });
  window.addEventListener('pointermove', (e) => {
    if (e.isTrusted && e.isPrimary && acts.held?.isConnected) acts.add('move', acts.held, acts.spot(e, acts.held));
  }, { capture: true, passive: true });
  for (const type of ['pointerup', 'pointercancel']) window.addEventListener(type, (e) => {
    if (!e.isTrusted || !acts.held) return;
    if (acts.held.isConnected) acts.add('up', acts.held, acts.spot(e, acts.held));
    acts.held = null;
  }, { capture: true, passive: true });

  window.addEventListener('dragstart', (e) => {
    if (!e.isTrusted) return;
    acts.dragged = e.target;
    acts.add('dragstart', e.target, acts.spot(e, e.target));
  }, { capture: true, passive: true });
  window.addEventListener('dragover', (e) => {
    const at = [e.clientX, e.clientY];
    if (!e.isTrusted || !acts.dragged || String(at) === String(acts.over)) return;
    acts.over = at;
    acts.add('dragover', e.target, acts.spot(e, e.target));
  }, { capture: true, passive: true });
  for (const type of ['drop', 'dragend']) window.addEventListener(type, (e) => {
    if (!e.isTrusted || !acts.dragged) return;
    acts.add(type, e.target, acts.spot(e, e.target));
    if (type === 'drop') return;
    acts.dragged = acts.over = null;
    if (people.together && !document.elementFromPoint(e.clientX, e.clientY)) people.hide();
  }, { capture: true, passive: true });

  window.addEventListener('keydown', (e) => {
    if (!e.isTrusted || e.metaKey || e.ctrlKey || e.isComposing) return;
    if (e.target.matches?.('select, input[type=range], input[type=radio], input[type=number]') || acts.isPrivate(e.target)) return;
    if (acts.isField(e.target) && !/^(Enter|Escape|Arrow.*)$/.test(e.key)) return;
    acts.add('key', e.target, { key: e.key, code: e.code, shift: e.shiftKey, alt: e.altKey });
  }, true);

  document.addEventListener('scroll', (e) => {
    const el = e.target;
    if (el === document || el === root || el === document.body || performance.now() - (acts.scrolled.get(el) || -1000) < 300) return;
    acts.add('scroll', el, { x: el.scrollLeft / (el.scrollWidth - el.clientWidth || 1), y: el.scrollTop / (el.scrollHeight - el.clientHeight || 1) });
  }, { capture: true, passive: true });

  acts.fire = function (el, act, names, buttons) {
    const box = el.getBoundingClientRect();
    const at = { bubbles: true, cancelable: true, composed: true, view: window, detail: act.detail ?? 1, buttons, clientX: box.left + box.width * act.x, clientY: box.top + box.height * act.y };
    for (const name of names) el.dispatchEvent(/^dr[ao]/.test(name) ? new DragEvent(name, { ...at, dataTransfer: acts.cargo }) : name.startsWith('pointer') ? new PointerEvent(name, { ...at, pointerId: 990099, pointerType: 'mouse', isPrimary: true }) : new MouseEvent(name, at));
  };

  acts.drag = function (el, act) {
    if (act.kind === 'dragstart') acts.cargo = new DataTransfer();
    if (!acts.cargo) return;
    const entered = act.kind === 'dragover' && el !== acts.under;
    acts.fire(el, act, entered ? ['dragenter', 'dragover'] : [act.kind], act.kind === 'dragend' ? 0 : 1);
    if (entered && acts.under?.isConnected) acts.fire(acts.under, act, ['dragleave'], 1);
    if (entered) acts.under = el;
    if (act.kind === 'dragend') acts.cargo = acts.under = null;
  };

  acts.write = function (el, act) {
    if (acts.isSwitch(el) && el.checked !== act.value) { el.click(); return; }
    if (el.type === 'select-multiple') [...el.options].forEach((option, index) => { option.selected = act.value.includes(index); });
    else if (el.isContentEditable) el.innerText = act.value;
    else if (!acts.isSwitch(el)) Object.getOwnPropertyDescriptor(Object.getPrototypeOf(el), 'value').set.call(el, act.value);
    el.dispatchEvent(new InputEvent('input', { bubbles: true, composed: true }));
    if (act.done) el.dispatchEvent(new Event('change', { bubbles: true }));
  };

  acts.perform = function (el, act) {
    if (act.kind === 'click') acts.fire(el, act, ['click'], 0);
    else if (act.kind === 'down') acts.fire(el, act, ['pointerdown', 'mousedown'], 1);
    else if (act.kind === 'move') acts.fire(el, act, ['pointermove', 'mousemove'], 1);
    else if (act.kind === 'up') acts.fire(el, act, ['pointerup', 'mouseup'], 0);
    else if (act.kind.startsWith('drag') || act.kind === 'drop') acts.drag(el, act);
    else if (act.kind === 'key') for (const name of ['keydown', 'keyup']) el.dispatchEvent(new KeyboardEvent(name, { bubbles: true, cancelable: true, composed: true, key: act.key, code: act.code, shiftKey: act.shift, altKey: act.alt }));
    else if (act.kind === 'scroll') {
      acts.scrolled.set(el, performance.now());
      el.scrollTo({ left: act.x * (el.scrollWidth - el.clientWidth), top: act.y * (el.scrollHeight - el.clientHeight), behavior: 'instant' });
    } else if (act.own || !el.closest('[data-record]')) {
      if (acts.typed?.el !== el || performance.now() - acts.typed.at > 1000) acts.write(el, act);
    }
  };

  acts.replay = function (list) {
    acts.coming.push(...list);
    if (acts.ready) acts.run();
  };

  acts.catchUp = function (list) {
    const last = list.at(-1)?.number || 0;
    acts.coming = [...list, ...acts.coming.filter((act) => act.number > last)];
    acts.ready = true;
    acts.run();
  };

  acts.run = async function () {
    if (acts.running) return;
    acts.running = true;
    while (acts.coming.length) {
      const act = acts.coming.shift();
      let el = acts.reach(act);
      for (let tries = 0; !el && tries < 10; tries++) {
        await new Promise((resolve) => setTimeout(resolve, 30));
        el = acts.reach(act);
      }
      if (!el) continue;
      acts.replaying = true;
      try { acts.perform(el, act); } finally { acts.replaying = false; }
      acts.replayed = performance.now();
      await new Promise((resolve) => setTimeout(resolve));
    }
    acts.running = false;
  };

  // ---- the freeze: pins and boxes over the screen, and the agents bar

  let freeze = { agents() {}, pick() {}, reset() {}, leave() {}, wheel() {}, pinsAt() { return false; } };
  if (options.freeze) {
    root.setAttribute('data-bridge-freeze', '');
    const bar = document.createElement('div');

    pins.mode = {
      active: () => true,
      anchor: (x, y) => ({ x: x / innerWidth, y: y / innerHeight }),
      box: (at) => ({ w: at.w / innerWidth, h: at.h / innerHeight }),
      size: (anchor) => ({ w: (anchor.w || 0) * innerWidth, h: (anchor.h || 0) * innerHeight }),
      bottom: () => bar.offsetTop,
      point: (pin) => ({ x: pin.anchor.x * innerWidth, y: pin.anchor.y * innerHeight }),
      target: () => undefined,
      place() {
        for (const [id, pin] of pins.els) {
          const anchor = pin.anchor;
          for (const part of [pin, pins.boxes.get(id)]) {
            if (!part) continue;
            part.style.left = `${anchor.x * 100}vw`;
            part.style.top = `${anchor.y * 100}vh`;
            if (part !== pin) { part.style.width = `${anchor.w * 100}vw`; part.style.height = `${anchor.h * 100}vh`; }
          }
          pin.toggleAttribute('data-below', anchor.y * innerHeight < 32);
        }
      },
      fit(composer) {
        composer.style.translate = '';
        const r = composer.getBoundingClientRect();
        const dx = Math.max(8 - r.left, 0) + Math.min(innerWidth - 8 - r.right, 0);
        const dy = Math.max(8 - r.top, 0) + Math.min(bar.offsetTop - 8 - r.bottom, 0);
        composer.style.translate = `${dx}px ${dy}px`;
        const placed = composer.getBoundingClientRect();
        post('glass', { rect: [placed.left, placed.top, placed.width, placed.height] });
      },
      glass: () => post('glass'),
      mark: (id, anchor) => post('mark', { id, anchor }),
      dragged: () => post('hover'),
      counted: (count) => bar.toggleAttribute('data-empty', !count),
      send: () => sendToPicked(),
      post,
    };

    const still = matchMedia('(prefers-reduced-motion: reduce)');
    bar.className = 'bridge-agents';
    bar.setAttribute('popover', 'manual');
    bar.toggleAttribute('data-empty', true);
    root.appendChild(bar);
    bar.showPopover();
    bar.addEventListener('click', (e) => {
      const chip = e.target.closest('button');
      if (chip && !bar.hasAttribute('data-empty')) post('freeze', { send: chip.dataset.session });
    });
    const edges = (scroller) => {
      scroller.toggleAttribute('data-before', scroller.scrollLeft > 1);
      scroller.toggleAttribute('data-after', scroller.scrollLeft < scroller.scrollWidth - scroller.clientWidth - 1);
    };
    const sendToPicked = () => {
      const picked = bar.querySelector('button[data-picked]');
      if (picked) return picked.click();
      bar.querySelector('.bridge-agents-list')?.animate(still.matches
        ? [{ opacity: 1 }, { opacity: 0.3 }, { opacity: 1 }]
        : [{ translate: '0' }, { translate: '-8px' }, { translate: '7px' }, { translate: '-4px' }, { translate: '2px' }, { translate: '0' }], { duration: 360, easing: 'ease-out' });
    };
    const askToDiscard = () => {
      const prompt = document.createElement('div');
      prompt.className = 'bridge-composer bridge-discard';
      prompt.setAttribute('popover', 'auto');
      const count = pins.list.length;
      prompt.innerHTML = `<p>Discard ${count} ${count === 1 ? 'note' : 'notes'}?</p><div class="bridge-bar"><button data-act="discard">Discard</button><button data-act="keep" class="bridge-primary">Keep <kbd>⏎</kbd></button></div>`;
      prompt.addEventListener('keydown', (e) => {
        if (e.key !== 'Escape' && (e.key !== 'Enter' || e.target.closest('[data-act=discard]'))) return;
        e.preventDefault();
        e.stopPropagation();
        prompt.hidePopover();
      });
      prompt.addEventListener('click', (e) => {
        const act = e.target.closest('button')?.dataset.act;
        if (act) prompt.hidePopover();
        if (act === 'discard') post('freeze');
      });
      prompt.addEventListener('toggle', (e) => {
        if (e.newState === 'open') return;
        post('glass');
        prompt.remove();
      });
      root.appendChild(prompt);
      prompt.showPopover();
      prompt.querySelector('[data-act=keep]').focus();
      const r = prompt.getBoundingClientRect();
      post('glass', { rect: [r.left, r.top, r.width, r.height] });
    };
    freeze.agents = (list, corner) => {
      bar.style.setProperty('--bridge-screen-corner', `${corner}px`);
      const chips = list.map((agent, i) => {
        const chip = document.createElement('button');
        chip.dataset.session = agent.session;
        chip.toggleAttribute('data-busy', agent.busy);
        chip.toggleAttribute('data-picked', agent.picked);
        const key = document.createElement('kbd');
        key.textContent = i + 1;
        key.hidden = i > 8;
        const colour = document.createElement('i');
        colour.style.background = agent.colour;
        const label = document.createElement('span');
        const name = document.createElement('b');
        name.textContent = agent.name;
        const project = document.createElement('small');
        project.textContent = agent.project;
        label.append(name, project);
        chip.append(key, colour, label);
        return chip;
      });
      const scroller = document.createElement('div');
      scroller.className = 'bridge-agents-list';
      scroller.append(...chips);
      scroller.addEventListener('scroll', () => edges(scroller));
      const draft = document.createElement('button');
      draft.dataset.session = '';
      draft.className = 'bridge-agents-draft';
      draft.textContent = 'Draft';
      if (list.length) bar.replaceChildren(scroller, draft);
      else {
        const nobody = document.createElement('span');
        nobody.className = 'bridge-agents-nobody';
        nobody.textContent = 'No agent running';
        draft.toggleAttribute('data-picked', true);
        bar.replaceChildren(nobody, draft);
      }
      bar.querySelector('.bridge-agents-list [data-picked]')?.scrollIntoView({ inline: 'nearest', block: 'nearest' });
      if (list.length) edges(scroller);
      bar.getAnimations().forEach((a) => a.cancel());
      if (still.matches) return;
      const hidden = bar.animate([{ translate: '0 100%' }], { fill: 'forwards' });
      requestAnimationFrame(() => requestAnimationFrame(() => {
        hidden.cancel();
        bar.animate([{ translate: '0 100%' }, { translate: '0 0' }], { duration: 220, easing: 'cubic-bezier(0.23, 1, 0.32, 1)' });
      }));
    };
    freeze.pick = (session) => {
      for (const chip of bar.querySelectorAll('.bridge-agents-list button')) chip.toggleAttribute('data-picked', chip.dataset.session === session);
      bar.querySelector('.bridge-agents-list [data-picked]')?.scrollIntoView({ inline: 'nearest', block: 'nearest' });
    };
    freeze.wheel = (x, y, dx, dy) => {
      const list = bar.querySelector('.bridge-agents-list');
      if (list && y >= bar.offsetTop) list.scrollLeft += Math.abs(dx) > Math.abs(dy) ? dx : dy;
    };
    freeze.pinsAt = (x, y) => {
      if (y >= bar.offsetTop) return false;
      const el = document.elementFromPoint(x, y);
      return !el || getComputedStyle(el).cursor.startsWith('url(');
    };
    freeze.leave = () => {
      if (!still.matches) bar.animate([{ translate: '0 0' }, { translate: '0 100%' }], { duration: 160, easing: 'cubic-bezier(0.4, 0, 1, 1)', fill: 'forwards' });
    };
    freeze.reset = () => {
      document.querySelector('.bridge-discard')?.remove();
      pins.cancelPending();
      pins.drafts = {};
      pins.set([]);
    };
    document.addEventListener('keydown', (e) => {
      if (e.target.closest?.('textarea, input') || document.querySelector('.bridge-composer:popover-open')) return;
      if (e.key === 'Escape') { e.preventDefault(); if (pins.list.length) askToDiscard(); else post('freeze'); }
      if (e.key === 'Enter' && !e.target.closest?.('button')) { e.preventDefault(); if (pins.list.length) sendToPicked(); }
      if (/^[1-9]$/.test(e.key)) { e.preventDefault(); bar.querySelectorAll('button:not(.bridge-agents-draft)')[e.key - 1]?.click(); }
    });
    let frame = 0;
    document.addEventListener('pointermove', (e) => {
      if (frame) return;
      frame = requestAnimationFrame(() => {
        frame = 0;
        const dragged = pins.dragging;
        if (dragged) post('hover', { x: (dragged.x + dragged.w / 2) / innerWidth, y: (dragged.y + dragged.h / 2) / innerHeight });
        else if (pressed || document.querySelector('.bridge-composer:popover-open') || e.target.closest?.('.bridge-agents')) post('hover');
        else post('hover', { x: e.clientX / innerWidth, y: e.clientY / innerHeight });
      });
    });
    root.addEventListener('pointerleave', () => post('hover'));
  }

  let toastTimer;
  function toast(text) {
    let el = document.querySelector('.bridge-toast');
    if (!el) { el = document.createElement('div'); el.className = 'bridge-toast'; root.appendChild(el); }
    el.textContent = text;
    el.style.opacity = 1;
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => { el.style.opacity = 0; }, 1200);
  }

  function setData(json) {
    root.dataset.bridgeData = json;
    document.dispatchEvent(new Event('bridge:data'));
  }

  // Keys a page's script touches through bridge.get/set: questions without a control.
  document.addEventListener('bridge:declare', async () => {
    if (started && !state.readOnly) apply(await post('shape', shape()));
  });
  document.addEventListener('bridge:record', () => {
    if (acts.echo()) return;
    try {
      const { key, value } = JSON.parse(root.dataset.bridgeRecord);
      record(key, value, true, true);
    } catch (e) { /* malformed */ }
  });
  document.addEventListener('bridge:clear', () => { if (!acts.echo()) clear(root.dataset.bridgeClear); });
  document.addEventListener('bridge:send', () => { if (!acts.echo()) send(); });
  document.addEventListener('bridge:attach', () => { if (!acts.echo()) post('attach'); });
  document.addEventListener('bridge:error', () => post('error', { text: root.dataset.bridgeError }));
  document.addEventListener('bridge:rendered', async () => {
    if (!started) { ready(); return; }
    enhance();
    const payload = await post('shape', shape());
    apply(payload);
  });

  globalThis.__bridge = {
    patch,
    apply,
    anchor: (x, y) => pins.anchor(x, y),
    pins: (list) => pins.set(list),
    pinning: (on) => pins.mode.turn(on),
    finish: (id, action, text) => pins.finish(id, action, text),
    status: setStatus,
    writing: () => !!document.querySelector('.bridge-composer:popover-open textarea') || Object.keys(pins.drafts).some(pins.unsaved),
    send,
    agents: (list, corner) => freeze.agents(list, corner),
    pick: (session) => freeze.pick(session),
    cursor: (pin) => root.style.setProperty('--bridge-cursor', `url("data:image/svg+xml,${encodeURIComponent(pin)}") 14 29, crosshair`),
    reset: () => freeze.reset(),
    pinsAt: (x, y) => freeze.pinsAt(x, y),
    wheel: (x, y, dx, dy) => freeze.wheel(x, y, dx, dy),
    leave: () => freeze.leave(),
    point: (cursor) => people.point(cursor),
    meet: (together, here) => people.meet(together, here),
    visit: (devices) => people.visit(devices),
    here: () => people.here.map((person) => ({ ...person, initial: initial(person.name), colour: colourOf(person.colour), index: person.colour })),
    replay: (list) => acts.replay(list),
    following: () => people.following,
    together: () => people.together,
    state,
    setData,
    drive,
    frameRefused,
    refreshMedia,
    seen: (prints) => changes.add(prints),
    looking: (on) => { changes.front = on; changes.watch(); },
    toast,
  };

  // Reports class tokens no stylesheet defines, which an agent otherwise guesses
  // at without noticing, and classes both the kit and the page define, which
  // look styled but mix two meanings. The CLI prints both on stderr.
  function auditClasses() {
    if (options.built || !options.local) return { unknown: [], both: [] };
    const kit = new Set(), page = new Set();
    const note = (text, into) => { for (const m of text.matchAll(/\.(-?[_a-zA-Z][\w-]*)/g)) into.add(m[1]); };
    note(__BRIDGE_CSS.page, kit);
    const walk = (rules) => { for (const r of rules) { if (r.selectorText) note(r.selectorText, page); if (r.cssRules) walk(r.cssRules); } };
    for (const element of document.querySelectorAll('style, link[rel~="stylesheet"]')) {
      if (ours(element)) continue;
      try { walk(element.sheet.cssRules); } catch { return { unknown: [], both: [] }; }
    }
    const unknown = new Set(), both = new Set();
    for (const el of document.querySelectorAll('[class]')) {
      if (ours(el) || el.classList.contains('token') || el.closest('[class*="bridge-"]')) continue;
      for (const c of el.classList) {
        if (c === 'token' || c.startsWith('language-') || c.startsWith('bridge-')) continue;
        if (kit.has(c) && page.has(c)) both.add(c);
        else if (!kit.has(c) && !page.has(c)) unknown.add(c);
      }
    }
    return { unknown: [...unknown], both: [...both] };
  }

  function proposals(doc) {
    const out = {};
    for (const el of doc.querySelectorAll('input[data-record], select[data-record], textarea[data-record]')) {
      const key = el.dataset.record;
      if (key in out || ours(el)) continue;
      if (el.type === 'radio') { if (el.checked) out[key] = el.value; }
      else if (el.type === 'checkbox') { if (el.checked) out[key] = true; }
      else if (el.type === 'range' || el.type === 'number') { if (el.value !== '') out[key] = valueOf(el); }
      else if (el.value) out[key] = valueOf(el);
    }
    for (const group of doc.querySelectorAll('[data-record]:not(input):not(select):not(textarea):not([data-value]):not(.color):not(.swatches)')) {
      const key = group.dataset.record;
      if (key in out || ours(group)) continue;
      const boxes = [...group.querySelectorAll('input[type=checkbox]')];
      const radio = group.querySelector('input[type=radio]:checked');
      if (radio) out[key] = radio.value;
      else if (boxes.some((i) => i.checked)) out[key] = boxes.length === 1 ? true : boxes.filter((i) => i.checked).map((i) => i.value);
    }
    return out;
  }

  function propose(values) {
    if (state.readOnly) return;
    state.proposed = values;
    markDefaults();
    post('propose', { values });
  }

  let started = false;
  async function ready() {
    if (started) return;
    started = true;
    currentScripts = scriptSignature(document);
    renderMarkdown();
    await quotes();
    highlight();
    diffs();
    await diagrams();
    enhance();
    const picture = document.querySelector('.doc-image img');
    if (picture) {
      const report = () => post('size', { width: picture.naturalWidth, height: picture.naturalHeight });
      if (picture.complete && picture.naturalWidth) report(); else picture.addEventListener('load', report, { once: true });
    }
    const proposed = proposals(document);
    const payload = await post('ready', { title: document.title, classes: auditClasses(), ...shape() });
    apply(payload);
    propose(proposed);
    changes.source = payload.source;
    changes.check(await post('changes'));
    acts.catchUp(payload.acts || []);
    reportMedia();
  }
  // A page using bridge.ready() restores itself in its callbacks; hash it after
  // that, so the keys it read are questions from the first fingerprint on.
  const readyAfterPage = () => {
    if (root.dataset.bridgeApi === '1' && root.dataset.bridgePageReady !== '1') document.addEventListener('bridge:page-ready', ready, { once: true });
    else ready();
  };
  if (options.built) setTimeout(ready, 1500);
  else if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', readyAfterPage);
  else readyAfterPage();
}
