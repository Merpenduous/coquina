// Pantry: the phone's Pantry tab on the website. What's at home, by category, with the app's 5-bar gauge (bars from
// the amount left; a bar sets that many fifths, Out sets none); the herb and spice starter for an empty pantry; "You can make" from the recipe box. The logic is the app's
// own (pantry_core.js, a chunk loaded on first visit). Documents: users/{uid}/pantry, always the person's own (as on
// the phone), in the app's sync format through pushFields, so a person without a pack saves them in this browser.
import { h, add, toast, dialog } from '../dom.js';
import { state, uid, recipeList, space } from '../store.js';
import { pushFields, createDoc, deleteDoc } from '../firebase.js';
import { newId, newGroceryFields } from '../model.js';
import { makeSelection, selectable, dropTarget, moveMenu, moveItems, selectionHint } from '../multiselect.js';

let core = null; // pantry_core.js once loaded
const ui = { q: '', starterOpen: false, more: false, sel: new Set() };
// Ctrl/Shift-click to pick several items, then move them to another category (Todd, 2026-12-01; multiselect.js).
const sel = makeSelection('pantry', ui.sel, () => rerender());

export function renderPantry(main) {
  if (!core) {
    add(main, h('div.empty', 'Opening your pantry…'));
    import('../pantry_core.js').then((m) => { core = m; dispatchEvent(new HashChangeEvent('hashchange')); })
      .catch(() => toast("Couldn't open the pantry. Reload the page and try again."));
    return;
  }
  const items = [...state.pantry.values()].filter((d) => d.name).map(core.asPantryItem);
  const view = core.pantryView(items, ui.q);
  sel.setOrder(view.groups.flatMap(([, list]) => list.map((i) => i.id)));

  add(main,
    // Todd (2026-12-01): no page title and no explainer line; the highlighted nav says where you are.
    h('div.page-head',
      h('div.tools',
        h('input.search', {
          type: 'search', placeholder: 'Search your pantry', value: ui.q, 'aria-label': 'Search your pantry', 'data-keep': 'pantry-q',
          oninput: (e) => { ui.q = e.target.value; rerender(); },
        }),
        h('button.btn', { onclick: () => addDialog() }, '+ Add'),
        items.length ? h('button.btn.ghost', { onclick: () => fixCategories(items) }, core.FixCategoriesWords.menu) : null,
        items.length ? h('button.btn.ghost', { onclick: () => { ui.starterOpen = !ui.starterOpen; rerender(); } }, 'Herb & spice starter') : null)),
    !items.length || ui.starterOpen ? starterPanel(items) : null,
    items.length ? canMakePanel(items) : null,
    items.length && view.groups.length ? selectionBar(items) : null,
    items.length ? h('div.pantry-groups', view.groups.length
      ? view.groups.map(([cat, list]) => dropTarget(h('section.panel.pantry-group',
        h('h2', label(core.PANTRY_CATEGORY_LABELS, cat)),
        h('ul.pantry-list', list.map(row))), sel, (ids) => moveTo(items.filter((i) => ids.includes(i.id)), cat)))
      : h('div.empty', 'Nothing in your pantry matches that.')) : null);
}

const rerender = () => dispatchEvent(new HashChangeEvent('hashchange'));
const label = (pairs, k) => pairs.find(([x]) => x === k)?.[1] ?? k;
/** Sets that many bars, as the app's hold menu does: fifths, the level following; back to full is a restock. */
function setBars(item, bars) {
  if (core.pantryBars(item) === bars) return;
  const fraction = core.barsFraction(bars);
  const fields = { level: core.levelOfFraction(fraction), fraction, updatedAt: Date.now() };
  if (bars === core.PANTRY_BARS) fields.usesSinceRestock = 0;
  pushFields(uid(), 'pantry', item.id, fields).catch(() => toast("Couldn't change it. Check your connection."));
}

/** Counted items: how many there are; level and fraction follow. Back up from none is a restock. */
function setCount(item, n) {
  const fields = { ...core.countFields(n), updatedAt: Date.now() };
  if (fields.count > (item.count ?? 0)) fields.usesSinceRestock = 0;
  pushFields(uid(), 'pantry', item.id, fields).catch(() => toast("Couldn't change it. Check your connection."));
}

/** Count it (one if there is any) or back to the bars (full if there were any); null clears the count. */
function setCounted(item, counted) {
  const fields = counted
    ? core.countFields(item.level === 'OUT' ? 0 : 1)
    : { count: null, level: (item.count ?? 0) > 0 ? 'FULL' : 'OUT', fraction: (item.count ?? 0) > 0 ? 1 : 0 };
  pushFields(uid(), 'pantry', item.id, { ...fields, updatedAt: Date.now() }).catch(() => toast("Couldn't change it. Check your connection."));
}

/** A counted item: "×3" with − and +, as on the phone. */
function counter(item) {
  const n = item.count ?? 0;
  return h('span.counter', { role: 'group', 'aria-label': `${item.name}: ${n} left` },
    h('button.count-btn', { type: 'button', 'aria-label': `One less ${item.name}`, disabled: n <= 0 ? true : null, onclick: () => setCount(item, n - 1) }, '−'),
    h('span.count-n', { class: n === 0 ? 'out' : '' }, `×${n}`),
    h('button.count-btn', { type: 'button', 'aria-label': `One more ${item.name}`, onclick: () => setCount(item, n + 1) }, '+'));
}

