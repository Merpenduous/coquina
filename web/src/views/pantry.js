// Pantry: the phone's Pantry tab on the website. What's at home as a grid of same-size cards, by category or A-Z, with
// the app's 5-bar gauge per container (bars from the amount left; a bar sets that many fifths) or a can count with − and
// +; the pencil opens everything else (method, rename, category, size, containers, delete). The herb and spice starter
// for an empty pantry. The logic is the app's (pantry_core.js, a chunk loaded on first visit; pantry_containers.js).
// Documents: users/{uid}/pantry, the person's own, in the app's sync format through pushFields, so a person without a
// pack saves them in this browser. Family pantry (Todd, 2026-12-01: "family should share a pantry (you should switch
// between 'Me' and 'Family' in pantry)"): while plan and list are the family's, Me | Family at the top picks
// families/{fid}/pantry instead (same documents; remembered in this browser), and everything here works on that one.
import { h, add, toast, dialog } from '../dom.js';
import { state, changed, uid, space, hiddenFeatures, pantrySide, pantryOwner, pantryDocs, inFamilySpace, inFamilyShare } from '../store.js';
import { placePills, placeNote } from './box_pills.js';
import { pushFields, createDoc, deleteDoc } from '../firebase.js';
import { newId } from '../model.js';
import { addItems, itemFields, itemFromPantry, pantryItemsToList } from '../grocery_core.js';
import { makeSelection, selectable, dropTarget, moveMenu, moveItems, selectionHint } from '../multiselect.js';
import { chip, controlRow, countLine, filterPanel, filterSection, filtersButton, sortSelect } from './list_controls.js';
import { PastedLines, pastedLinesOf } from '../pasted_lines.js';
import {
  PANTRY_SORTS, PantryControlWords, filterPantryByCategory, pantryCategoriesOffered, togglePantryCategory,
} from '@coquina/core-src/misc/listControls';

let core = null; // pantry_core.js once loaded
// cats / filters / folded: the Filters panel's categories (Todd 2026-12-02: the Pantry has the control Recipes has), for
// this visit as Recipes' filters are; the sort stays saved in this browser.
const ui = { q: '', starterOpen: false, more: false, sel: new Set(), side: null, cats: new Set(), filters: false, folded: {} };
// Ctrl/Shift-click to pick several items, then move them to another category (Todd, 2026-12-01; multiselect.js).
const sel = makeSelection('pantry', ui.sel, () => rerender());

let coreLoading = null;
/** pantry_core.js for another page (Tidy up): null until it is loaded; loading it redraws the page. */
export function pantryCore() {
  if (core || coreLoading) return core;
  coreLoading = import('../pantry_core.js').then((m) => { core = m; })
    .catch(() => { /* the Pantry page says so when it opens */ })
    .finally(() => { coreLoading = null; changed(); });
  return null;
}

/** The pantry this page shows (yours, or the family's with Me | Family) as the app's PantryItems; null until
 *  pantry_core.js is loaded (pantryCore). */
export function shownPantryItems() {
  return core ? [...pantryDocs().values()].filter((d) => d.name).map(core.asPantryItem) : null;
}

/** Clean up pantry on the pantry shown, from another page (Tidy up's Tidy pantry and Tidy everything's pantry step):
 *  the same preview as the Pantry page's button. [onApplied] gets { n, undo } once saved (undo() returns a promise);
 *  without it, the Pantry page's toast with Undo. Needs pantryCore() loaded. */
export function openPantryCleanUp({ onApplied = null } = {}) {
  const items = shownPantryItems();
  if (items !== null) cleanUp(items, null, onApplied);
}

