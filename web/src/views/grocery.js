// Grocery list: All (the master list: items with no store) plus each store the phone pushed items to. An item with a
// store shows only under that store (app 1.0.8). Ticking an item marks it bought (`checked: true`), as on the phone.
// Todd (2026-12-01, "is there a reason stores aren't setup-able in web?"): the stores are the account's (users/{uid}/
// settings/stores, shared with the app; src/stores_sync.js), set up here under Stores, plus any store an item names.
import { h, add, toast, confirmDialog, dialog } from '../dom.js';
import { AislePath } from '@coquina/core-src/grocery/aislePath';
import { state, uid, space, hiddenFeatures } from '../store.js';
import { entryRecipe } from './plan.js';
import { pushFields, createDoc, deleteDoc, saveStores, syncClock } from '../firebase.js';
import { AISLES, AISLE_LABEL, AISLE_ORDER, amountText, groceryKey, listOf, newGroceryFields, parseQuantity, displayName } from '../model.js';
import { familyToggle } from './family_toggle.js';
import { splitAtHome, atHomeLeftovers } from '../pantry.js';
import { chainOf, SITES, storeChoices, SUGGESTED_STORES } from '../shopping.js';
import {
  storeNames, storeEntry, storeKey, addStore, renameStore, removeStore, restoreStore, moveStore, sortStore, STORE_SORTS,
} from '../stores_sync.js';
import { groceryDetailLine } from '../pantry_containers.js';
import { krogerStatus, krogerCart, stepShop, searchLink } from './shop.js';
import { makeSelection, selectable, dropTarget, moveMenu, moveItems, selectionHint } from '../multiselect.js';

const ui = { list: '', sel: new Set(), showAtHome: false, stores: false };
// Ctrl/Shift-click rows to pick several, then drag them onto an aisle or a store, or use the bar's menus (Todd,
// 2026-12-01; multiselect.js). The row checkboxes pick too, as before.
const sel = makeSelection('grocery', ui.sel, () => dispatchEvent(new HashChangeEvent('hashchange')));

const pantryList = () => [...(state.pantry?.values() || [])];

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

function nextOrder() {
  let max = 0;
  for (const g of state.grocery.values()) if (Number.isInteger(g.sortOrder) && g.sortOrder > max) max = g.sortOrder;
  return max + 1;
}

