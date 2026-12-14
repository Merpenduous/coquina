// Family recipe box (Todd, 2026-12-01): the family's own box (#/familybox), one recipe opened to look at
// (#/familybox/<id>, on the same recipe page as your own, with your own stars, face, heart and notes and the family's
// votes at the bottom) and "Copy to…" (was Pull into my box) for an independent copy in My box (photo included) or a group. Members add from
// their recipe box (Ctrl-click to pick, then Add to family); the owner approves what members send. Only the titles are
// read for the list; a recipe comes through the server (firebase/functions/familyRecipes.js), which checks membership.
import { renderBoxFinder } from './box_finder.js';
import { h, add, letterTile, toast, confirmDialog } from '../dom.js';
import { state, uid, changed, space, inFamilyShare } from '../store.js';
import { onUserChange } from '../user_resets.js';
import { call, createDoc, deleteDoc, pushFields, watchFamilyBoxIndex, backUpPulledPhoto, watchSharedMark, saveSharedMark, watchSharedMarks, readSharedMarks, ownPlanIdsOn, shareRecipe, photoUrlOf } from '../firebase.js';
import { minutesText, familyOwner, recipeSnapshot } from '../model.js';
import { followMoves, followCopies } from '../plan_follow.js';
import {
  familyBoxItems, tileRecipe, openingByline, boxCountsByAdder, copiedFields, recipeForFamily, fingerprint, familyMarkKey, NO_MARKS, marksFrom, marksEmpty, othersFrom, cookHistoryOf,
  simplifiedToBoxRequest, simplifiedToBoxMessage, simplifiedToBoxFailed,
  settleMoves,
} from '../family_box.js';
import { familyPhotoUrl } from '../family_photos.js';
import { copyToGroup, inMyBox, pickDestination } from './copy_to.js';
import { whenNearScreen } from './box.js';
import { planOnHold } from './plan.js';
import { recipePage, editRecipeDialog, recipeBody, metaLine } from './recipe.js';
import { pendingTiles, matchingPending, pendingIdOf, pendingKey, pendingChanges } from '../pending_tiles.js';

/** The family recipe's photo over its letter tile, asked for once [box] nears the screen (at once when [lazy] is off).
 * [size] (2026-12-02): 'small' for cards, 'medium' for the recipe page (the server's thumbnails). */
function familyPhotoInto(box, id, title, { lazy = true, size = 'small' } = {}) {
  box.classList.add('photo-box');
  box.append(letterTile(title));
  const fid = cur.fid;
  const load = () => familyPhotoUrl(fid, id, size).then((url) => {
    if (!url) return;
    const i = h('img.photo', { src: url, alt: '', loading: lazy ? 'lazy' : null, decoding: 'async', referrerpolicy: 'no-referrer' });
    i.onload = () => i.classList.add('loaded');
    i.onerror = () => i.remove();
    box.append(i);
  });
  if (lazy) whenNearScreen(box, load);
  else load();
  return box;
}

const ui = { q: '', picked: new Set() };
// The box on screen: the current family's (#/familybox) or a friend group's (#/friends/<fid>, Todd 2026-12-01: a Friend
// Group shares only a recipe box). [word] names it in the page's sentences; [base] is its address.
const cur = { fid: null, doc: null, friends: false, base: '#/familybox', word: 'family' };

/** Points this module at the current family's box, or at friend group [fid]. */
function useBox(fid) {
  if (fid) {
    Object.assign(cur, { fid, doc: state.friendGroups?.get(fid) || null, friends: true,
      base: `#/friends/${encodeURIComponent(fid)}`, word: 'group' });
  } else {
    Object.assign(cur, { fid: state.familyId, doc: state.family, friends: false, base: '#/familybox', word: 'family' });
  }
}
const watching = { fid: null, unsub: null, parts: [], loaded: false };
const opened = new Map(); // id -> {fields, addedBy, addedByName} | {error} | {loading}
const queue = { fid: null, owner: false, pending: [], loaded: false, busy: false };
// Waiting recipes opened from their tiles: id -> {loading} | {fields, edit, name, photo} | {old} | {error}.
const openedWaiting = new Map();
const waitingSide = new Map(); // id -> 'proposed' | 'current' (a waiting change: which version shows)

function watch(fid) {
  if (watching.fid === fid) return;
  watching.unsub?.();
  Object.assign(watching, { fid, unsub: null, parts: [], loaded: false });
  Object.assign(queue, { fid, owner: false, pending: [], loaded: false });
  opened.clear();
  openedWaiting.clear();
  others.clear();
  if (!fid) return;
  watching.unsub = watchFamilyBoxIndex(fid, (parts) => {
    watching.parts = parts;
    watching.loaded = true;
    refreshPending();
    changed();
  }, () => {
    watching.parts = [];
    watching.loaded = true;
    changed();
  });
}

/** What waits for the owner: all of it for the owner, a member's own for them. */
export async function refreshPending() {
  const fid = cur.fid;
  if (!fid) return;
  try {
    const d = await call('familyBoxPending', { familyId: fid });
    if (cur.fid !== fid) return;
    Object.assign(queue, { fid, owner: d?.owner === true, pending: Array.isArray(d?.pending) ? d.pending : [], loaded: true });
    settleImports(fid);
    changed();
  } catch {
    // offline: next time
  }
}

function errText(e) {
  const m = String(e?.message || '').replace(/^.*?:\s*/, '').replace(/\s*\[\d+\]\s*$/, '');
  if (/family|recipe|owner|sign in|send/i.test(m) && m.length < 140) return m;
  return "Couldn't reach Coquina right now. Check the connection and try again.";
}

// A member's imports waiting for the owner (Todd, 2026-12-02: the web as the app): kept in their own box meanwhile, and
// remembered in this browser (as the app remembers them on the phone): family box id -> own recipe id.
const movesKey = (fid) => `coquina.importMoves.${uid()}.${fid}`;
function readMoves(fid) {
  try { return JSON.parse(localStorage.getItem(movesKey(fid)) || '{}') || {}; } catch { return {}; }
}
function writeMoves(fid, m) {
  try {
    if (Object.keys(m).length) localStorage.setItem(movesKey(fid), JSON.stringify(m));
    else localStorage.removeItem(movesKey(fid));
  } catch { /* storage off: the copy just stays in My box */ }
}