export function renderPantry(main) {
  if (!core) {
    add(main, h('div.empty', 'Opening your pantry…'));
    import('../pantry_core.js').then((m) => { core = m; dispatchEvent(new HashChangeEvent('hashchange')); })
      .catch(() => toast("Couldn't open the pantry. Reload the page and try again."));
    return;
  }
  const items = [...pantryDocs().values()].filter((d) => d.name).map(core.asPantryItem);
  const order = sortOrder();
  const az = order === 'az';
  const byBrand = order === 'brand';
  // Search matches the brand too (2026-12-01): filtered here, since the pinned core's pantryView matches names only.
  // Todd (2026-12-01): "give a toggle for herb and spice starter to be hidden." Experience hides it; nothing is deleted.
  const starterOn = !hiddenFeatures().has('starter');
  const shown = filterPantryByCategory(items, ui.cats).filter((p) => core.pantryMatches(p, ui.q));
  const view = core.pantryView(shown, '');
  const azList = az ? core.pantryAZ(shown, '') : null;
  const brandGroups = byBrand ? core.pantryByBrand(shown, '') : null;
  sel.setOrder(az ? azList.map((i) => i.id) : byBrand ? brandGroups.flatMap(([, list]) => list.map((i) => i.id)) : view.groups.flatMap(([, list]) => list.map((i) => i.id)));
  const nothing = az ? !azList.length : byBrand ? !brandGroups.length : !view.groups.length;

  const family = pantrySide() === 'family';
  // Another place picked (the place switcher): a fresh search and selection, as the old Me | Family switch did.
  if (ui.side !== pantrySide()) { ui.side = pantrySide(); ui.q = ''; ui.cats = new Set(); sel.clear(); }
  add(main, h('div.pantry-page',
    // Todd (2026-12-01): no page title and no explainer line; the highlighted nav says where you are. Since 2026-12-02
    // the place switcher Recipes and Plan have sits on the left (box_pills.js placePills: Me | Family, one choice for
    // the three pages), and the search is in the body under it, as on Recipes.
    h('div.pillbar.page-head.pantry-head',
      placePills('pantry'),
      h('div.tools',
        h('button.btn', { onclick: () => addDialog() }, '+ Add'),
        // Clean up pantry (it replaced Fix categories, as in the app).
        items.length ? h('button.btn.ghost', { onclick: () => cleanUp(items) }, core.PantryCleanUpWords.menu) : null,
        items.length && starterOn ? h('button.btn.ghost', { onclick: () => { ui.starterOpen = !ui.starterOpen; rerender(); } }, 'Herb & spice starter') : null,
        // Todd (2026-12-02): "Move my pantry to the family pantry" (the app's Pantry menu), while yours shows.
        items.length && canMoveToFamily() ? h('button.btn.ghost', { onclick: () => moveToFamily(items, true) }, core.PANTRY_MOVE_WORDS.moveAllMenu) : null)),
    placeNote('pantry'),
    finder(items, shown.length, order),
    !items.length && family ? familyEmpty() : null,
    starterOn && ((!items.length && !family) || ui.starterOpen) ? starterPanel(items) : null,
    !items.length && !family && !starterOn ? h('div.empty', 'Your pantry is empty. Add what is in your kitchen with + Add.') : null,
    // The app's "Probably low" card (PantryScreens.tsx): not while searching.
    items.length && !ui.q.trim() && view.probablyLow.length ? lowCard(view.probablyLow) : null,
    items.length && !nothing ? selectionBar(items) : null,
    // Todd (2026-12-01): "category, then boxes that fill in a grid left to right, top to bottom, then next category";
    // A-Z is one grid with no headings. Every card is the same size (style.css .pantry-grid).
    items.length ? h('div.pantry-groups', nothing
      ? h('div.empty', PantryControlWords.noMatch(ui.q))
      : az
        ? h('ul.pantry-grid', { 'aria-label': 'Your pantry, A to Z' }, azList.map(card))
        // Todd (2026-12-01, "filter/sort by brand"): a heading per brand, "No brand" last.
        : byBrand
          ? brandGroups.map(([brand, list]) => h('section.pantry-group', h('h2', brand), h('ul.pantry-grid', list.map(card))))
          : view.groups.map(([cat, list]) => dropTarget(h('section.pantry-group',
          h('h2', label(core.PANTRY_CATEGORY_LABELS, cat)),
          h('ul.pantry-grid', list.map(card))), sel, (ids) => moveTo(items.filter((i) => ids.includes(i.id)), cat)))) : null));
}

// Todd (2026-12-01): "add a 'sort alphabetically' that does product by alphabetically (for help putting everything
// away)". By category (the default) or A-Z, remembered in this browser.
const SORT_KEY = 'coquina.pantrySort';
function sortOrder() {
  try {
    const v = localStorage.getItem(SORT_KEY);
    if (v) return v === 'az' || v === 'brand' ? v : 'category';
  } catch { /* blocked storage: this visit's choice */ }
  return ui.sort ?? 'category';
}
function setSortOrder(v) {
  try { localStorage.setItem(SORT_KEY, v); } catch { /* private window: this visit only */ }
  ui.sort = v;
  rerender();
}
/**
 * The control Recipes has, in the same place (Todd 2026-12-02: "recipes, plan, and pantry should all behave
 * identically"; list_controls.js): the search; Filters with a Category section (one or more categories, any of them);
 * the count and the Sort choice (By category, A–Z, Brand: what the pills above it used to be).
 */
function finder(items, shownCount, order) {
  const n = ui.cats.size;
  const cats = pantryCategoriesOffered(items, ui.cats)
    .map((c) => chip(label(core.PANTRY_CATEGORY_LABELS, c), ui.cats.has(c), () => { ui.cats = togglePantryCategory(ui.cats, c); rerender(); }));
  return h('div.finder.pantry-finder',
    h('input.search', {
      type: 'search', placeholder: PantryControlWords.search, value: ui.q, 'aria-label': PantryControlWords.search, 'data-keep': 'pantry-q',
      oninput: (e) => { ui.q = e.target.value; rerender(); },
    }),
    items.length ? controlRow(filtersButton({ count: n, open: ui.filters, onToggle: () => { ui.filters = !ui.filters; rerender(); } })) : null,
    items.length && ui.filters ? filterPanel({
      // As on Recipes: Clear all also empties the search box; the panel stays open (bug hunt 2026-12-03, #16).
      showClear: !!(n || ui.q),
      onClear: () => { ui.cats = new Set(); ui.q = ''; rerender(); },
      sections: [filterSection({
        title: PantryControlWords.category, chips: cats, empty: PantryControlWords.noCategories, folded: !!ui.folded.Category,
        onFold: () => { ui.folded = { ...ui.folded, Category: !ui.folded.Category }; rerender(); },
      })],
    }) : null,
    items.length ? countLine(PantryControlWords.count(shownCount, items.length),
      sortSelect({ options: PANTRY_SORTS.map((c) => [c.value, c.label]), value: order, onChange: setSortOrder })) : null);
}

const rerender = () => dispatchEvent(new HashChangeEvent('hashchange'));

/** The same (trimmed, any case) name is the same item, as the Add dialog's duplicate check. */
const sameName = (a, b) => String(a || '').trim().toLowerCase() === String(b || '').trim().toLowerCase();

