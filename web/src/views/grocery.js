// Grocery list: All (the master list: items with no store) plus each store the phone pushed items to. An item with a
// store shows only under that store (app 1.0.8). Ticking an item marks it bought (`checked: true`), as on the phone.
// Todd (2026-12-01, "is there a reason stores aren't setup-able in web?"): the stores are the account's (users/{uid}/
// settings/stores, shared with the app; src/stores_sync.js), set up here under Stores, plus any store an item names.
// What the list does is the app's own (src/grocery_core.js over coquina-app packages/core): adding typed lines and a
// plan's meals (merged as the phone merges), At home, bought = full in the pantry, each store's learned path.
import { h, add, clear, toast, confirmDialog, dialog } from '../dom.js';
import { state, uid, space, hiddenFeatures } from '../store.js';
import { entryRecipe } from './plan.js';
import { pushFields, deleteDoc, saveStores, syncClock } from '../firebase.js';
import { AISLES, AISLE_LABEL, AISLE_ORDER, amountText, listOf, newId, todayEpochDay } from '../model.js';
import { placePills, placeNote } from './box_pills.js';
import {
  addItems, addRecipes, aroundDays, atHomeLeftovers, checkedOffIn, groceryDetailLine, itemFromTyped, lastStoreOf, localBook, localBookJson,
  movedInStore, nameSuggestions, orderedIn, planFactor, pushedTo, restockFor, settled, shareText, splitAtHome, typedName,
} from '../grocery_core.js';
import { chainOf, SITES, storeChoices, SUGGESTED_STORES } from '../shopping.js';
import {
  storeNames, storeEntry, storeKey, addStore, renameStore, removeStore, restoreStore, moveStore, sortStore, STORE_SORTS,
} from '../stores_sync.js';
import { krogerStatus, krogerCart, stepShop, searchLink } from './shop.js';
import { makeSelection, selectable, dropTarget, moveMenu, moveItems, selectionHint } from '../multiselect.js';
import { countLine, sortSelect } from './list_controls.js';
import { PastedLines, pastedLinesOf } from '../pasted_lines.js';
import { boughtPantryWrite, listPantryDocs } from '../list_pantry.js';
import { StoreChoiceWords, storeChoices as storeChoiceList } from '@coquina/core-src/misc/listControls';
import { shoppingOn, startShopping, endShopping, icon, ICON, addedByText } from '../shopping_live.js';
import { ShoppingWords } from '../shopping_mode.js';

const ui = { list: '', sel: new Set(), showAtHome: false, stores: false, adding: '' };

// Todd (2026-12-02): "shorten grocery list header to 'List' and then add the same pill button for group as the others
// ... Then remove the pills from the white space and replace them with the stores". The store pills' words are the
// app's core (StoreChoiceWords); until coquina-core.ref reaches the core that added them (coquina-app #203), the same
// words here.
const W = {
  addPill: '+ Store',
  pillHint: 'Hold to rename, move or delete',
  emptyStore: (store) => `Nothing for ${store} yet. Add items here, or pick another store.`,
  allBought: (store) => `All done at ${store}. Everything here is bought.`,
  tooMany: (max) => `You have ${max} stores, the most a list keeps. Delete one to add another.`,
  notAll: '"All" is the whole list. Give the store another name.',
  // Bug hunt p4 (2026-12-03; core allListNote, coquina-app): until coquina-core.ref reaches that core, the same words.
  allAtHome: 'Nothing left to buy. Everything left is something you have at home.',
  allChecked: 'Nothing left to buy. Everything on the list is bought.',
  ...StoreChoiceWords,
  // Read out as "New store", no stray period (bug hunt p4; the core's word from the same change).
  newStore: 'New store',
};

/** What All says with no rows of its own when the list isn't empty: everything left is in a store, at home, or bought
 *  (the app's core allListNote; bug hunt p4: the phone said "Everything is in a store" when it was all at home). */
function allListNote(n) {
  if (n.onAll > 0) return null;
  if (n.toBuy > 0) return W.allInStores;
  if (n.skipped > 0) return W.allAtHome;
  if (n.checked > 0) return W.allChecked;
  return null;
}
const MAX_STORES = 20;
// Ctrl/Shift-click rows to pick several, then drag them onto an aisle or a store, or use the bar's menus (Todd,
// 2026-12-01; multiselect.js). The row checkboxes pick too, as before.
const sel = makeSelection('grocery', ui.sel, () => dispatchEvent(new HashChangeEvent('hashchange')));

// "At home" is checked against the pantry of the list's own place (bug hunt p4; list_pantry.js).
const pantryList = () => [...listPantryDocs(state).values()];

export function storesOf(items) {
  return [...new Set(items.map(listOf).filter(Boolean))].sort((a, b) => a.localeCompare(b));
}

const accountStores = () => state.stores || new Map();
/** Is g on list v ('' = All)? Store names match as the phone's do: case and spaces ignored. */
const onList = (g, v) => (v ? storeKey(listOf(g)) === storeKey(v) : !listOf(g));

/** Writes a change from stores_sync.js; the page updates from Firestore's local copy at once. */
function saveStoreChange(changes) {
  if (!changes || !uid()) return false;
  saveStores(uid(), changes).catch(() => toast("Couldn't save your stores. Check your connection."));
  return true;
}

/** Moving items to a store the account doesn't have yet (one of the suggested ones) sets it up, as on the phone. */
function ensureStore(store) {
  if (store && !storeEntry(accountStores(), store)) saveStoreChange(addStore(accountStores(), store, syncClock.tick()));
}

// ---- this browser's memory (the phone keeps these on the phone only, so they don't sync: grocery_core.js localBook):
// which store each item went to last time, a trip's check-offs not yet learned, and the names typed before.
const memKey = (k) => `coquina.grocery.${k}.${uid() || 'signed-out'}`;
function readMem(k, fallback) {
  try {
    const v = localStorage.getItem(memKey(k));
    return v ? JSON.parse(v) : fallback;
  } catch {
    return fallback;
  }
}
function writeMem(k, v) {
  try { localStorage.setItem(memKey(k), JSON.stringify(v)); } catch { /* private window: this visit only */ }
}
const book = () => localBook(readMem('book', null));
const keepBook = (b) => writeMem('book', localBookJson(b));

