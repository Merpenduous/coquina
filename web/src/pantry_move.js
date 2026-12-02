// "Move my pantry to the family pantry" (Todd, 2026-12-02), the app's core PantryMoves.planMoveAll on the website: the
// whole pantry, or the picked items, into the family pantry. An item the family pantry already has (the Add dialog's
// duplicate check, the core's pantryDuplicateOf) is combined with it the way Tidy pantry combines duplicates (core
// PantryTidy: counts add up, containers each keep their amount, notes, brand and size kept) and keeps the family's id;
// the rest are added with new ids; then they leave your pantry. Nothing is lost. Written out here until
// coquina-core.ref passes PantryMoves.planMoveAll; the cases match the app's test.
import { PantryTidy } from '@coquina/core-src/tidy/pantryTidy';
import { pantryItem } from '@coquina/core-src/model/models';

/** The core's pantryDuplicateOf: the item of [pantry] that Tidy pantry would merge with [name] on that shelf. */
function duplicateOf(pantry, name, category) {
  const clean = String(name || '').trim();
  if (!clean) return null;
  const probe = '\u0000probe';
  for (const m of PantryTidy.merges([...pantry, pantryItem(probe, clean, { category })])) {
    if (m.items.some((it) => it.id === probe)) return m.items.find((it) => it.id !== probe) ?? null;
  }
  return null;
}

/** { moved, placed, combined: [{ before, after }], placedFrom: {new id: the moved item's id} } for moving [items] into
 *  [to]; [newId] names the new ones. */
export function planMoveAll(items, to, newId) {
  const there = [...to];
  const placed = [];
  const firstBefore = new Map();
  const after = new Map();
  const placedFrom = {};
  for (const it of items) {
    const dup = duplicateOf(there, it.name, it.category);
    const m = dup ? PantryTidy.merges([dup, it]).find((x) => x.items.some((y) => y.id === dup.id) && x.items.some((y) => y.id === it.id)) : null;
    if (dup && m) {
      const next = { ...m.merged, id: dup.id };
      if (!firstBefore.has(dup.id) && !placed.some((p) => p.id === dup.id)) firstBefore.set(dup.id, dup);
      there.splice(there.indexOf(dup), 1, next);
      const i = placed.findIndex((p) => p.id === dup.id);
      if (i >= 0) placed[i] = next;
      else after.set(dup.id, next);
      continue;
    }
    const fresh = { ...it, id: newId() };
    placedFrom[fresh.id] = it.id;
    there.push(fresh);
    placed.push(fresh);
  }
  return { moved: [...items], placed, placedFrom, combined: [...after.entries()].map(([id, a]) => ({ before: firstBefore.get(id), after: a })) };
}

/** The app's FamilyPantryWords for the move. */
export const PANTRY_MOVE_WORDS = {
  moveAllMenu: 'Move my pantry to the family pantry',
  moveAllTitle: 'Move your pantry to the family pantry?',
  moveAllConfirm(n, combined) {
    const all = n === 1 ? 'The 1 item in your pantry goes' : `All ${n} items in your pantry go`;
    const join = combined === 0 ? '' : combined === 1 ? ' 1 the family pantry already has is combined with its own.' : ` ${combined} the family pantry already has are combined with its own.`;
    return `${all} into the family pantry, where everyone in the family sees them.${join} Nothing is lost, and your own pantry is left empty.`;
  },
  moveSomeTitle: (n) => `Move ${n === 1 ? '1 item' : `${n} items`} to the family pantry?`,
  moveSomeConfirm(n, combined) {
    const join = combined === 0 ? '' : combined === 1 ? ' 1 the family pantry already has is combined with its own.' : ` ${combined} the family pantry already has are combined with its own.`;
    return `${n === 1 ? 'It goes' : 'They go'} into the family pantry, where everyone in the family sees them.${join} Nothing is lost.`;
  },
  moveButton: 'Move',
  moveSelected: (n) => `Move ${n} to the family pantry`,
  movedAll: (n) => `Moved ${n === 1 ? '1 item' : `${n} items`} to the family pantry.`,
};