/** A document's own fields (no id, stamps or tombstone), to write as a new document elsewhere. */
function ownFields(d) {
  const out = {};
  for (const [k, v] of Object.entries(d)) if (k !== 'id' && k !== 'isDeleted' && !k.startsWith('_')) out[k] = v;
  return out;
}

/** An empty family pantry: start from a copy of yours (with a confirm), or add with + Add. */
function familyEmpty() {
  const mine = [...state.pantry.values()].filter((d) => d.name);
  return h('section.panel.wide.starter',
    h('h2', "Your family's pantry is empty"),
    h('p.muted', 'Everyone in the family sees and changes this pantry. Add what is in the kitchen with + Add, or start from yours.'),
    mine.length ? h('button.btn', { type: 'button', onclick: () => copyMine(mine) }, 'Copy my pantry to Family') : null);
}

async function copyMine(mine) {
  const have = [...state.familyPantry.values()];
  const fresh = [];
  for (const d of mine) if (![...have, ...fresh].some((x) => sameName(x.name, d.name))) fresh.push(d);
  const ok = await dialog('Copy my pantry to Family', (close) => h('div',
    h('p', `Copy ${fresh.length === 1 ? 'the 1 item' : `all ${fresh.length} items`} in your pantry into the family pantry? Yours stays as it is.`),
    h('div.row.end', h('button.btn.ghost', { onclick: () => close(false) }, 'Cancel'), h('button.btn', { onclick: () => close(true) }, 'Copy'))));
  if (!ok) return;
  const to = pantryOwner('family');
  try {
    for (const d of fresh) await pushFields(to, 'pantry', newId(), { ...ownFields(d), updatedAt: Date.now() });
    toast(fresh.length ? `Copied ${fresh.length === 1 ? '1 item' : `${fresh.length} items`} to the family pantry.` : 'The family pantry already had everything in yours.');
  } catch { toast("Couldn't copy them all. Check your connection."); }
}

/** "Move to Family pantry" / "Move to my pantry": a new document there with the same fields, then a soft delete here.
 * If that pantry already has it, it keeps its own and this one just leaves. Undo puts it back. */
async function moveToOther(item) {
  const from = owner();
  const toSide = pantrySide() === 'family' ? 'me' : 'family';
  const to = pantryOwner(toSide);
  const where = toSide === 'family' ? 'the family pantry' : 'your pantry';
  const doc = pantryDocs().get(item.id);
  if (!doc) return;
  const dup = [...pantryDocs(toSide).values()].find((d) => d.name && sameName(d.name, item.name));
  try {
    const newDocId = dup ? null : newId();
    if (newDocId) await pushFields(to, 'pantry', newDocId, { ...ownFields(doc), updatedAt: Date.now() });
    await deleteDoc(from, 'pantry', item.id);
    toast(dup ? `${where[0].toUpperCase()}${where.slice(1)} already has ${item.name}, so it kept that one.` : `Moved ${item.name} to ${where}.`, {
      action: 'Undo',
      onAction: () => Promise.all([
        newDocId ? deleteDoc(to, 'pantry', newDocId) : null,
        pushFields(from, 'pantry', item.id, { isDeleted: false }),
      ]).catch(failed),
    });
  } catch { toast("Couldn't move it. Check your connection."); }
}
/** Your own pantry shows and the family shares one: it can move there. */
const canMoveToFamily = () => inFamilyShare() && pantrySide() === 'me';

/**
 * "Move my pantry to the family pantry" (Todd, 2026-12-02): the whole pantry ([whole]) or the picked items, after a
 * confirm that says how many. What the family pantry already has is combined with it as Tidy pantry combines duplicates
 * and keeps the family's id; the rest are added; then they leave yours (pantry_move.js, the app's PantryMoves.moveAll).
 * Saves in the app's sync format; Undo puts everything back.
 */
async function moveToFamily(list, whole) {
  const W = core.PANTRY_MOVE_WORDS;
  const famItems = [...pantryDocs('family').values()].filter((d) => d.name).map(core.asPantryItem);
  const plan = core.planMoveAll(list, famItems, newId);
  const ok = await dialog(whole ? W.moveAllTitle : W.moveSomeTitle(list.length), (close) => h('div',
    h('p', whole ? W.moveAllConfirm(list.length, plan.combined.length) : W.moveSomeConfirm(list.length, plan.combined.length)),
    h('div.row.end', h('button.btn.ghost', { onclick: () => close(false) }, 'Cancel'), h('button.btn', { onclick: () => close(true) }, W.moveButton))));
  if (!ok) return;
  const to = pantryOwner('family');
  const from = uid();
  const now = Date.now();
  // Raw documents of yours, so an item added there carries every field it had (as Move to Family pantry does).
  const mineDocs = pantryDocs('me');
  try {
    for (const p of plan.placed) {
      const raw = mineDocs.get(plan.placedFrom[p.id]);
      await pushFields(to, 'pantry', p.id, { ...(raw ? ownFields(raw) : {}), ...core.pantryDocFields(p), isDeleted: false, updatedAt: now });
    }
    for (const c of plan.combined) await pushFields(to, 'pantry', c.after.id, { ...core.pantryDocFields(c.after), updatedAt: now });
    for (const it of plan.moved) await deleteDoc(from, 'pantry', it.id);
    sel.clear();
    toast(W.movedAll(plan.moved.length), {
      action: 'Undo',
      ms: 10000,
      onAction: () => Promise.all([
        ...plan.placed.map((p) => deleteDoc(to, 'pantry', p.id)),
        ...plan.combined.map((c) => pushFields(to, 'pantry', c.before.id, { ...core.pantryDocFields(c.before), updatedAt: Date.now() })),
        ...plan.moved.map((it) => pushFields(from, 'pantry', it.id, { isDeleted: false })),
      ]).catch(failed),
    });
  } catch {
    toast("Couldn't move them all. Check your connection; anything not moved is still in your pantry.");
  }
}