function itemRow(g, stores, chain = 'other') {
  const amt = amountText(g.amount, g.unit, g.unitText);
  const move = h('select.small', {
    'aria-label': `Move ${g.name} to a store`,
    onchange: (e) => {
      ensureStore(e.target.value);
      pushFields(space(), 'grocery', g.id, { store: e.target.value || null }).catch(() => toast("Couldn't move it."));
    },
  }, h('option', { value: '' }, 'All'), storeChoices(stores).map((s) => h('option', { value: s, selected: onList(g, s) ? true : null }, s)));
  return selectable(h('li.gitem', { class: g.checked ? 'done' : '' },
    h('input.gsel', {
      type: 'checkbox', checked: ui.sel.has(g.id), 'aria-label': `Select ${g.name}`, title: 'Select',
      onchange: (e) => { if (e.target.checked) ui.sel.add(g.id); else ui.sel.delete(g.id); dispatchEvent(new HashChangeEvent('hashchange')); },
    }),
    h('label.gcheck',
      h('input', {
        type: 'checkbox', checked: !!g.checked, 'aria-label': `${g.name} bought`,
        onchange: (e) => pushFields(space(), 'grocery', g.id, { checked: e.target.checked })
          .catch(() => toast("Couldn't save. Check your connection.")),
      }),
      h('span.gname', g.name, amt ? h('span.gamt', ` ${amt}`) : null,
        // Todd (2026-12-01): the brand (and the person's note) small under the name.
        groceryDetailLine(g) ? h('span.gbrand', groceryDetailLine(g)) : null)),
    // As the phone: the pantry's note first ("From your pantry: out"), else the recipes it came from.
    g.pantryNote ? h('span.gfrom', /^From your pantry/.test(g.pantryNote) ? g.pantryNote : `Pantry: ${g.pantryNote}`)
      : (g.fromRecipes || []).length ? h('span.gfrom', g.fromRecipes.join(', ')) : null,
    stores.length ? move : null,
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
  moveItems(list, 'store', store || null, store || 'All', (id, v) => pushFields(space(), 'grocery', id, { store: v }));
}

export function renderGrocery(main) {
  const items = [...state.grocery.values()];
  const stores = storeNames(accountStores(), storesOf(items));
  if (ui.list && !stores.includes(ui.list)) ui.list = '';
  // "At home" (the phone's pantry check): what the pantry covers is shown apart, under its own heading, not to buy.
  const [shownHere, atHome] = splitAtHome(items.filter((g) => onList(g, ui.list)), pantryList());
  const atHomeIds = new Set(atHome.map((g) => g.id));
  const here = shownHere;
  // A selection only ever covers what this list shows.
  for (const id of [...ui.sel]) if (!here.some((g) => g.id === id)) ui.sel.delete(id);
  const picked = here.filter((g) => ui.sel.has(g.id));
  const open = here.filter((g) => !g.checked);
  const done = here.filter((g) => g.checked);

  const groups = new Map();
  for (const g of open.sort((a, b) => (AISLE_ORDER[a.category] ?? 99) - (AISLE_ORDER[b.category] ?? 99)
    || (a.sortOrder ?? 0) - (b.sortOrder ?? 0))) {
    const k = g.category || 'OTHER';
    if (!groups.has(k)) groups.set(k, []);
    groups.get(k).push(g);
  }
  // A store's list in its own sort (the app's: your usual path, A-Z, or by aisle); All and "by aisle" keep the aisles.
  const flat = storeOrder(open, ui.list);
  sel.setOrder([...(flat ? flat.items : [...groups.values()].flat()), ...done].map((g) => g.id)); // the order shown, for Shift-click
  const pick = (ids) => here.filter((g) => ids.includes(g.id));

  const input = h('input', { placeholder: 'Add an item, e.g. 2 lemons', 'aria-label': 'Add an item', 'data-keep': 'g-add', maxlength: 200 });
  const submitAdd = (e) => {
    e.preventDefault();
    const name = input.value.trim();
    if (!name) return;
    input.value = '';
    createDoc(space(), 'grocery', newGroceryFields({ name, sortOrder: nextOrder(), store: ui.list || null }))
      .catch(() => toast("Couldn't add it. Check your connection."));
  };

  add(main,
    // Todd (2026-12-01): one row, not stacked: whose list (Me | family), a thin rule, the store pills, then Print list
    // at the far right. The same shape as the Recipe box pill row.
    h('div.pillbar.listbar',
      familyToggle(),
      h('div.chips', [['', 'All'], ...stores.map((s) => [s, s])].map(([v, label]) => dropTarget(
        h('button.chip', {
          class: ui.list === v ? 'on' : '',
          onclick: () => { ui.list = v; ui.sel.clear(); main.replaceChildren(); renderGrocery(main); },
        }, label, h('span.count', String(items.filter((g) => onList(g, v) && !g.checked && !atHomeIds.has(g.id)).length))),
        sel, (ids) => moveToStore(pick(ids), v)))),
      h('div.tools',
        uid() ? h('button.btn.ghost', {
          'aria-expanded': ui.stores ? 'true' : 'false',
          onclick: () => { ui.stores = !ui.stores; main.replaceChildren(); renderGrocery(main); },
        }, 'Stores') : null,
        h('button.btn.ghost', { onclick: () => window.print() }, 'Print list'))),
    ui.stores ? storesPanel(main, stores, items) : null,
    h('form.addbar', { onsubmit: submitAdd }, input, h('button.btn', { type: 'submit' }, 'Add')),
    here.length ? selectionBar(here, picked, stores) : null,
    shopBar(main, open),
    !state.loaded.grocery ? h('div.empty', 'Loading your list…') : null,
    atHome.length ? h('button.link.small.athome-toggle', {
      'aria-expanded': ui.showAtHome ? 'true' : 'false',
      onclick: () => { ui.showAtHome = !ui.showAtHome; main.replaceChildren(); renderGrocery(main); },
    }, `⌂ Skipped ${atHome.length} thing${atHome.length === 1 ? '' : 's'} you have at home · ${ui.showAtHome ? 'Hide' : 'Show'}`) : null,
    state.loaded.grocery && !here.length && !atHome.length ? h('div.empty', ui.list
      ? `Nothing for ${ui.list} right now.` : 'Your list is empty. Add something above, or add a recipe from its page.') : null,
    flat ? h('section.aisle', h('h3', flat.label), h('ul.glist', flat.items.map((g) => itemRow(g, stores, chainOf(ui.list)))))
      : [...groups].map(([k, gs]) => dropTarget(h('section.aisle', h('h3', AISLE_LABEL[k] || 'Other'),
        h('ul.glist', gs.map((g) => itemRow(g, stores, chainOf(ui.list))))), sel, (ids) => moveToAisle(pick(ids), k))),
    done.length ? h('section.aisle.bought',
      h('div.row.between', h('h3', `Bought (${done.length})`),
        h('button.btn.ghost.small', { onclick: () => clearBought(done) }, 'Clear bought')),
      h('ul.glist', done.map((g) => itemRow(g, stores)))) : null,
    ui.showAtHome && atHome.length ? h('section.aisle.athome', h('h3', 'At home'), h('ul.glist', atHome.map(atHomeRow))) : null,
    stores.length || ui.stores || !uid() ? null : h('p.muted.small',
      'Set up the stores you shop at and each gets its own list, here and in the app. ',
      h('button.link.small', { onclick: () => { ui.stores = true; main.replaceChildren(); renderGrocery(main); } }, 'Set up stores')));
}

/** A store's open items in its own sort, or null to show them by aisle (All, "By aisle", nothing learned yet). */
function storeOrder(open, store) {
  const e = store ? storeEntry(accountStores(), store) : null;
  if (!e || e.sort === 'aisle') return null;
  if (e.sort === 'az') {
    const low = (g) => String(g.name || '').toLowerCase();
    return { label: 'A-Z', items: [...open].sort((a, b) => (low(a) < low(b) ? -1 : low(a) > low(b) ? 1 : 0)) };
  }
  let path = AislePath.EMPTY;
  try {
    if (e.path) path = AislePath.fromJson(JSON.parse(e.path));
  } catch {
    // unreadable: nothing learned
  }
  return path.learned ? { label: 'Your usual path', items: path.order(open.map((g) => ({ ...g, category: g.category || 'OTHER' }))) } : null;
}

/**
 * Todd (2026-12-01): "is there a reason stores aren't setup-able in web?" The stores the person shops at, shared with
 * the app: add one (Kroger, Meijer, Walmart and Azure Standard offered), rename, put in order, choose how its list is
 * sorted, or take one away (its items go back to All; Undo puts it back).
 */
function storesPanel(main, stores, items) {
  const entries = accountStores();
  const now = () => syncClock.tick(); // the stores' per-field stamps (sync_clock.js)
  const itemsOf = (name) => items.filter((g) => onList(g, name));
  const input = h('input', { placeholder: 'Add a store, e.g. Aldi', 'aria-label': 'Store name', 'data-keep': 'store-add', maxlength: 40 });
  const addNamed = (name) => {
    const changes = addStore(entries, name, now());
    if (!changes) {
      toast(stores.length >= 20 ? 'That is as many stores as the list can hold.' : storeEntry(entries, name) ? 'You have that store already.' : 'Give the store a name.');
      return;
    }
    saveStoreChange(changes);
  };
  const rename = async (name) => {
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
  };
  const remove = (name) => {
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
  };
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
    Promise.all(sent.map((g) => pushFields(space(), 'grocery', g.id, { checked: true })))
      .catch(() => toast("Couldn't check them all off. Check your connection."));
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
  const write = async (fields, done) => {
    try {
      await Promise.all(picked.map((g) => pushFields(space(), 'grocery', g.id, fields)));
      toast(done);
    } catch {
      toast("Couldn't update them all. Check your connection.");
    }
  };
  return h('div.selbar.ms-bar', { role: 'toolbar', 'aria-label': 'Selected items' },
    h('label.check', h('input', {
      type: 'checkbox', checked: all && here.length > 0, 'aria-label': 'Select all',
      onchange: (e) => { if (e.target.checked) here.forEach((g) => ui.sel.add(g.id)); else ui.sel.clear(); redraw(); },
    }), all ? 'All selected' : picked.length ? `${picked.length} selected` : 'Select all'),
    picked.length ? null : h('span.muted.small', selectionHint('items')),
    picked.length ? h('span.selbar-actions',
      h('button.btn.ghost.small', { onclick: () => { ui.sel.clear(); redraw(); } }, 'Clear'),
      h('button.btn.small', { onclick: () => write({ checked: true }, `Marked ${picked.length} bought`) }, 'Mark bought'),
      picked.some((g) => g.checked) ? h('button.btn.ghost.small', { onclick: () => write({ checked: false }, 'Back on the list') }, 'Not bought') : null,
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

/** A row the pantry covers: what it is, "You have this at home · <recipe>", and Add anyway (it stays on the list). */
function atHomeRow(g) {
  const amt = amountText(g.amount, g.unit, g.unitText);
  return h('li.gitem.athome-item',
    h('span.gname', g.name, amt ? h('span.gamt', ` ${amt}`) : null),
    h('span.gfrom', (g.fromRecipes || []).length ? `You have this at home · ${g.fromRecipes.join(', ')}` : 'You have this at home'),
    h('button.link.small', {
      onclick: () => pushFields(space(), 'grocery', g.id, { manual: true }).catch(() => toast("Couldn't save. Check your connection.")),
    }, 'Add anyway'));
}

/** Items leaving the list, plus (coquina-app PR #28) the at-home rows of a recipe whose shopping that finished. */
export function withAtHomeLeftovers(gone) {
  const extra = atHomeLeftovers([...state.grocery.values()], pantryList(), gone);
  return [...gone, ...extra.filter((g) => !gone.some((x) => x.id === g.id))];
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
    const q = parseQuantity(res.text);
    Object.assign(fields, { name: displayName(q.name), key: groceryKey(q.name), amount: q.amount, unit: null, unitText: q.unitText });
  }
  pushFields(space(), 'grocery', g.id, fields).catch(() => toast("Couldn't save. Check your connection."));
}

/**
 * Puts recipes' ingredients on the master list, like the phone's Make list: each [job] = {recipe, source} where
 * source is `recipe:<id>` (from a recipe page) or `plan:<entry id>` (from the plan); a source already on the list is
 * skipped, and an ingredient merges into an open master-list item with the same key and unit.
 */
export async function addToGrocery(jobs) {
  const work = [...state.grocery.values()].map((g) => ({ ...g }));
  let order = nextOrder();
  const writes = [];
  let added = 0;
  let skipped = 0;
  for (const { recipe: r, source } of jobs) {
    if (work.some((g) => (g.sources || []).includes(source) && !g.checked)) { skipped++; continue; }
    for (const i of r.ingredients || []) {
      const name = i.name || i.raw;
      if (!name) continue;
      const key = groceryKey(name);
      const same = work.find((g) => g.key === key && !g.checked && !g.store && (g.unit ?? null) === (i.unit ?? null)
        && (g.unitText ?? null) === (i.unitText ?? null));
      if (same) {
        same.amount = same.amount?.min != null && i.amount?.min != null
          ? { min: same.amount.min + i.amount.min, max: null } : same.amount ?? i.amount ?? null;
        same.fromRecipes = [...new Set([...(same.fromRecipes || []), r.title])];
        same.sources = [...new Set([...(same.sources || []), source])];
        same.dirty = true;
      } else {
        const f = newGroceryFields({ name, sortOrder: order++ });
        f.manual = false;
        f.amount = i.amount?.min != null ? { min: i.amount.min, max: i.amount.max ?? null } : null;
        f.unit = i.unit ?? null;
        f.unitText = i.unitText ?? null;
        f.fromRecipes = [r.title];
        f.sources = [source];
        work.push({ ...f, isNew: true });
        added++;
      }
    }
  }
  for (const g of work) {
    if (g.isNew) {
      const { isNew, ...f } = g;
      writes.push(createDoc(space(), 'grocery', f));
    } else if (g.dirty) {
      writes.push(pushFields(space(), 'grocery', g.id, { amount: g.amount, fromRecipes: g.fromRecipes, sources: g.sources }));
    }
  }
  await Promise.all(writes);
  return { changed: writes.length, added, skipped };
}

/** The plan's recipes between two days onto the list, each planned meal once. */
export async function addPlanToGrocery(entries) {
  const jobs = entries.filter((e) => e.kind === 'RECIPE').map((e) => ({ recipe: entryRecipe(e), source: `plan:${e.id}` }))
    .filter((j) => j.recipe);
  if (!jobs.length) { toast('No recipes are planned on those days.'); return; }
  try {
    const res = await addToGrocery(jobs);
    const meals = jobs.length - res.skipped;
    toast(meals ? `Added ${meals} meal${meals === 1 ? '' : 's'} to your list${res.skipped ? ` (${res.skipped} already there)` : ''}`
      : 'Those meals are already on your list.',
    hiddenFeatures().has('list') ? {} : { action: 'Open list', onAction: () => { location.hash = '#/grocery'; } });
  } catch {
    toast("Couldn't add everything. Check your connection.");
  }
}