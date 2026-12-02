// Family recipe box (Todd, 2026-12-01): the pure half, shared by the page and its tests. Twin of the app's
// coquina-app packages/core/src/family/familyBox.ts. The family's own box: the titles are at
// families/{fid}/familyBoxIndex/{b<prefix>} = {bucket, entries: [{i, t, tg?, m?, s?, ph?, by}], at, v: 4} (buckets by id
// prefix, functions/lib/boxIndex.js; before v 4 numbered parts {part, entries}); readers take every doc's entries, one
// per id. Everything else goes through the callables in firebase/functions/familyRecipes.js.
import { newRecipeFields } from './model.js';

/** Every family recipe, by title: [{key, entry, addedByName}]. */
export function familyBoxItems(parts, family) {
  const names = new Map();
  for (const [uid, m] of Object.entries((family && family.members) || {})) names.set(uid, (m && m.name) || 'Member');
  const out = [];
  const seen = new Set();
  for (const p of parts || []) {
    for (const e of Array.isArray(p && p.entries) ? p.entries : []) {
      if (!e || typeof e.i !== 'string' || typeof e.t !== 'string' || !e.t.trim() || seen.has(e.i)) continue;
      seen.add(e.i);
      out.push({ key: e.i, entry: e, addedByName: names.get(e.by) || 'a former member' });
    }
  }
  return out.sort((a, b) => a.entry.t.localeCompare(b.entry.t, undefined, { sensitivity: 'base' }) || (a.key < b.key ? -1 : 1));
}

/**
 * A shared-box item as a recipe the finder (filters.js) reads, the web twin of the app's FamilyBoxLists.tileRecipe:
 * title, tags, courses (c), ease (e), protein (p), minutes, servings and ingredient names from the titles index
 * (functions/familyRecipes.js entryOf, index v3). Todd (2026-12-01): "make Me, Family and Group the exact same, you're
 * literally just switching boxes". An index written before v3 has no c/e/p; course tags still count.
 */
export function tileRecipe(item, marks = null) {
  const e = item.entry;
  const at = Number.isFinite(e.a) ? e.a : 0;
  const r = {
    id: item.key, title: e.t, tags: Array.isArray(e.tg) ? e.tg : [], courses: Array.isArray(e.c) ? e.c : [],
    easeRating: Number.isInteger(e.e) ? e.e : null, protein: typeof e.p === 'string' && e.p ? e.p : null,
    totalMinutes: Number.isFinite(e.m) ? e.m : null, servings: Number.isFinite(e.s) ? e.s : null,
    ingredients: (Array.isArray(e.g) ? e.g : []).map((name) => ({ raw: name, name })),
    createdAt: at, updatedAt: at, favorite: false, rating: null, cookedCount: 0, _item: item,
  };
  return marks ? withMarks(r, marks) : r;
}

/** The byline a box recipe's page shows, from its titles entry alone (while the recipe itself is on its way): the same
 *  words as the page once it has come ("In the family box, added by Ann."). */
export function openingByline(item, where) {
  return `In ${where}, added by ${item.addedByName}.`;
}

/** The person's own marks on a shared recipe (stars, ease face, heart) laid over it, as the app's SharedMarkKeys.apply,
 *  and the cook history they brought with it when they moved it in (2026-12-02). */
export function withMarks(r, marks) {
  const m = marksFrom(marks);
  return { ...r, favorite: m.favorite, rating: m.rating ?? r.rating ?? null, easeRating: m.easeRating ?? r.easeRating ?? null, ...cookHistoryOf(m) };
}

/** The members and how many family recipes each added (null = none yet). */
export function familyBoxMembers(parts, family) {
  const counts = new Map();
  for (const x of familyBoxItems(parts, family)) if (x.entry.by) counts.set(x.entry.by, (counts.get(x.entry.by) || 0) + 1);
  return Object.entries((family && family.members) || {})
    .map(([uid, m]) => ({ uid, name: (m && m.name) || 'Member', count: counts.has(uid) ? counts.get(uid) : null }))
    .sort((a, b) => a.name.localeCompare(b.name));
}

/** Recipes per adder in a box's titles (uid -> count; someone who added none is absent). Todd (2026-12-01): "show the
 *  number of recipes they added to the group". The index holds only recipes in the box: none deleted, and none still
 *  waiting for the family owner's approval (those sit in a separate pending list). Twin of the app's countByAdder. */