const label = (pairs, k) => pairs.find(([x]) => x === k)?.[1] ?? k;
/** Where the shown pantry's documents live (the person's uid or families/{fid}). */
const owner = () => pantryOwner();
const failed = () => toast("Couldn't change it. Check your connection.");

/** Saves an item changed to `next` (pantry_containers.js): level, fraction and containers in one stamped write. */
function saveAmount(item, next, restock) {
  const fields = { ...core.containerSaveFields(item, next), updatedAt: Date.now() };
  if (restock) fields.usesSinceRestock = 0;
  pushFields(owner(), 'pantry', item.id, fields).then(() => { if (next.level === 'OUT' && item.level !== 'OUT') outToast(item); }).catch(failed);
}

/** "Pepper is out." with Add to grocery list, as on the phone. */
function outToast(item) {
  toast(`${item.name} is out.`, { action: 'Add to grocery list', onAction: () => toGrocery(item) });
}

/** Bars tapped on container i (the app's setContainerBars): fifths, the level following; full again is a restock. */
function setBars(item, i, bars) {
  const a = core.amountsOf(item);
  if (i < a.length && core.containerBars(a[i]) === bars) return;
  saveAmount(item, core.setContainerBars(item, i, bars), bars === core.PANTRY_BARS);
}

/** Counted items: how many there are; level and fraction follow; none is Out. Back up from none is a restock. */
function setCount(item, n) {
  const fields = { ...core.countFields(Math.max(0, n)), updatedAt: Date.now() };
  if (fields.count > (item.count ?? 0)) fields.usesSinceRestock = 0;
  pushFields(owner(), 'pantry', item.id, fields).then(() => { if (fields.count === 0 && (item.count ?? 0) > 0) outToast(item); }).catch(failed);
}

/** Cans / boxes (one each for several containers) or back to the bars (two or more cans are that many containers). */
function setCounted(item, counted) {
  const fields = counted ? { ...core.countedFields(item), ...(item.containers ? { containers: null } : {}) } : core.barsFields(item);
  pushFields(owner(), 'pantry', item.id, { ...fields, updatedAt: Date.now() }).catch(failed);
}

/** Todd (2026-12-01): "when doing cans/boxes - give plus and minus buttons to easily add another of something". A small
 * can with "×N", big − and +, never below none. */
function counter(item) {
  const n = item.count ?? 0;
  return h('div.pc-count', { role: 'group', 'aria-label': `${item.name}: ${n} left` },
    h('button.count-btn', { type: 'button', 'aria-label': `One less ${item.name}`, disabled: n <= 0 ? true : null, onclick: () => setCount(item, n - 1) }, '−'),
    h('span.count-n', { class: n === 0 ? 'out' : '' }, canIcon(), `×${n}`),
    h('button.count-btn', { type: 'button', 'aria-label': `One more ${item.name}`, onclick: () => setCount(item, n + 1) }, '+'));
}

function canIcon() {
  const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  svg.setAttribute('viewBox', '0 0 16 20');
  svg.setAttribute('class', 'can-icon');
  svg.setAttribute('aria-hidden', 'true');
  svg.innerHTML = '<rect x="2" y="3" width="12" height="15" rx="2" fill="none" stroke="currentColor" stroke-width="1.6"/>'
    + '<ellipse cx="8" cy="3.5" rx="6" ry="1.8" fill="none" stroke="currentColor" stroke-width="1.6"/>'
    + '<line x1="2" y1="8" x2="14" y2="8" stroke="currentColor" stroke-width="1.2"/>';
  return svg;
}

/** One container's 5-bar gauge: bar b sets b bars of container i. */
function gauge(item, i, amount, many) {
  const n = core.containerBars(amount);
  const what = many ? `${item.name}, container ${i + 1}` : item.name;
  return h('span.gauge', { role: 'group', 'aria-label': `${what}: ${core.pantryAmountLabel(n)}, ${n} of ${core.PANTRY_BARS} bars` },
    [1, 2, 3, 4, 5].map((b) => h('button.bar', {
      type: 'button', class: b <= n ? `on l${n}` : '', title: core.pantryAmountLabel(b),
      'aria-label': `${many ? `Container ${i + 1}: set` : 'Set'} to ${b} of ${core.PANTRY_BARS} bars (${core.pantryAmountLabel(b)})`, 'aria-pressed': b === n ? 'true' : 'false',
      onclick: () => setBars(item, i, b),
    })));
}

/** Todd (2026-12-01): "show the bars, or show a can with x2 by it, but not the pills". One amount per card: a gauge per
 * container (an item that is out shows one empty gauge to set), at most 3 with "+N more" (opens the pencil). */
