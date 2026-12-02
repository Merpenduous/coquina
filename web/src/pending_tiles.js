// Waiting recipes as tiles in the family box (Todd, 2026-12-02: "ideally it should come up in the top left of the
// family box (in my view) and be lighter colored, I click into it and hit accept or reject"). The pure half, shared by
// the page and its tests; the web twin of the app's coquina-app packages/core/src/family/pendingTiles.ts.
//
// Each recipe a member sent that waits for the owner's approval (and each change to a family recipe) is a faded tile
// at the very start of the grid, whatever the sort. The owner sees every one; a member sees their own, labelled
// "Waiting for approval", with nothing to decide. The approval list above the box stays (Todd: "keep your method").
// Filters don't hide them (they read fields a waiting recipe's tile doesn't carry, so they would hide every one, and
// the owner should always see what waits); typed search text narrows them by title like any recipe.
import { fold, words } from './filters.js';

/** A waiting tile's id: apart from every family recipe id (a change waits under its recipe's own id). */
export const PENDING_PREFIX = 'pending:';
export const pendingKey = (id) => `${PENDING_PREFIX}${id}`;
export const pendingIdOf = (key) => (typeof key === 'string' && key.startsWith(PENDING_PREFIX) ? key.slice(PENDING_PREFIX.length) : null);

export function pendingBadge(p, owner) {
  if (!owner) return 'Waiting for approval';
  return p.edit === true ? 'Changes waiting' : 'Waiting';
}

export function pendingByline(p, owner) {
  if (!owner) return p.edit === true ? 'Your change' : 'Added by you';
  return p.edit === true ? `Changed by ${p.submittedByName || 'Member'}` : `From ${p.submittedByName || 'Member'}`;
}

const pos = (v) => (Number.isFinite(v) && v > 0 ? Math.trunc(v) : null);

/**
 * Every waiting recipe as a tile, in the order the server lists them (oldest sent first):
 * [{key, pending, title, minutes, servings, badge, byline, current}], [current] being the family box item a change is
 * to (null for a new recipe, or one gone from the box). [items] is familyBoxItems of the box now.
 */
export function pendingTiles(pending, items, owner) {
  const byKey = new Map((items || []).map((x) => [x.key, x]));
  const seen = new Set();
  const out = [];
  for (const p of pending || []) {
    if (!p || typeof p.id !== 'string' || typeof p.title !== 'string' || !p.title.trim() || seen.has(p.id)) continue;
    seen.add(p.id);
    const current = p.edit === true ? byKey.get(p.id) || null : null;
    out.push({
      key: pendingKey(p.id), pending: p, title: p.title,
      minutes: pos(p.m) ?? pos(current?.entry?.m), servings: pos(p.s) ?? pos(current?.entry?.s),
      badge: pendingBadge(p, owner), byline: pendingByline(p, owner), current,
    });
  }
  return out;
}

/** The tiles a search leaves: all of them with no search text, else those whose title has every word typed. */
export function matchingPending(tiles, text) {
  const ws = words(text || '');
  if (!ws.length) return [...tiles];
  return tiles.filter((x) => {
    const title = ` ${fold(x.title)} `;
    return ws.every((w) => title.includes(w));
  });
}

/** What a waiting change does to the recipe, in a few short lines (empty when nothing visible changed). */
export function pendingChanges(current, proposed) {
  const c = current || {};
  const p = proposed || {};
  const out = [];
  const s = (v) => (typeof v === 'string' ? v.trim() : '');
  if (s(c.title) !== s(p.title)) out.push(`Title: “${s(c.title)}” → “${s(p.title)}”`);
  if (s(c.description) !== s(p.description)) out.push('Description changed');
  const ing = (r) => (r.ingredients || []).map((i) => fold(String(i?.raw ?? i?.name ?? ''))).filter(Boolean);
  const before = ing(c);
  const after = ing(p);
  const added = after.filter((x) => !before.includes(x)).length;
  const removed = before.filter((x) => !after.includes(x)).length;
  if (added || removed) out.push(`Ingredients: ${[added ? `${added} added` : null, removed ? `${removed} removed` : null].filter(Boolean).join(', ')}`);
  else if (before.join('\n') !== after.join('\n')) out.push('Ingredients reordered');
  const steps = (r) => (r.steps || []).map((x) => s(x?.text)).join('\n');
  if (steps(c) !== steps(p)) {
    const a = (c.steps || []).length;
    const b = (p.steps || []).length;
    out.push(a === b ? 'Steps reworded' : `Steps: ${a} → ${b}`);
  }
  const num = (label, a, b, unit = '') => {
    const x = Number.isFinite(a) ? a : null;
    const y = Number.isFinite(b) ? b : null;
    if (x !== y) out.push(`${label}: ${x === null ? 'none' : `${x}${unit}`} → ${y === null ? 'none' : `${y}${unit}`}`);
  };
  num('Servings', c.servings, p.servings);
  num('Prep', c.prepMinutes, p.prepMinutes, ' min');
  num('Cook', c.cookMinutes, p.cookMinutes, ' min');
  num('Total time', c.totalMinutes, p.totalMinutes, ' min');
  const tags = (r) => (r.tags || []).map((x) => String(x).trim().toLowerCase()).sort().join('|');
  if (tags(c) !== tags(p)) out.push('Tags changed');
  return out;
}
