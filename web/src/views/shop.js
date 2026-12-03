// Shopping a store's list from the website (2026-11-30, Todd: "add ability to buy from Kroger API and the search stuff
// to the web"), as the phone does it:
//  - Kroger: "Send to Kroger cart" opens a review: connect the person's own Kroger account, pick their store by ZIP,
//    best-guess products with prices and aisles, take out or swap any, send. Kroger's API refuses browsers, so every
//    Kroger call goes through the krogerToken function, for the signed-in person's own account only.
//  - Meijer / Walmart / Azure Standard: step-through shopping. Each item opens the retailer's ordinary public search page
//    in a new tab; the person adds it to their cart there and comes back for "Added, next" or "Skip". Plain links only:
//    nothing reads or drives the retailer's page, and their sign-in happens on the retailer's site. Azure Standard's
//    first step says to sign in first, with a link to Azure's sign-in page (the phone checks; a browser tab can't).
import { h, clear, toast, dialog } from '../dom.js';
import { call } from '../firebase.js';
import { uid, state } from '../store.js';
import { AzureSignIn, KrogerMatch, SITES, StepShop, azureSignInUrl, krogerAuthorizeUrl, krogerRedirect, krogerTerm, newWebState, productFromJson, productLine, searchQuery, searchUrl,
  searchLinkFor, partnerNote, setShopLinkContext, itemTouchesAlcohol } from '../shopping.js';
import { partnerLinksOn } from '../partner_links.js';

// Todd (2026-12-03): every store link here goes through the partner-link wrapper with the "Shopping partner links"
// switch (Account > Advanced features; the account's choice, as the app's) and Walmart's alcohol rule, which reads the
// person's recipes and the family's shared ones.
const recipesForRule = () => [...(state.recipes?.values?.() ?? []), ...(state.familyRecipes?.values?.() ?? [])];
setShopLinkContext(() => ({ enabled: partnerLinksOn(), alcohol: (item) => itemTouchesAlcohol(item, recipesForRule()) }));

// ---------- Kroger ----------

let status = null; // the server's answer for the signed-in person in statusUid; null until asked
let statusUid = null;
let asking = null;

async function kroger(action, data = {}) {
  const r = await call('krogerToken', { ...data, action });
  return r && typeof r === 'object' ? r : {};
}

/** Whether Kroger is on for this account (asked once per page load, again after a sign-in change). */
export function krogerStatus(onChange) {
  const who = uid();
  if (who !== statusUid) { status = null; statusUid = who; }
  if (status || !who) return status;
  if (!asking) {
    asking = kroger('status').then((s) => { if (uid() === who) { status = s; onChange?.(); } })
      .catch(() => { if (uid() === who) status = { enabled: false }; })
      .finally(() => { asking = null; });
  }
  return null;
}

/** Opens Kroger's sign-in in a new window and waits for the callback page (same origin) to hand the code back. */
function connectKroger() {
  const state = newWebState();
  // The return page on this tab's own address (the exchange must send Kroger the same redirect_uri).
  const redirectUri = krogerRedirect();
  // Opened straight from the click, so pop-up blockers allow it.
  const win = window.open(krogerAuthorizeUrl(status.clientId, state, redirectUri), 'coquina-kroger', 'popup,width=520,height=760');
  if (!win) return Promise.reject(new Error('Your browser blocked the Kroger window. Allow pop-ups for this site and try again.'));
  return new Promise((resolve, reject) => {
    const ch = new BroadcastChannel('coquina-kroger');
    const done = (fn, v) => { clearTimeout(timer); ch.close(); fn(v); };
    const timer = setTimeout(() => done(reject, new Error("Kroger didn't answer. Try Connect Kroger again.")), 10 * 60 * 1000);
    ch.onmessage = async (e) => {
      const m = e.data || {};
      if (m.kroger !== 'callback' || m.state !== state) return;
      if (!m.code) { done(reject, new Error("Kroger didn't connect. Try again.")); return; }
      try {
        const r = await kroger('exchange', { code: m.code, redirectUri });
        if (!r.ok) throw new Error(r.message || "Kroger didn't connect. Try again.");
        status = { ...status, connected: true };
        done(resolve);
      } catch (err) {
        done(reject, err);
      }
    };
  });
}