function amount(item) {
  if (item.count !== null) return counter(item);
  const a = core.amountsOf(item);
  const many = a.length > 1;
  const shown = a.length ? a.slice(0, MAX_GAUGES) : [0];
  return h('div.pc-bars', { class: many ? 'many' : '' },
    many ? h('span.pc-times', h('span', { 'aria-hidden': 'true' }, `×${a.length}`),
      a.length > MAX_GAUGES ? h('button.pc-more', { type: 'button', onclick: () => editDialog(item), 'aria-label': `${a.length - MAX_GAUGES} more containers of ${item.name}` }, `+${a.length - MAX_GAUGES} more`) : null) : null,
    h('span.pc-gauges', shown.map((f, i) => gauge(item, i, f, many))));
}
const MAX_GAUGES = 3;

/** How many are picked, Move to and Clear; with none picked, how to pick them. */
function selectionBar(items) {
  const picked = items.filter((i) => ui.sel.has(i.id));
  if (!picked.length) return h('p.muted.small.ms-hint', selectionHint('items'));
  return h('div.selbar.ms-bar', { role: 'toolbar', 'aria-label': 'Selected pantry items' },
    h('strong', `${picked.length} selected`),
    h('span.selbar-actions',
      moveMenu(core.PANTRY_CATEGORY_LABELS, (cat) => moveTo(picked, cat)),
      canMoveToFamily() ? h('button.btn.small', { onclick: () => moveToFamily(picked, false) }, core.PANTRY_MOVE_WORDS.moveSelected(picked.length)) : null,
      h('button.btn.ghost.small', { onclick: () => sel.clear() }, 'Clear')));
}

/** A category change, saved as the Edit dialog saves one, for each item; Undo puts them back. */
function moveTo(list, cat) {
  moveItems(list, 'category', cat, label(core.PANTRY_CATEGORY_LABELS, cat),
    (id, v) => pushFields(owner(), 'pantry', id, { category: v, updatedAt: Date.now() }));
}

/** Todd (2026-12-01): "make the product go all the way across the card, and then do brand smaller below it", and
 * "Changing the method should be by hitting the pencil". */
function card(item) {
  // "Brand · Size" from their own fields (2026-12-01); an item not moved yet shows its note's line as before.
  const brand = core.detailLine(item);
  const low = item.level === 'LOW' || item.level === 'OUT';
  return selectable(h('li.pantry-card', { class: item.level === 'OUT' ? 'out' : '' },
    h('div.pc-head',
      h('span.pc-name', { title: item.name }, item.name),
      h('button.icon.pc-edit', { type: 'button', title: 'Edit', 'aria-label': `Edit ${item.name}`, onclick: () => editDialog(item) }, '✎')),
    h('div.pc-brand.muted', { title: brand || null }, brand || '\u00a0'),
    h('div.pc-amount', amount(item),
      low && core.amountsOf(item).length <= 1 ? h('button.btn.small.ghost.pc-list', { type: 'button', onclick: () => toGrocery(item) }, 'Add to list') : null)), sel, item.id);
}

/** Family pantry items go on the family's list, your own on your own list (2026-12-01), even while the List page
 * shows the family's: then it waits on yours (Me on the List page). */
function toGrocery(item) {
  const own = pantrySide() === 'me' && inFamilySpace();
  // The phone's pantryGroceryItem, merged into the list as its addItems does (grocery_core.js). Your own list isn't
  // loaded while the family's is shown: it goes after anything that list may hold.
  const line = itemFromPantry(item);
  const save = own
    ? createDoc(uid(), 'grocery', itemFields(line, Math.floor(Date.now() / 1000)))
    : Promise.all(addItems([...state.grocery.values()], [line]).writes.map((w) => pushFields(space(), 'grocery', w.id, w.fields)));
  save.then(() => toast(own ? `Added ${item.name} to your own list. Switch the List page to Me to see it.`
      : inFamilySpace() ? `Added ${item.name} to the family list` : `Added ${item.name} to the grocery list`))
    .catch(() => toast("Couldn't add it. Check your connection."));
}

/** "Probably low: cumin, flour. Add to list?" with one Add (the app's NoteCard), for items used three times or more since
 *  they were last filled and still marked Full or Half (core PantryDraw.probablyLow, through pantryView). */
function lowCard(low) {
  return h('div.note.warn.low-card', { role: 'status' },
    h('span', h('strong', 'Probably low:'), ` ${core.probablyLowLine(low)}`),
    h('button.btn.small', { type: 'button', onclick: (e) => { e.currentTarget.disabled = true; lowToList(low); } }, 'Add'));
}

/** The card's Add: every low item onto the grocery list, the same list Add to list uses for one (toGrocery), merged
 *  the same way (grocery_core.js pantryItemsToList: an item already waiting on that list merges into its line). */
function lowToList(low) {
  const own = pantrySide() === 'me' && inFamilySpace();
  const writes = pantryItemsToList(own ? [] : [...state.grocery.values()], low, { own });
  const n = String(low.length);
  const save = own
    ? Promise.all(writes.map((w) => createDoc(uid(), 'grocery', w.fields)))
    : Promise.all(writes.map((w) => pushFields(space(), 'grocery', w.id, w.fields)));
  save.then(() => toast(own ? `Added ${n} to your own list. Switch the List page to Me to see it.`
      : inFamilySpace() ? `Added ${n} to the family list.` : `Added ${n} to your list.`))
    .catch(() => toast("Couldn't add them all. Check your connection."));
}

function remove(item) {
  deleteDoc(owner(), 'pantry', item.id).then(() => toast(`Removed ${item.name}`, {
    action: 'Undo', onAction: () => pushFields(owner(), 'pantry', item.id, { isDeleted: false }),
  })).catch(() => toast("Couldn't remove it."));
}