/** Writes a list change worked out by grocery_core.js (only the fields that changed; new lines whole). */
const saveLines = (writes) => Promise.all(writes.map((w) => pushFields(space(), 'grocery', w.id, w.fields)));

/** The pantry changes a check-off made this visit (grocery id -> { owner: whose pantry, undo: what checking it back on
 * writes there }). */
const restocked = new Map();

/**
 * Checks an item off (or back), as the phone's GroceryController.setChecked: in a store's list a check-off teaches that
 * store's walking order (synced as the store's path once the trip is over), and (app 1.0.44) bought = full in the
 * pantry (the family's for the family's list); checking it back on puts the pantry back.
 */
function setChecked(g, checked) {
  pushFields(space(), 'grocery', g.id, { checked }).catch(() => toast("Couldn't save. Check your connection."));
  const me = uid();
  if (checked) {
    const store = ui.list ? listOf(g) || ui.list : null;
    if (store && state.stores) {
      const r = checkedOffIn(accountStores(), book(), store, g, syncClock.tick());
      keepBook(r.local);
      saveStoreChange(r.writes);
    }
  }
  // Todd (2026-12-03): "groceries bought from family list go to family pantry": the pantry of the list's own place
  // (list_pantry.js, the app's listPantry); the check-back undoes in the pantry the check-off filled.
  const w = boughtPantryWrite(state, me, g, checked, restocked, restockFor, Date.now(), newId);
  if (w !== null) pushFields(w.owner, 'pantry', w.id, w.fields).catch(() => {});
}

/** One item bought (its row's tick): "Bought Milk" with Undo, as on the phone. */
function bought(g) {
  setChecked(g, true);
  toast(`Bought ${g.name}`, { action: 'Undo', onAction: () => setChecked(g, false) });
}

/** Items put in a store: this browser remembers where each went, to offer that store first next time. */
function rememberPushed(list, store) {
  if (store && state.stores) keepBook(pushedTo(accountStores(), book(), list, store));
}

function itemRow(g, stores, chain = 'other', move = null) {
  const amt = amountText(g.amount, g.unit, g.unitText);
  // The phone's "Put in…" offers the store it went to last time first ("Where it went last time").
  const last = !listOf(g) && state.stores ? lastStoreOf(accountStores(), book(), g) : null;
  const where = h('select.small', {
    'aria-label': `Move ${g.name} to a store`,
    onchange: (e) => {
      const to = e.target.value || null;
      ensureStore(to);
      rememberPushed([g], to);
      pushFields(space(), 'grocery', g.id, { store: to }).catch(() => toast("Couldn't move it."));
    },
  }, h('option', { value: '' }, 'All'),
  last ? h('option', { value: last }, `${last} (where it went last time)`) : null,
  storeChoices(stores).filter((s) => s !== last).map((s) => h('option', { value: s, selected: onList(g, s) ? true : null }, s)));
  return selectable(h('li.gitem', { class: g.checked ? 'done' : '' },
    h('input.gsel', {
      type: 'checkbox', checked: ui.sel.has(g.id), 'aria-label': `Select ${g.name}`, title: 'Select',
      onchange: (e) => { if (e.target.checked) ui.sel.add(g.id); else ui.sel.delete(g.id); dispatchEvent(new HashChangeEvent('hashchange')); },
    }),
    h('label.gcheck',
      h('input', {
        type: 'checkbox', checked: !!g.checked, 'aria-label': `${g.name} bought`,
        onchange: (e) => (e.target.checked ? bought(g) : setChecked(g, false)),
      }),
      h('span.gname', g.name, amt ? h('span.gamt', ` ${amt}`) : null,
        // Todd (2026-12-01): the brand (and the person's note) small under the name.
        groceryDetailLine(g) ? h('span.gbrand', groceryDetailLine(g)) : null,
        // Todd (feedback 2026-12-06): who put it on the family's list, as on the phone.
        !g.checked && addedByText(g) ? h('span.gbrand', addedByText(g)) : null)),
    // As the phone: the pantry's note first ("From your pantry: out"), else the recipes it came from.
    g.pantryNote ? h('span.gfrom', /^From your pantry/.test(g.pantryNote) ? g.pantryNote : `Pantry: ${g.pantryNote}`)
      : (g.fromRecipes || []).length ? h('span.gfrom', g.fromRecipes.join(', ')) : null,
    stores.length ? where : null,
    // Move up / Move down in a store's list (the phone's hold menu): the store learns the new place.
    move ? h('span.gmove',
      h('button.icon.small', { 'aria-label': `Move ${g.name} up`, title: 'Move up', disabled: move.index === 0 ? true : null, onclick: () => move.by(-1) }, '↑'),
      h('button.icon.small', { 'aria-label': `Move ${g.name} down`, title: 'Move down', disabled: move.index >= move.count - 1 ? true : null, onclick: () => move.by(1) }, '↓')) : null,
    // 2026-11-30: on a Kroger, Meijer, Walmart or Azure Standard list, the retailer's own search for this item, in a new tab.
    chain !== 'other' && !g.checked ? searchLink(chain, g) : null,
    h('button.icon.small', { 'aria-label': `Edit ${g.name}`, title: 'Edit', onclick: () => editItem(g) }, '✎'),
    h('button.icon.small', {
      'aria-label': `Remove ${g.name}`,
      onclick: () => deleteDoc(space(), 'grocery', g.id).then(() => toast(`Removed ${g.name}`, {
        action: 'Undo', onAction: () => pushFields(space(), 'grocery', g.id, { isDeleted: false }),
      })),
    }, '×')), sel, g.id);
}

