(() => {
  if (window.webkit?.messageHandlers?.bridge || window !== window.top) return;
  const app = window.webkit?.messageHandlers?.phone || window.webkit?.messageHandlers?.toolbar;
  const page = decodeURIComponent(location.pathname.slice(2));
  const client = crypto.randomUUID();
  const device = localStorage.bridgeDevice ||= crypto.randomUUID();
  const query = `page=${encodeURIComponent(page)}&client=${client}`;
  const loaded = {};
  const load = (src) => loaded[src] ||= new Promise((resolve, reject) => {
    const script = Object.assign(document.createElement('script'), { src, className: 'bridge-remote', onload: resolve, onerror: reject });
    document.head.appendChild(script);
  });

  const deliver = async (body) => {
    const response = await fetch(`/message?${query}`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body });
    if (!response.ok) throw new Error(await response.text());
    const reply = await response.json();
    if (reply.error) throw new Error(reply.error);
    return reply.value;
  };

  let previous = Promise.resolve();
  globalThis.__bridgeRemote = {
    async postMessage(message) {
      if (message.type === 'pele') return load(`/bridge/pele.js?v=${globalThis.__bridgePhone.version}`);
      const body = JSON.stringify(message);
      if (message.type === 'cursor') return deliver(body);
      const delivery = previous.then(() => deliver(body));
      previous = delivery.catch(() => {});
      return delivery;
    },
  };

  const AsyncFunction = (async () => {}).constructor;
  let opened = false;
  const events = new EventSource(`/events?${query}&device=${device}`);
  const seen = () => deliver(JSON.stringify({ type: 'visible', visible: !document.hidden }));
  events.onopen = () => { if (opened) location.reload(); opened = true; seen(); };
  document.addEventListener('visibilitychange', seen);
  events.onmessage = (e) => {
    const { code, args } = JSON.parse(e.data);
    new AsyncFunction(...Object.keys(args), code)(...Object.values(args)).catch((error) => console.error(error));
  };

  if (!app) return;
  const root = document.documentElement;
  let banner = globalThis.__bridgePhone.banner;
  const report = () => app.postMessage({
    type: 'state',
    pinning: root.hasAttribute('data-bridge-pinning'),
    sent: root.dataset.bridgeStatus === 'sent',
    readOnly: root.hasAttribute('data-bridge-readonly'),
    notes: root.querySelectorAll(':scope > .bridge-pin:not([data-id^="new-"])').length,
    banner: banner || '',
    here: globalThis.__bridge?.here() || [],
  });
  globalThis.__bridgePhone.show = (text) => { banner = text; report(); };
  new MutationObserver(report).observe(root, { attributeFilter: ['data-bridge-pinning', 'data-bridge-status', 'data-bridge-readonly'], childList: true });
  root.addEventListener('bridge:here', report);
  report();
})();