/** The review: one row per item with its best guess; returns the items sent (to check off), or null. */
export async function krogerCart(items) {
  if (!status?.enabled) { toast("Kroger isn't available for this account."); return null; }
  return dialog('Kroger cart', (close) => {
    const lines = items.map((item) => ({ item, product: null, searching: true, removed: false }));
    let problem = null;
    let busy = false;
    const body = h('div.kroger');

    const guess = async (l) => {
      const term = krogerTerm(l.item);
      l.failed = null;
      try {
        const r = await kroger('search', { term, locationId: status.store?.locationId || '' });
        // A refusal is not "no good match": say what Kroger said (2026-11-30, every row read "No good match").
        if (r.ok === false) throw new Error(r.message || "Couldn't reach Kroger.");
        l.product = KrogerMatch.best(term, (r.data || []).map(productFromJson).filter(Boolean));
      } catch (e) {
        l.product = null;
        l.failed = e?.message || "Couldn't reach Kroger.";
      }
      l.searching = false;
      draw();
    };
    const guessAll = () => { for (const l of lines) if (!l.removed) { l.searching = true; guess(l); } draw(); };

    const send = async () => {
      const go = lines.filter((l) => !l.removed && l.product);
      if (!go.length || busy) return;
      busy = true; problem = null; draw();
      try {
        const r = await kroger('addToCart', { items: go.map((l) => ({ upc: l.product.upc, quantity: 1 })) });
        if (!r.ok) {
          if (r.needsSignIn) status = { ...status, connected: false };
          throw new Error(r.message || "Kroger didn't take the cart.");
        }
        toast(`Sent ${go.length} item${go.length === 1 ? '' : 's'} to your Kroger cart`);
        close(go.map((l) => l.item));
      } catch (e) {
        problem = e.message || "Couldn't reach Kroger. Try again in a minute.";
      } finally {
        busy = false; draw();
      }
    };

    const connect = async () => {
      if (busy) return;
      busy = true; problem = null; draw();
      try {
        const p = connectKroger();
        draw('Waiting for Kroger… finish signing in in the Kroger window.');
        await p;
        toast('Kroger connected');
      } catch (e) {
        problem = e.message;
      } finally {
        busy = false; draw();
      }
    };

    const pickStore = async () => {
      const s = await storeDialog();
      if (!s) return;
      try {
        const r = await kroger('setStore', s);
        if (!r.ok) throw new Error();
        status = { ...status, store: s };
        guessAll();
      } catch {
        problem = "Couldn't save the store. Try again."; draw();
      }
    };

    const swap = async (l) => {
      const p = await searchDialog(krogerTerm(l.item));
      if (p) { l.product = p; l.removed = false; draw(); }
    };

    function draw(waiting) {
      const ready = lines.filter((l) => !l.removed && l.product).length;
      const s = status.store;
      clear(body,
        h('p.muted.small', "Best guesses for your list. Take out what you don't want, or pick something else. Nothing is sent until you press Send."),
        h('div.row.between.kroger-store',
          h('span', s ? [s.name, s.address].filter(Boolean).join(' · ') : 'Pick your Kroger for prices and aisles'),
          h('button.btn.ghost.small', { onclick: pickStore }, s ? 'Change store' : 'Pick store')),
        !status.connected ? h('button.btn.ghost', { onclick: connect, disabled: busy || null }, busy && waiting ? waiting : 'Connect Kroger') : null,
        problem ? h('p.note.warn', { role: 'alert' }, problem) : null,
        h('ul.glist.kroger-lines', lines.map((l) => h('li.gitem.kroger-line', { class: l.removed ? 'done' : '' },
          h('button.link.kroger-pick', { onclick: () => swap(l), disabled: l.searching || null, title: 'Pick something else' },
            h('span.gname', l.item.name),
            h('span.gfrom', l.searching ? 'Looking at Kroger…' : l.product ? productLine(l.product) : l.failed ? `${l.failed} Click to try a search.` : 'No good match. Click to search.')),
          h('button.icon.small', {
            'aria-label': l.removed ? `Put ${l.item.name} back` : `Take ${l.item.name} out`,
            onclick: () => { l.removed = !l.removed; draw(); },
          }, l.removed ? '↺' : '×')))),
        h('div.row.end',
          h('button.btn.ghost', { onclick: () => close(null) }, 'Cancel'),
          h('button.btn', { onclick: send, disabled: (!ready || busy || !status.connected) || null },
            busy && !waiting ? 'Sending…' : `Send ${ready} to Kroger cart`)));
    }

    draw();
    for (const l of lines) guess(l);
    return body;
  }, { wide: true });
}

