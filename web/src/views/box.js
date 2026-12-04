// My recipe box: the shared Recipes screen (box_finder.js) plus selecting, sending and deleting.
import { h, add, clear, letterTile, toast, confirmDialog, dialog } from '../dom.js';
import { state, recipeList, uid, friendGroupList, hiddenFeatures } from '../store.js';
import { photoSourcesOf, pushFields, deleteDoc } from '../firebase.js';
import { minutesText, totalMinutes, averageMakeMinutes } from '../model.js';
import { withRecipeMenu, recipeMoreButton } from './recipe_menu.js';
import { planOnHold } from './plan.js';
import { makeSelection, selectable, inChunks, MOD_KEY } from '../multiselect.js';
import { sendToBox } from './family_box.js';
import { sendTargets, moveQuestion, sendSummary, photoOnlyHere } from '../box_send.js';
import { shareToClass } from '../group_writes.js';
import { canAddToClass } from '../class_share.js';
import { renderBoxFinder } from './box_finder.js';
import { emptyBoxStart } from './first_run.js';
import { nameForOthers } from '../person_name.js';

const ui = { sel: new Set() };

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

/**
 * The recipe's photo over its letter tile, in [box]. The <img> goes into the page straight away and fades in once
 * loaded: a lazy image that is not in the page never loads, which kept every photo off the recipe box until
 * 2026-11-30. [lazy] for long lists, so only the photos scrolled to are downloaded. [use] (2026-12-02): 'grid' for
 * cards (the small thumbnail), 'page' for a recipe page's photo (medium); srcset lets the browser pick for the screen.
 */
export function photoInto(box, r, { lazy = true, use = 'grid' } = {}) {
  box.classList.add('photo-box');
  box.append(letterTile(r.title));
  const load = () => photoSourcesOf(r, use).then((got) => {
    if (!got) return;
    const i = h('img.photo', { src: got.src, srcset: got.srcset, sizes: got.sizes, alt: '', loading: lazy ? 'lazy' : null,
      decoding: 'async', referrerpolicy: 'no-referrer' });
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
  // Right-click (or the menu key) on the card, or its ⋯, for Add to day, Sounds good and favorites. A long press on a
  // touch screen goes straight to Add to day, as the app's long press on a Recipes tile (Todd, 2026-12-02).
  planOnHold(a, () => state.recipes.get(r.id) || r, { touchOnly: true });
  return withRecipeMenu(h('div.card-wrap', a, recipeMoreButton(r, 'card-more')), r);
}

export function renderBox(main) {
  const all = recipeList();
  const bar = h('div.selbar.ms-bar.box-selbar', { role: 'toolbar', 'aria-label': 'Selected recipes' });
  const allIds = new Set(all.map((r) => r.id));
  // The same screen as the family and group boxes (box_finder.js); what only My box has is the selection bar (Ctrl-click
  // to pick, Add to family, mass delete), + Add a recipe and My collection.
  const view = renderBoxFinder(main, {
    boxKey: 'me', recipes: all, loaded: state.loaded.recipes, loading: 'Loading your recipes…',
    // First run (P88): an empty box also offers the app's three sample recipes.
    empty: emptyBoxStart('Your recipe box is empty. Use + Add a recipe, or add them in the Coquina app.'),
    card: (r) => selectable(recipeCard(r), sel, r.id, { drag: false, native: CARD_NATIVE }),
    tools: [
      // + Add a recipe is the round + every box has now (box_add.js).
      // My collection (2026-12-01): the dashboard and time machine, as in the app.
      hiddenFeatures().has('collection') ? null : h('a.btn.ghost', { href: '#/collection' }, 'My collection'),
    ],
    bar: all.length ? bar : null,
    onDraw: (list) => {
      sel.setOrder(list.map((r) => r.id), { prune: false, exists: (id) => allIds.has(id) });
      drawBar(bar, all, list, () => redrawBox());
    },
  });
  redrawBox = view.redraw;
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
      // As the app's select bar (2026-12-02): Add to… (a Cooking Class too, as a shared copy) and Move to….
      picked.length && targetsNow().length ? h('button.btn.small', { onclick: () => send(picked, false) },
        targetsNow().length === 1 ? `Add ${picked.length} to ${targetsNow()[0].short}` : `Add ${picked.length} to…`) : null,
      picked.length && targetsNow(true).length ? h('button.btn.small.ghost', { onclick: () => send(picked, true) },
        targetsNow(true).length === 1 ? `Move ${picked.length} to ${targetsNow(true)[0].short}` : `Move ${picked.length} to…`) : null,
      picked.length ? h('button.btn.small.danger', { onclick: () => massDelete(picked) },
        `Delete ${picked.length} recipe${picked.length === 1 ? '' : 's'}`) : null));
}

/** Where picked recipes can go: the current family's box, each friend group's, and (Add only) each Cooking Class. */
function targetsNow(move = false) {
  if (hiddenFeatures().has('groups')) return []; // Experience hides Groups
  // A Cooking Class only for its teacher (Todd, 2026-12-02).
  const classes = [...(state.groups?.values() || [])].filter((g) => canAddToClass(g, uid())).sort((a, b) => (a.name || '').localeCompare(b.name || ''));
  return sendTargets({ family: state.familyId && state.family ? state.family : null, friends: friendGroupList(), classes }, { move });
}

/** Add to… or Move to… (the app's LibraryScreen send): the family box or a friend group's through addToFamilyBox (the
 *  owner approves a family member's), a Cooking Class as copies shared by you (the app's Share recipes). A Move takes
 *  each recipe out of My box once the box has its copy; one whose photo is only on a phone stays (the website can't
 *  send that photo). A member's move that waits for the family owner leaves My box once approved (family_box.js). */
async function send(list, move) {
  const targets = targetsNow(move);
  const n = list.length;
  const target = targets.length === 1 ? targets[0] : await dialog(move ? 'Move them to' : 'Add them to',
    (close) => h('div.kinds', targets.map((t) => h('button.kind', { onclick: () => close(t) }, h('strong', t.label), h('span', t.note)))));
  if (!target) return;
  if (move) {
    const q = moveQuestion(n, target);
    if (!(await confirmDialog(q.title, q.text, 'Move'))) return;
  }
  deleting = { done: 0, total: n, label: 'Sending' };
  redrawBox();
  const progress = (d) => { if (deleting) deleting.done = d; redrawBox(); };
  try {
    let said;
    if (target.kind === 'class') {
      const k = await shareToClass(target.id, list, { ownerUid: uid(), ownerName: myName(), onProgress: progress });
      said = `Shared ${k} recipe${k === 1 ? '' : 's'} with "${target.label}".`;
    } else {
      const sum = await sendToBox(list, progress, target.id, { move, onlyHere: photoOnlyHere });
      // Out of My box once the box has its copy (the same tombstone as Delete, so every device drops it).
      if (sum.gone.length) sum.moved = sum.gone.length - (await inChunks(sum.gone, (id) => deleteDoc(uid(), 'recipes', id))).length;
      said = `${move ? `Moved to ${target.label}` : `Added to ${target.label}`}. ${sendSummary(sum, move, target.title)}`;
    }
    ui.sel.clear();
    toast(said, { ms: 10000 });
  } catch (e) {
    toast(String(e?.message || '').replace(/^.*?:\s*/, '') || "Couldn't send them. Check your connection.");
  } finally {
    deleting = null;
    redrawBox();
  }
}

/** The name the group sees (core PersonNames: first name or "A Coquina cook", never part of the email). */
function myName() {
  return nameForOthers(state.user);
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
