// Recipe box: search, course and favourite filters, cards.
import { boxPills } from './box_pills.js';
import { h, add, clear, letterTile, toast, confirmDialog, dialog } from '../dom.js';
import { state, recipeList, uid, friendGroupList, hiddenFeatures, pantryDocs } from '../store.js';
import { photoUrlOf, pushFields, deleteDoc } from '../firebase.js';
import { minutesText, totalMinutes, averageMakeMinutes } from '../model.js';
import { withRecipeMenu, recipeMoreButton } from './recipe_menu.js';
import { makeSelection, selectable, inChunks, MOD_KEY } from '../multiselect.js';
import { addToFamily } from './family_box.js';
import { haveEverythingOffered, onlyReady, readyRunner } from '../have_everything.js';

const FILTERS = [
  ['all', 'All'], ['fav', 'Favorites'], ['BREAKFAST', 'Breakfast'], ['LUNCH', 'Lunch'], ['DINNER', 'Dinner'],
  ['SNACKS', 'Snacks'],
];
const SORTS = [['recent', 'Recently added'], ['az', 'A to Z'], ['rated', 'Top rated'], ['cooked', 'Most cooked']];

const ui = { q: '', filter: 'all', sort: 'recent', sel: new Set(), ready: false };
const readyWork = readyRunner(() => import('../pantry_core.js'));

// Mass delete (Todd, 2026-12-01: "add a proper mass delete", "shift click to get multiple"). Ctrl-click (Cmd on a
// Mac) picks a recipe or takes it out, Shift-click picks a run, "Select all" picks everything the search and filter
// show; a pick survives a new search, so several searches can add to one selection. Ctrl-clicking a card selects it
// rather than opening a new tab (middle-click still does). Delete is the same tombstone as deleting one recipe, so
// every device drops it, and one Undo brings the whole batch back: the phone keeps a deleted recipe's row and photo
// file (it only hides it), so its photo returns with it.
let redrawBox = () => {};
let deleting = null; // { done, total } while a mass delete runs
const sel = makeSelection('box', ui.sel, () => redrawBox());
const CARD_NATIVE = 'select, textarea, input:not([type=checkbox])';
const UNDO_MS = 30000;

/** Each recipe's searchable text, made once per recipe object (a changed recipe arrives as a new object), not again
 * for every recipe on every letter typed. */
const haystacks = new WeakMap();
function haystackOf(r) {
  let hay = haystacks.get(r);
  if (hay === undefined) {
    hay = [r.title, r.description, ...(r.tags || []), ...(r.ingredients || []).map((i) => i.name || i.raw)]
      .join(' ').toLowerCase();
    haystacks.set(r, hay);
  }
  return hay;
}

export function matches(r, q) {
  if (!q) return true;
  const words = q.toLowerCase().split(/\s+/).filter(Boolean);
  const hay = haystackOf(r);
  return words.every((w) => hay.includes(w));
}

/**
 * Runs [load] when [box] comes near the screen (at once where the browser cannot tell). A backed-up photo's address
 * is a request to Firebase Storage for each recipe: asked for every card as the recipe box was drawn, a box of 951
 * recipes sent hundreds of requests on every visit, and again for cards nobody scrolled to.
 */
const waiting = new WeakMap();
let nearScreen = null;
export function whenNearScreen(box, load) {
  if (typeof IntersectionObserver !== 'function') { load(); return; }
  nearScreen ??= new IntersectionObserver((entries) => {
    for (const e of entries) {
      if (!e.isIntersecting) continue;
      nearScreen.unobserve(e.target);
      const go = waiting.get(e.target);
      waiting.delete(e.target);
      go?.();
    }
  }, { rootMargin: '800px 0px' });
  waiting.set(box, load);
  nearScreen.observe(box);
}

export function sortRecipes(list, sort) {
  const by = {
    recent: (a, b) => (b.createdAt || 0) - (a.createdAt || 0),
    az: (a, b) => (a.title || '').localeCompare(b.title || ''),
    rated: (a, b) => (b.rating || 0) - (a.rating || 0) || (a.title || '').localeCompare(b.title || ''),
    cooked: (a, b) => (b.cookedCount || 0) - (a.cookedCount || 0) || (a.title || '').localeCompare(b.title || ''),
  }[sort];
  return [...list].sort(by);
}