/** An aisle change, saved as the Edit dialog saves one, for each item; Undo puts them back. */
function moveToAisle(list, aisle) {
  moveItems(list, 'category', aisle, AISLE_LABEL[aisle] || 'Other',
    (id, v) => pushFields(space(), 'grocery', id, { category: v }));
}

/** To another store's list (or All), as the row's own store menu does; Undo puts them back. */
function moveToStore(list, store) {
  ensureStore(store);
  rememberPushed(list, store);
  moveItems(list, 'store', store || null, store || 'All', (id, v) => pushFields(space(), 'grocery', id, { store: v }));
}

let settledFor = null;

export function renderGrocery(main) {
  const items = [...state.grocery.values()];
  const saved = storeNames(accountStores(), storesOf(items));
  // A store just made shows at once; it drops out of here when the account's stores come back with it.
  if (ui.adding && saved.some((x) => storeKey(x) === storeKey(ui.adding))) ui.adding = '';
  const stores = ui.adding ? [...saved, ui.adding] : saved;
  // Todd's report (2026-12-02): "I selected a store, but the store wasn't in my list.... now I can't see the list or the
  // store". The store picked is always one of the pills (spelled as the pill is), else All.
  if (ui.list) ui.list = stores.find((x) => storeKey(x) === storeKey(ui.list)) || '';
  // As the phone when the List opens: a trip that ended since is learned now.
  if (state.stores && settledFor !== (uid() || '')) {
    settledFor = uid() || '';
    const r = settled(accountStores(), book(), syncClock.tick());
    keepBook(r.local);
    saveStoreChange(r.writes);
  }
  // "At home" (the phone's pantry check): what the pantry covers is shown apart, under its own heading, not to buy.
  const [shownHere, atHome] = splitAtHome(items.filter((g) => onList(g, ui.list)), pantryList());
  const atHomeIds = new Set(atHome.map((g) => g.id));
  const here = shownHere;
  // A selection only ever covers what this list shows.
  for (const id of [...ui.sel]) if (!here.some((g) => g.id === id)) ui.sel.delete(id);
  const picked = here.filter((g) => ui.sel.has(g.id));
  const open = here.filter((g) => !g.checked);
  const done = here.filter((g) => g.checked);

  // A store's list in its own sort (the app's StoreBook.ordered: your usual path, A-Z, or by aisle); All by aisle.
  const flat = storeOrder(open, ui.list);
  const groups = new Map();
  const byAisle = flat ? flat.items : [...open].sort((a, b) => (AISLE_ORDER[a.category] ?? 99) - (AISLE_ORDER[b.category] ?? 99)
    || (a.sortOrder ?? 0) - (b.sortOrder ?? 0));
  for (const g of byAisle) {
    const k = g.category || 'OTHER';
    if (!groups.has(k)) groups.set(k, []);
    groups.get(k).push(g);
  }
  sel.setOrder([...(flat?.flat ? flat.items : [...groups.values()].flat()), ...done].map((g) => g.id)); // the order shown, for Shift-click
  const pick = (ids) => here.filter((g) => ids.includes(g.id));

  const input = h('input', {
    placeholder: ui.list ? `Add to ${ui.list}` : 'Add an item, e.g. 2 lemons', 'aria-label': 'Add an item', 'data-keep': 'g-add', maxlength: 200,
    oninput: () => drawOffers(),
    // A one-line box drops the line breaks of a pasted list, so it is read from the clipboard: one item per line, and
    // more than three ask first ("Add 19 items?"), as in the app.
    onpaste: (e) => {
      const lines = pastedLinesOf(input, e.clipboardData?.getData('text/plain') ?? e.clipboardData?.getData('text'));
      if (!lines) return;
      e.preventDefault();
      const go = () => { input.value = ''; addLines(lines); drawOffers(); };
      if (!PastedLines.needsConfirm(lines)) { go(); return; }
      confirmDialog(PastedLines.confirmTitle(lines.length), PastedLines.confirmBody(lines), PastedLines.confirmButton(lines.length))
        .then((ok) => { if (ok) go(); });
    },
  });
  // The phone's add box: what is typed is read by the app's parser ("2 lb chicken" is 2 lb) and merged into the list
  // as its Add does; earlier names are offered as you type (this browser's, then the names on the list: the phone's
  // typed names stay on the phone).
  // A pasted list is one item per line (bug hunt p4: it became one item holding every line); PastedLines is the app's.
  const addLines = (texts) => {
    const lines = texts.map((t) => itemFromTyped(t, ui.list || null));
    if (!lines.length) return;
    let typed = readMem('typed', []);
    for (const l of lines) typed = typedName(typed, l.name);
    writeMem('typed', typed);
    saveLines(addItems(items, lines).writes).catch(() => toast("Couldn't add it. Check your connection."));
  };
  const addTyped = (text) => addLines(PastedLines.split(String(text)));
  const offers = h('div.chips.gsuggest', { 'aria-label': 'Earlier items' });
  const hint = h('p.muted.small.ghint');
  const known = () => {
    const seen = new Set();
    return [...readMem('typed', []), ...items.map((g) => g.name)].filter((n) => {
      const low = String(n || '').toLowerCase();
      if (!low || seen.has(low)) return false;
      seen.add(low);
      return true;
    });
  };
  function drawOffers() {
    const list = nameSuggestions(known(), input.value);
    clear(offers, ...list.map((o) => h('button.chip', { type: 'button', onclick: () => { addTyped(o); input.value = ''; drawOffers(); } }, o)));
    hint.textContent = input.value.trim() && !list.length ? 'Amounts work too: "2 lb chicken"' : '';
  }
  const submitAdd = (e) => {
    e.preventDefault();
    const text = input.value;
    input.value = '';
    addTyped(text);
    drawOffers();
  };
  queueMicrotask(drawOffers); // after the page puts back what was being typed (data-keep)

  // Todd (2026-12-02): "recipes, plan, and pantry should all behave identically": the store pills folded into the control
  // Recipes and Pantry have (list_controls.js). The Store choice says which list is showing ("Kroger · 4"); the count
  // line has what is left to buy and, on a store's list, its Sort. Send to Kroger cart, Shop on <site> and the rest follow
  // the store picked exactly as they followed the pills.
  const leftOn = (v) => items.filter((g) => onList(g, v) && !g.checked && !atHomeIds.has(g.id)).length;
  // The All pill counts everything still to buy, in a store or not (bug hunt 2026-12-02; the app's GroceryUi.allCount);
  // All's own list still shows the items in no store.
  const allLeft = items.filter((g) => !g.checked && !atHomeIds.has(g.id)).length;
  const allNote = allListNote({ onAll: open.length, toBuy: allLeft, checked: items.filter((g) => g.checked).length, skipped: atHome.length });
  const choices = storeChoiceList(stores, allLeft, leftOn);
  const showList = (v) => { ui.list = v || ''; ui.sel.clear(); main.replaceChildren(); renderGrocery(main); };
  const entry = ui.list ? storeEntry(accountStores(), ui.list) : null;
  // Shopping mode (Todd 2026-12-03; the app's, shopping_live.js): the bar on top, bigger rows, the family's adds popping up.
  const shopping = shoppingOn();
  main.classList.toggle('shopping', shopping);
  if (shopping) queueMicrotask(() => document.documentElement.style.setProperty('--top-h', `${document.querySelector('header.top')?.offsetHeight ?? 0}px`));
  add(main,
    shopping ? h('div.shopping-bar', { role: 'region', 'aria-label': ShoppingWords.bar },
      icon(ICON.cart, 26), h('span.grow', ShoppingWords.bar),
      h('button.btn', { type: 'button', 'aria-label': ShoppingWords.endLabel, onclick: () => endShopping() }, ShoppingWords.end)) : null,
    // Todd (2026-12-01): one row, not stacked: whose list, then Print list at the far right. Since 2026-12-02 whose
    // list is the place switcher Recipes, Plan and Pantry have (box_pills.js placePills: one choice for every page).
    h('div.pillbar.page-head.listbar',
      placePills('list'),
      h('div.tools',
        // The app's cart (drawn like Cook mode's ladle): starts Shopping mode.
        shopping ? null : h('button.cartbtn', { type: 'button', 'aria-label': ShoppingWords.start, title: `${ShoppingWords.start}: ${ShoppingWords.startHint}`, onclick: startShopping }, icon(ICON.cart, 24)),
        uid() ? h('button.btn.ghost', {
          'aria-expanded': ui.stores ? 'true' : 'false',
          onclick: () => { ui.stores = !ui.stores; main.replaceChildren(); renderGrocery(main); },
        }, 'Stores') : null,
        items.length ? h('button.btn.ghost', { onclick: () => clearAll(items.filter((g) => onList(g, ui.list))) }, 'Clear all') : null,
        h('button.btn.ghost', { onclick: () => textList(items, open) }, 'Text the list'),
        h('button.btn.ghost', { onclick: () => window.print() }, 'Print list'))),
    placeNote('list'),
    ui.stores ? storesPanel(main, stores, items) : null,
    h('div.finder.grocery-finder',
      // The store pills (the app's): All, each store with what is left to buy, + Store. Always here, whatever is
      // picked; hold (or right-click) a store's pill to rename, move or delete it.
      h('nav.chips.store-pills', { 'aria-label': W.title },
        choices.map((c) => {
          const on = (c.value || '') === (ui.list || '');
          const pill = h(`button.chip${on ? '.on' : ''}`, {
            type: 'button', 'aria-pressed': on ? 'true' : 'false', title: c.value && uid() ? W.pillHint : null,
            onclick: () => { if (!on) showList(c.value); },
          }, c.label);
          return c.value && uid() ? holdable(pill, () => storeMenu(main, c.value, items, stores)) : pill;
        }),
        uid() ? h('button.chip.add-store', { type: 'button', 'aria-label': W.newStore, onclick: () => newStore(main, stores) }, W.addPill) : null),
      h('form.addbar', { onsubmit: submitAdd }, input, h('button.btn', { type: 'submit' }, 'Add')),
      offers, hint,
      countLine(StoreChoiceWords.leftToBuy(leftOn(ui.list)),
        entry ? sortSelect({ options: STORE_SORTS, value: entry.sort, onChange: (v) => saveStoreChange(sortStore(accountStores(), ui.list, v, syncClock.tick())) }) : null)),
    here.length ? selectionBar(here, picked, stores) : null,
    shopBar(main, open),
    !state.loaded.grocery ? h('div.empty', 'Loading your list…') : null,
    atHome.length ? h('button.link.small.athome-toggle', {
      'aria-expanded': ui.showAtHome ? 'true' : 'false',
      onclick: () => { ui.showAtHome = !ui.showAtHome; main.replaceChildren(); renderGrocery(main); },
    }, `⌂ Skipped ${atHome.length} thing${atHome.length === 1 ? '' : 's'} you have at home · ${ui.showAtHome ? 'Hide' : 'Show'}`) : null,
    state.loaded.grocery && ui.list && !here.length && !atHome.length ? h('div.empty', W.emptyStore(ui.list)) : null,
    state.loaded.grocery && !ui.list && !items.length ? h('div.empty', 'Your list is empty. Add something above, or add a recipe from its page.') : null,
    state.loaded.grocery && !ui.list && items.length && allNote ? h('div.empty', allNote) : null,
    state.loaded.grocery && ui.list && !open.length && done.length ? h('div.empty', W.allBought(ui.list)) : null,
    // The sort itself is on the count line; how far your usual path has got stays here.
    flat?.sort === 'path' && open.length ? h('p.muted.small.gsorted', flat.label) : null,
    flat?.flat ? h('section.aisle', h('ul.glist', flat.items.map((g) => itemRow(g, stores, chainOf(ui.list), flat.move(g)))))
      : [...groups].map(([k, gs]) => dropTarget(h('section.aisle', h('h3', AISLE_LABEL[k] || 'Other'),
        h('ul.glist', gs.map((g) => itemRow(g, stores, chainOf(ui.list), flat ? flat.move(g) : null)))), sel, (ids) => moveToAisle(pick(ids), k))),
    done.length ? h('section.aisle.bought',
      h('div.row.between', h('h3', `Bought (${done.length})`),
        h('button.btn.ghost.small', { onclick: () => clearBought(done) }, 'Clear bought')),
      h('ul.glist', done.map((g) => itemRow(g, stores)))) : null,
    ui.showAtHome && atHome.length ? h('section.aisle.athome', h('h3', 'At home'), h('ul.glist', atHome.map(atHomeRow))) : null,
    stores.length || ui.stores || !uid() ? null : h('p.muted.small',
      'Set up the stores you shop at and each gets its own list, here and in the app. ',
      h('button.link.small', { onclick: () => { ui.stores = true; main.replaceChildren(); renderGrocery(main); } }, 'Set up stores')));
}

