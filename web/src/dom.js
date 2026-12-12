// Tiny DOM helpers. Recipe text is the person's own (or imported from any site), so it only ever goes in as text,
// never as HTML.

/** h('div.card#id', {onclick, attr...}, ...children). Strings become text nodes; null/false children are skipped. */
export function h(sel, attrs, ...children) {
  if (attrs == null || typeof attrs !== 'object' || attrs instanceof Node || Array.isArray(attrs)) {
    children.unshift(attrs);
    attrs = {};
  }
  const m = /^([a-z0-9]+)?((?:[.#][\w-]+)*)$/i.exec(sel);
  const el = document.createElement(m?.[1] || 'div');
  for (const part of (m?.[2] || '').match(/[.#][\w-]+/g) || []) {
    if (part[0] === '.') el.classList.add(part.slice(1));
    else el.id = part.slice(1);
  }
  for (const [k, v] of Object.entries(attrs)) {
    if (v == null || v === false) continue;
    if (k.startsWith('on') && typeof v === 'function') el.addEventListener(k.slice(2).toLowerCase(), v);
    else if (k === 'class') el.className += ' ' + v;
    else if (k === 'style' && typeof v === 'object') {
      // Custom properties (--x) only take effect through setProperty.
      for (const [p, val] of Object.entries(v)) {
        if (p.startsWith('--')) el.style.setProperty(p, val);
        else el.style[p] = val;
      }
    }
    else if (k === 'value') el.value = v;
    else if (k === 'checked') el.checked = !!v;
    else if (k === 'dataset') Object.assign(el.dataset, v);
    else el.setAttribute(k, v === true ? '' : String(v));
  }
  append(el, children);
  return el;
}

function append(el, children) {
  for (const c of children.flat(Infinity)) {
    if (c == null || c === false) continue;
    el.append(c instanceof Node ? c : document.createTextNode(String(c)));
  }
}

/** el.append that flattens arrays and skips null/false (Element.append would print them). */
export function add(el, ...children) {
  append(el, children);
  return el;
}

export function clear(el, ...children) {
  el.replaceChildren();
  append(el, children);
  return el;
}

/** A small message at the bottom of the screen: 4 s, or 8 s with an action (the app's Undo line, bug hunt 2026-12-03),
 *  the countdown standing still while the pointer is on it or a finger is down on it. A new Undo replaces an Undo still
 *  showing (never two at once, as on the phone). */
export function toast(text, { action, onAction, ms = action ? 8000 : 4000 } = {}) {
  const host = document.getElementById('toasts');
  // Just refused by the server's "sync needs a pack" rule: one plain message instead of a connection error.
  if (Date.now() - (globalThis.__coquinaRefusedAt || 0) < 3000 && /^(Couldn't|Someone may)/.test(text)) {
    if (Date.now() - (globalThis.__coquinaRefusedToast || 0) < 5000) return;
    globalThis.__coquinaRefusedToast = Date.now();
    text = 'Not saved: saving changes needs a Coquina feature pack.';
    action = null;
  }
  const t = h('div.toast', { role: 'status' }, h('span', text),
    action && h('button.link', { onclick: () => { onAction?.(); t.remove(); } }, action));
  if (action === 'Undo') for (const old of host.querySelectorAll('.toast[data-undo]')) old.remove();
  if (action === 'Undo') t.dataset.undo = '1';
  host.append(t);
  // The countdown: held while a mouse is over the toast or a finger / button is down on it.
  let left = ms;
  let since = Date.now();
  let timer = setTimeout(() => t.remove(), left);
  let over = false;
  let down = false;
  const update = () => {
    if (over || down) {
      if (since === null) return;
      clearTimeout(timer);
      left = Math.max(0, left - (Date.now() - since));
      since = null;
    } else if (since === null) {
      left = Math.max(left, 1000);
      since = Date.now();
      timer = setTimeout(() => t.remove(), left);
    }
  };
  t.addEventListener('pointerenter', (e) => { if (e.pointerType === 'mouse') { over = true; update(); } });
  t.addEventListener('pointerleave', (e) => { if (e.pointerType === 'mouse') { over = false; update(); } });
  t.addEventListener('pointerdown', () => { down = true; update(); });
  for (const end of ['pointerup', 'pointercancel']) t.addEventListener(end, () => { down = false; update(); });
}

const dialogClosed = [];
/** Runs [fn] each time a dialog() has closed and left the page (app.js redraws what it held back meanwhile). */
export function onDialogClosed(fn) {
  dialogClosed.push(fn);
}

/** A modal dialog; resolves with what [build] passes to close(), or null when dismissed. */
export function dialog(title, build, { wide = false } = {}) {
  return new Promise((resolve) => {
    const d = h('dialog.sheet', { class: wide ? 'wide' : '' });
    // The browser's own "close" event is no use for this: it fires after the dialog has left the page, so nothing
    // listening on the page ever hears it.
    const close = (v = null) => { d.close(); d.remove(); resolve(v); for (const fn of dialogClosed) fn(); };
    d.addEventListener('cancel', (e) => { e.preventDefault(); close(null); });
    d.addEventListener('click', (e) => { if (e.target === d) close(null); });
    d.append(h('div.sheet-body',
      h('div.sheet-head', h('h2', title), h('button.icon', { 'aria-label': 'Close', onclick: () => close(null) }, '×')),
      build(close)));
    document.body.append(d);
    d.showModal();
  });
}

export function confirmDialog(title, text, okLabel = 'OK', danger = false) {
  return dialog(title, (close) => h('div',
    h('p', text),
    h('div.row.end',
      h('button.btn.ghost', { onclick: () => close(false) }, 'Cancel'),
      h(danger ? 'button.btn.danger' : 'button.btn', { onclick: () => close(true) }, okLabel))));
}

export function letterTile(title) {
  return h('div.tile', { 'aria-hidden': 'true' }, tileLetter(title));
}

/** The tile's letter: the title's first letter or digit, upper case ("[test] Toast" -> "T"; bug hunt p4, 2026-12-03:
 *  it showed "["). The app's core tileLetter (misc/words.ts); the same here until coquina-core.ref reaches it. */
export function tileLetter(title) {
  const t = String(title || '').trim();
  const m = /[\p{L}\p{N}]/u.exec(t);
  if (m) return m[0].toLocaleUpperCase();
  return Array.from(t)[0] || '?';
}
