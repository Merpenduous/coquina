// Clean up pantry on the website (Todd 2026-12-02: "can you clean up my pantry and split out brand into the field").
// The plan is the app's own (coquina-app packages/core/src/pantry/pantryCleanUp.ts, through pantry_core.js): brands and
// sizes out of names, the right shelf, the same thing listed twice merged. This file turns the plan's writes (one per
// row: how it was, how it is left, null = removed) into the website's saves, in the app's sync format: pushFields
// stamps only the fields that changed (per-field `_ts`, `_m`), deleteDoc writes the tombstone. Pure, so node --test
// checks it without the core.

/** Every field of a pantry row that Clean up can change, as the synced document holds it. */
export function pantryDocFields(p) {
  return {
    name: p.name,
    category: p.category,
    level: p.level,
    fraction: p.fraction,
    note: p.note ?? null,
    usesSinceRestock: p.usesSinceRestock ?? 0,
    // Optional fields (the app writes them only when set; null clears one an older row had).
    brand: p.brand ?? null,
    quantity: p.quantity ?? null,
    count: p.count ?? null,
    containers: p.containers ? [...p.containers] : null,
  };
}

/** The fields of `after` that differ from `before` (so a save never rewrites what it didn't change). */
function changedFields(before, after) {
  const a = pantryDocFields(after);
  const b = before ? pantryDocFields(before) : {};
  const out = {};
  for (const [k, v] of Object.entries(a)) if (!before || JSON.stringify(b[k] ?? null) !== JSON.stringify(v ?? null)) out[k] = v;
  return out;
}

/**
 * The saves for a clean-up's writes: [{ id, fields }] for a row edited or kept by a merge (only the fields that
 * changed, with updatedAt), [{ id, remove: true }] for a row merged away.
 */
export function cleanUpSaves(writes, now) {
  return writes.map((w) => (w.after === null
    ? { id: w.before.id, remove: true }
    : { id: w.before.id, fields: { ...changedFields(w.before, w.after), updatedAt: now } }));
}

/** Undo: each row back as it was (a removed row brought back with isDeleted false). */
export function undoSaves(writes, now) {
  return writes.map((w) => ({
    id: w.before.id,
    fields: { ...(w.after === null ? pantryDocFields(w.before) : changedFields(w.after, w.before)), ...(w.after === null ? { isDeleted: false } : {}), updatedAt: now },
  }));
}