/**
 * A store's open items in the phone's order (StoreBook.ordered), or null on All (and for a store only an item names).
 * `flat`: one list (your usual path once learned, A-Z); otherwise by aisle, as the phone sorts it until it learns.
 * `label`: the phone's line above the list. `move(g)`: Move up / Move down for that row.
 */
function storeOrder(open, store) {
  if (!store || !storeEntry(accountStores(), store)) return null;
  const o = orderedIn(accountStores(), book(), store, open);
  const sortLabel = STORE_SORTS.find(([w]) => w === o.sort)?.[1] ?? '';
  const label = o.sort === 'path'
    ? (o.learned ? 'Sorted by your usual path · ↑ ↓ to move one' : 'Sorted by aisle until it learns your path')
    : `Sorted ${sortLabel}`;
  const rows = o.rows;
  const move = (g) => {
    const index = rows.indexOf(g);
    return {
      index, count: rows.length,
      by: (d) => saveStoreChange(movedInStore(accountStores(), book(), store, rows, index, index + d, syncClock.tick())),
    };
  };
  return { items: rows, flat: o.sort === 'az' || (o.sort === 'path' && o.learned), label, move, sort: o.sort };
}

/** Rename a store (the Stores panel's ✎, or its pill's hold menu): its items move to the new name. */
async function renameStoreNamed(name, items) {
  const entries = accountStores();
  const now = () => syncClock.tick();
  const itemsOf = (n) => items.filter((g) => onList(g, n));
  const to = await dialog('Rename store', (close) => {
    const field = h('input', { value: name, maxlength: 40, required: true, 'aria-label': 'Store name' });
    return h('form.form', { onsubmit: (e) => { e.preventDefault(); close(field.value); } },
      h('label', 'Store', field),
      h('div.row.end', h('button.btn.ghost', { type: 'button', onclick: () => close(null) }, 'Cancel'), h('button.btn', { type: 'submit' }, 'Save')));
  });
  if (to == null) return;
  const changes = storeEntry(entries, name) ? renameStore(entries, name, to, now()) : addStore(entries, to, now());
  if (!changes) {
    if (storeKey(to) !== storeKey(name) && storeEntry(entries, to)) toast('You have a store with that name already.');
    return;
  }
  saveStoreChange(changes);
  const newName = Object.values(changes).find((c) => c.name)?.name || to.trim();
  if (ui.list === name) ui.list = newName;
  Promise.all(itemsOf(name).map((g) => pushFields(space(), 'grocery', g.id, { store: newName })))
    .catch(() => toast("Couldn't move every item to the new name."));
}

