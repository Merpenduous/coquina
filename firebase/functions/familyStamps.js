// `_m` on the family's recipe snapshots and meal wishes (db review CP-4). The phones and the website now read
// families/{fid}/recipes and families/{fid}/mealWishes by `_m` (only what changed since their last read), as they
// already do the plan and the list, instead of the whole collection on every app open. They stamp `_m` themselves; an
// app build from before this change does not, so this trigger stamps any write that left `_m` unchanged. Nothing is
// written when the writer stamped it (the trigger's own stamp changes `_m`, so it never loops).
'use strict';

/** Pure: does a write from [before] to [after] (document data, or null) need the server's `_m`? */
function needsStamp(before, after) {
  if (!after) return false; // deleted: nothing to stamp (clients never hard-delete these)
  const a = after._m;
  if (!a || typeof a.isEqual !== 'function') return true;
  const b = before ? before._m : null;
  return !!(b && typeof b.isEqual === 'function' && b.isEqual(a));
}

/** Stamps [ref] when the write needs it. */
async function stampIfNeeded(event, FieldValue) {
  const change = event.data;
  if (!change) return false;
  const before = change.before && change.before.exists ? change.before.data() : null;
  const after = change.after && change.after.exists ? change.after.data() : null;
  if (!needsStamp(before, after)) return false;
  // Only `_m`: a member's write a moment later keeps its own fields (and stamps its own `_m`).
  await change.after.ref.update({ _m: FieldValue.serverTimestamp() }).catch((e) => {
    if (!(e && (e.code === 5 || e.code === 'not-found'))) throw e; // deleted meanwhile: nothing to do
  });
  return true;
}

module.exports = { needsStamp, stampIfNeeded };
