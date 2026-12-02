// Cooking Class recipes, the pure half (node-tested): sharing a recipe of your own into a class the way the app's
// GroupsRepository.shareRecipe writes it (core groups/groupDocs.ts GroupDocs.forGroup + shareFields), and a shared
// recipe as the Recipes screen shows it in a class box (the app's LibraryScreen: your own marks, your vote as the stars,
// newest shared first).
import { cleanTidy, withMarks } from './family_box.js';

const WEB_PHOTO = /^https?:\/\//i;

/** Todd (2026-12-02, "cooking class - add recipe is teacher only"): only a class's teacher, its owner (ownerUid; Designate
 *  owner hands it on), adds recipes to it. Members still see them, vote, copy them to their own box and keep their own
 *  notes; their recipes shared before stay, and they can still update or take out their own. Twin of the app's core
 *  Groups.canAdd / Groups.TEACHER_ONLY; firestore.rules refuse a member's new one. */
export const TEACHER_ONLY = 'Only the teacher adds recipes to this class.';

/** Pure: may [uid] add recipes to class [g] ({ownerUid})? */
export function canAddToClass(g, uid) {
  return !!uid && !!g && g.ownerUid === uid;
}

/** Pure: may [uid] share recipe [id] into class [g] whose recipes are [shared] (docs by id, or a list)? The teacher
 *  always; anyone else only to update a recipe of theirs already there (shared before the change, not taken out). */
export function maySendToClass(g, uid, id, shared) {
  if (canAddToClass(g, uid)) return true;
  const list = shared instanceof Map ? [...shared.values()] : (shared || []);
  return list.some((r) => r && r.id === id && r.ownerUid === uid && r.isDeleted !== true);
}
/** Fields a shared copy never carries: sync bookkeeping, the private photo, flags (written apart) and the id. */
const NOT_SHARED = new Set(['id', '_ts', '_m', 'photoRef', 'tidy', 'isDeleted']);

/** Tidy up flags, per tool the later time (core TidyRecords.merge); null when neither has any. */
export function mergeTidy(a, b) {
  const x = cleanTidy(a);
  const y = cleanTidy(b);
  if (!x) return y;
  if (!y) return x;
  const out = { ...x };
  for (const [k, v] of Object.entries(y)) out[k] = Math.max(out[k] || 0, v);
  return out;
}

/**
 * groups/{g}/recipes/{recipe id} for recipe [r] of the person's own box (GroupDocs.shareFields): every field of the
 * recipe without anyone's marks (favorite, stars, notes, times cooked), only a web photo (a backed-up one is in the
 * owner's private folder), the sharer and when. Sharing again overwrites the copy. Its Tidy up flags merge with the
 * copy's [existingTidy] ("flags only add up"); none = no `tidy` field written.
 */
export function classShareFields(r, { ownerUid, ownerName, now, existingTidy = null }) {
  const out = {};
  for (const [k, v] of Object.entries(r || {})) if (!NOT_SHARED.has(k) && v !== undefined) out[k] = v;
  Object.assign(out, {
    favorite: false, rating: null, notes: '', cookedCount: 0, boxId: 'my-box',
    photo: typeof r?.photo === 'string' && WEB_PHOTO.test(r.photo) ? r.photo : null,
    ownerUid, ownerName: String(ownerName || ''), sharedAt: now, isDeleted: false,
  });
  const tidy = cleanTidy(r?.tidy) ? mergeTidy(existingTidy, r.tidy) : null;
  if (tidy) out.tidy = tidy;
  return out;
}

/** Your recipes a class doesn't have yet (the app's Share recipes list: by recipe id, A–Z). */
export function notYetShared(mine, shared) {
  const there = new Set((shared || []).map((r) => r.id));
  return (mine || []).filter((r) => !there.has(r.id))
    .sort((a, b) => String(a.title || '').localeCompare(String(b.title || '')));
}

/**
 * A class box's shared recipe for the Recipes screen (the app's LibraryScreen groupRecipes): your own face, heart and
 * notes laid over it, and your own vote as its stars (never the sharer's rating: the class's votes are apart from
 * anyone's marks). "Recently changed" orders a class box newest shared first, so updatedAt reads as sharedAt.
 */
export function classTile(doc, marks, myVote) {
  const t = withMarks({ ...doc, _doc: doc }, marks);
  const shared = Number.isFinite(doc?.sharedAt) && doc.sharedAt > 0 ? doc.sharedAt : 0;
  return { ...t, rating: Number.isInteger(myVote) && myVote >= 1 && myVote <= 5 ? myVote : null, updatedAt: shared, createdAt: shared };
}