/** Take a store away (the Stores panel's ×, or its pill's hold menu): its items go back to All, with Undo. */
function removeStoreNamed(name, items) {
  const entries = accountStores();
  const now = () => syncClock.tick();
  const itemsOf = (n) => items.filter((g) => onList(g, n));
  const before = storeEntry(entries, name);
  const ids = itemsOf(name).map((g) => g.id);
  if (before) saveStoreChange(removeStore(entries, name, now()));
  Promise.all(ids.map((id) => pushFields(space(), 'grocery', id, { store: null }))).catch(() => toast("Couldn't move its items to All."));
  if (ui.list === name) ui.list = '';
  toast(`Removed ${name}${ids.length ? `; its ${ids.length} item${ids.length === 1 ? '' : 's'} went back to All` : ''}`, {
    action: 'Undo',
    onAction: () => {
      if (before) saveStoreChange(restoreStore(before, syncClock.tick()));
      ids.forEach((id) => pushFields(space(), 'grocery', id, { store: name }));
    },
  });
}

/** A press held on a pill (or a right-click, or the keyboard's menu key): [onHold] instead of the click. */
function holdable(el, onHold) {
  let timer = null;
  let held = false;
  const stop = () => { clearTimeout(timer); timer = null; };
  el.addEventListener('pointerdown', (e) => {
    if (e.button !== 0) return;
    held = false;
    stop();
    timer = setTimeout(() => { held = true; onHold(); }, 550);
  });
  for (const ev of ['pointerup', 'pointerleave', 'pointercancel']) el.addEventListener(ev, stop);
  el.addEventListener('click', (e) => { if (held) { e.preventDefault(); e.stopImmediatePropagation(); held = false; } }, true);
  el.addEventListener('contextmenu', (e) => {
    e.preventDefault();
    stop();
    if (!held) onHold();
    held = true;
  });
  return el;
}

