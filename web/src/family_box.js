// Family recipe box (Todd, 2026-12-01): the pure half, shared by the page and its tests. Twin of the app's
// coquina-app packages/core/src/family/familyBox.ts. The family's own box: the titles are at
// families/{fid}/familyBoxIndex/{n} = {part, entries: [{i, t, tg?, m?, s?, ph?, by}], at}; everything else goes through
// the callables in firebase/functions/familyRecipes.js.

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

/** The person's own marks on a shared recipe (stars, ease face, heart) laid over it, as the app's SharedMarkKeys.apply. */
export function withMarks(r, marks) {
  const m = marksFrom(marks);
  return { ...r, favorite: m.favorite, rating: m.rating ?? r.rating ?? null, easeRating: m.easeRating ?? r.easeRating ?? null };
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

/** The person's own recipe as sent to addToFamilyBox (the server drops their own marks again). */
export function recipeForFamily(r) {
  const fields = {};
  for (const [k, v] of Object.entries(r || {})) if (k !== 'id' && k !== '_ts' && k !== '_m' && k !== '_fromBox' && v !== undefined) fields[k] = v;
  const out = { fields, photoRef: typeof r.photoRef === 'string' ? r.photoRef : null, move: false };
  // A copy from another family or friend group box (2026-12-01): the server brings that box's photo along.
  if (r && r._fromBox) out.fromBox = r._fromBox;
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

/** A sharedMarks doc as marks (anything unusable reads as no mark). */
export function marksFrom(o) {
  if (!o || typeof o !== 'object') return NO_MARKS;
  return { rating: star(o.rating), easeRating: star(o.easeRating), favorite: o.favorite === true,
    notes: typeof o.notes === 'string' ? o.notes.slice(0, 4000) : '' };
}

export const marksEmpty = (m) => m.rating === null && m.easeRating === null && !m.favorite && !String(m.notes || '').trim();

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