/**
 * The recipe's photo over its letter tile, in [box]. The <img> goes into the page straight away and fades in once
 * loaded: a lazy image that is not in the page never loads, which kept every photo off the recipe box until
 * 2026-11-30. [lazy] for long lists, so only the photos scrolled to are downloaded.
 */
export function photoInto(box, r, { lazy = true } = {}) {
  box.classList.add('photo-box');
  box.append(letterTile(r.title));
  const load = () => photoUrlOf(r).then((url) => {
    if (!url) return;
    const i = h('img.photo', { src: url, alt: '', loading: lazy ? 'lazy' : null, referrerpolicy: 'no-referrer' });
    i.onload = () => i.classList.add('loaded');
    i.onerror = () => i.remove();
    box.append(i);
  });
  if (lazy) whenNearScreen(box, load);
  else load();
  return box;
}

export function recipeCard(r, { draggable = false, compact = false } = {}) {
  const img = photoInto(h('div.card-photo'), r);
  const mins = minutesText(totalMinutes(r));
  const avg = averageMakeMinutes(r);
  const a = h(compact ? 'a.card.compact' : 'a.card', {
    href: `#/recipe/${encodeURIComponent(r.id)}`,
    draggable: draggable ? 'true' : null,
    ondragstart: draggable ? (e) => {
      e.dataTransfer.setData('application/x-coquina-recipe', r.id);
      e.dataTransfer.effectAllowed = 'copy';
    } : null,
  },
  img,
  h('div.card-text',
    h('div.card-title', { title: r.title || null }, r.title || 'Untitled'),
    h('div.card-meta',
      r.favorite ? h('span.fav', { title: 'Favorite' }, '♥') : null,
      r.rating ? h('span.stars', '★'.repeat(r.rating)) : null,
      mins ? h('span', mins) : null,
      // Todd (2026-11-30): the average time to make it, when the app has timed a cook ("Your Avg" in the app).
      avg ? h('span.avg', { title: `Your average time to make it: ${minutesText(avg)} (${r.makeTimedCount === 1 ? 'once' : `${r.makeTimedCount} times`})` },
        `Avg ${minutesText(avg)}`) : null)));
  // Right-click (or the menu key) on the card, or its ⋯, for Add to day, Sounds good and favorites.
  return withRecipeMenu(h('div.card-wrap', a, recipeMoreButton(r, 'card-more')), r);
}