/** Approved -> the own copy leaves My box; declined -> it stays (needs the box's index and the waiting list). */
function settleImports(fid) {
  const moves = readMoves(fid);
  if (!Object.keys(moves).length || watching.fid !== fid || !watching.loaded || queue.fid !== fid || !queue.loaded) return;
  const entries = (watching.parts || []).flatMap((p) => (Array.isArray(p && p.entries) ? p.entries : []));
  const r = settleMoves(moves, { pendingIds: queue.pending.map((p) => p.id), entries, me: uid() });
  writeMoves(fid, r.moves);
  if (!r.gone.length) return;
  // Approved: the plan follows to the box (plan_follow.js), then the own copies leave My box.
  followPlanMoves(r.goneTo, fid).catch(() => {}).finally(() => {
    for (const id of r.gone) if (state.recipes.has(id)) deleteDoc(uid(), 'recipes', id).catch(() => {});
  });
}

// ------------------------------------------------------------------ the plan follows a move (plan_follow.js)
function planIo() {
  return {
    space: space(), uid: uid(), plan: state.plan, recipes: state.recipes, pushFields, ownPlanIdsOn,
    shareSnapshot: async (fid, r, id) => shareRecipe(fid, id, recipeSnapshot(r, await photoUrlOf(r).catch(() => null)), uid()),
  };
}
/** [moves] [[ownId, boxId]] into box [boxFamilyId]: plan entries on the own recipes name the box's (before they go). */
export function followPlanMoves(moves, boxFamilyId) {
  return followMoves(moves, boxFamilyId, planIo());
}

/**
 * New recipes (fields) into the family box, or friend group [groupId]'s, the way the app does it (Todd, 2026-12-02):
 * where nobody approves (the family's owner, a friend group) they go straight in and nothing stays in My box; a family
 * member's are saved in My box first and sent as a move, so each waits there until the owner decides (approved: it
 * leaves My box; declined: it stays). A sentence for a toast.
 */
export async function importToBox(fieldsList, onProgress, groupId = null) {
  useBox(groupId);
  if (!cur.fid) throw new Error("You're not in a family.");
  if (!cur.friends && !(queue.loaded && queue.fid === cur.fid)) await refreshPending();
  const waits = !cur.friends && !(queue.loaded && queue.fid === cur.fid && queue.owner);
  if (!waits) return addFieldsToFamily(fieldsList, onProgress, groupId);
  const fid = cur.fid;
  const me = uid();
  const mine = [];
  for (const f of fieldsList) mine.push({ ...f, id: await createDoc(me, 'recipes', f) });
  const moves = readMoves(fid);
  let added = 0; let pending = 0; let failed = 0;
  const dups = [];
  for (let at = 0; at < mine.length; at += 40) {
    const batch = mine.slice(at, at + 40);
    let d;
    try {
      d = await call('addToFamilyBox', { familyId: fid, recipes: batch.map((r) => ({ ...recipeForFamily(r), move: true })) });
    } catch {
      failed += mine.length - at;
      break;
    }
    (d?.results || []).forEach((x, k) => {
      const own = batch[k].id;
      if (x.outcome === 'pending' && x.id) { pending++; moves[x.id] = own; return; }
      if (x.outcome === 'added' || x.outcome === 'updated') added++;
      else if (x.outcome === 'duplicate') dups.push(batch[k].title);
      else { failed++; return; }
      // In the box now (or it already had it): no second copy in My box.
      deleteDoc(me, 'recipes', own).catch(() => {});
    });
    onProgress?.(Math.min(at + 40, mine.length), mine.length);
  }
  writeMoves(fid, moves);
  refreshPending();
  const one = mine.length === 1;
  const bits = [];
  if (added) bits.push(one ? 'Added to the family box.' : `${added} added to the family box.`);
  if (pending) bits.push(one ? "Sent to the family's owner for approval. It waits in My recipes until then." : `${pending} sent to the family's owner for approval; they wait in My recipes until then.`);
  if (dups.length) bits.push(one ? 'The family box already has this recipe.' : `${dups.length} already in the family box.`);
  if (failed) bits.push(one ? "It's in My recipes: the family box couldn't be reached. Add it to family later." : `${failed} didn't go; they're in My recipes.`);
  return bits.join(' ') || 'Nothing to send.';
}

/** Import into the family box: recipe fields that are not in anyone's box yet (40 a call). A sentence for a toast. */
export function addFieldsToFamily(fieldsList, onProgress, groupId = null) {
  return addToFamily(fieldsList.map((f) => ({ ...f })), onProgress, groupId);
}

/** Add the picked recipes of the person's own box (40 a call) to the family's box, or to friend group [groupId]'s.
 *  Returns a sentence for a toast. */
export async function addToFamily(recipes, onProgress, groupId = null) {
  useBox(groupId);
  let added = 0; let updated = 0; let pending = 0; let failed = 0;
  const dups = [];
  for (let at = 0; at < recipes.length; at += 40) {
    const batch = recipes.slice(at, at + 40);
    let d;
    try {
      d = await call('addToFamilyBox', { familyId: cur.fid, recipes: batch.map(recipeForFamily) });
    } catch (e) {
      failed += recipes.length - at;
      if (added + updated + pending === 0) throw e;
      break;
    }
    (d?.results || []).forEach((x, k) => {
      if (x.outcome === 'added') added++;
      else if (x.outcome === 'updated') updated++;
      else if (x.outcome === 'pending') pending++;
      else if (x.outcome === 'duplicate') dups.push(batch[k].title);
      else failed++;
    });
    onProgress?.(Math.min(at + 40, recipes.length), recipes.length);
  }
  refreshPending();
  const bits = [];
  if (added) bits.push(`${added} added to the ${cur.word} box.`);
  if (updated) bits.push(`${updated} updated in the ${cur.word} box.`);
  if (pending) bits.push(`${pending} sent to the family's owner for approval.`);
  if (dups.length) bits.push(`Already in the ${cur.word} box from someone else: ${dups.slice(0, 3).join(', ')}${dups.length > 3 ? ` and ${dups.length - 3} more` : ''}.`);
  if (failed) bits.push(`${failed} didn't go; try those again.`);
  return bits.join(' ') || 'Nothing to send.';
}

/** #/familybox[/<id>] (the current family's box), or friend group [groupId]'s box (#/friends/<fid>[/<id>]); [after]
 *  goes under the box (the friend group page's members and invite). */