/** A store pill's hold menu, as the app's: Rename, Move up, Move down, Delete store (its items go back to All). */
async function storeMenu(main, name, items, stores) {
  const set = !!storeEntry(accountStores(), name);
  const i = stores.indexOf(name);
  const item = (label, value, detail = null, disabled = false) => h('button.btn.ghost.menu-item', {
    type: 'button', disabled: disabled ? true : null, onclick: () => close?.(value),
  }, label, detail ? h('span.muted.small', ` ${detail}`) : null);
  let close = null;
  const pick = await dialog(name, (c) => {
    close = c;
    return h('div.menu-list', { role: 'menu' },
      item('Rename', 'rename'),
      set ? item('Move up', 'up', null, i <= 0) : null,
      set ? item('Move down', 'down', null, !storeEntry(accountStores(), stores[i + 1] || '')) : null,
      item('Delete store', 'delete', 'Its items go back to All.'));
  });
  if (pick === 'rename') await renameStoreNamed(name, items);
  else if (pick === 'up' || pick === 'down') saveStoreChange(moveStore(accountStores(), name, pick === 'up' ? -1 : 1, syncClock.tick()));
  else if (pick === 'delete') removeStoreNamed(name, items);
  if (pick) { main.replaceChildren(); renderGrocery(main); }
}

/** + Store: name it and its list shows; a name you already have just shows that store. */
async function newStore(main, stores) {
  const name = await dialog('New store', (close) => {
    const field = h('input', { maxlength: 40, required: true, 'aria-label': 'Store name', placeholder: 'Store name, like Meijer or Aldi' });
    queueMicrotask(() => field.focus());
    return h('form.form', { onsubmit: (e) => { e.preventDefault(); close(field.value); } },
      h('label', 'Store', field),
      h('div.row.end', h('button.btn.ghost', { type: 'button', onclick: () => close(null) }, 'Cancel'), h('button.btn', { type: 'submit' }, 'Add')));
  });
  if (name == null || !String(name).trim()) return;
  const had = stores.find((x) => storeKey(x) === storeKey(name));
  if (had) {
    ui.list = had;
  } else {
    const changes = storeKey(name) === 'all' ? null : addStore(accountStores(), name, syncClock.tick());
    if (!changes) {
      toast(storeKey(name) === 'all' ? W.notAll : stores.length >= MAX_STORES ? W.tooMany(MAX_STORES) : 'Give the store a short name.');
      return;
    }
    saveStoreChange(changes);
    ui.list = Object.values(changes).find((c) => c?.name)?.name || String(name).trim().replace(/\s+/g, ' ');
    ui.adding = ui.list; // shown at once, before the account's stores come back with it
  }
  ui.sel.clear();
  main.replaceChildren();
  renderGrocery(main);
}

/**
 * Todd (2026-12-01): "is there a reason stores aren't setup-able in web?" The stores the person shops at, shared with
 * the app: add one (Kroger, Meijer, Walmart and Azure Standard offered), rename, put in order, choose how its list is
 * sorted, or take one away (its items go back to All; Undo puts it back).
 */
function storesPanel(main, stores, items) {
  const entries = accountStores();
  const now = () => syncClock.tick();
  const input = h('input', { placeholder: 'Add a store, e.g. Aldi', 'aria-label': 'Store name', 'data-keep': 'store-add', maxlength: 40 });
  const addNamed = (name) => {
    if (storeKey(name) === 'all') { toast(W.notAll); return; }
    const changes = addStore(entries, name, now());
    if (!changes) {
      toast(stores.length >= 20 ? 'That is as many stores as the list can hold.' : storeEntry(entries, name) ? 'You have that store already.' : 'Give the store a name.');
      return;
    }
    saveStoreChange(changes);
  };
  const rename = (name) => renameStoreNamed(name, items);
  const remove = (name) => removeStoreNamed(name, items);
  const suggestions = SUGGESTED_STORES.filter((s) => !stores.some((x) => storeKey(x) === storeKey(s)));
  return h('section.panel.stores-panel', { 'aria-label': 'Your stores' },
    h('div.row.between', h('h3', 'Your stores'),
      h('button.icon', { 'aria-label': 'Close stores', onclick: () => { ui.stores = false; main.replaceChildren(); renderGrocery(main); } }, '×')),
    h('p.muted.small', 'Each store gets its own list. Push items to a store from All. The same stores show in the Coquina app when you sign in there.'),
    state.stores === null ? h('div.empty', 'Loading your stores…') : null,
    stores.length ? h('ul.store-list', stores.map((name, i) => {
      const e = storeEntry(entries, name);
      return h('li.store-row',
        h('span.store-name', name, e ? null : h('span.muted.small', ' (named on your list)')),
        e ? h('span.store-tools',
          h('select.small', {
            'aria-label': `How ${name}'s list is sorted`,
            onchange: (ev) => saveStoreChange(sortStore(entries, name, ev.target.value, now())),
          }, STORE_SORTS.map(([v, label]) => h('option', { value: v, selected: e.sort === v ? true : null }, label))),
          h('button.icon.small', { 'aria-label': `Move ${name} up`, title: 'Move up', disabled: i === 0 ? true : null,
            onclick: () => saveStoreChange(moveStore(entries, name, -1, now())) }, '↑'),
          h('button.icon.small', { 'aria-label': `Move ${name} down`, title: 'Move down', disabled: !storeEntry(entries, stores[i + 1] || '') ? true : null,
            onclick: () => saveStoreChange(moveStore(entries, name, 1, now())) }, '↓'),
          h('button.icon.small', { 'aria-label': `Rename ${name}`, title: 'Rename', onclick: () => rename(name) }, '✎'),
          h('button.icon.small', { 'aria-label': `Remove ${name}`, title: 'Remove', onclick: () => remove(name) }, '×'))
          : h('span.store-tools',
            h('button.btn.ghost.small', { onclick: () => addNamed(name) }, 'Set up'),
            h('button.icon.small', { 'aria-label': `Remove ${name}`, title: 'Remove', onclick: () => remove(name) }, '×')));
    })) : state.stores !== null ? h('p.small', 'No stores yet.') : null,
    h('form.addbar', {
      onsubmit: (e) => {
        e.preventDefault();
        if (!input.value.trim()) return;
        addNamed(input.value);
        input.value = '';
      },
    }, input, h('button.btn', { type: 'submit' }, 'Add store')),
    suggestions.length ? h('div.chips', suggestions.map((s) => h('button.chip', { onclick: () => addNamed(s) }, `+ ${s}`))) : null);
}