export function renderBox(main) {
  const all = recipeList();
  const grid = h('div.grid');
  const count = h('p.muted');
  const bar = h('div.selbar.ms-bar.box-selbar', { role: 'toolbar', 'aria-label': 'Selected recipes' });
  const allIds = new Set(all.map((r) => r.id));

  // "Have everything" (Todd, 2026-12-01: "in recipes, add a filter at the top for recipes where you have everything you
  // need to make it"): only recipes the pantry fully covers. Not offered with an empty pantry or Pantry hidden in
  // Experience; not remembered across visits. Worked out apart from drawing (have_everything.js), once per visit to the
  // box and again when it is switched on, not on every letter typed.
  // Family pantry (2026-12-01): the pantry the Pantry page's Me | Family switch shows is the kitchen you cook in.
  const pantryNow = pantryDocs();
  const offered = haveEverythingOffered(pantryNow, hiddenFeatures());
  let readyIds = null;
  const startReady = () => {
    readyIds = null;
    readyWork.start(all, pantryNow, (ids) => { readyIds = ids; draw(); });
  };
  const readyOn = () => ui.ready && offered;

  const draw = () => {
    let list = all.filter((r) => matches(r, ui.q));
    if (ui.filter === 'fav') list = list.filter((r) => r.favorite);
    else if (ui.filter !== 'all') list = list.filter((r) => (r.courses || []).includes(ui.filter));
    if (readyOn()) list = readyIds ? onlyReady(list, readyIds) : [];
    list = sortRecipes(list, ui.sort);
    sel.setOrder(list.map((r) => r.id), { prune: false, exists: (id) => allIds.has(id) });
    grid.replaceChildren(...list.map((r) => selectable(recipeCard(r), sel, r.id, { drag: false, native: CARD_NATIVE })));
    drawBar(bar, all, list, draw);
    count.textContent = readyOn() && !readyIds ? 'Checking your pantry…'
      : list.length === all.length ? `${all.length} recipes` : `${list.length} of ${all.length} recipes`;
    if (!list.length && !(readyOn() && !readyIds)) {
      grid.append(h('div.empty', all.length
        ? (readyOn() ? 'Nothing you have everything for yet. Turn off Have everything to see them all.' : 'Nothing matches. Try another word or filter.')
        : 'Your recipe box is empty. Use + Add a recipe, or add them in the Coquina app.'));
    }
    for (const b of chips.children) b.classList.toggle('on', b.dataset.f === ui.filter);
    readyChip?.classList.toggle('on', readyOn());
    readyChip?.setAttribute('aria-pressed', readyOn() ? 'true' : 'false');
  };

  const chips = h('div.chips', FILTERS.map(([f, label]) =>
    h('button.chip', { dataset: { f }, onclick: () => { ui.filter = f; draw(); } }, label)));

  const readyChip = !offered ? null : h('button.chip.have-everything', {
    type: 'button', title: 'Only recipes you have every ingredient for',
    onclick: () => { ui.ready = !ui.ready; if (ui.ready) startReady(); else readyWork.stop(); draw(); },
  }, '✓ Have everything');
  if (readyOn()) startReady();
  else readyWork.stop();

  redrawBox = draw;
  add(main,
    // Todd (2026-12-01): no page title (the highlighted nav says where you are); the search joins the pill bar and
    // the sort stays at its far right.
    h('div.pillbar.ms-keep', boxPills('me'), chips, readyChip ? h('div.chips', readyChip) : null,
      h('div.tools',
        h('input.search', {
          type: 'search', placeholder: 'Search recipes', value: ui.q, 'aria-label': 'Search recipes and ingredients',
          oninput: (e) => { ui.q = e.target.value; draw(); },
        }),
        h('a.btn', { href: '#/add' }, '+ Add a recipe'),
        // My collection (2026-12-01): the dashboard and time machine, as in the app.
        hiddenFeatures().has('collection') ? null : h('a.btn.ghost', { href: '#/collection' }, 'My collection'),
        h('select.sort', { 'aria-label': 'Sort', onchange: (e) => { ui.sort = e.target.value; draw(); } },
          SORTS.map(([v, l]) => h('option', { value: v, selected: ui.sort === v ? true : null }, l))))),
    count, all.length ? bar : null, grid);
  if (!state.loaded.recipes) grid.append(h('div.empty', 'Loading your recipes…'));
  else draw();
}

/** The count, Select all, Clear and Delete; with nothing picked, how to pick; while deleting, how far it is. */
function drawBar(bar, all, list, draw) {
  if (deleting) {
    bar.replaceChildren(h('strong', `${deleting.label || 'Deleting'} ${deleting.done} of ${deleting.total}…`));
    return;
  }
  const shown = new Set(list.map((r) => r.id));
  const picked = all.filter((r) => ui.sel.has(r.id));
  const hidden = picked.filter((r) => !shown.has(r.id)).length;
  const allShown = list.length > 0 && list.every((r) => ui.sel.has(r.id));
  clear(bar,
    picked.length ? h('strong', `${picked.length} selected`)
      : h('span.muted.small', `${MOD_KEY}-click recipes to pick several, Shift-click for a run of them.`),
    hidden ? h('span.muted.small', `(${hidden} not shown by this search or filter)`) : null,
    h('span.selbar-actions',
      list.length && !allShown ? h('button.btn.ghost.small', {
        onclick: () => { for (const r of list) ui.sel.add(r.id); draw(); },
      }, list.length === all.length ? `Select all ${list.length}` : `Select the ${list.length} shown`) : null,
      picked.length ? h('button.btn.ghost.small', { onclick: () => sel.clear() }, 'Clear') : null,
      // Todd (2026-12-01): the picked recipes into the family's own box (the owner approves a member's).
      // Friend Groups (2026-12-01) take recipes the same way; with more than one place to send, a dialog asks which.
      picked.length && sendTargets().length ? h('button.btn.small', { onclick: () => sendToFamily(picked) },
        sendTargets().length === 1 ? `Add ${picked.length} to ${sendTargets()[0].short}` : `Add ${picked.length} to…`) : null,
      picked.length ? h('button.btn.small.danger', { onclick: () => massDelete(picked) },
        `Delete ${picked.length} recipe${picked.length === 1 ? '' : 's'}`) : null));
}

