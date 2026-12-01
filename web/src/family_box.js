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

/** The members and how many family recipes each added (null = none yet). */
export function familyBoxMembers(parts, family) {
  const counts = new Map();
  for (const x of familyBoxItems(parts, family)) if (x.entry.by) counts.set(x.entry.by, (counts.get(x.entry.by) || 0) + 1);
  return Object.entries((family && family.members) || {})
    .map(([uid, m]) => ({ uid, name: (m && m.name) || 'Member', count: counts.has(uid) ? counts.get(uid) : null }))
    .sort((a, b) => a.name.localeCompare(b.name));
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
  for (const [k, v] of Object.entries(r || {})) if (k !== 'id' && k !== '_ts' && k !== '_m' && v !== undefined) fields[k] = v;
  return { fields, photoRef: typeof r.photoRef === 'string' ? r.photoRef : null, move: false };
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