function storeDialog() {
  return dialog('Pick your Kroger', (close) => {
    const zip = h('input', { inputmode: 'numeric', maxlength: 5, placeholder: 'ZIP code', 'aria-label': 'ZIP code', autofocus: true });
    const list = h('div.pick-list', h('p.muted.small', 'Type a ZIP code to find Kroger stores near it.'));
    const find = async (e) => {
      e.preventDefault();
      const z = zip.value.trim();
      if (!/^\d{5}$/.test(z)) { clear(list, h('p.muted.small', 'Type a 5-digit ZIP code.')); return; }
      clear(list, h('p.muted.small', 'Looking…'));
      try {
        const r = await kroger('locations', { zip: z });
        const found = r.data || [];
        clear(list, found.length ? found.map((s) => h('button.pick', { onclick: () => close(s) },
          h('b', s.name), s.address ? h('div.muted.small', s.address) : null))
          : h('p.muted.small', 'No Kroger stores found for that ZIP code.'));
      } catch {
        clear(list, h('p.muted.small', "Couldn't reach Kroger. Try again in a minute."));
      }
    };
    return h('form.form', { onsubmit: find }, h('div.row', zip, h('button.btn', { type: 'submit' }, 'Find')), list);
  });
}

function searchDialog(start) {
  return dialog('Search Kroger', (close) => {
    const q = h('input', { value: start, 'aria-label': 'Search Kroger', maxlength: 100 });
    const list = h('div.pick-list');
    const run = async (e) => {
      e?.preventDefault();
      clear(list, h('p.muted.small', 'Looking…'));
      try {
        const r = await kroger('search', { term: q.value.trim(), locationId: status.store?.locationId || '', limit: 20 });
        const found = (r.data || []).map(productFromJson).filter(Boolean);
        clear(list, found.length ? found.map((p) => h('button.pick', { onclick: () => close(p) },
          h('b', p.description), h('div.muted.small', [p.brand, p.size, p.price != null ? `$${p.price.toFixed(2)}` : null, p.aisle,
            p.inStock ? null : 'out of stock'].filter(Boolean).join(' · ')))) : h('p.muted.small', 'Nothing found.'));
      } catch {
        clear(list, h('p.muted.small', "Couldn't reach Kroger. Try again in a minute."));
      }
    };
    setTimeout(run, 0);
    return h('form.form', { onsubmit: run }, h('div.row', q, h('button.btn', { type: 'submit' }, 'Search')), list);
  });
}

// ---------- Meijer / Walmart / Azure Standard: step-through ----------

function openSearch(chain, item) {
  window.open(searchUrl(chain, item), '_blank', 'noopener,noreferrer');
}