/** Clean up pantry (Todd 2026-12-02: "can you clean up my pantry and split out brand into the field"; it grew out of
 *  Fix categories). The app's plan (pantry_core.js): brands and sizes out of names, the right shelf, the same thing
 *  listed twice merged into one item with containers. Every change listed and ticked; untick any (an unticked rename
 *  can drop a merge it made, so the list is worked out again); nothing is saved until the button. Saves go through
 *  pushFields / deleteDoc (the app's sync format) into the pantry shown (yours or the family's), with Undo. Free, offline. */
async function cleanUp(items, note = null, onApplied = null) {
  const W = core.PantryCleanUpWords;
  const off = new Set();
  let stale = false;
  const all = core.planPantryCleanUp(items);
  await dialog(W.title(all.edits.length + all.merges.length), (close) => {
    const body = h('div.cleanup-list');
    const go = h('button.btn', { type: 'submit' });
    const draw = () => {
      const plan = core.planPantryCleanUp(items, off);
      const n = core.pantryCleanUpCount(plan, off);
      const row = (key, title, detail) => h('label.check.cleanup-row',
        h('input', { type: 'checkbox', checked: !off.has(key), onchange: (e) => { if (e.target.checked) off.delete(key); else off.add(key); draw(); } }),
        h('span', h('span.cleanup-title', title), detail ? h('span.muted.small.cleanup-detail', detail) : null));
      body.replaceChildren(
        plan.edits.length ? h('h3', W.editsHeading) : null,
        ...plan.edits.map((e) => row(core.pantryCleanUpEditKey(e), W.editLine(e), W.editDetail(e))),
        plan.merges.length ? h('h3', W.mergesHeading) : null,
        ...plan.merges.map((m) => row(core.pantryCleanUpMergeKey(m), W.mergeLine(m), '')));
      go.textContent = W.apply(n);
      go.disabled = n === 0;
      return plan;
    };
    draw();
    if (!all.edits.length && !all.merges.length) {
      return h('div', note ? h('p.note.warn', note) : null, h('p', W.none), h('div.row.end', h('button.btn', { onclick: () => close(false) }, W.done)));
    }
    return h('form.form', {
      onsubmit: async (e) => {
        e.preventDefault();
        const plan = core.planPantryCleanUp(items, off);
        const writes = core.pantryCleanUpWrites(plan, off);
        if (!writes.length) { close(false); return; }
        // Changed since the preview (another device saved): show the list again from what is there now.
        const now = new Map([...pantryDocs().values()].filter((d) => d.name).map(core.asPantryItem).map((p) => [p.id, p]));
        if (writes.some((w) => { const p = now.get(w.before.id); return !p || JSON.stringify(core.pantryDocFields(p)) !== JSON.stringify(core.pantryDocFields(w.before)); })) {
          stale = true;
          close(false);
          return;
        }
        go.disabled = true;
        try {
          // The pantry shown (yours, or the family's with Me | Family), kept for Undo even if the switch moves.
          const to = owner();
          await saveAll(to, core.cleanUpSaves(writes, Date.now()));
          close(true);
          const n = core.pantryCleanUpCount(plan, off);
          const undo = () => saveAll(to, core.undoSaves(writes, Date.now()));
          if (onApplied) onApplied({ n, undo });
          else toast(W.applied(n), { action: W.undo, onAction: () => undo().catch(failed) });
        } catch {
          go.disabled = false;
          toast("Couldn't save them all. Check your connection.");
        }
      },
    },
    note ? h('p.note.warn', note) : null,
    h('p.muted.small', W.intro),
    body,
    h('div.row.end', h('button.btn.ghost', { type: 'button', onclick: () => close(false) }, W.cancel), go));
  }, { wide: true });
  if (stale) cleanUp([...pantryDocs().values()].filter((d) => d.name).map(core.asPantryItem), core.PantryCleanUpWords.stale, onApplied);
}

/** Clean up's saves, in order: edits and kept rows first, then the rows merged away. */
async function saveAll(to, saves) {
  for (const s of saves) if (!s.remove) await pushFields(to, 'pantry', s.id, s.fields);
  for (const s of saves) if (s.remove) await deleteDoc(to, 'pantry', s.id);
}

function categorySelect(value) {
  return h('select', { 'aria-label': 'Category' },
    core.PANTRY_CATEGORY_LABELS.map(([c, l]) => h('option', { value: c, selected: c === value ? true : null }, l)));
}

/** The app's Add dialog: Name, Category, Brand, Size, Note and how much. A name the pantry already has (the app's
 *  check: Egg and Eggs are the same thing) is said under the name, and Add becomes Add anyway (2026-12-02, parity). */
