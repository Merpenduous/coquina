// Which pantry the List's "At home" checks (bug hunt p4, 2026-12-03; the app's GroceryController follows its list's
// place the same way): the family's pantry while the list showing is the family's, the person's own for theirs. It
// was always the person's own, so the Family list skipped things only they had at home. An empty pantry skips nothing.
// Friend Groups and classes have no list. Plain data in, so it runs under node --test.

/** The documents (id -> data) of the pantry the list in [s] (store.js state) checks against. */
export function listPantryDocs(s) {
  const familyList = !!s?.familyShare && s.space === s.familyShare;
  return (familyList ? s.familyPantry : s.pantry) || new Map();
}