/**
 * 2026-11-30 (web parity): a Kroger list can be sent to the person's Kroger cart (when Kroger is on for them), and a
 * Meijer or Walmart list can be walked through on the retailer's own site. What they say they added gets checked off.
 */
function shopBar(main, open) {
  const chain = ui.list ? chainOf(ui.list) : 'other';
  if (chain === 'other' || !open.length) return null;
  const markBought = (sent) => {
    if (!sent?.length) return;
    sent.forEach((g) => setChecked(g, true));
    toast(sent.length === 1 ? `Bought ${sent[0].name}` : `Marked ${sent.length} items bought`);
  };
  if (chain === 'kroger') {
    if (hiddenFeatures().has('kroger')) return null; // Experience hides Kroger cart
    const s = krogerStatus(() => { main.replaceChildren(); renderGrocery(main); });
    if (!s?.enabled) return null;
    return h('div.shopbar', h('button.btn', { onclick: async () => markBought(await krogerCart(open)) }, 'Send to Kroger cart'));
  }
  return h('div.shopbar', h('button.btn', { onclick: async () => markBought(await stepShop(chain, open)) }, `Shop on ${SITES[chain].site}`));
}

/** Select all / clear, and what to do with the selection: mark bought or not, move to a store or All, remove. */
function selectionBar(here, picked, stores) {
  const all = picked.length === here.length;
  const redraw = () => dispatchEvent(new HashChangeEvent('hashchange'));
  return h('div.selbar.ms-bar', { role: 'toolbar', 'aria-label': 'Selected items' },
    h('label.check', h('input', {
      type: 'checkbox', checked: all && here.length > 0, 'aria-label': 'Select all',
      onchange: (e) => { if (e.target.checked) here.forEach((g) => ui.sel.add(g.id)); else ui.sel.clear(); redraw(); },
    }), all ? 'All selected' : picked.length ? `${picked.length} selected` : 'Select all'),
    picked.length ? null : h('span.muted.small', selectionHint('items')),
    picked.length ? h('span.selbar-actions',
      h('button.btn.ghost.small', { onclick: () => { ui.sel.clear(); redraw(); } }, 'Clear'),
      h('button.btn.small', {
        onclick: () => { picked.filter((g) => !g.checked).forEach((g) => setChecked(g, true)); toast(`Marked ${picked.length} bought`); },
      }, 'Mark bought'),
      picked.some((g) => g.checked) ? h('button.btn.ghost.small', {
        onclick: () => { picked.filter((g) => g.checked).forEach((g) => setChecked(g, false)); toast('Back on the list'); },
      }, 'Not bought') : null,
      moveMenu(AISLES, (aisle) => moveToAisle(picked, aisle), { placeholder: 'Move to aisle…', ariaLabel: 'Move selected to an aisle' }),
      stores.length ? moveMenu([['', 'All'], ...storeChoices(stores).filter((s) => s !== ui.list).map((s) => [s, s])].filter(([v]) => v !== ui.list),
        (store) => { moveToStore(picked, store); ui.sel.clear(); },
        { placeholder: 'Move to store…', ariaLabel: 'Move selected to a store' }) : null,
      h('button.btn.ghost.small.danger-text', {
        onclick: async () => {
          const n = picked.length;
          if (!(await confirmDialog(`Remove ${n} item${n === 1 ? '' : 's'}?`, 'They leave this list on every device.', 'Remove', true))) return;
          const ids = withAtHomeLeftovers(picked).map((g) => g.id);
          await Promise.all(ids.map((id) => deleteDoc(space(), 'grocery', id))).catch(() => toast("Couldn't remove them all."));
          ui.sel.clear();
          toast(`Removed ${n}`, { action: 'Undo', onAction: () => ids.forEach((id) => pushFields(space(), 'grocery', id, { isDeleted: false })) });
        },
      }, 'Remove')) : null);
}

/** A row the pantry covers: what it is, "You have this at home · <recipe>", Add anyway (it stays on the list), and
 *  Remove, as any row has (bug hunt p4, 2026-12-03: only Add anyway, so taking one off took two steps). */
function atHomeRow(g) {
  const amt = amountText(g.amount, g.unit, g.unitText);
  return h('li.gitem.athome-item',
    h('span.gname', g.name, amt ? h('span.gamt', ` ${amt}`) : null),
    h('span.gfrom', (g.fromRecipes || []).length ? `You have this at home · ${g.fromRecipes.join(', ')}` : 'You have this at home'),
    h('button.link.small', {
      onclick: () => pushFields(space(), 'grocery', g.id, { manual: true }).catch(() => toast("Couldn't save. Check your connection.")),
    }, 'Add anyway'),
    h('button.icon.small', {
      'aria-label': `Remove ${g.name}`, title: 'Remove from the list',
      onclick: () => deleteDoc(space(), 'grocery', g.id).then(() => toast(`Removed ${g.name}`, {
        action: 'Undo', onAction: () => pushFields(space(), 'grocery', g.id, { isDeleted: false }),
      })),
    }, '×'));
}

/** Items leaving the list, plus (coquina-app PR #28) the at-home rows of a recipe whose shopping that finished. */
export function withAtHomeLeftovers(gone) {
  const extra = atHomeLeftovers([...state.grocery.values()], pantryList(), gone);
  return [...gone, ...extra.filter((g) => !gone.some((x) => x.id === g.id))];
}

/**
 * Clear all (the phone's, app 1.0.25): on All, everything on All; in a store's list, everything there. Asks first,
 * with Undo after. The at-home rows of a recipe whose shopping that finished go too.
 */
async function clearAll(here) {
  const view = ui.list || null;
  if (!here.length) {
    toast(view === null ? 'All is already empty.' : `${view} is already empty.`);
    return;
  }
  const count = here.length === 1 ? '1 item' : `${here.length} items`;
  const ok = await confirmDialog(view === null ? 'Clear All?' : `Clear ${view}?`,
    view === null ? `Takes ${count} off the list. Items in your stores stay.` : `Takes ${count} off the ${view} list.`, `Clear ${count}`, true);
  if (!ok) return;
  const gone = withAtHomeLeftovers(here);
  ui.sel.clear();
  await Promise.all(gone.map((g) => deleteDoc(space(), 'grocery', g.id))).catch(() => toast("Couldn't clear them all."));
  toast(`Cleared ${count}`, { action: 'Undo', onAction: () => gone.forEach((g) => pushFields(space(), 'grocery', g.id, { isDeleted: false })) });
}

