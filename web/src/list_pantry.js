// Which pantry the List's "At home" checks (bug hunt p4, 2026-12-03; the app's GroceryController follows its list's
// place the same way): the family's pantry while the list showing is the family's, the person's own for theirs. It
// was always the person's own, so the Family list skipped things only they had at home. An empty pantry skips nothing.
// Friend Groups and classes have no list. Plain data in, so it runs under node --test.
//
// What is bought goes there too (Todd 2026-12-03: "groceries bought from family list go to family pantry"; the app's
// core listPantry): a check-off on the family's list fills the family's pantry, on the person's own their own. The
// check-back undoes in the pantry the check-off filled.

/** The documents (id -> data) of the pantry the list in [s] (store.js state) checks against. */
export function listPantryDocs(s) {
  return (familyList(s) ? s.familyPantry : s.pantry) || new Map();
}

/** The list showing is the family's (its pantry is families/{fid}/pantry). */
const familyList = (s) => !!s?.familyShare && s.space === s.familyShare;

/** Where a check-off on the list in [s] writes its pantry change (pushFields' owner): 'families/{fid}' for the family's
 * list, the person's uid for their own (null when signed out). */
export function listPantryOwner(s, uid) {
  return familyList(s) ? s.familyShare : (uid || null);
}

/**
 * What checking grocery doc [g] off (or back on) on the list in [s] writes to a pantry, as the phone's
 * GroceryController.setChecked: { owner, id, fields } for pushFields(owner, 'pantry', id, fields), or null. A check-off
 * fills the list's own pantry ([restock] is grocery_core.js restockFor) and remembers in [restocked] (grocery id ->
 * { owner, undo }) where it went; the check-back writes the undo to that same pantry, whichever list shows by then.
 */
export function boughtPantryWrite(s, uid, g, checked, restocked, restock, now, newId) {
  if (!uid) return null;
  if (checked) {
    const owner = listPantryOwner(s, uid);
    const r = restock([...listPantryDocs(s).values()], g, now, newId);
    if (r === null) return null;
    restocked.set(g.id, { owner, undo: r.undo });
    return { owner, id: r.write.id, fields: r.write.fields };
  }
  const done = restocked.get(g.id);
  if (!done) return null;
  restocked.delete(g.id);
  return { owner: done.owner, id: done.undo.id, fields: done.undo.fields };
}

