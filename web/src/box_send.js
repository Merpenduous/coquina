// My box > select > Add to… / Move to… (the app's LibraryScreen select bar), the pure half (node-tested): where picked
// recipes can go, which of them may leave My box, and the words afterwards (the app's familySummary).

/** Where picked recipes go: the family box, each Friend Group, then (Add only) each Cooking Class. Move goes only to
 *  the family's and the friend groups' boxes, as in the app; a Cooking Class gets a shared copy (Share recipes). */
export function sendTargets({ family = null, friends = [], classes = [] }, { move = false } = {}) {
  const out = family ? [{ kind: 'family', id: null, short: 'family', label: family.name || 'Family', title: 'the family box', note: 'Family' }] : [];
  for (const g of friends) out.push({ kind: 'friends', id: g.id, short: g.name || 'friend group', label: g.name || 'Friend group', title: g.name || 'the group box', note: 'Friend Group' });
  if (!move) for (const g of classes) out.push({ kind: 'class', id: g.id, short: g.name || 'the class', label: g.name || 'Cooking Class', title: g.name || 'the class', note: 'Cooking Class' });
  return out;
}

/** A photo only on a phone (core FamilyBoxLists.photoOnlyHere): not a web address and not backed up. The website
 *  can't send it, so a recipe with one stays in My box on a Move (the app sends such a photo itself). */
export const photoOnlyHere = (r) => typeof r?.photo === 'string' && r.photo !== '' && !/^https?:\/\//i.test(r.photo) && !r.photoRef;

/** The question before a Move (the app's words). */
export function moveQuestion(n, target) {
  return {
    title: `Move ${n} ${n === 1 ? 'recipe' : 'recipes'} to ${target.label}?`,
    text: `They go into ${target.title} and leave your own box once its copy is saved. Any it already has stay in your box. You can pull them back any time.`,
  };
}

/** What happened, in the app's words (LibraryScreen familySummary). [sum]: {added, updated, pending, duplicates: [title],
 *  moved, failed, photoKept: [title]}. */
export function sendSummary(sum, move, where = 'the family box') {
  const parts = [];
  const n = (k, w) => `${k} ${k === 1 ? 'recipe' : 'recipes'} ${w}`;
  if (sum.added > 0) parts.push(n(sum.added, `added to ${where}.`));
  if (sum.updated > 0) parts.push(n(sum.updated, `updated in ${where} (you'd added them before).`));
  // Todd (2026-12-02): "moving to family box should move everything": the mover's own part goes along (server
  // functions/lib/moveCarry.js), so say so.
  if (sum.pending > 0) parts.push(`${n(sum.pending, "sent to the family's owner for approval.")}${move ? ' They leave your box once approved, with your stars, notes and cook history.' : ''}`);
  if (move && sum.moved > 0) parts.push(`${n(sum.moved, 'moved out of your box.')} Your stars, notes and cook history went with ${sum.moved === 1 ? 'it' : 'them'}.`);
  if (move && sum.photoKept.length > 0) {
    parts.push(`${n(sum.photoKept.length, 'stayed in your box too')} because their photos are only on a phone. Back them up in the app (Account, Photo backup), then move them again.`);
  }
  if (sum.duplicates.length > 0) {
    const shown = sum.duplicates.slice(0, 3).join(', ');
    const more = sum.duplicates.length > 3 ? ` and ${sum.duplicates.length - 3} more` : '';
    parts.push(`Already in ${where} from someone else, so skipped${move ? ' and kept in your box' : ''}: ${shown}${more}.`);
  }
  if (sum.failed > 0) parts.push(`${sum.failed} didn't go. Try those again.`);
  return parts.join(' ') || 'Nothing to send.';
}