/** The 5-bar gauge: bar i sets i bars; the button beside it sets Out. */
function gauge(item) {
  if (item.count !== null) return counter(item);
  const n = core.pantryBars(item);
  return h('span.gauge', { role: 'group', 'aria-label': `${item.name}: ${core.pantryAmountLabel(n)}, ${n} of ${core.PANTRY_BARS} bars` },
    [1, 2, 3, 4, 5].map((i) => h('button.bar', {
      type: 'button', class: i <= n ? `on l${n}` : '', title: core.pantryAmountLabel(i),
      'aria-label': `Set to ${i} of ${core.PANTRY_BARS} bars (${core.pantryAmountLabel(i)})`, 'aria-pressed': i === n ? 'true' : 'false',
      onclick: () => setBars(item, i),
    })),
    h('button.chip.small', { type: 'button', class: n === 0 ? 'on' : '', onclick: () => setBars(item, 0) }, 'Out'));
}

/** Todd (2026-12-01): a Bars | Cans / boxes switch on every item, as on the phone. */
function typeSwitch(item) {
  const cans = item.count !== null;
  const pill = (label, on, pick) => h('button.type-pill', {
    type: 'button', class: on ? 'on' : '', 'aria-pressed': on ? 'true' : 'false', 'aria-label': `${item.name}: ${label}`,
    onclick: () => { if (!on) setCounted(item, pick); },
  }, label);
  return h('span.type-switch', pill('Bars', !cans, false), pill('Cans / boxes', cans, true));
}

/** How many are picked, Move to and Clear; with none picked, how to pick them. */
function selectionBar(items) {
  const picked = items.filter((i) => ui.sel.has(i.id));
  if (!picked.length) return h('p.muted.small.ms-hint', selectionHint('items'));
  return h('div.selbar.ms-bar', { role: 'toolbar', 'aria-label': 'Selected pantry items' },
    h('strong', `${picked.length} selected`),
    h('span.selbar-actions',
      moveMenu(core.PANTRY_CATEGORY_LABELS, (cat) => moveTo(picked, cat)),
      h('button.btn.ghost.small', { onclick: () => sel.clear() }, 'Clear')));
}

/** A category change, saved as the Edit dialog saves one, for each item; Undo puts them back. */
function moveTo(list, cat) {
  moveItems(list, 'category', cat, label(core.PANTRY_CATEGORY_LABELS, cat),
    (id, v) => pushFields(uid(), 'pantry', id, { category: v, updatedAt: Date.now() }));
}

function row(item) {
  return selectable(h('li.pantry-row',
    h('span.pantry-name', item.name, item.note ? h('span.muted.small', ` · ${item.note}`) : null, typeSwitch(item)),
    gauge(item),
    h('span.row',
      item.level === 'LOW' || item.level === 'OUT'
        ? h('button.btn.small.ghost', { onclick: () => toGrocery(item) }, 'Add to list') : null,
      h('button.icon', { title: 'Edit', 'aria-label': `Edit ${item.name}`, onclick: () => editDialog(item) }, '✎'),
      h('button.icon', { title: 'Remove', 'aria-label': `Remove ${item.name}`, onclick: () => remove(item) }, '×'))), sel, item.id);
}

function toGrocery(item) {
  let max = 0;
  for (const g of state.grocery.values()) if (Number.isInteger(g.sortOrder) && g.sortOrder > max) max = g.sortOrder;
  createDoc(space(), 'grocery', newGroceryFields({ name: item.name, sortOrder: max + 1 }))
    .then(() => toast(`Added ${item.name} to the grocery list`))
    .catch(() => toast("Couldn't add it. Check your connection."));
}

function remove(item) {
  deleteDoc(uid(), 'pantry', item.id).then(() => toast(`Removed ${item.name}`, {
    action: 'Undo', onAction: () => pushFields(uid(), 'pantry', item.id, { isDeleted: false }),
  })).catch(() => toast("Couldn't remove it."));
}

/** "Fix categories" (Todd, 2026-12-01: "do that"): the app's proposal (auto-placed items the guesser now puts elsewhere,
 *  never a hand-placed one), all ticked; Move saves each as the Edit dialog saves a category. Free, offline. */
async function fixCategories(items) {
  const W = core.FixCategoriesWords;
  const moves = core.proposedCategoryMoves(items);
  await dialog(moves.length ? W.title(moves.length) : W.menu, (close) => {
    if (!moves.length) return h('div', h('p', W.none), h('div.row.end', h('button.btn', { onclick: () => close(false) }, 'Done')));
    const boxes = moves.map((m) => [m, h('input', { type: 'checkbox', checked: true })]);
    return h('form.form', {
      onsubmit: async (e) => {
        e.preventDefault();
        const picked = boxes.filter(([, cb]) => cb.checked).map(([m]) => m);
        if (!picked.length) { close(false); return; }
        try {
          for (const m of picked) await pushFields(uid(), 'pantry', m.item.id, { category: m.to, updatedAt: Date.now() });
          close(true);
          toast(W.done(picked.length));
        } catch { toast("Couldn't move them all. Check your connection."); }
      },
    },
    boxes.map(([m, cb]) => h('label.check', cb, W.line(m))),
    h('div.row.end', h('button.btn.ghost', { type: 'button', onclick: () => close(false) }, W.cancel), h('button.btn', { type: 'submit' }, W.move)));
  });
}

