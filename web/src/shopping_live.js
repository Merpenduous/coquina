// Shopping mode on the website's List: the live half (the rules are shopping_mode.js, the phone's). While it is on:
// - the List shows the "Shopping · End" bar and bigger rows (views/grocery.js reads shoppingOn());
// - the screen stays on while the List is in sight, where the browser has a Screen Wake Lock;
// - a line another family member adds pops up over the List, "Sarah added eggs" with its store, stacked while open,
//   with a short buzz where the browser can (navigator.vibrate). It reads the list the page already listens to
//   (state.grocery, live from Firestore): nothing more is read from the server.
// It ends from the bar, after 2 hours, or once the List has been out of sight for 30 minutes (another page, or the tab
// hidden). No push here: a browser has no push token in Coquina (the phone's locked-screen push is the app's).
import { state, onStateChange, uid } from './store.js';
import { ownListAdds } from './firebase.js';
import { h, toast } from './dom.js';
import { AddPopup, AddWatch, firstName, Shopping, SHOPPING_SETTLE_MS, ShoppingWords } from './shopping_mode.js';

let shopping = null;
let popupAdds = null;
const watch = new AddWatch();
let lastSpace;
let spaceChangedAt = null;
let timer = null;
let wakeLock = null;
let dialogEl = null;

/** Material's shopping_cart and store glyphs (the app's icons), drawn inline. */
export const ICON = {
  cart: 'M7 18c-1.1 0-1.99.9-1.99 2S5.9 22 7 22s2-.9 2-2-.9-2-2-2zM1 2v2h2l3.6 7.59-1.35 2.45c-.16.28-.25.61-.25.96 0 1.1.9 2 2 2h12v-2H7.42c-.14 0-.25-.11-.25-.25l.03-.12.9-1.63h7.45c.75 0 1.41-.41 1.75-1.03l3.58-6.49A1.003 1.003 0 0020 4H5.21l-.94-2H1zm16 16c-1.1 0-1.99.9-1.99 2s.89 2 1.99 2 2-.9 2-2-.9-2-2-2z',
  store: 'M20 4H4v2h16V4zm1 10v-2l-1-5H4l-1 5v2h1v6h10v-6h4v6h2v-6h1zm-9 4H6v-4h6v4z',
};

export function icon(path, size) {
  const s = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  s.setAttribute('viewBox', '0 0 24 24');
  s.setAttribute('width', String(size));
  s.setAttribute('height', String(size));
  s.setAttribute('aria-hidden', 'true');
  s.setAttribute('focusable', 'false');
  const p = document.createElementNS('http://www.w3.org/2000/svg', 'path');
  p.setAttribute('d', path);
  p.setAttribute('fill', 'currentColor');
  s.append(p);
  return s;
}

const onList = () => /^#\/grocery(\/|\?|$)/.test(location.hash);
const inSight = () => onList() && document.visibilityState !== 'hidden';
const redraw = () => dispatchEvent(new HashChangeEvent('hashchange'));

export const shoppingOn = () => shopping !== null;
/** The List shows the family's list (others' adds pop up), not the person's own. */
export const shoppingShared = () => String(state.space || '').startsWith('families/');

export function startShopping() {
  shopping = Shopping.start(Date.now());
  watch.reset(0);
  popupAdds = null;
  look();
  sync();
  redraw();
}

export function endShopping(why = null) {
  if (shopping === null) return;
  shopping = null;
  popupAdds = null;
  closePopup();
  sync();
  redraw();
  if (why) toast(Shopping.endedText(why));
}

/** The family member's display name by uid (families/{fid}.members). */
const nameOf = (id) => state.family?.members?.[id]?.name ?? null;

/** "Added by Sarah" / "Added by you" under a line of the family's list (Todd, feedback 2026-12-06: "In family, put who
 * added it to the list"); null on your own list, without addedBy, or for someone no longer in the family. The app's
 * core addedByLine, until coquina-core.ref reaches it. */
export function addedByText(d) {
  const by = d?.addedBy;
  if (!shoppingShared() || typeof by !== 'string' || by === '') return null;
  if (by === uid()) return 'Added by you';
  const n = firstName(nameOf(by));
  return n === null ? null : `Added by ${n}`;
}

