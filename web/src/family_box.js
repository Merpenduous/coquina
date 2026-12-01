// Family recipe box (Todd, 2026-12-01): the pure half, shared by the page and its tests. Twin of the app's
// coquina-app packages/core/src/family/familyBox.ts (FamilyBoxLists.items / members / pulledCopy).
//
// Each member's phone lists its own box at families/{fid}/boxes/{uid}_{part}: {owner, part, parts, at,
// entries: [{i: recipe id, t: title, tg?: tags, m?: total minutes, s?: servings, ph?: true when a photo can come}]}.

/** The member whose recipes ARE the family box (family.boxOwnerUid while still a member), or null = everyone's. */
export function familyBoxOwner(family) {
  const v = family && family.boxOwnerUid;
  return typeof v === 'string' && ((family && family.memberUids) || []).includes(v) ? v : null;
}

/** Every OTHER current member's entries, by title: [{key, owner, ownerName, entry}]. Lists of people no longer in the
 *  family are left out. While the box is one member's, only theirs, for everyone (them included). */
export function familyBoxItems(lists, family, me) {
  const only = familyBoxOwner(family);
  const names = new Map();
  for (const [uid, m] of Object.entries((family && family.members) || {})) names.set(uid, (m && m.name) || 'Member');
  const out = [];
  const seen = new Set();
  for (const l of lists || []) {
    if (!l || !names.has(l.owner) || (only ? l.owner !== only : l.owner === me)) continue;
    for (const e of Array.isArray(l.entries) ? l.entries : []) {
      if (!e || typeof e.i !== 'string' || typeof e.t !== 'string' || !e.t.trim()) continue;
      const key = `${l.owner}:${e.i}`;
      if (seen.has(key)) continue;
      seen.add(key);
      out.push({ key, owner: l.owner, ownerName: names.get(l.owner), entry: e });
    }
  }
  return out.sort((a, b) => a.entry.t.localeCompare(b.entry.t, undefined, { sensitivity: 'base' }) || (a.key < b.key ? -1 : 1));
}

/** The other members and how many recipes each lists (null = no list: their recipes are not shared yet). */
export function familyBoxMembers(lists, family, me) {
  const counts = new Map();
  for (const l of lists || []) if (l && Array.isArray(l.entries)) counts.set(l.owner, (counts.get(l.owner) || 0) + l.entries.length);
  const only = familyBoxOwner(family);
  return Object.entries((family && family.members) || {})
    .filter(([uid]) => (only ? uid === only : uid !== me))
    .map(([uid, m]) => ({ uid, name: (m && m.name) || 'Member', count: counts.has(uid) ? counts.get(uid) : null }))
    .sort((a, b) => a.name.localeCompare(b.name));
}

/** The source for newRecipeFields: the fetched recipe as the person's own, none of the owner's marks. */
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