/** Where picked recipes can go: the current family's box, then each friend group's. */
function sendTargets() {
  if (hiddenFeatures().has('groups')) return []; // Experience hides Groups
  const out = state.familyId ? [{ id: null, short: 'family', label: state.family?.name || 'Family', kind: 'Family' }] : [];
  for (const g of friendGroupList()) out.push({ id: g.id, short: g.name || 'friend group', label: g.name || 'Friend group', kind: 'Friend Group' });
  return out;
}

/** Add to family recipes, or to a friend group's box (a copy: the website has no Move, because a recipe's photo may be
 *  only on a phone). */
async function sendToFamily(list) {
  const targets = sendTargets();
  const target = targets.length === 1 ? targets[0] : await dialog(`Add ${list.length} recipe${list.length === 1 ? '' : 's'} to…`,
    (close) => h('div.kinds', targets.map((t) => h('button.kind', { onclick: () => close(t) }, h('strong', t.label), h('span', t.kind)))));
  if (!target) return;
  deleting = { done: 0, total: list.length, label: 'Sending' };
  redrawBox();
  try {
    const said = await addToFamily(list, (d) => { if (deleting) deleting.done = d; redrawBox(); }, target.id);
    ui.sel.clear();
    toast(said, { ms: 10000 });
  } catch (e) {
    toast(String(e?.message || '').replace(/^.*?:\s*/, '') || "Couldn't send them. Check your connection.");
  } finally {
    deleting = null;
    redrawBox();
  }
}

async function massDelete(list) {
  const n = list.length;
  const one = n === 1;
  const ok = await confirmDialog(`Delete ${n} recipe${one ? '' : 's'}?`,
    `${one ? 'It goes' : 'They go'} from your recipe box on every device, your phone included. Undo, offered for 30 seconds `
    + `afterwards, brings ${one ? 'it' : 'them all'} back with ${one ? 'its' : 'their'} photos. After that there is no way `
    + 'to get them back, on the website or on the phone.', `Delete ${n}`, true);
  if (!ok) return;
  const ids = list.map((r) => r.id);
  ui.sel.clear();
  sel.anchor = null;
  deleting = { done: 0, total: n };
  redrawBox();
  const failed = new Set(await inChunks(ids, (id) => deleteDoc(uid(), 'recipes', id), {
    onProgress: (d) => { if (deleting) deleting.done = d; redrawBox(); },
  }));
  deleting = null;
  redrawBox();
  const gone = ids.filter((id) => !failed.has(id));
  if (!gone.length) { toast("Couldn't delete them. Check your connection."); return; }
  toast(failed.size ? `Deleted ${gone.length} of ${n}. ${failed.size} couldn't be deleted; check your connection.`
    : `Deleted ${n} recipe${one ? '' : 's'}`, { action: 'Undo', ms: UNDO_MS, onAction: () => restore(gone) });
}

/** Undo: the tombstones off again, the same as a single recipe's Undo. Anything that failed can be tried again. */
async function restore(ids) {
  const failed = await inChunks(ids, (id) => pushFields(uid(), 'recipes', id, { isDeleted: false }));
  if (!failed.length) { toast(`Brought back ${ids.length} recipe${ids.length === 1 ? '' : 's'}`); return; }
  toast(`Couldn't bring back ${failed.length}. Check your connection.`, { action: 'Try again', ms: UNDO_MS, onAction: () => restore(failed) });
}