export function renderFamilyBox(main, id, groupId = null, after = null) {
  useBox(groupId);
  watch(cur.fid);
  if (cur.friends && !cur.doc) {
    add(main, h('p.crumb', h('a', { href: '#/groups' }, '← Groups')),
      h('div.empty', state.loaded.friendGroups ? "You're not in that friend group." : 'Loading…'));
    return;
  }
  if (!cur.fid || !cur.doc) {
    add(main, h('div.page-head', h('h1', 'Family box')),
      h('div.empty', state.loaded.family ? 'Join or start a family in Groups to share a family recipe box.' : 'Loading…'));
    return;
  }
  if (id) {
    const waiting = pendingIdOf(id);
    if (waiting) renderWaiting(main, waiting); else renderOne(main, id);
    return;
  }
  const items = familyBoxItems(watching.parts, cur.doc);
  // Todd (2026-12-02): what waits for the owner's approval comes first (top left), as faded tiles that open with Accept
  // and Reject; a member sees their own. Filters leave them in place, typed search text narrows them by title.
  const tiles = queue.loaded && queue.fid === cur.fid ? pendingTiles(queue.pending, items, queue.owner) : [];
  const marks = sharedMarksNow();
  const boxKey = cur.friends ? `friends:${cur.fid}` : 'family';
  // The same Recipes screen as My box and the groups (box_finder.js): every filter reads these tiles (the titles index
  // as a recipe, family_box.js tileRecipe) with your own stars and heart laid over them.
  renderBoxFinder(main, {
    boxKey, recipes: items.map((x) => tileRecipe(x, marks.get(familyMarkKey(cur.fid, x.key)))), loaded: watching.loaded,
    loading: `Loading the ${cur.word} box…`,
    empty: `Nothing in the ${cur.word} box yet. In your recipe box, Ctrl-click recipes (or Select all) and choose Add to ${cur.friends ? (cur.doc.name || 'the group') : 'family'}.`,
    card: (r) => card(r._item),
    first: (text) => matchingPending(tiles, text).map(waitingCard),
    // Groups make cookbooks too (Todd, 2026-12-01): any member, from the whole box or one tag.
    tools: [items.length ? h('a.btn.ghost.small', { href: `#/cookbook?box=${encodeURIComponent(boxKey)}` }, 'Make a cookbook') : null],
    above: [
      // Who added how many is on the group's page, not here (Todd, 2026-12-02: "on recipes page don't show how many
      // recipes everyone has added, I just mean in the groups page").
      h('p.muted', 'Open a recipe to look, then copy it into your box or a group.'),
      pendingPanel(),
    ],
    below: [after],
    // The owner's + also offers what waits for approval, as in the app.
    waiting: queue.owner && queue.fid === cur.fid ? queue.pending.length : 0,
    onWaiting: () => document.getElementById('approvals')?.scrollIntoView({ behavior: 'smooth', block: 'start' }),
  });
}

/** Your own marks on every family and group recipe, live (one watch for the visit); a change redraws the page. */
const allMarks = { uid: null, unsub: null, map: new Map() };
export function sharedMarksNow() {
  const me = uid();
  if (me && allMarks.uid !== me) {
    allMarks.unsub?.();
    Object.assign(allMarks, { uid: me, map: new Map() });
    allMarks.unsub = watchSharedMarks(me, (m) => { allMarks.map = m; changed(); });
  }
  return allMarks.map;
}

/** The owner's approval list, or a member's "N waiting". */
function pendingPanel() {
  if (!queue.loaded || !queue.pending.length) return null;
  if (!queue.owner) {
    return h('p.muted', `${queue.pending.length} of yours ${queue.pending.length === 1 ? 'is' : 'are'} waiting for the family owner's approval.`);
  }
  const rows = queue.pending.map((p) => h('li',
    h('label', h('input', { type: 'checkbox', checked: ui.picked.has(p.id) ? true : null,
      onchange: (e) => { if (e.target.checked) ui.picked.add(p.id); else ui.picked.delete(p.id); changed(); } }),
    ' ', h('strong', p.title), h('span.muted', ` from ${p.submittedByName}${p.move ? ' (moving it out of their box)' : ''}`))));
  const n = ui.picked.size;
  return h('section.panel', { id: 'approvals' },
    h('h2', `${queue.pending.length} waiting for your approval`),
    h('ul.plain', rows),
    h('div.row',
      h('button.btn.small', { disabled: n ? null : true, onclick: () => decide({ ids: [...ui.picked], approve: true }) }, `Approve ${n}`),
      h('button.btn.ghost.small', { disabled: n ? null : true, onclick: () => decide({ ids: [...ui.picked], approve: false }) }, `Decline ${n}`),
      h('button.btn.ghost.small', { onclick: () => decide({ all: true, approve: true }) }, 'Approve all'),
      h('button.btn.ghost.small', { onclick: async () => {
        if (await confirmDialog('Decline all?', `${queue.pending.length} recipes won't go into the family box. They stay in their senders' boxes.`, 'Decline all', true)) decide({ all: true, approve: false });
      } }, 'Decline all')));
}

async function decide(o) {
  if (queue.busy) return;
  queue.busy = true;
  let approved = 0; let declined = 0; const dups = [];
  try {
    for (let guard = 0; guard < 100; guard++) {
      const body = o.all ? { familyId: cur.fid, all: true, approve: o.approve } : { familyId: cur.fid, ids: o.ids.slice(guard * 150, guard * 150 + 150), approve: o.approve };
      if (!o.all && !body.ids.length) break;
      const r = await call('decideFamilyBoxPending', body);
      approved += r.approved || 0; declined += r.declined || 0; dups.push(...(r.duplicates || []));
      if (o.all && (!r.left || (r.approved || 0) + (r.declined || 0) + (r.duplicates || []).length === 0)) break;
    }
    ui.picked.clear();
    const bits = [];
    if (approved) bits.push(`${approved} added to the family box.`);
    if (declined) bits.push(`${declined} declined.`);
    if (dups.length) bits.push(`${dups.length} already there, not added again.`);
    toast(bits.join(' ') || 'Done.');
  } catch (e) {
    toast(errText(e));
  } finally {
    queue.busy = false;
    refreshPending();
  }
}