function categorySelect(value) {
  return h('select', { 'aria-label': 'Category' },
    core.PANTRY_CATEGORY_LABELS.map(([c, l]) => h('option', { value: c, selected: c === value ? true : null }, l)));
}

async function addDialog() {
  await dialog('Add to the pantry', (close) => {
    const name = h('input', { placeholder: 'e.g. Cumin', maxlength: 100, 'aria-label': 'Name' });
    const cat = h('select', { 'aria-label': 'Category' }, h('option', { value: '' }, 'Pick for me'),
      core.PANTRY_CATEGORY_LABELS.map(([c, l]) => h('option', { value: c }, l)));
    const level = h('select', { 'aria-label': 'How much' }, core.PANTRY_AMOUNTS.map(([b, t]) => h('option', { value: String(b) }, t)));
    return h('form.form', {
      onsubmit: async (e) => {
        e.preventDefault();
        const item = core.makePantryItem(newId(), name.value, cat.value || null, Number(level.value), Date.now());
        if (!item) { name.focus(); return; }
        const dup = [...state.pantry.values()].find((d) => String(d.name).trim().toLowerCase() === item.name.toLowerCase());
        if (dup) { toast(`${dup.name} is already in your pantry.`); return; }
        try {
          await pushFields(uid(), 'pantry', item.id, core.newPantryFields(item));
          close(true);
          toast(`Added ${item.name}`);
        } catch { toast("Couldn't add it. Check your connection."); }
      },
    },
    h('label', 'Name', name), h('div.row.wrap', h('label', 'Category', cat), h('label', 'How much', level)),
    h('div.row.end', h('button.btn.ghost', { type: 'button', onclick: () => close(false) }, 'Cancel'), h('button.btn', { type: 'submit' }, 'Add')));
  });
}

async function editDialog(item) {
  await dialog(`Edit ${item.name}`, (close) => {
    const name = h('input', { value: item.name, maxlength: 100, 'aria-label': 'Name' });
    const cat = categorySelect(item.category);
    const note = h('input', { value: item.note || '', maxlength: 200, 'aria-label': 'Note', placeholder: 'e.g. 16 oz jar' });
    const counted = h('input', { type: 'checkbox', checked: item.count !== null ? true : null });
    return h('form.form', {
      onsubmit: async (e) => {
        e.preventDefault();
        const n = name.value.trim();
        if (!n) { name.focus(); return; }
        try {
          await pushFields(uid(), 'pantry', item.id, { name: n, category: cat.value, note: note.value.trim() || null, updatedAt: Date.now() });
          if (counted.checked !== (item.count !== null)) setCounted(item, counted.checked);
          close(true);
        } catch { toast("Couldn't save it. Check your connection."); }
      },
    },
    h('label', 'Name', name), h('label', 'Category', cat), h('label', 'Note', note),
    h('label.check', counted, 'Count it (cans, boxes) instead of bars'),
    h('div.row.end', h('button.btn.ghost', { type: 'button', onclick: () => close(false) }, 'Cancel'), h('button.btn', { type: 'submit' }, 'Save')));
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
        await pushFields(uid(), 'pantry', it.id, core.newPantryFields(it));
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

/** "You can make": ready now, then a thing or two short (the app's WhatCanIMake). */
function canMakePanel(items) {
  const matches = core.WhatCanIMake.of(recipeList(), items, core.WhatCanIMake.almostMissing);
  const ready = matches.filter((m) => !m.missing.length).slice(0, 24);
  const almost = matches.filter((m) => m.missing.length).slice(0, 24);
  if (!ready.length && !almost.length) {
    return h('section.panel.wide', h('h2', 'You can make'),
      h('p.muted', recipeList().length ? 'Nothing yet: none of your recipes are covered by your pantry, even a thing or two short.' : 'Add some recipes and this shows which ones your pantry covers.'));
  }
  const link = (m, extra) => h('li', h('a', { href: `#/recipe/${encodeURIComponent(m.recipe.id)}` }, m.recipe.title || 'Untitled'),
    extra ? h('span.muted.small', ` · ${extra}`) : null);
  return h('section.panel.wide',
    h('h2', 'You can make'),
    ready.length ? [h('h3', `Ready to cook (${ready.length})`), h('ul.can-make', ready.map((m) => link(m, m.low.length ? `low on ${m.low.join(', ').toLowerCase()}` : null)))] : null,
    almost.length ? [h('h3', 'A thing or two short'), h('ul.can-make', almost.map((m) => link(m, core.missingLine(m.missing))))] : null);
}