async function addDialog() {
  const W = core.PANTRY_ADD_WORDS;
  const have = [...pantryDocs().values()].filter((d) => d.name).map(core.asPantryItem);
  await dialog(W.title, (close) => {
    const name = h('input', { placeholder: 'e.g. Cumin', maxlength: 100, 'aria-label': 'Name' });
    const cat = h('select', { 'aria-label': 'Category' }, h('option', { value: '' }, 'Pick for me'),
      core.PANTRY_CATEGORY_LABELS.map(([c, l]) => h('option', { value: c }, l)));
    const level = h('select', { 'aria-label': 'How much' }, core.PANTRY_AMOUNTS.map(([b, t]) => h('option', { value: String(b) }, t)));
    const brand = h('input', { maxlength: 60, placeholder: W.brandHint, 'aria-label': W.brand });
    const size = h('input', { maxlength: 30, placeholder: W.sizeHint, 'aria-label': W.size, autocapitalize: 'off', autocomplete: 'off', spellcheck: 'false' });
    const sizeLine = h('span.muted.small.size-line', W.sizeNote);
    const note = h('textarea', { rows: 2, maxlength: 200, 'aria-label': W.note });
    const dupLine = h('p.small.dup-line', { role: 'status', hidden: true });
    const go = h('button.btn', { type: 'submit' }, W.add);
    const pasteLine = h('p.muted.small.paste-line', { role: 'status', hidden: true });
    // A pasted list (bug hunt p4): one item per line. The one-line box drops line breaks, so the lines are kept here
    // from the clipboard and shown joined; typing in the box again makes it one name.
    let pasted = null;
    name.addEventListener('paste', (e) => {
      const lines = pastedLinesOf(name, e.clipboardData?.getData('text/plain') ?? e.clipboardData?.getData('text'));
      if (!lines) return;
      e.preventDefault();
      pasted = lines;
      name.value = lines.join(', ');
      check();
    });
    name.addEventListener('input', () => { pasted = null; });
    const check = () => {
      pasteLine.textContent = pasted ? core.pastedHint(pasted.length, PastedLines.confirmBody(pasted)) : '';
      pasteLine.hidden = !pasted;
      if (pasted) {
        dupLine.hidden = true;
        go.textContent = PastedLines.confirmButton(pasted.length);
        go.disabled = false;
        return;
      }
      const dup = name.value.trim() ? core.addDuplicateLine(have, name.value, core.addCategory(name.value, cat.value)) : null;
      dupLine.textContent = dup || '';
      dupLine.hidden = !dup;
      const bad = core.sizeBad(size.value);
      size.classList.toggle('bad', bad);
      size.setAttribute('aria-invalid', bad ? 'true' : 'false');
      sizeLine.textContent = bad ? W.sizeBad : W.sizeNote;
      sizeLine.classList.toggle('error-line', bad);
      go.textContent = dup ? W.addAnyway : W.add;
      go.disabled = !name.value.trim() || bad;
    };
    for (const el of [name, size]) el.addEventListener('input', check);
    cat.addEventListener('change', check);
    check();
    return h('form.form.pantry-add', {
      onsubmit: async (e) => {
        e.preventDefault();
        if (pasted) {
          const got = core.addedPantryItems(newId, pasted, { category: cat.value || null, bars: Number(level.value) }, Date.now(), have);
          go.disabled = true;
          try {
            await Promise.all(got.items.map((it) => pushFields(owner(), 'pantry', it.id, core.newPantryFields(it))));
            close(true);
            toast(core.addedManyLine(got.items.length, got.already));
          } catch {
            go.disabled = false;
            toast("Couldn't add them. Check your connection.");
          }
          return;
        }
        const item = core.addedPantryItem(newId(), {
          name: name.value, category: cat.value || null, bars: Number(level.value), size: size.value, brand: brand.value, note: note.value,
        }, Date.now());
        if (!item) { (name.value.trim() ? size : name).focus(); return; }
        go.disabled = true;
        try {
          await pushFields(owner(), 'pantry', item.id, core.newPantryFields(item));
          close(true);
          toast(`Added ${item.name}`);
        } catch {
          go.disabled = false;
          toast("Couldn't add it. Check your connection.");
        }
      },
    },
    h('label', 'Name', name), dupLine, pasteLine, h('div.row.wrap', h('label', 'Category', cat), h('label', 'How much', level)),
    h('div.row.wrap', h('label', W.brand, brand), h('label', W.size, size)), sizeLine,
    h('label', W.note, note),
    h('div.row.end', h('button.btn.ghost', { type: 'button', onclick: () => close(false) }, 'Cancel'), go));
  });
}

/** The pencil: how it's tracked (Bars / Cans-boxes), rename, category, brand, size, note, the containers (add another,
 * used up) and delete. Container buttons act at once and close the dialog; Save keeps the rest. Todd (2026-12-01): "have
 * a field for quantity and another for note": Brand, Size and Note are separate boxes. An item whose size is still at
 * the start of its note shows it in Size (and the note without it); Save then moves it. */