function card(x) {
  const mins = x.entry.m ? minutesText(x.entry.m) : null;
  // Your own heart and stars on it, as on My box's cards and the app's tiles (2026-12-02).
  const m = marksFrom(sharedMarksNow().get(familyMarkKey(cur.fid, x.key)));
  // Todd (2026-12-02): a long press (or right-click, the menu key, Shift+F10) is Add to day, as the app's long press on
  // a tile; offered where its page offers Add to meal plan (recipe.js mayPlan: while in a family that shares a plan).
  const wrap = (el) => (inFamilyShare() ? planOnHold(el, () => boxRecipeToPlan(x.key)) : el);
  return wrap(h('div.card-wrap',
    h('a.card', { href: `${cur.base}/${encodeURIComponent(x.key)}` },
      x.entry.ph ? familyPhotoInto(h('div.card-photo'), x.key, x.entry.t) : h('div.card-photo.photo-box', letterTile(x.entry.t)),
      h('div.card-text',
        h('div.card-title', { title: x.entry.t }, x.entry.t),
        h('div.card-meta', m.favorite ? h('span.fav', { title: 'Favorite' }, '♥') : null,
          m.rating ? h('span.stars', { title: 'Your stars' }, '★'.repeat(m.rating)) : null,
          h('span', x.addedByName), mins ? h('span', mins) : null)))));
}

/** The whole recipe behind a card, as its page builds it (the copy read before when there is one), for Add to day. */
async function boxRecipeToPlan(id) {
  const fid = cur.fid;
  let got = opened.get(id);
  if (!got?.fields) {
    const d = await call('familyBoxRecipe', { familyId: fid, id, photo: false });
    got = { fields: d?.recipe || null, tidy: d?.tidy || null, addedBy: d?.addedBy || null, addedByName: d?.addedByName || 'a member' };
    if (got.fields && fid === cur.fid) opened.set(id, got);
  }
  if (!got.fields) return null;
  const base = got.fields;
  return { ...base, id, photoRef: null, photo: typeof base.photo === 'string' && /^https?:\/\//.test(base.photo) ? base.photo : null,
    ...(got.tidy ? { tidy: got.tidy } : {}) };
}

/** A recipe waiting for approval: a faded tile with a badge, at the start of the grid. A change keeps its recipe's photo. */
function waitingCard(tile) {
  const mins = tile.minutes ? minutesText(tile.minutes) : null;
  const cur0 = tile.current;
  return h('div.card-wrap.waiting',
    h('a.card', { href: `${cur.base}/${encodeURIComponent(pendingKey(tile.pending.id))}`, 'aria-label': `${tile.title}, ${tile.badge}` },
      cur0?.entry?.ph ? familyPhotoInto(h('div.card-photo'), cur0.key, tile.title) : h('div.card-photo.photo-box', letterTile(tile.title)),
      h('div.card-text',
        h('div.card-title', { title: tile.title }, tile.title),
        h('div.card-meta', h('span.by', tile.byline), mins ? h('span', mins) : null))),
    h('span.waiting-badge', { 'aria-hidden': 'true' }, '◷ ', tile.badge));
}

/** #/familybox/pending:<id>: a waiting recipe (or the proposed version of a change), read only, with Accept and Reject
 *  for the owner (decideFamilyBoxPending for this one id). A member sees their own, with nothing to decide. */
