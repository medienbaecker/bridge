(() => {
  if (window.webkit?.messageHandlers?.bridge || window !== window.top) return;
  const app = window.webkit?.messageHandlers?.phone;
  const page = decodeURIComponent(location.pathname.slice(2));
  const client = crypto.randomUUID();
  const query = `page=${encodeURIComponent(page)}&client=${client}`;
  const loaded = {};
  const load = (src) => loaded[src] ||= new Promise((resolve, reject) => {
    const script = Object.assign(document.createElement('script'), { src, className: 'bridge-remote', onload: resolve, onerror: reject });
    document.head.appendChild(script);
  });

  globalThis.__bridgeRemote = {
    async postMessage(message) {
      if (message.type === 'pele') return load(`/bridge/pele.js?v=${globalThis.__bridgePhone.version}`);
      const response = await fetch(`/message?${query}`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(message) });
      if (!response.ok) throw new Error(await response.text());
      const reply = await response.json();
      if (reply.error) throw new Error(reply.error);
      return reply.value;
    },
  };

  const AsyncFunction = (async () => {}).constructor;
  let opened = false;
  const events = new EventSource(`/events?${query}`);
  events.onopen = () => { if (opened) location.reload(); opened = true; };
  events.onmessage = (e) => {
    const { code, args } = JSON.parse(e.data);
    new AsyncFunction(...Object.keys(args), code)(...Object.values(args)).catch((error) => console.error(error));
  };

  if (app) {
    const root = document.documentElement;
    let banner = globalThis.__bridgePhone.banner;
    const report = () => app.postMessage({
      type: 'state',
      pinning: root.hasAttribute('data-bridge-pinning'),
      sent: root.dataset.bridgeStatus === 'sent',
      readOnly: root.hasAttribute('data-bridge-readonly'),
      notes: root.querySelectorAll(':scope > .bridge-pin:not([data-id^="new-"])').length,
      banner: banner || '',
    });
    globalThis.__bridgePhone.show = (text) => { banner = text; report(); };
    new MutationObserver(report).observe(root, { attributeFilter: ['data-bridge-pinning', 'data-bridge-status', 'data-bridge-readonly'], childList: true });
    report();
    return;
  }

  const icons = {
    back: '<svg viewBox="0 0 24 24"><path d="m15 18-6-6 6-6"/></svg>',
    pin: '<svg viewBox="0 0 24 24"><path d="M12 17v5"/><path d="M9 10.76a2 2 0 0 1-1.11 1.79l-1.78.9A2 2 0 0 0 5 15.24V16a1 1 0 0 0 1 1h12a1 1 0 0 0 1-1v-.76a2 2 0 0 0-1.11-1.79l-1.78-.9A2 2 0 0 1 15 10.76V7a1 1 0 0 1 1-1 2 2 0 0 0 0-4H8a2 2 0 0 0 0 4 1 1 0 0 1 1 1z"/></svg>',
    sent: '<svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/></svg>',
    send: '<svg viewBox="0 0 24 24"><path d="M14.536 21.686a.5.5 0 0 0 .937-.024l6.5-19a.496.496 0 0 0-.635-.635l-19 6.5a.5.5 0 0 0-.024.937l7.93 3.18a2 2 0 0 1 1.112 1.11z"/><path d="m21.854 2.147-10.94 10.939"/></svg>',
  };
  let notice;
  let shown = globalThis.__bridgePhone.banner;
  globalThis.__bridgePhone.show = (text) => {
    shown = text;
    if (!notice) return;
    notice.textContent = text;
    notice.hidden = !text;
  };
  const bar = () => {
    const toolbar = document.createElement('div');
    toolbar.className = 'bridge-phone-bar';
    toolbar.innerHTML = `<a class="bridge-phone-back bridge-phone-glass" href="/" aria-label="Pages">${icons.back}</a><label class="bridge-phone-haptic" aria-hidden="true"><input type="checkbox" switch tabindex="-1"></label><div class="bridge-phone-actions bridge-phone-glass"><button type="button" class="bridge-phone-note" aria-label="Pin notes" aria-pressed="false">${icons.pin}</button><button type="button" class="bridge-phone-send" aria-label="Send"><span>${icons.send}</span><span>${icons.sent}</span></button></div>`;
    const note = toolbar.querySelector('.bridge-phone-note');
    const root = document.documentElement;
    note.addEventListener('click', () => globalThis.__bridge?.pinning(!root.hasAttribute('data-bridge-pinning')));
    const send = toolbar.querySelector('.bridge-phone-send');
    const mirror = () => {
      note.setAttribute('aria-pressed', root.hasAttribute('data-bridge-pinning'));
      send.setAttribute('aria-label', root.dataset.bridgeStatus === 'sent' ? 'Sent' : 'Send');
    };
    new MutationObserver(mirror).observe(root, { attributeFilter: ['data-bridge-pinning', 'data-bridge-status'] });
    mirror();
    const haptic = toolbar.querySelector('.bridge-phone-haptic');
    const count = () => {
      const notes = root.querySelectorAll(':scope > .bridge-pin:not([data-id^="new-"])').length;
      send.dataset.count = notes || '';
    };
    new MutationObserver((records) => {
      count();
      if (!records.some((record) => [...record.addedNodes].some((node) => node.classList?.contains('bridge-pin')))) return;
      const focused = document.activeElement;
      haptic.click();
      haptic.firstElementChild.blur();
      focused?.focus({ preventScroll: true });
    }).observe(root, { childList: true });
    count();
    toolbar.querySelector('.bridge-phone-back').addEventListener('click', (event) => {
      if (!document.referrer || new URL(document.referrer).pathname !== '/' || history.length < 2) return;
      event.preventDefault();
      history.back();
    });
    send.addEventListener('click', () => document.dispatchEvent(new Event('bridge:send')));
    notice = document.createElement('div');
    notice.className = 'bridge-phone-banner';
    document.body.prepend(toolbar, notice);
    globalThis.__bridgePhone.show(shown);
  };
  const dock = () => {
    const keyboard = Math.max(0, innerHeight - visualViewport.height - visualViewport.offsetTop);
    document.documentElement.style.setProperty('--bridge-phone-keyboard', `${keyboard}px`);
    document.documentElement.toggleAttribute('data-bridge-typing', !!document.activeElement?.closest('.bridge-composer'));
    const sheet = document.querySelector('.bridge-composer:popover-open');
    const pin = document.querySelector('.bridge-pin[data-open]');
    if (!sheet || !pin) return;
    const spot = pin.getBoundingClientRect();
    const covered = spot.bottom + 16 - sheet.getBoundingClientRect().top;
    const hidden = parseFloat(getComputedStyle(document.documentElement).paddingTop) + 16 - spot.top;
    if (covered > 0) scrollBy(0, covered);
    else if (hidden > 0) scrollBy(0, -Math.min(hidden, -covered));
  };
  visualViewport.addEventListener('resize', dock);
  visualViewport.addEventListener('scroll', dock);
  document.addEventListener('toggle', () => requestAnimationFrame(dock), true);
  document.addEventListener('touchstart', () => {}, { passive: true });
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', bar); else bar();
  navigator.serviceWorker?.register('/sw.js');
})();