async function editDialog(item) {
  const P = core.PantryPackage;
  const oldSize = item.quantity ?? P.inNote(item.note)?.amountText ?? '';
  const oldNote = item.quantity ? (item.note || '') : (P.noteWithout(item.note) || '');
  await dialog(`Edit ${item.name}`, (close) => {
    const name = h('input', { value: item.name, maxlength: 100, 'aria-label': 'Name' });
    const cat = categorySelect(item.category);
    const brand = h('input', { value: item.brand || '', maxlength: 60, 'aria-label': 'Brand', placeholder: "e.g. Lawry's" });
    const size = h('input', { value: oldSize, maxlength: 30, 'aria-label': 'Size', placeholder: 'e.g. 16 oz' });
    const note = h('input', { value: oldNote, maxlength: 200, 'aria-label': 'Note', placeholder: 'Anything else' });
    const counted = item.count !== null;
    const method = (value, text, on) => h('label.chip.method', { class: on ? 'on' : '' },
      h('input', { type: 'radio', name: 'pantry-method', value, checked: on ? true : null,
        onchange: (e) => { for (const l of e.target.closest('.methods').querySelectorAll('label')) l.classList.toggle('on', l.contains(e.target)); } }), text);
    const methods = h('div.chips.small.methods', { role: 'radiogroup', 'aria-label': "How it's tracked" },
      method('bars', 'Bars', !counted), method('cans', 'Cans / boxes', counted));
    const act = (next, restock) => { saveAmount(item, next, restock); close(true); };
    const a = core.amountsOf(item);
    const containers = counted ? null : h('div.pc-containers',
      h('h3', a.length > 1 ? `Containers ×${a.length}` : 'Container'),
      a.length ? h('ul.plain', a.map((f, i) => h('li.row.between',
        h('span', `${a.length > 1 ? `Container ${i + 1}: ` : ''}${core.pantryAmountLabel(core.containerBars(f))}`),
        h('button.btn.small.ghost', { type: 'button', onclick: () => act(core.usedUpContainer(item, i), false) }, 'Used up')))) : h('p.muted.small', 'Out.'),
      h('button.btn.small', { type: 'button', onclick: () => {
        const next = core.addContainer(item);
        act(next, true);
        toast(a.length ? `${item.name}: now ×${core.amountsOf(next).length}` : `${item.name}: full`);
      } }, 'Add another container'));
    return h('form.form', {
      onsubmit: async (e) => {
        e.preventDefault();
        const n = name.value.trim();
        if (!n) { name.focus(); return; }
        // The size is what cooking takes from ("500 g", "16 oz"); anything else can't be read, so it goes in the note.
        const s = size.value.trim();
        const pack = s ? P.typed(s) : null;
        if (s && !pack) { toast('Size: like 500 g, 1 l or 16 oz.'); size.focus(); return; }
        const quantity = !s ? null : s === oldSize ? s : pack.amountText;
        const wantCans = methods.querySelector('input:checked')?.value === 'cans';
        try {
          await pushFields(owner(), 'pantry', item.id, {
            name: n, category: cat.value, brand: brand.value.replace(/\s+/g, ' ').trim() || null, quantity, note: note.value.trim() || null, updatedAt: Date.now(),
          });
          if (wantCans !== counted) setCounted(item, wantCans);
          close(true);
        } catch { toast("Couldn't save it. Check your connection."); }
      },
    },
    h('div', h('span.muted.small', "How it's tracked"), methods),
    h('label', 'Name', name), h('label', 'Category', cat), h('div.row.wrap', h('label', 'Brand', brand), h('label', 'Size', size)), h('label', 'Note', note),
    containers,
    h('div.row.between',
      h('span.row',
        h('button.btn.ghost.danger', { type: 'button', onclick: () => { close(false); remove(item); } }, 'Delete'),
        inFamilyShare() ? h('button.btn.ghost', { type: 'button', onclick: () => { close(false); moveToOther(item); } },
          pantrySide() === 'family' ? 'Move to my pantry' : 'Move to Family pantry') : null),
      h('span.row', h('button.btn.ghost', { type: 'button', onclick: () => close(false) }, 'Cancel'), h('button.btn', { type: 'submit' }, 'Save'))));
  });
}

/** The app's herb and spice starter: tick what's in the cupboard; picked names get the app's starter ids. */
function starterPanel(items) {
  const have = new Set(items.map((p) => p.name.trim().toLowerCase()));
  const pre = new Set(core.SpiceStarter.preselected.map((s) => s.toLowerCase()));
  const sections = [
    ...core.SpiceStarter.rackSections.map((r) => [r.title, r.common, core.rackExtras(r)]),
    ['Pantry staples', core.SpiceStarter.staples, []],
    ['Fridge', core.SpiceStarter.fridge, []],
  ];
  const boxes = [];
  const box = (n) => {
    const already = have.has(n.toLowerCase());
    const cb = h('input', { type: 'checkbox', checked: !already && pre.has(n.toLowerCase()), disabled: already ? true : null });
    boxes.push({ n, cb });
    return h('label.check.starter-item', cb, n, already ? h('span.muted.small', ' (have it)') : null);
  };
  const go = h('button.btn', { type: 'button', onclick: async () => {
    const picked = boxes.filter((b) => b.cb.checked && !b.cb.disabled).map((b) => b.n);
    if (!picked.length) { toast('Tick what you have first.'); return; }
    go.disabled = true;
    try {
      for (const it of core.SpiceStarter.toPantryItems(picked, Date.now())) {
        await pushFields(owner(), 'pantry', it.id, core.newPantryFields(it));
      }
      ui.starterOpen = false;
      toast(`Added ${picked.length} to your pantry`);
    } catch (e) {
      go.disabled = false;
      toast(e?.code === 'local-full' ? e.message : "Couldn't add them all. Check your connection.");
    }
  } }, 'Add the ticked ones');
  return h('section.panel.wide.starter',
    h('h2', items.length ? 'Herb & spice starter' : 'Start your pantry'),
    h('p.muted', "Tick what's in your cupboard and fridge. Everything starts as Full; change it any time."),
    sections.map(([title, common, extra]) => h('div.starter-section',
      h('h3', title),
      h('div.starter-grid', common.map(box), ui.more ? extra.map(box) : null))),
    h('div.row.between',
      h('button.btn.small.ghost', { type: 'button', onclick: () => { ui.more = !ui.more; rerender(); } }, ui.more ? 'Fewer options' : 'More options'),
      go));
}