function renderWaiting(main, id) {
  const back = h('p.crumb', h('a', { href: cur.base }, '← Family box'));
  if (!queue.loaded || queue.fid !== cur.fid) { add(main, back, h('div.empty', 'Loading…')); return; }
  const p = queue.pending.find((x) => x.id === id);
  if (!p) { add(main, back, h('div.empty', "That recipe isn't waiting for approval any more.")); return; }
  const items = familyBoxItems(watching.parts, cur.doc);
  const tile = pendingTiles([p], items, queue.owner)[0];
  const isEdit = p.edit === true;
  let got = openedWaiting.get(id);
  if (!got) {
    got = { loading: true };
    openedWaiting.set(id, got);
    call('familyBoxRecipe', { familyId: cur.fid, id, pending: true, photo: !!p.ph })
      .then((d) => openedWaiting.set(id, d?.pending === true && d.recipe
        ? { fields: d.recipe, edit: d.edit === true, photo: typeof d.photo === 'string' ? d.photo : null }
        : { old: true }),
      // An older server: a new recipe isn't in the box yet (not found); show the title, Accept and Reject still work.
      (e) => openedWaiting.set(id, /not.found|isn't (in|waiting)/i.test(String(e?.code || '') + String(e?.message || '')) ? { old: true } : { error: errText(e) }))
      .finally(changed);
  }
  // A change: the family box's current version too, to compare.
  const curItem = tile?.current || null;
  if (curItem && !opened.get(curItem.key)) {
    opened.set(curItem.key, { loading: true });
    call('familyBoxRecipe', { familyId: cur.fid, id: curItem.key, photo: false })
      .then((d) => opened.set(curItem.key, { fields: d?.recipe || null, addedBy: d?.addedBy || null, addedByName: d?.addedByName || 'a member' }),
        (e) => opened.set(curItem.key, { error: errText(e) }))
      .finally(changed);
  }
  const nowFields = curItem ? opened.get(curItem.key)?.fields || null : null;
  const sentFields = got.fields || null;
  const side = nowFields && sentFields ? waitingSide.get(id) || 'proposed' : 'proposed';
  const shown = side === 'current' ? nowFields : sentFields;
  const name = p.submittedByName || 'A member';
  const banner = queue.owner
    ? (isEdit ? `${name} changed this recipe. Accept to put the change in the family box.`
      : `${name} wants to add this to the family box.${p.move ? ' It leaves their own box once you accept.' : ''}`)
    : "Waiting for the family owner's approval. It joins the family box once it's approved.";
  const changes = isEdit && nowFields && sentFields ? pendingChanges(nowFields, sentFields) : [];
  const toggle = isEdit && nowFields && sentFields ? h('div.seg', { role: 'tablist' },
    ['proposed', 'current'].map((k) => h('button', {
      type: 'button', role: 'tab', class: side === k ? 'on' : '', 'aria-selected': side === k ? 'true' : 'false',
      onclick: () => { waitingSide.set(id, k); changed(); },
    }, k === 'proposed' ? 'Proposed' : 'Current'))) : null;
  let body;
  if (got.loading) body = h('div.empty', 'Loading…');
  else if (got.error) body = h('div.empty', got.error);
  else if (!shown) {
    body = h('article.recipe', h('h1', p.title),
      h('p.muted', queue.owner ? "The whole recipe can't be shown here yet. You can still accept or reject it." : "The whole recipe can't be shown here yet."));
  } else {
    const r = { ...shown, id };
    const photo = side === 'proposed' && got.photo
      ? h('div.hero-photo', h('img', { src: `data:image/jpeg;base64,${got.photo}`, alt: '' }))
      : curItem?.entry?.ph ? familyPhotoInto(h('div.hero-photo'), curItem.key, r.title, { lazy: false, size: 'medium' }) : h('div.hero-photo', letterTile(r.title));
    body = h('article.recipe',
      h('header.recipe-head', photo,
        h('div.recipe-title',
          h('h1', r.title || 'Untitled'),
          r.description ? h('p.lede', r.description) : null,
          h('p.meta', metaLine(r).join(' · ')),
          (r.tags || []).length ? h('p.tags', r.tags.map((t) => h('span.tag.soft', t))) : null,
          h('p.muted', side === 'current' ? 'In the family box now.' : tile?.byline || ''))),
      recipeBody(r));
  }
  const bar = queue.owner
    ? h('div.decide-bar', { role: 'group', 'aria-label': 'Accept or reject' },
      h('button.btn.ghost.danger-text', { type: 'button', disabled: queue.busy ? true : null, onclick: () => decideWaiting(p, false) }, '✕ Reject'),
      h('button.btn', { type: 'button', disabled: queue.busy ? true : null, onclick: () => decideWaiting(p, true) }, queue.busy ? 'Saving…' : '✓ Accept'))
    : h('div.decide-bar', h('span.muted', 'Only the family owner can accept or reject it.'));
  add(main, back,
    h('div.waiting-banner', h('strong', isEdit ? (queue.owner ? 'Changes waiting' : 'Waiting for approval') : (queue.owner ? 'Waiting for you' : 'Waiting for approval')), h('span', banner)),
    toggle,
    changes.length ? h('section.panel.changes', h('h2', 'What changed'), h('ul', changes.map((c) => h('li', c)))) : null,
    body, bar);
}

/** Accept or Reject one waiting recipe from its page (Reject asks first), then back to the box. */
async function decideWaiting(p, approve) {
  if (queue.busy) return;
  const isEdit = p.edit === true;
  if (!approve && !(await confirmDialog(isEdit ? 'Reject this change?' : 'Reject this recipe?',
    isEdit ? `The family box keeps its current version of ${p.title}.` : `${p.title} won't go into the family box. It stays in ${p.submittedByName || 'their'}'s own box.`,
    'Reject', true))) return;
  queue.busy = true;
  changed();
  try {
    const r = await call('decideFamilyBoxPending', { familyId: cur.fid, ids: [p.id], approve });
    if ((r?.duplicates || []).length) toast('Someone else added this recipe first, so it was not added again.');
    else if (approve) toast(isEdit ? 'Change accepted.' : `${p.title} is in the family box.`);
    else toast(isEdit ? 'Change rejected.' : `${p.title} was rejected.`);
    queue.pending = queue.pending.filter((x) => x.id !== p.id);
    ui.picked.delete(p.id);
    openedWaiting.delete(p.id);
    opened.delete(p.id);
    location.hash = cur.base;
  } catch (e) {
    toast(errText(e));
  } finally {
    queue.busy = false;
    refreshPending();
    changed();
  }
}

// Your own marks on the opened family recipe (users/{uid}/sharedMarks), live, and everyone else's (boxMarks).
const mine = { key: null, unsub: null, marks: NO_MARKS };
const others = new Map(); // id -> null (loading) | [{uid, name, rating, easeRating, favorite}]

function watchMine(key) {
  if (mine.key === key) return;
  mine.unsub?.();
  Object.assign(mine, { key, unsub: null, marks: NO_MARKS });
  if (!key || !uid()) return;
  mine.unsub = watchSharedMark(uid(), key, (data) => {
    if (mine.key !== key) return;
    mine.marks = marksFrom(data);
    changed();
  });
}

// Someone else signing in on this browser starts clean: not the last person's private marks, approval list or
// opened recipes (2026-12-12: they carried over when both were in the same family).
onUserChange(() => {
  allMarks.unsub?.();
  Object.assign(allMarks, { uid: null, unsub: null, map: new Map() }); // the same person signing in again watches afresh
  watch(null);
  watchMine(null);
  Object.assign(queue, { fid: null, owner: false, pending: [], loaded: false, busy: false });
  opened.clear();
  openedWaiting.clear();
  waitingSide.clear();
  others.clear();
});

function loadOthers(id) {
  if (others.has(id)) return;
  others.set(id, null);
  call('boxMarks', { box: 'family', boxId: cur.fid, recipeId: id })
    .then((d) => others.set(id, othersFrom(d)), () => others.set(id, []))
    .finally(changed);
}

/** Changes some of your marks: shown at once, kept privately, and the stars, face and heart shared with the family. */
function setMarks(id, key, patch, done) {
  const next = { ...mine.marks, ...patch };
  mine.marks = next;
  changed();
  saveSharedMark(uid(), key, marksEmpty(next) ? null : next, 'makeSecondsTotal' in patch || 'makeTimedCount' in patch)
    .then(() => { if (done) toast(done); })
    .catch(() => toast("Couldn't save. Check your connection and try again."));
  if ('rating' in patch || 'easeRating' in patch || 'favorite' in patch) {
    call('setBoxMarks', { box: 'family', boxId: cur.fid, recipeId: id, rating: next.rating, easeRating: next.easeRating, favorite: next.favorite })
      .catch(() => {});
  }
}

function renderOne(main, id) {
  const head = h('p.crumb', h('a', { href: cur.base }, cur.friends ? `← ${cur.doc?.name || 'Friend group'}` : '← Family box'));
  const got = opened.get(id);
  if (!got) {
    opened.set(id, { loading: true });
    call('familyBoxRecipe', { familyId: cur.fid, id, photo: false })
      // Its Tidy up flags too (2026-12-02), so a copy carries them.
      .then((d) => opened.set(id, { fields: d?.recipe || null, tidy: d?.tidy || null, addedBy: d?.addedBy || null, addedByName: d?.addedByName || 'a member' }),
        // Bug hunt p4 (2026-12-03, the app's FamilyBoxRecipeScreen): only the server saying it is gone (not found, or
        // not yours to read) makes it "not available"; out of reach, the tile stays with why and Try again.
        (e) => opened.set(id, recipeGone(e) ? { error: errText(e) } : { unreached: navigator.onLine === false ? 'offline' : 'failed' }))
      .finally(changed);
  }
  if (!got || got.loading) { add(main, head, openingPage(id)); return; }
  if (got.unreached) { add(main, head, openingPage(id, got.unreached)); retryWhenOnline(id, got.unreached); return; }
  if (got.error || !got.fields) { add(main, head, h('div.empty', got.error || 'This recipe is not available.')); return; }
  const base = got.fields;
  const key = familyMarkKey(cur.fid, id);
  watchMine(key);
  loadOthers(id);
  const m = mine.key === key ? mine.marks : NO_MARKS;
  // Todd (2026-12-01): the same page as your own recipe, with your own marks on the family's copy (the app's
  // SharedMarkKeys.apply). Only an http(s) photo of its own is kept; the family box photo comes from its tile.
  const r = { ...base, id, photoRef: null, photo: typeof base.photo === 'string' && /^https?:\/\//.test(base.photo) ? base.photo : null,
    rating: m.rating, easeRating: m.easeRating, favorite: m.favorite, notes: m.notes, cookedCount: 0,
    // The cook history the person brought when they moved it in (2026-12-02: "move everything"): "Made 3 times".
    ...cookHistoryOf(m),
    // Its Tidy up flags, so planning it shares them in the snapshot (2026-12-02).
    ...(got.tidy ? { tidy: got.tidy } : {}) };
  const same = [...state.recipes.values()].some((x) => fingerprint(x) === fingerprint(base));
  const entry = familyBoxItems(watching.parts, cur.doc).find((x) => x.key === id)?.entry;
  const btn = h('button.btn.ghost', { type: 'button', onclick: () => copyTo(id, btn, !!entry?.ph, base, got.tidy, marksEmpty(m) ? null : m) }, 'Copy to…');
  const canChange = got.addedBy === uid() || familyOwner(cur.doc) === uid();
  recipePage(main, r, {
    back: [cur.base, cur.friends ? `← ${cur.doc?.name || 'Friend group'}` : '← Family box'],
    photo: entry?.ph ? familyPhotoInto(h('div.hero-photo'), id, r.title, { lazy: false, size: 'medium' }) : null,
    byline: `In ${cur.friends ? (cur.doc?.name || 'the group box') : 'the family box'}, added by ${got.addedByName}.${same ? ' My box already has this recipe.' : ''}`,
    setMarks: (patch, done) => setMarks(id, key, patch, done),
    others: others.get(id) ?? null,
    canChange,
    edit: () => editFamily(id, base),
    // Simplify on this page (the app's saveSimplified): to the box, the owner's straight in, a member's for approval.
    saveSimplified: (steps) => saveSimplified(id, base, steps),
    // Optional ingredients' switches (2026-12-07, the app's saveIngredients): to the box like an edit.
    saveIngredients: (ingredients) => saveIngredients(id, base, ingredients),
    remove: () => remove(id),
    removeLabel: cur.friends ? 'Remove from the group box' : 'Remove from family recipes',
    actions: [btn],
  });
}

/**
 * Faster recipe pages (Todd, 2026-12-02: "it's taking a long time to load stuff"; the app's FamilyBoxRecipeScreen):
 * while the recipe comes from the server, the page already shows what the box's titles know, its photo (asked for now,
 * not after the recipe), title, time, servings and who added it, instead of a bare "Loading…". Nothing more is read.
 */
function openingPage(id, unreached = null) {
  const item = familyBoxItems(watching.parts, cur.doc).find((x) => x.key === id);
  const why = unreached ? UNREACHED_WORDS[unreached] : null;
  const failed = why ? h('div.load-failed', { role: 'status' },
    h('strong', why.title), h('p.muted', why.body),
    h('button.btn.ghost', { type: 'button', onclick: () => tryAgain(id) }, 'Try again')) : null;
  if (!item) return failed || h('div.empty', 'Loading…');
  const r = tileRecipe(item);
  return h('article.recipe', { 'aria-busy': why ? null : 'true' },
    h('header.recipe-head',
      item.entry.ph ? familyPhotoInto(h('div.hero-photo'), id, r.title, { lazy: false, size: 'medium' }) : h('div.hero-photo', letterTile(r.title)),
      h('div.recipe-title',
        h('h1', r.title),
        h('p.meta', metaLine(r).join(' · ')),
        h('p.muted', openingByline(item, cur.friends ? (cur.doc?.name || 'the group box') : 'the family box')),
        failed || h('p.muted', { role: 'status' }, 'Loading the recipe…'))));
}

/** What the page says when only the tile could be shown (the app's UNREACHED_WORDS, FamilyParts.tsx). */
const UNREACHED_WORDS = {
  offline: { title: "You're offline.", body: "This recipe hasn't been loaded yet. It opens once you're back online." },
  failed: { title: "Couldn't load the rest of this recipe.", body: "Can't reach Coquina right now. Check the connection and try again." },
};

/** Not found, or not yours to read (the app's familyRecipeGone). */
function recipeGone(e) {
  const code = String(e?.code || '').replace(/^functions\//, '');
  return code === 'not-found' || code === 'permission-denied';
}

function tryAgain(id) {
  opened.delete(id);
  changed();
}

/** Offline: asks again by itself once the browser is back online (once per recipe shown). */
let onlineFor = null;
function retryWhenOnline(id, unreached) {
  if (unreached !== 'offline' || onlineFor === id) return;
  onlineFor = id;
  addEventListener('online', () => {
    if (onlineFor !== id) return;
    onlineFor = null;
    if (opened.get(id)?.unreached) tryAgain(id);
  }, { once: true });
}

/** Edit in place (the adder or the owner): the owner's change goes straight in, the adder's waits for the owner. */
async function editFamily(id, base) {
  const res = await editRecipeDialog(base);
  if (!res) return;
  try {
    const d = await call('updateFamilyBoxRecipe', { familyId: cur.fid, id, fields: { ...recipeForFamily(base).fields, ...res } });
    if (d?.outcome === 'updated') {
      opened.delete(id);
      changed();
      toast(`Saved to the ${cur.word} box.`);
    } else {
      refreshPending();
      toast("Sent to the family's owner for approval.");
    }
  } catch (e) {
    toast(errText(e));
  }
}

/** The new simplified steps to the box (updateFamilyBoxRecipe, as an edit); answers what to tell the person. */
async function saveSimplified(id, base, steps) {
  const fid = cur.fid;
  const boxName = cur.friends ? (cur.doc?.name || 'the group box') : 'the family box';
  try {
    const d = await call('updateFamilyBoxRecipe', simplifiedToBoxRequest(fid, id, base, steps));
    if (d?.outcome === 'updated') {
      const got = opened.get(id);
      if (got?.fields && cur.fid === fid) got.fields = { ...got.fields, simplifiedSteps: steps };
    } else if (cur.fid === fid) {
      refreshPending();
    }
    return simplifiedToBoxMessage(d?.outcome, boxName);
  } catch {
    return simplifiedToBoxFailed(boxName);
  }
}

/** The switched ingredients to the box (updateFamilyBoxRecipe, as an edit); what to tell the person, or null. */
async function saveIngredients(id, base, ingredients) {
  const fid = cur.fid;
  const boxName = cur.friends ? (cur.doc?.name || 'the group box') : 'the family box';
  try {
    const d = await call('updateFamilyBoxRecipe', { familyId: fid, id, fields: { ...recipeForFamily(base).fields, ingredients } });
    if (d?.outcome === 'updated') {
      const got = opened.get(id);
      if (got?.fields && cur.fid === fid) got.fields = { ...got.fields, ingredients };
      return null;
    }
    if (cur.fid === fid) refreshPending();
    return "Sent to the family's owner for approval.";
  } catch {
    return `Switched here, but it couldn't be saved to ${boxName}.`;
  }
}

async function remove(id) {
  const ok = await confirmDialog(`Remove from ${cur.friends ? 'the group box' : 'family recipes'}?`, `It leaves the ${cur.word} box for everyone. Copies people already made stay in their boxes.`, 'Remove', true);
  if (!ok) return;
  try {
    await call('removeFromFamilyBox', { familyId: cur.fid, ids: [id] });
    toast(`Removed from the ${cur.word} box.`);
    location.hash = cur.base;
  } catch (e) {
    toast(errText(e));
  }
}

/** Copy to… (Todd, 2026-12-01): My box (photo too) or one of your groups. Skips a box that already has it.
 *  Todd (2026-12-02): "pull flags and everything as-is (keep original, keep changes)": the copy is the recipe as it
 *  stands, with its Tidy up flags ([tidy]); a My box copy also keeps your own marks on it ([marks]). */
async function copyTo(id, btn, withPhoto, fields, tidy = null, marks = null) {
  const here = cur.friends ? { friends: cur.fid } : 'family';
  const back = cur.friends ? cur.fid : null;
  const key = await pickDestination(here);
  if (!key) return;
  if (key === 'mine') {
    if (inMyBox(fields)) { toast('My box already has this recipe, so it was skipped.'); return; }
    await pull(id, btn, withPhoto, marks);
    return;
  }
  btn.disabled = true;
  btn.textContent = 'Copying…';
  try {
    // The family box or a friend group's box (2026-12-01): through Add, as from My box.
    if (key === 'family' || key.startsWith('friends:')) {
      const target = key === 'family' ? null : key.slice('friends:'.length);
      // Its photo comes along from this box (Todd, 2026-12-01: "make sure friend groups see the pictures too").
      const copy = { ...copiedFields(fields, Date.now(), { tidy }), _fromBox: { familyId: cur.fid, id } };
      toast(await addFieldsToFamily([copy], null, target));
      useBox(back);
      return;
    }
    toast(await copyToGroup(key.slice('group:'.length), fields, tidy));
  } catch (e) {
    if (!e?.handled) toast(errText(e));
  } finally {
    btn.disabled = false;
    btn.textContent = 'Copy to…';
  }
}

async function pull(id, btn, withPhoto, marks = null) {
  btn.disabled = true;
  btn.textContent = 'Copying…';
  try {
    // A photo can only be kept in the account (not "saved in this browser"), so it is asked for only then.
    const photo = withPhoto && !state.browserSaving;
    const d = await call('familyBoxRecipe', { familyId: cur.fid, id, photo });
    const fields = copiedFields(d?.recipe, Date.now(), { tidy: d?.tidy || null, marks });
    const mine = await createDoc(uid(), 'recipes', fields);
    if (photo && typeof d?.photo === 'string') {
      const ref = await backUpPulledPhoto(uid(), mine, d.photo);
      if (ref) await pushFields(uid(), 'recipes', mine, { photoRef: ref });
    }
    toast('Copied to My box.');
    location.hash = `#/recipe/${encodeURIComponent(mine)}`;
  } catch (e) {
    btn.disabled = false;
    btn.textContent = 'Copy to…';
    if (!e?.handled) toast(errText(e));
  }
}

/** Leaving: every family recipe the person doesn't already have, into their own box (no photos). Returns how many.
 *  Each as it stands, with its Tidy up flags and the person's own marks on it (2026-12-02, as the app copies them). */
export async function copyAllFamilyRecipes(onProgress, groupId = null) {
  useBox(groupId);
  // fingerprint -> the recipe in My box that has it (one already there, or the copy made here).
  const have = new Map([...state.recipes.values()].map((r) => [fingerprint(r), r.id]));
  const myMarks = await readSharedMarks(uid());
  const back = []; // [box id, My box id]: the person's own plan names these once they leave (plan_follow.js)
  let after = null; let copied = 0;
  do {
    const page = await call('familyBoxExport', after ? { familyId: cur.fid, after } : { familyId: cur.fid });
    for (const x of page?.recipes || []) {
      const fp = fingerprint(x.fields);
      if (have.has(fp)) { back.push([x.id, have.get(fp)]); continue; }
      const m = marksFrom(myMarks.get(familyMarkKey(cur.fid, x.id)));
      const id = await createDoc(uid(), 'recipes', copiedFields(x.fields, Date.now(), { tidy: x.tidy || null, marks: marksEmpty(m) ? null : m }));
      have.set(fp, id);
      back.push([x.id, id]);
      copied++;
      onProgress?.(copied);
    }
    after = page?.next || null;
  } while (after);
  await followCopies(back, planIo()).catch(() => {});
  return copied;
}

/** Every recipe in the family box (or friend group [groupId]'s), for a cookbook (Todd, 2026-12-01: groups make
 *  cookbooks too). Read through the export pages, so a big box is a few calls; the photos come later through
 *  familyPhotoUrl, one batch per 12. Each recipe carries _familyId for that. Nobody's marks: the server keeps them out. */
export async function familyBoxRecipes(groupId = null, onProgress) {
  const fid = groupId || state.familyId;
  if (!fid) return [];
  const out = [];
  let after = null;
  do {
    const page = await call('familyBoxExport', after ? { familyId: fid, after } : { familyId: fid });
    for (const x of page?.recipes || []) {
      const f = x?.fields;
      if (!f || typeof x.id !== 'string') continue;
      out.push({ ...f, id: x.id, photoRef: null, notes: '', _familyId: fid });
    }
    onProgress?.(out.length);
    after = page?.next || null;
  } while (after);
  return out;
}

/** The current family's box as {id, title} (the plan's quick add searches it), watching its index while asked;
 *  [] until it has loaded. */
export function familyBoxTitles() {
  useBox(null);
  watch(cur.fid);
  if (!cur.fid || watching.fid !== cur.fid) return [];
  return familyBoxItems(watching.parts, cur.doc).map((x) => ({ id: x.key, title: x.entry?.t || '' }));
}

/** The current family's box as finder recipes (tileRecipe, your own marks laid over), for the meal plan's Recipes list
 *  (Todd, 2026-12-08: "meal plan search didn't know I was in family recipes"); [] until it has loaded. */
export function familyBoxTiles() {
  useBox(null);
  watch(cur.fid);
  if (!cur.fid || watching.fid !== cur.fid) return [];
  const marks = sharedMarksNow();
  return familyBoxItems(watching.parts, cur.doc).map((x) => tileRecipe(x, marks.get(familyMarkKey(cur.fid, x.key))));
}

/** Whether recipe [id] is in the current family's box (the plan opens it there). */
export function inFamilyBox(id) {
  return familyBoxTitles().some((x) => x.id === id);
}

/** One recipe of the current family's box, whole (familyBoxRecipe), with its id there; null when it can't be read. */
export async function familyBoxRecipe(id) {
  const fid = state.familyId;
  if (!fid) return null;
  const d = await call('familyBoxRecipe', { familyId: fid, id, photo: false });
  return d?.recipe ? { ...d.recipe, id, photoRef: null, ...(d.tidy ? { tidy: d.tidy } : {}) } : null;
}

/** Starts reading a box's titles without showing it (the friend group page asks how many before Leave). */
export function watchBoxOf(groupId = null) {
  useBox(groupId);
  watch(cur.fid);
}

/** Who added how many recipes to this box, for the members list (uid -> count); null until the titles have loaded, so
 *  nothing is shown rather than a wrong "No recipes yet". Starts watching the box, and the page redraws on arrival. */
export function boxMemberCounts(groupId = null) {
  useBox(groupId);
  watch(cur.fid);
  return cur.fid && watching.fid === cur.fid && watching.loaded ? boxCountsByAdder(watching.parts) : null;
}

/** How many family recipes there are now (for the leave question). */
export function familyBoxCount(groupId = null) {
  useBox(groupId);
  return familyBoxItems(watching.fid === cur.fid ? watching.parts : [], cur.doc).length;
}

/**
 * My box > Add to… / Move to… into the family's box, or friend group [groupId]'s (2026-12-02, the app's FamilyBox.add):
 * the picked recipes through addToFamilyBox, 40 a call. Returns {added, updated, pending, duplicates: [title], failed,
 * photoKept: [title], gone: [own id], moved: 0} for box_send.js sendSummary; the caller takes [gone] out of My box (and
 * counts [moved]). A Move never takes out a recipe whose photo is only on a phone ([o.onlyHere]): the website can't
 * send it. A family member's move waits for the owner: remembered in this browser under the same key as a waiting
 * import, so it leaves My box once approved (settled where the family box reads what waits).
 */
export async function sendToBox(recipes, onProgress, groupId = null, { move = false, onlyHere = () => false } = {}) {
  useBox(groupId);
  const fid = cur.fid;
  const sum = { added: 0, updated: 0, pending: 0, failed: 0, duplicates: [], photoKept: [], gone: [], goneTo: [], moved: 0 };
  const waiting = {};
  for (let at = 0; at < recipes.length; at += 40) {
    const batch = recipes.slice(at, at + 40);
    let d;
    try {
      d = await call('addToFamilyBox', { familyId: fid, recipes: batch.map((r) => ({ ...recipeForFamily(r), move: move && !onlyHere(r) })) });
    } catch (e) {
      sum.failed += recipes.length - at;
      if (sum.added + sum.updated + sum.pending + sum.duplicates.length === 0) throw e;
      break;
    }
    batch.forEach((r, k) => {
      const x = (d?.results || [])[k] || {};
      const safe = !onlyHere(r);
      if (x.outcome === 'added') sum.added++;
      else if (x.outcome === 'updated') sum.updated++;
      else if (x.outcome === 'pending') {
        sum.pending++;
        if (move && safe && x.id) waiting[x.id] = r.id;
      } else if (x.outcome === 'duplicate') sum.duplicates.push(r.title);
      else sum.failed++;
      if (move && (x.outcome === 'added' || x.outcome === 'updated')) {
        if (safe) {
          sum.gone.push(r.id);
          if (x.id) sum.goneTo.push([r.id, x.id]);
        } else sum.photoKept.push(r.title);
      }
    });
    onProgress?.(Math.min(at + 40, recipes.length), recipes.length);
  }
  if (Object.keys(waiting).length) {
    const key = `coquina.importMoves.${uid()}.${fid}`;
    try { localStorage.setItem(key, JSON.stringify({ ...JSON.parse(localStorage.getItem(key) || '{}'), ...waiting })); } catch { /* storage off: it stays */ }
  }
  refreshPending();
  // The plan follows the moved recipes to the box, while the own copies are still there (the caller deletes them).
  if (sum.goneTo.length) await followPlanMoves(sum.goneTo, fid).catch(() => {});
  return sum;
}