/**
 * Text the list (the phone's share button): what is left to buy as plain text by aisle (GroceryLists.shareText). On
 * All, everything still to buy in All and every store; in a store's list, that store's. The browser's own share sheet
 * where there is one, else copied to paste into a text.
 */
async function textList(items, open) {
  const toBuy = splitAtHome(items, pantryList())[0].filter((g) => !g.checked);
  if (!toBuy.length) { toast('Nothing left to send.'); return; }
  const text = shareText(ui.list ? open : toBuy);
  if (navigator.share) {
    try {
      await navigator.share({ title: 'Grocery list', text });
      return;
    } catch (e) {
      if (e?.name === 'AbortError') return;
    }
  }
  try {
    await navigator.clipboard.writeText(text);
    toast('Copied the list. Paste it into a text.');
  } catch {
    dialog('Text the list', (close) => h('div.form',
      h('textarea.sharetext', { readonly: true, rows: 12, 'aria-label': 'The list as text' }, text),
      h('div.row.end', h('button.btn', { onclick: () => close(null) }, 'Done'))));
  }
}

async function clearBought(done) {
  const ok = await confirmDialog('Clear bought items?', `${done.length} ticked item${done.length > 1 ? 's' : ''} leave this list on every device.`, 'Clear');
  if (!ok) return;
  const all = withAtHomeLeftovers(done);
  await Promise.all(all.map((g) => deleteDoc(space(), 'grocery', g.id))).catch(() => toast("Couldn't clear them all."));
}

async function editItem(g) {
  const res = await dialog('Edit item', (close) => {
    const amt = amountText(g.amount, g.unit, g.unitText);
    const text = h('input', { value: amt ? `${amt} ${g.name}` : g.name, maxlength: 200, required: true });
    const aisle = h('select', AISLES.map(([w, l]) => h('option', { value: w, selected: (g.category || 'OTHER') === w ? true : null }, l)));
    // Todd (2026-12-01): the brand (used in store searches) and a note of the person's own.
    const brand = h('input', { value: g.brand || '', maxlength: 60, placeholder: "e.g. Lawry's" });
    const note = h('input', { value: g.note || '', maxlength: 200, placeholder: 'e.g. the big one' });
    return h('form.form', {
      onsubmit: (e) => {
        e.preventDefault();
        if (text.value.trim()) close({ text: text.value.trim(), category: aisle.value, brand: brand.value.replace(/\s+/g, ' ').trim() || null, note: note.value.trim() || null });
      },
    }, h('label', 'Item', text), h('label', 'Aisle', aisle), h('div.row.wrap', h('label', 'Brand', brand), h('label', 'Note', note)),
    h('div.row.end', h('button.btn.ghost', { type: 'button', onclick: () => close(null) }, 'Cancel'), h('button.btn', { type: 'submit' }, 'Save')));
  });
  if (!res) return;
  const amt = amountText(g.amount, g.unit, g.unitText);
  const original = amt ? `${amt} ${g.name}` : g.name;
  const fields = { category: res.category };
  if (res.brand !== (g.brand ?? null)) fields.brand = res.brand;
  if (res.note !== (g.note ?? null)) fields.note = res.note;
  if (res.text !== original) {
    // Read as the phone reads a typed line (its parser: "2 lb" is 2 lb, a unit it can add up).
    const t = itemFromTyped(res.text);
    Object.assign(fields, { name: t.name, key: t.key, amount: t.amount, unit: t.unit, unitText: t.unitText });
  }
  pushFields(space(), 'grocery', g.id, fields).catch(() => toast("Couldn't save. Check your connection."));
}

/** The plan's recipes between two days onto the list, each planned meal once. */
export async function addPlanToGrocery(entries) {
  // The phone's "Add this week to the list" (PlanScreen addAll): each planned meal's recipe, scaled by its servings,
  // merged in once (source plan:<entry id>), with the app's keys, units and aisles (grocery_core.js addRecipes).
  const jobs = entries.filter((e) => e.recipeId).map((e) => ({ e, recipe: entryRecipe(e) })).filter((j) => j.recipe)
    .map(({ e, recipe }) => ({ recipe, factor: planFactor(e, recipe), source: `plan:${e.id}`, entry: { id: e.id, epochDay: e.epochDay, recipeId: e.recipeId } }));
  if (!jobs.length) { toast('No recipes are planned on those days.'); return; }
  try {
    // Each planned meal once, not each recipe once (bug hunt 2026-12-03): the plan near today places older lists'
    // recipe:<id> tags from the app's Add to a day.
    const days = entries.map((e) => e.epochDay).filter(Number.isInteger);
    const [from, to] = aroundDays(todayEpochDay(), Math.min(...days), Math.max(...days));
    const around = [...state.plan.values()].filter((e) => !e.isDeleted && e.recipeId && Number.isInteger(e.epochDay) && e.epochDay >= from && e.epochDay <= to)
      .map((e) => ({ id: e.id, epochDay: e.epochDay, recipeId: e.recipeId }));
    const res = addRecipes([...state.grocery.values()], jobs, undefined, around);
    await saveLines(res.writes);
    const meals = res.added;
    toast(meals ? `Added ${meals} meal${meals === 1 ? '' : 's'} to your list${res.skipped ? ` (${res.skipped} already there)` : ''}`
      : 'Those meals are already on your list.',
    hiddenFeatures().has('list') ? {} : { action: 'Open list', onAction: () => { location.hash = '#/grocery'; } });
  } catch {
    toast("Couldn't add everything. Check your connection.");
  }
}