/** What the watch reads of a list document. */
const lineOf = (d) => ({
  id: String(d.id), name: String(d.name ?? ''), checked: d.checked === true,
  store: typeof d.store === 'string' ? d.store : null, addedBy: typeof d.addedBy === 'string' ? d.addedBy : null,
});

/** Looks at the list: new adds go into the popup. */
function look() {
  if (state.space !== lastSpace) {
    if (lastSpace !== undefined) spaceChangedAt = Date.now();
    lastSpace = state.space;
    watch.reset();
  }
  if (shopping === null || !state.loaded.grocery) return;
  const now = Date.now();
  if (spaceChangedAt !== null && now - spaceChangedAt < SHOPPING_SETTLE_MS) {
    watch.reset(spaceChangedAt + SHOPPING_SETTLE_MS);
    spaceChangedAt = null;
  }
  const found = watch.see([...state.grocery.values()].map(lineOf), { me: uid() ?? null, shared: shoppingShared(), shopping: true, mine: ownListAdds }, now);
  if (!found.length) return;
  popupAdds = AddPopup.stack(popupAdds, found);
  if (inSight()) buzz();
  // The bar's cart wiggles as the recipe page's Cook invite does (style.css cook-wobble).
  const cart = document.querySelector('.shopping-bar > svg');
  if (cart) { cart.classList.remove('wobble'); void cart.getBoundingClientRect(); cart.classList.add('wobble'); }
  showPopup();
}

function buzz() {
  try { navigator.vibrate?.([220, 120, 220]); } catch { /* none */ }
}

/** The huge popup over the List (an in-page dialog, updated in place as more adds come). */
function showPopup() {
  if (popupAdds === null || !popupAdds.length || !inSight()) return;
  const { line, store } = AddPopup.parts(popupAdds, nameOf);
  const said = AddPopup.text(popupAdds, nameOf);
  const body = h('div.shop-pop-body', { role: 'alert', 'aria-label': said },
    h('div.shop-pop-badge', icon(ICON.cart, 48)),
    h('p.shop-pop-line', line),
    store ? h('p.shop-pop-store', icon(ICON.store, 22), h('span', store)) : null,
    h('button.btn.shop-pop-ok', { type: 'button', onclick: () => { popupAdds = null; closePopup(); redraw(); } }, ShoppingWords.gotIt));
  if (dialogEl === null) {
    dialogEl = h('dialog.sheet.shop-pop', { 'aria-label': said });
    dialogEl.addEventListener('cancel', (e) => { e.preventDefault(); popupAdds = null; closePopup(); redraw(); });
    document.body.append(dialogEl);
  }
  dialogEl.setAttribute('aria-label', said);
  dialogEl.replaceChildren(body);
  if (!dialogEl.open) dialogEl.showModal();
  dialogEl.querySelector('.shop-pop-ok')?.focus();
}

function closePopup() {
  if (dialogEl === null) return;
  if (dialogEl.open) dialogEl.close();
  dialogEl.remove();
  dialogEl = null;
}

/** In sight or not: the away clock, the auto-end, the wake lock, and a popup that waited. */
function sync() {
  clearTimeout(timer);
  timer = null;
  if (shopping === null) { releaseWake(); return; }
  const now = Date.now();
  const why = Shopping.endsWhy(shopping, now);
  if (why) { endShopping(why); return; }
  shopping = inSight() ? Shopping.back(shopping) : Shopping.away(shopping, now);
  timer = setTimeout(sync, Math.min((Shopping.msLeft(shopping, now) ?? 0) + 50, 0x7fffffff));
  if (inSight()) {
    holdWake();
    if (popupAdds && !(dialogEl?.open)) { buzz(); showPopup(); }
  } else {
    releaseWake();
    if (dialogEl?.open) closePopup(); // shown again when the List is back
  }
}

async function holdWake() {
  if (wakeLock !== null || !navigator.wakeLock?.request) return;
  try {
    wakeLock = await navigator.wakeLock.request('screen');
    wakeLock.addEventListener?.('release', () => { wakeLock = null; });
  } catch { wakeLock = null; }
}

function releaseWake() {
  const w = wakeLock;
  wakeLock = null;
  w?.release?.().catch?.(() => {});
}

let started = false;
/** Once, from app.js. */
export function startShoppingLive() {
  if (started) return;
  started = true;
  onStateChange(() => { look(); if (!state.user) endShopping(); });
  addEventListener('hashchange', sync);
  document.addEventListener('visibilitychange', sync);
}