export function boxCountsByAdder(parts) {
  const counts = new Map();
  for (const x of familyBoxItems(parts, null)) if (x.entry.by) counts.set(x.entry.by, (counts.get(x.entry.by) || 0) + 1);
  return counts;
}

/** Recipes per sharer in a Cooking Class: its shared-recipe docs by ownerUid (an unshared recipe is deleted). */
export function sharedCountsByOwner(recipes) {
  const counts = new Map();
  for (const r of recipes || []) if (r && typeof r.ownerUid === 'string' && r.ownerUid) counts.set(r.ownerUid, (counts.get(r.ownerUid) || 0) + 1);
  return counts;
}

/** The muted words beside a member: "12 recipes", "1 recipe", "No recipes yet". */
export function memberRecipeCountText(n) {
  return n > 0 ? `${n} recipe${n === 1 ? '' : 's'}` : 'No recipes yet';
}

// Tidy up's flags on a recipe (coquina-app packages/core/src/tidy/tidyMarks.ts): {cleanup, organize, simplify,
// simplify_aggressive, simplify_further: epoch ms}, the recipe's own `tidy` field. The website has no Tidy up, but a copy
// carries them (Todd, 2026-12-02: "pulls into or from your own box should pull flags and everything as-is").
export const TIDY_TOOLS = ['cleanup', 'organize', 'simplify', 'simplify_aggressive', 'simplify_further'];

/** A flags value -> {tool: ms} with only the known tools (a `true` counts as time 1, as the app reads it), or null. */
export function cleanTidy(v) {
  if (!v || typeof v !== 'object' || Array.isArray(v)) return null;
  const out = {};
  for (const t of TIDY_TOOLS) {
    const x = v[t];
    if (typeof x === 'number' && Number.isFinite(x) && x > 0) out[t] = Math.trunc(x);
    else if (x === true) out[t] = 1;
  }
  return Object.keys(out).length ? out : null;
}

/** The source for newRecipeFields: a family recipe as the person's own, none of anyone's marks. */
export function pulledSource(fields) {
  const f = fields || {};
  const web = typeof f.photo === 'string' && /^https?:\/\//.test(f.photo) ? f.photo : null;
  return {
    title: f.title, description: f.description, photo: web, prepMinutes: f.prepMinutes, cookMinutes: f.cookMinutes,
    totalMinutes: f.totalMinutes, servings: f.servings, yieldText: f.yieldText, sourceUrl: f.sourceUrl,
    sourceName: f.sourceName, ingredients: Array.isArray(f.ingredients) ? f.ingredients : [],
    steps: Array.isArray(f.steps) ? f.steps : [], tags: Array.isArray(f.tags) ? f.tags : [],
    courses: Array.isArray(f.courses) ? f.courses : [], notes: '',
  };
}

/**
 * A copy of a recipe for another box, exactly as it stands (Todd, 2026-12-02: "pulls into or from your own box should
 * pull flags and everything as-is (keep original, keep changes)"; twin of the app's FamilyBoxLists.pulledCopy): every
 * field of the recipe, the original steps beside the simplified ones (simplifiedSteps), Todd's protein, and its Tidy up
 * flags ([tidy], else the recipe's own `tidy`). Nobody's marks, unless [marks] (the copier's own stars, face, heart and
 * notes on it, for a copy into their own box). New fields of a new recipe ([now]).
 */
export function copiedFields(fields, now, { tidy, marks } = {}) {
  const f = fields || {};
  const out = newRecipeFields(pulledSource(f), now);
  if (Array.isArray(f.simplifiedSteps)) out.simplifiedSteps = f.simplifiedSteps;
  if (typeof f.protein === 'string' && f.protein) out.protein = f.protein;
  if (marks) {
    const star = (v) => (Number.isInteger(v) && v >= 1 && v <= 5 ? v : null);
    out.rating = star(marks.rating);
    if (star(marks.easeRating) !== null) out.easeRating = marks.easeRating;
    out.favorite = marks.favorite === true;
    out.notes = typeof marks.notes === 'string' ? marks.notes : '';
    // The cook history a move into the box brought (2026-12-02) comes back with the copy.
    Object.assign(out, cookHistoryOf(marksFrom(marks)));
  }
  const t = cleanTidy(tidy === undefined ? f.tidy : tidy);
  if (t) out.tidy = t;
  return out;
}

/** The person's own recipe as sent to addToFamilyBox (the server drops their own marks again). Its Tidy up flags go
 *  beside the fields (2026-12-02), as the app sends them, so the family box knows what was done to it. */