/** Walks the list on meijer.com / walmart.com / azurestandard.com; returns the items the person said they added (to check off), or null. */
export function stepShop(chain, items) {
  const site = SITES[chain];
  const stops = [...items];
  const trail = stops.map((item) => ({ item })); // the phone's StepShop stops (it reads each stop's item id)
  return dialog(`Shop on ${site.site}`, (close) => {
    let trip = StepShop.start();
    let started = false;
    const body = h('div.stepshop');
    const draw = () => {
      const stop = stops[trip.index];
      const added = stops.filter((g) => trip.added.has(g.id));
      if (trip.done) {
        clear(body,
          h('p', h('b', `${added.length} of ${stops.length} added on ${site.site}`)),
          h('p.muted.small', `Finish checking out on ${site.site}. Coquina can't see your ${site.name} cart, so "added" is what you told it.`),
          h('div.row.end',
            h('button.btn.ghost', { onclick: () => { trip = StepShop.back(trip); draw(); } }, 'Back'),
            added.length ? h('button.btn.ghost', { onclick: () => close(null) }, 'Done') : null,
            h('button.btn', { onclick: () => close(added.length ? added : null) },
              added.length ? `Check off ${added.length} on my list` : 'Done')));
        return;
      }
      const link = searchLinkFor(chain, stop);
      const note = partnerNote([link]); // "Partner link", only for a link that carries a partner tag (none today)
      clear(body,
        // Azure Standard: sign in first, so the items go into their cart (Todd 2026-12-02). Before the first item only.
        chain === 'azure' && !started && trip.index === 0
          ? h('p.note.warn.stepshop-signin', AzureSignIn.text.webReminder, ' ',
            h('a', { href: azureSignInUrl(stops[0]), target: '_blank', rel: 'noopener noreferrer' }, AzureSignIn.text.webLink))
          : null,
        h('p.muted.small', `Item ${trip.index + 1} of ${stops.length}`),
        h('h3.stepshop-item', stop.name),
        h('p.muted.small', started
          ? `Add it to your cart in the ${site.name} tab, then come back here.`
          : `Each item opens ${site.site}'s own search in a new tab. Add it to your cart there, then come back for the next one.`),
        h('div.row',
          h('a.btn.ghost', { href: link.url, target: '_blank', rel: link.tagged ? 'sponsored noopener noreferrer' : 'noopener noreferrer', onclick: () => { started = true; setTimeout(draw, 0); } },
            started ? `Open again on ${site.site}` : `Start on ${site.site}`),
          note ? h('span.muted.small.partner-note', note) : null),
        h('div.row.end',
          trip.index > 0 ? h('button.btn.ghost', { onclick: () => { trip = StepShop.back(trip); draw(); } }, 'Back') : null,
          h('button.btn.ghost', {
            onclick: () => { trip = StepShop.skip(trip, trail); if (!trip.done && started) openSearch(chain, stops[trip.index]); draw(); },
          }, 'Skip'),
          h('button.btn', {
            onclick: () => { trip = StepShop.added(trip, trail); if (!trip.done && started) openSearch(chain, stops[trip.index]); draw(); },
          }, 'Added, next')));
    };
    draw();
    return body;
  });
}

/** A small "Search at Walmart" link for one item on a chain store's list. */
export function searchLink(chain, item) {
  const site = SITES[chain];
  const link = site ? searchLinkFor(chain, item) : null;
  if (!link) return null;
  const note = partnerNote([link]);
  const a = h('a.icon.small.searchat', {
    href: link.url, target: '_blank', rel: link.tagged ? 'sponsored noopener noreferrer' : 'noopener noreferrer',
    title: `Search at ${site.name}${note ? ` (${note})` : ''}`, 'aria-label': `Search for ${item.name} at ${site.name}${note ? `, ${note}` : ''}`,
  }, '⌕');
  return note ? h('span.searchat-wrap', a, h('span.muted.small.partner-note', note)) : a;
}

