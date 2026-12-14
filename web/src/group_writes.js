// Group and family writes and reads the website did not have (2026-12-02 parity audit), kept out of firebase.js:
// - your own vote on each shared recipe of a class box, live, for its stars and the Rating sort (the app's LibraryScreen
//   reads GroupRecipes.myVote; groups/{g}/recipes/{id}/ratings/{uid} {stars, at});
// - the owner removing a member (the app's GroupsRepository.removeMember: GroupRemovalWrites.removalUpdate, which bars
//   them and rotates the invite, in one batch with the invite docs);
// - sharing recipes of your own into a class (GroupsRepository.shareRecipe, class_share.js classShareFields);
// - the family owner's "Advanced features for the whole family" (the app's familyRemote.setAdvancedOff:
//   families/{fid}.advancedOff, which firestore.rules let only the owner change).
import { doc, onSnapshot, updateDoc, writeBatch, arrayRemove, arrayUnion, deleteField, serverTimestamp, Timestamp } from 'firebase/firestore';
import { db, newInviteCode, pushFields } from './firebase.js';
import { changed, state } from './store.js';
import { onUserChange } from './user_resets.js';
import { canAddToClass, classShareFields, TEACHER_ONLY } from './class_share.js';

const INVITE_MS = 30 * 24 * 60 * 60 * 1000; // core InviteCodes.EXPIRY_MILLIS

// ------------------------------------------------------------------------------------------------ your votes

const votes = { gid: null, me: null, subs: new Map(), map: new Map() };

/** Your vote (1..5) on each recipe [ids] of class [gid], live (recipe id -> stars; none = absent). One small listener
 *  per shared recipe, as the app keeps one per recipe; a change redraws the page. */
export function myClassVotes(gid, me, ids) {
  if (votes.gid !== gid || votes.me !== me) {
    for (const u of votes.subs.values()) u();
    Object.assign(votes, { gid, me, subs: new Map(), map: new Map() });
  }
  if (!gid || !me) return votes.map;
  const want = new Set(ids);
  for (const [id, u] of votes.subs) {
    if (want.has(id)) continue;
    u();
    votes.subs.delete(id);
    votes.map.delete(id);
  }
  for (const id of want) {
    if (votes.subs.has(id)) continue;
    votes.subs.set(id, onSnapshot(doc(db, `groups/${gid}/recipes/${id}/ratings/${me}`), (d) => {
      if (votes.gid !== gid) return;
      const v = d.exists() ? d.data().stars : null;
      const before = votes.map.get(id) ?? null;
      const now = Number.isInteger(v) && v >= 1 && v <= 5 ? v : null;
      if (now === null) votes.map.delete(id); else votes.map.set(id, now);
      if (before !== now) changed();
    }, () => {}));
  }
  return votes.map;
}

onUserChange(() => myClassVotes(null, null, [])); // sign-out ended the listeners: the next sign-in starts new ones

// ------------------------------------------------------------------------------------------------ owner: remove

/** The owner takes [memberUid] out of [group]: their entry goes, they join removedUids (they can come back only with a
 *  new code), and the invite code rotates (the old invite doc goes, a new one is made). */
export async function removeClassMember(group, memberUid, me) {
  const code = newInviteCode();
  const expires = Timestamp.fromMillis(Date.now() + INVITE_MS);
  const batch = writeBatch(db);
  batch.update(doc(db, `groups/${group.id}`), {
    [`members.${memberUid}`]: deleteField(), memberUids: arrayRemove(memberUid), removedUids: arrayUnion(memberUid),
    inviteCode: code, inviteExpiresAt: expires,
  });
  if (group.inviteCode && group.inviteCode !== code) batch.delete(doc(db, `invites/${group.inviteCode}`));
  batch.set(doc(db, `invites/${code}`), { groupId: group.id, createdBy: me, expiresAt: expires, createdAt: serverTimestamp() });
  await batch.commit();
}

// ------------------------------------------------------------------------------------------------ share recipes

/** Shares recipes [list] of your own box into class [gid] (each under its own id, so sharing again updates the copy);
 *  [existing] the class's recipe docs by id (for their Tidy up flags). Returns how many were shared. */
export async function shareToClass(gid, list, { ownerUid, ownerName, existing = new Map(), onProgress } = {}) {
  // Only the class's teacher adds (Todd, 2026-12-02); firestore.rules refuse anyone else's new one too.
  if (!canAddToClass(state.groups?.get(gid), ownerUid)) throw new Error(TEACHER_ONLY);
  let done = 0;
  for (const r of list) {
    const f = classShareFields(r, { ownerUid, ownerName, now: Date.now(), existingTidy: existing.get(r.id)?.tidy ?? null });
    try {
      await pushFields(`groups/${gid}`, 'recipes', r.id, f);
    } catch (e) {
      // The teacher changed meanwhile (Designate owner): the server said no.
      if (e?.code === 'permission-denied') throw new Error(TEACHER_ONLY);
      throw e;
    }
    done++;
    onProgress?.(done, list.length);
  }
  return done;
}

// ------------------------------------------------------------------------------------------------ family switch

/** Advanced features off (true) or on for everyone in family [fid]. */
export function setFamilyAdvancedOff(fid, off) {
  return updateDoc(doc(db, `families/${fid}`), { advancedOff: off === true });
}