export function recipeForFamily(r) {
  const fields = {};
  for (const [k, v] of Object.entries(r || {})) if (k !== 'id' && k !== '_ts' && k !== '_m' && k !== '_fromBox' && k !== 'tidy' && v !== undefined) fields[k] = v;
  const out = { fields, photoRef: typeof r.photoRef === 'string' ? r.photoRef : null, move: false };
  // Its id in My box (2026-12-02): on a Move, the server moves the person's Rate answers on it along with their marks
  // and cook history (functions/lib/moveCarry.js). An Add ignores it.
  if (r && typeof r.id === 'string' && /^[A-Za-z0-9_-]{1,128}$/.test(r.id) && !r._fromBox) out.ownId = r.id;
  // A copy from another family or friend group box (2026-12-01): the server brings that box's photo along.
  if (r && r._fromBox) out.fromBox = r._fromBox;
  const tidy = cleanTidy(r && r.tidy);
  if (tidy) out.tidy = tidy;
  return out;
}

const norm = (s) => String(s || '').toLowerCase().normalize('NFKD').replace(/[̀-ͯ]/g, '')
  .replace(/[^a-z0-9]+/g, ' ').trim();

/** Same recipe? The server's rule (familyRecipes.js fingerprintOf), to skip ones a person has when copying all. */
export function fingerprint(r) {
  const title = norm(r && r.title);
  const u = typeof (r && r.sourceUrl) === 'string' ? /^https?:\/\/([^/?#]+)([^?#]*)/i.exec(r.sourceUrl) : null;
  if (u) return `u|${title}|${`${u[1].replace(/^www\./i, '')}${u[2].replace(/\/+$/, '')}`.toLowerCase()}`;
  const names = [...new Set((Array.isArray(r && r.ingredients) ? r.ingredients : []).map((i) => {
    if (typeof i === 'string') return norm(i).replace(/\b\d+\b/g, '').replace(/\s+/g, ' ').trim();
    if (i && typeof i.name === 'string' && i.name.trim()) return norm(i.name);
    return norm(i && i.raw).replace(/\b\d+\b/g, '').replace(/\s+/g, ' ').trim();
  }).filter(Boolean))].sort();
  return `i|${title}|${names.join(',')}`;
}

// Your own marks on a family recipe (Todd, 2026-12-01: the family recipe page shows your own voting, everyone else's
// at the bottom). The app's SharedMarks (coquina-app packages/core/src/family/sharedMarks.ts): kept privately at
// users/{uid}/sharedMarks/{key}; the stars, face and heart (never notes) also go to setBoxMarks so the family sees them.

/** The sharedMarks doc id of a family recipe, as the app names it. */
export const familyMarkKey = (fid, id) => `f_${fid}_${id}`;

export const NO_MARKS = Object.freeze({ rating: null, easeRating: null, favorite: false, notes: '' });

const star = (v) => (Number.isInteger(v) && v >= 1 && v <= 5 ? v : null);

const count = (v) => (Number.isFinite(v) && v > 0 ? Math.trunc(v) : 0);

/** The cook history on marks (cookedCount, and the make-time pair), only what is there: {} for none. The server puts it
 *  there when a recipe is moved into the box (functions/lib/moveCarry.js); the app's SharedMarkKeys.from reads it too. */
export function cookHistoryOf(m) {
  const out = {};
  if (count(m && m.cookedCount) > 0) out.cookedCount = count(m.cookedCount);
  if (count(m && m.makeSecondsTotal) > 0 && count(m && m.makeTimedCount) > 0) {
    out.makeSecondsTotal = count(m.makeSecondsTotal);
    out.makeTimedCount = count(m.makeTimedCount);
  }
  return out;
}

/** A sharedMarks doc as marks (anything unusable reads as no mark). Notes up to the rules' 100000 characters (a moved
 *  recipe's notes come whole); the cook history a move brought, when there. */
export function marksFrom(o) {
  if (!o || typeof o !== 'object') return NO_MARKS;
  return { rating: star(o.rating), easeRating: star(o.easeRating), favorite: o.favorite === true,
    notes: typeof o.notes === 'string' ? o.notes.slice(0, 100000) : '', ...cookHistoryOf(o) };
}

/** Nothing left to keep: no stars, face, heart or notes, and no cook history (the doc may go). */
export const marksEmpty = (m) => m.rating === null && m.easeRating === null && !m.favorite && !String(m.notes || '').trim()
  && !count(m.cookedCount) && !count(m.makeTimedCount);

/** boxMarks' answer as rows: [{uid, name, rating, easeRating, favorite}] (an empty list for anything else). */
export function othersFrom(d) {
  const people = Array.isArray(d && d.people) ? d.people : [];
  return people.filter((p) => p && typeof p.uid === 'string')
    .map((p) => ({ uid: p.uid, name: typeof p.name === 'string' ? p.name : 'Member', rating: star(p.rating), easeRating: star(p.easeRating), favorite: p.favorite === true }));
}

// A Cooking Class recipe (2026-12-01): your stars are your vote (groups/{g}/recipes/{id}/ratings/{uid}); the face,
// heart and notes are your own marks, as for a family recipe.

/** The sharedMarks doc id of a group recipe, as the app names it. */
export const groupMarkKey = (gid, id) => `g_${gid}_${id}`;

/** The ratings docs as uid -> stars (1..5 only). */
export function votesFrom(docs) {
  const m = new Map();
  for (const [u, d] of docs) if (star(d && d.stars) !== null) m.set(u, d.stars);
  return m;
}

/** The group's average of [votes] (a Map uid -> stars), or null with none. */
export function groupAverage(votes) {
  const vs = [...votes.values()];
  return vs.length ? vs.reduce((a, b) => a + b, 0) / vs.length : null;
}

/** Everyone else's row: their vote from the ratings, face and heart from boxMarks; current members only, best first. */
export function groupOthers(rows, votes, names, me) {
  const by = new Map();
  for (const p of rows || []) if (p.uid !== me && names.has(p.uid)) by.set(p.uid, { ...p, name: names.get(p.uid) });
  for (const [u, v] of votes) {
    if (u === me || !names.has(u)) continue;
    by.set(u, { uid: u, name: names.get(u), easeRating: null, favorite: false, ...by.get(u), rating: v });
  }
  return [...by.values()].map((p) => ({ ...p, rating: votes.get(p.uid) ?? null }))
    .sort((a, b) => (b.rating || 0) - (a.rating || 0) || a.name.localeCompare(b.name));
}

// ------------------------------------------------------------------------------------------------ Simplify on a shared recipe
// The recipe page's Simplify (Todd, 2026-12-02: "AI features should come to the website") on a family box or friend
// group recipe goes to the box, as the app's FamilyBoxRecipeScreen.saveSimplified: the recipe as it stands with the
// new simplified steps, through updateFamilyBoxRecipe (the owner's change goes straight in, a member's waits for the
// owner). Its Tidy up flags are left as they are (the app's single-recipe Simplify sets none).

/** The updateFamilyBoxRecipe request: the whole recipe (as recipeForFamily sends it) with [simplifiedSteps]. */
export function simplifiedToBoxRequest(familyId, id, base, simplifiedSteps) {
  return { familyId, id, fields: { ...recipeForFamily(base).fields, simplifiedSteps } };
}

/** What the app says after it ([boxName]: 'the family box', or the friend group's name). */
export function simplifiedToBoxMessage(outcome, boxName) {
  return outcome === 'updated' ? `Simplified steps saved to ${boxName}.` : "Simplified steps sent to the family's owner for approval.";
}

export const simplifiedToBoxFailed = (boxName) => `Simplified here, but they couldn't be saved to ${boxName}.`;

/**
 * Pure: which of this browser's waiting imports have settled (Todd, 2026-12-02, parity with the app's PendingMoves). A
 * member's recipe imported into the family box waits in their own box while the owner decides; [moves] maps the
 * family box id it waits under to that own recipe's id. Once it no longer waits: the family box has it as the
 * member's (approved) -> their own copy goes ([gone]); not there (declined, or another member's copy won) -> it stays.
 * Still waiting -> kept in [moves]. [goneTo]: each gone one as [own id, family box id] (its plan entries follow it).
 * @returns {{gone: string[], goneTo: string[][], moves: Object<string, string>}}
 */
export function settleMoves(moves, { pendingIds, entries, me }) {
  const waiting = new Set(pendingIds);
  const mine = new Set((entries || []).filter((e) => e && e.by === me).map((e) => e.i));
  const gone = [];
  const goneTo = [];
  const left = {};
  for (const [boxId, ownId] of Object.entries(moves || {})) {
    if (waiting.has(boxId)) { left[boxId] = ownId; continue; }
    if (mine.has(boxId)) {
      gone.push(ownId);
      goneTo.push([ownId, boxId]);
    }
  }
  return { gone, goneTo, moves: left };
}
