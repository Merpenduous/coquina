// Account deletion (Play requirement): everything a person put in the cloud, then their Auth user.
//
// What goes, in this order (Auth user last, so a half-finished run can be retried by the same signed-in person):
//   1. meal trains: their claims/{uid} index docs (deleted before the slot is released, so a retry never leaves a
//      stale claim behind), the slots they volunteered for (released: volunteer fields cleared, the day stays open
//      for someone else), trains they organized (whole train incl. private/details, slots, claims) and the
//      publicSummaries/{token} docs they wrote
//   2. recipes they shared to groups: groups/*/recipes where ownerUid == uid
//   2a. (2026-12-02) their votes (ratings/{uid}) on other people's shared recipes in the groups they are in, and their
//      Sounds good on group recipes (groups/{g}/recipeVotes soundsGood.{recipeId}.{uid}, groupVotes.js)
//   2b. Cook Together: sessions they host (whole, with every progress doc under them) and their own progress/{uid}
//      in other sessions of the groups they are in
//   3. group membership: members.{uid} removed; a group left with no members is deleted outright (with its
//      invites/{code} docs). When they owned a group others are still in, ownership passes to the earliest
//      joinedAt and the invite is ROTATED: a new code (created by the heir) replaces the leaver's, so a code the
//      leaver handed out stops working. Every other invites/{code} they created is deleted.
//   3d. families: the last member out deletes the family and EVERYTHING under it (families.js deleteFamilyData); a
//      member who is not the last takes their box list, their waiting family-box submissions and their notify burst
//   3e. (2026-12-02) their marks on shared recipes, boxMarks/*/people/{uid}
//   4. users/{uid} and everything under it (recipes, pantry, plan, grocery, entitlements, ...)
//   5. AI counters usage/{uid}_YYYY-MM (the app-wide usage/_global_* count is not personal and stays), and (5c,
//      2026-12-01) the other uid-keyed counters: usage/_paiduser_*, formats_*, tts_*, label_*, aiReplies/* and
//      aiCosts/{month}/people/{uid}. (5d, 2026-12-02) their Tidy in the background jobs, tidyJobs/<uid>__<box>.
//      KEPT ON PURPOSE: usage/id_<sha256>_YYYY-MM, the per-person counter keyed on a sha256 of the verified email
//      (or Google account id). It holds no personal data (no email, no uid, no name: only a one-way hash in its id
//      and the month's counts), and keeping it is what stops "delete the account, sign in again" from resetting the
//      AI allowance. It is only ever looked up by re-hashing the same email; old months are inert.
//      Likewise usage/starter_<sha256> (2026-12-02, lib/starter.js): the one-time starter claim, only the hash in its
//      id plus {at, actions}, so a deleted and re-made account never gets a second starter.
//   5b. app 1.0.13 (store readiness): ideas they posted (with every vote on them), their votes on other people's
//      ideas (each idea's `votes` count goes down by one with it), ideaPosts/{uid}, feedback they sent (by uid, and by
//      their verified email for entries sent before sign-in mattered), reports they filed (and their uid taken off
//      reports about them), their uid taken off learned import formats they shared (the format itself stays: it holds
//      no personal data and other people use it), and their uid taken off purchase records (kept, anonymous, so a
//      store refund or a repeated webhook is still recognised). users/{uid}/blocked, the action ledger
//      (users/{uid}/entitlements/actions) and the consent / terms answers (fields on users/{uid}) go with step 4.
//   6. their backed-up photos: every Storage object under users/{uid}/ (nothing to do while there is no bucket), and
//      the screenshots they attached to feedback, under feedbackImages/{uid}/ (2026-11-30)
//   7. the Firebase Auth user, then their photos once more (another phone may have been uploading until then). What this
//      cannot catch: an ID token stays valid for up to an hour, so a second phone still uploading after that leaves
//      objects nobody can read. A scheduled clean-up would be a new function.
// Idempotent: every step looks up what is still there, so a second run finds nothing and still succeeds.
'use strict';

const crypto = require('node:crypto');
const { FieldPath, FieldValue, Timestamp } = require('firebase-admin/firestore');
const { PATHS } = require('../config');

/** Same alphabet/length/lifetime as the app's InviteCodes and functions/groups.js. */
const INVITE_ALPHABET = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
const INVITE_LENGTH = 8;
const INVITE_DAYS = 30;

function newInviteCode() {
  let code = '';
  for (let i = 0; i < INVITE_LENGTH; i++) code += INVITE_ALPHABET[crypto.randomInt(INVITE_ALPHABET.length)];
  return code;
}

/** joinedAt as millis: a Firestore Timestamp (what joinGroup writes), a number, or a Date. Unknown = last. */
function joinedMillis(entry) {
  const v = entry && typeof entry === 'object' ? entry.joinedAt : null;
  if (v == null) return Number.MAX_SAFE_INTEGER;
  if (typeof v.toMillis === 'function') return v.toMillis();
  if (v instanceof Date) return v.getTime();
  const n = Number(v);
  return Number.isFinite(n) ? n : Number.MAX_SAFE_INTEGER;
}

/** The longest-standing remaining member (earliest joinedAt; ties by uid so the answer is stable). */
function pickHeir(members, otherIds) {
  return otherIds.slice().sort((a, b) => joinedMillis(members[a]) - joinedMillis(members[b]) || (a < b ? -1 : 1))[0];
}

/** Firestore batches hold 500 writes; stay under. */
const BATCH = 400;

async function commitInChunks(db, ops) {
  for (let i = 0; i < ops.length; i += BATCH) {
    const batch = db.batch();
    ops.slice(i, i + BATCH).forEach((op) => op(batch));
    await batch.commit();
  }
}

/** True when [ref] is groups/{g}/<collection>/{doc}. */
function isGroupChild(ref, collection) {
  const parentDoc = ref.parent.parent;
  return ref.parent.id === collection && parentDoc != null && parentDoc.parent.id === 'groups';
}

/** True when [ref] is groups/{g}/mealTrains/{t}/<collection>/{doc}. */
function isTrainChild(ref, collection) {
  const train = ref.parent.parent;
  return ref.parent.id === collection && train != null && isGroupChild(train, 'mealTrains');
}

async function deleteUserData(db, uid, { email = null } = {}) {
  if (!uid || typeof uid !== 'string') throw new Error('uid required');
  const counts = { claims: 0, slotsReleased: 0, trains: 0, publicSummaries: 0, groupRecipes: 0, groupsLeft: 0,
    groupsDeleted: 0, invites: 0, invitesRotated: 0, usage: 0, counters: 0, costMonths: 0, userDocs: 0, cookSessions: 0, cookProgress: 0,
    ideas: 0, ideaVotes: 0, feedback: 0, reports: 0, reportsAbout: 0, formats: 0, purchases: 0, groupRatings: 0, groupSoundsGood: 0, boxMarks: 0,
    familyPending: 0 };

  // Groups this person is (still) in. Real groups (functions/groups.js) list members in `memberUids` and keep
  // `members.{uid}` = {name, photoUrl, role, joinedAt}; the older test shape `members.{uid} == true` is still found.
  const [byArray, byLegacyMap] = await Promise.all([
    db.collection('groups').where('memberUids', 'array-contains', uid).get(),
    db.collection('groups').where(`members.${uid}`, '==', true).get(),
  ]);
  const seen = new Set();
  const groups = { docs: [...byArray.docs, ...byLegacyMap.docs].filter((d) => !seen.has(d.id) && seen.add(d.id)) };

  // 1a. claim index docs in every train of those groups
  const claimOps = [];
  for (const g of groups.docs) {
    const trains = await g.ref.collection('mealTrains').get();
    for (const t of trains.docs) {
      const claim = t.ref.collection('claims').doc(uid);
      if ((await claim.get()).exists) claimOps.push((b) => b.delete(claim));
    }
  }
  // ...and next to any slot they still hold anywhere (covers a group they already left)
  const slots = await db.collectionGroup('slots').where('volunteerUid', '==', uid).get();
  const heldSlots = slots.docs.filter((s) => isTrainChild(s.ref, 'slots'));
  for (const s of heldSlots) {
    const claim = s.ref.parent.parent.collection('claims').doc(uid);
    claimOps.push((b) => b.delete(claim)); // deleting a missing doc is fine
  }
  await commitInChunks(db, claimOps);
  counts.claims = claimOps.length;

  // 1b. release their slots
  await commitInChunks(db, heldSlots.map((s) => (b) => b.update(s.ref, {
    volunteerUid: null, volunteerName: null, dishTitle: null, recipeId: null, note: null, takeout: false,
    updatedAt: Date.now(),
  })));
  counts.slotsReleased = heldSlots.length;

  // 1c. trains they organized (recursive: private/details, slots, claims go too)
  const organized = await db.collectionGroup('mealTrains').where('organizerUid', '==', uid).get();
  for (const t of organized.docs.filter((d) => isGroupChild(d.ref, 'mealTrains'))) {
    await db.recursiveDelete(t.ref);
    counts.trains += 1;
  }

  // 1d. recipient summaries they wrote
  const summaries = await db.collection('publicSummaries').where('organizerUid', '==', uid).get();
  await commitInChunks(db, summaries.docs.map((d) => (b) => b.delete(d.ref)));
  counts.publicSummaries = summaries.size;

  // 2. recipes they shared to groups
  const shared = await db.collectionGroup('recipes').where('ownerUid', '==', uid).get();
  for (const r of shared.docs.filter((d) => isGroupChild(d.ref, 'recipes'))) {
    await db.recursiveDelete(r.ref);
    counts.groupRecipes += 1;
  }

  // 2a. (2026-12-02) their votes on other people's shared recipes in every group they are still in
  //     (groups/{g}/recipes/{r}/ratings/{uid}; their own recipes' ratings went with step 2). A group they already
  //     left is not found here (a rating doc holds no uid field to query on).
  for (const g of groups.docs) {
    const recipes = await g.ref.collection('recipes').listDocuments();
    for (let i = 0; i < recipes.length; i += 100) {
      const snaps = await db.getAll(...recipes.slice(i, i + 100).map((r) => r.collection('ratings').doc(uid)));
      const mine = snaps.filter((x) => x.exists);
      await commitInChunks(db, mine.map((x) => (b) => b.delete(x.ref)));
      counts.groupRatings += mine.length;
    }
  }
  // Their Sounds good in each group's vote copy (a group they already left drops them on its next Sounds good write).
  for (const g of groups.docs) counts.groupSoundsGood += await require('../groupVotes').deleteSoundsGoodOf(db, FieldValue, g.id, uid);

  // 2b. Cook Together, in every group they are still in: sessions they host go whole (recipe copy, hostName and
  //     every cook's progress under them), and their own progress/{uid} in anyone else's session goes. Per-group
  //     queries on purpose: a collection-group query would need a new index deploy. Progress left in a group they
  //     had already left is not found here (the progress doc holds no uid field to query on).
  for (const g of groups.docs) {
    const sessions = await g.ref.collection('cookSessions').select('hostUid').get();
    for (const s of sessions.docs) {
      if (s.get('hostUid') === uid) {
        await db.recursiveDelete(s.ref);
        counts.cookSessions += 1;
        continue;
      }
      const p = s.ref.collection('progress').doc(uid);
      if ((await p.get()).exists) {
        await p.delete();
        counts.cookProgress += 1;
      }
    }
  }

  // 3. leave every group; delete a group nobody is left in. If they owned a group others are still in, ownership
  //    passes to the longest-standing remaining member (earliest joinedAt), so the group keeps an owner.
  for (const g of groups.docs) {
    const members = g.get('members') || {};
    const memberUids = g.get('memberUids') || [];
    const otherIds = [...new Set([...Object.keys(members), ...memberUids])].filter((k) => k !== uid && members[k] !== false);
    if (otherIds.length === 0) {
      const invites = await db.collection('invites').where('groupId', '==', g.id).get();
      await commitInChunks(db, invites.docs.map((d) => (b) => b.delete(d.ref)));
      counts.invites += invites.size;
      await db.recursiveDelete(g.ref);
      counts.groupsDeleted += 1;
      continue;
    }
    const update = {
      [`members.${uid}`]: FieldValue.delete(),
      memberUids: FieldValue.arrayRemove(uid),
    };
    const batch = db.batch();
    if (g.get('ownerUid') === uid) {
      const heir = pickHeir(members, otherIds);
      update.ownerUid = heir;
      if (members[heir] && typeof members[heir] === 'object') update[`members.${heir}.role`] = 'owner';
      counts.ownershipPassed = (counts.ownershipPassed || 0) + 1;
      // Rotate the invite: the leaver's code dies with them, the heir gets a fresh one they own.
      const code = newInviteCode();
      const expiresAt = Timestamp.fromMillis(Date.now() + INVITE_DAYS * 24 * 60 * 60 * 1000);
      update.inviteCode = code;
      update.inviteExpiresAt = expiresAt;
      batch.set(db.collection('invites').doc(code), { groupId: g.id, createdBy: heir, expiresAt,
        createdAt: FieldValue.serverTimestamp() });
      const old = g.get('inviteCode');
      if (typeof old === 'string' && old) batch.delete(db.collection('invites').doc(old));
      counts.invitesRotated += 1;
    }
    batch.update(g.ref, update);
    await batch.commit();
    counts.groupsLeft += 1;
  }

  // 3b. any other invite they created (an old code of a group they owned): they name the leaver and are dead
  //     anyway (joinGroup only honours a group's current code), so they go.
  const myInvites = await db.collection('invites').where('createdBy', '==', uid).get();
  await commitInChunks(db, myInvites.docs.map((d) => (b) => b.delete(d.ref)));
  counts.invites += myInvites.size;

  // 3b2. App 1.0.39: the "natural voice already paid for this recipe" marks (voiceReads/{uid}_{recipeKey}).
  const reads = await db.collection('voiceReads').where('uid', '==', uid).get();
  await commitInChunks(db, reads.docs.map((d) => (b) => b.delete(d.ref)));

  // 3b3. App 1.0.43: in-app group invites to them and from them (groupInvites, written by inviteToGroup).
  // 2026-12-01: and in-app family invites (familyInvitesTo) plus their daily email-invite count (inviteSends/{uid}).
  const [invitesTo, invitesFrom, famTo, famFrom] = await Promise.all([
    db.collection('groupInvites').where('toUid', '==', uid).get(),
    db.collection('groupInvites').where('fromUid', '==', uid).get(),
    db.collection('familyInvitesTo').where('toUid', '==', uid).get(),
    db.collection('familyInvitesTo').where('fromUid', '==', uid).get(),
  ]);
  await commitInChunks(db, [...invitesTo.docs, ...invitesFrom.docs, ...famTo.docs, ...famFrom.docs].map((d) => (b) => b.delete(d.ref)));
  await db.collection('inviteSends').doc(uid).delete();

  // 3b'. app 1.0.45: their Kroger tokens and chosen store (krogerTokens/{uid}).
  await db.collection('krogerTokens').doc(uid).delete();

  // 3c. app 1.0.13: ideas, votes, feedback, reports, learned formats, purchases (see the header, step 5b).
  await deleteSocial(db, uid, email, counts);

  // 3d. Family (2026-11-27): leave it (the last member out deletes it and its shared plan, list and wishes). What they
  //     added to the shared plan stays for the others, as it is the family's now.
  counts.familyLeft = 0;
  counts.familyDeleted = 0;
  const membership = await db.collection('familyMembers').doc(uid).get();
  // App 1.0.41: every family they are in (familyIds), not only the current one; 2026-12-01: and every friend group.
  const fids = [];
  if (membership.exists) {
    for (const id of [...(membership.get('familyIds') || []), membership.get('familyId'), ...(membership.get('friendGroupIds') || [])]) {
      if (typeof id === 'string' && id && !fids.includes(id)) fids.push(id);
    }
  }
  if (membership.exists && fids.length === 0) await membership.ref.delete();
  for (const fid of fids) {
    const famRef = db.collection('families').doc(fid);
    const last = await db.runTransaction(async (tx) => {
      const fam = await tx.get(famRef);
      const members = fam.exists ? (fam.get('members') || {}) : {};
      const others = Object.keys(members).filter((k) => k !== uid);
      if (!fam.exists || others.length === 0) {
        if (fam.exists) tx.delete(famRef);
        tx.delete(membership.ref);
        return fam.exists;
      }
      // Todd (2026-12-01): if they owned it, the next longest standing member owns it now.
      tx.update(famRef, { [`members.${uid}`]: FieldValue.delete(), memberUids: FieldValue.arrayRemove(uid),
        ownerUid: require('../families').ownerAfterLeaving(fam.data(), uid) });
      tx.delete(membership.ref);
      return false;
    });
    if (last) {
      // 2026-12-02: everything under the family (families.js deleteFamilyData, the same as leaveFamily's last one
      // out): the pantry and the notify bursts were missed by the old list of collections.
      await require('../families').deleteFamilyData(fid);
      counts.familyDeleted += 1;
      await require('../familyRecipes').deleteFamilyBoxPhotos(fid);
    } else {
      counts.familyLeft += 1;
      // 2026-12-01: their family recipe box list goes with them (familyBox.js lists are keyed by owner).
      const lists = await famRef.collection('boxes').where('owner', '==', uid).get();
      await commitInChunks(db, lists.docs.map((d) => (bt) => bt.delete(d.ref)));
      // 2026-12-02: recipes they sent to the family box that still wait for the owner (with their name), and their own
      // "added to the list" burst if one is waiting.
      counts.familyPending += await require('../familyRecipes').deletePendingOf(fid, uid);
      await famRef.collection('notify').doc(uid).delete();
    }
  }

  // 3e. (2026-12-02) their stars, face and heart on shared recipes (boxMarks/{key}/people/{uid}, boxMarks.js), in every
  //     family and group, including ones they have left.
  counts.boxMarks = await require('../boxMarks').deleteMarksOf(db, uid);

  // 4. their own tree
  const userRef = db.collection('users').doc(uid);
  const userCollections = await userRef.listCollections();
  counts.userDocs = (await userRef.get()).exists ? 1 : 0;
  for (const c of userCollections) counts.userDocs += (await c.select().get()).size;
  await db.recursiveDelete(userRef);

  // 5. their AI counters: ids are `${uid}_YYYY-MM`. '_' + '`' brackets every month key.
  const usage = await db.collection(PATHS.usageCollection)
    .where(FieldPath.documentId(), '>=', `${uid}_`)
    .where(FieldPath.documentId(), '<', `${uid}\``)
    .get();
  // exact shape only, so another uid that merely starts with "<uid>_" is never touched
  const mine = usage.docs.filter((d) => d.id.length === uid.length + 8 && /_\d{4}-\d{2}$/.test(d.id));
  await commitInChunks(db, mine.map((d) => (b) => b.delete(d.ref)));
  counts.usage = mine.length;

  // 5c. Todd 2026-12-01: the other uid-keyed counters (numbers only, but they carry the uid): the paid day backstop
  // (usage/_paiduser_<uid>_<day>), learned-format saves (usage/formats_<uid>_<day>), natural-voice characters
  // (usage/tts_<uid>_<day>), label reads (usage/label_<uid>_<day>, 2026-12-01), kept AI answers (aiReplies/<uid>_<requestId>) and the cost ledger's per-account month
  // (aiCosts/<month>/people/<uid>). The app-wide totals stay: they are not personal.
  for (const [col, prefix] of [[PATHS.usageCollection, `_paiduser_${uid}_`], [PATHS.usageCollection, `formats_${uid}_`],
    [PATHS.usageCollection, `tts_${uid}_`], [PATHS.usageCollection, `label_${uid}_`], ['aiReplies', `${uid}_`]]) {
    const snap = await db.collection(col)
      .where(FieldPath.documentId(), '>=', prefix)
      .where(FieldPath.documentId(), '<', `${prefix}\uf8ff`)
      .get();
    await commitInChunks(db, snap.docs.map((d) => (b) => b.delete(d.ref)));
    counts.counters += snap.size;
  }
  for (const month of await db.collection('aiCosts').listDocuments()) {
    const person = month.collection('people').doc(uid);
    if ((await person.get()).exists) {
      await person.delete();
      counts.costMonths += 1;
    }
  }

  // 5d. Tidy in the background (2026-12-02, lib/tidyJobs.js): their jobs, tidyJobs/<uid>__<box> with every request
  // and answer under it. A batch still running at Anthropic is handed to tidyJobOrphans/<batchId> (no uid, no recipe:
  // only the batch id), so the poller cancels it and books what it cost.
  counts.tidyJobs = 0;
  const { TIDY_BATCH } = require('../config');
  const jobs = await db.collection(TIDY_BATCH.collection)
    .where(FieldPath.documentId(), '>=', `${uid}__`)
    .where(FieldPath.documentId(), '<', `${uid}__\uf8ff`)
    .get();
  for (const j of jobs.docs) {
    if (j.get('uid') !== uid) continue;
    if (['submitted', 'canceling'].includes(j.get('state'))) {
      for (const b of j.get('batches') || []) {
        if (b && typeof b.id === 'string' && !b.id.startsWith('stub_')) {
          await db.collection(TIDY_BATCH.orphans).doc(b.id).set({ batchId: b.id, at: Timestamp.now(), pollAfter: Timestamp.now() });
        }
      }
    }
    await db.recursiveDelete(j.ref);
    counts.tidyJobs += 1;
  }

  return counts;
}

/**
 * The idea counter changes that take back one vote (ideas/{id}/votes/{uid} {value: 1 | -1, at}). A vote without a
 * `value` (from before up/down voting) was an up vote. Increments, so an idea missing `up`, `down` or `score` (older
 * ideas) is not broken: the field is created at the right relative value.
 */
function voteUndo(value) {
  const down = Number(value) === -1;
  return down
    ? { down: FieldValue.increment(-1), score: FieldValue.increment(1), votes: FieldValue.increment(-1) }
    : { up: FieldValue.increment(-1), score: FieldValue.increment(-1), votes: FieldValue.increment(-1) };
}

/** Step 5b (app 1.0.13). Every query is on one field, so no new index is needed. */
async function deleteSocial(db, uid, email, counts) {
  // Their ideas, with every vote under them.
  const mine = await db.collection('ideas').where('uid', '==', uid).get();
  for (const d of mine.docs) {
    await db.recursiveDelete(d.ref);
    counts.ideas += 1;
  }
  // Their votes on everyone else's ideas: the board is small, so look under each idea; the count moves with the vote.
  const ideas = await db.collection('ideas').select().get();
  for (const idea of ideas.docs) {
    const vote = idea.ref.collection('votes').doc(uid);
    const removed = await db.runTransaction(async (tx) => {
      const [v, i] = await Promise.all([tx.get(vote), tx.get(idea.ref)]);
      if (!v.exists) return false;
      tx.delete(vote);
      // Up/down voting (2026-11-27): undo exactly what this vote added; an old {at}-only vote counts as +1.
      if (i.exists) tx.update(idea.ref, voteUndo(v.get('value')));
      return true;
    });
    if (removed) counts.ideaVotes += 1;
  }
  await db.collection('ideaPosts').doc(uid).delete();

  // Feedback: by uid, and by their verified email.
  const fb = [await db.collection('feedback').where('uid', '==', uid).get()];
  if (typeof email === 'string' && email.trim()) fb.push(await db.collection('feedback').where('email', '==', email).get());
  const seenFb = new Set();
  const fbDocs = fb.flatMap((s) => s.docs).filter((d) => !seenFb.has(d.id) && seenFb.add(d.id));
  await commitInChunks(db, fbDocs.map((d) => (b) => b.delete(d.ref)));
  counts.feedback = fbDocs.length;

  // Reports they filed go; reports about them keep what was reported (for moderation) but lose their uid.
  const filed = await db.collection('reports').where('reporterUid', '==', uid).get();
  await commitInChunks(db, filed.docs.map((d) => (b) => b.delete(d.ref)));
  counts.reports = filed.size;
  const about = await db.collection('reports').where('targetOwnerUid', '==', uid).get();
  await commitInChunks(db, about.docs.map((d) => (b) => b.update(d.ref, { targetOwnerUid: null })));
  counts.reportsAbout = about.size;

  // Learned formats they shared: the format stays for everyone, their uid goes.
  const formats = await db.collection(PATHS.importFormats).where('createdBy', '==', uid).get();
  await commitInChunks(db, formats.docs.map((d) => (b) => b.update(d.ref, { createdBy: FieldValue.delete() })));
  counts.formats = formats.size;

  // Purchase records: kept for refunds and repeated webhooks, without their uid.
  const bought = await db.collection(PATHS.purchases).where('uid', '==', uid).get();
  await commitInChunks(db, bought.docs.map((d) => (b) => b.update(d.ref, { uid: null, ownerDeleted: true })));
  counts.purchases = bought.size;
}

/**
 * Deletes every Storage object under users/{uid}/ and feedbackImages/{uid}/ and says how many there were. [bucket] is an Admin SDK bucket, or
 * null when this project has none configured. A bucket that does not exist (photo backup never set up) is "nothing to
 * delete"; any other failure throws, so the account is not reported deleted while photos remain. Idempotent.
 */
async function deleteUserPhotos(bucket, uid) {
  // One path segment, or the prefix could reach someone else's folder.
  if (typeof uid !== 'string' || !/^[A-Za-z0-9_-]{1,128}$/.test(uid)) throw new Error('uid required');
  if (!bucket) return 0;
  const notThere = (e) => e && (e.code === 404 || e.code === '404');
  let deleted = 0;
  for (const prefix of [`users/${uid}/`, `feedbackImages/${uid}/`]) {
    let query = { prefix, maxResults: 500, autoPaginate: false };
    while (query) {
      let files;
      let next;
      try {
        [files, next] = await bucket.getFiles(query);
      } catch (e) {
        if (notThere(e)) return deleted;
        throw e;
      }
      for (let i = 0; i < files.length; i += 20) {
        await Promise.all(files.slice(i, i + 20).map(async (f) => {
          try {
            await f.delete();
            deleted += 1;
          } catch (e) {
            if (!notThere(e)) throw e;
          }
        }));
      }
      query = next || null;
    }
  }
  return deleted;
}

/** Deletes the Auth user; an already-deleted user is success (idempotent). */
async function deleteAuthUser(adminAuth, uid) {
  try {
    await adminAuth.deleteUser(uid);
    return true;
  } catch (e) {
    if (e && e.code === 'auth/user-not-found') return false;
    throw e;
  }
}

/** Steps 6 and 7. The account is gone once the Auth user is: a failed second look is logged, never reported as a failure. */
async function deletePhotosAndUser(bucket, adminAuth, uid) {
  let photos = await deleteUserPhotos(bucket, uid);
  await deleteAuthUser(adminAuth, uid);
  try {
    photos += await deleteUserPhotos(bucket, uid);
  } catch (e) {
    console.error('deleteAccount: second photo sweep failed', e && e.code);
  }
  return photos;
}

module.exports = { voteUndo, deletePhotosAndUser, deleteUserData, deleteSocial, deleteUserPhotos, deleteAuthUser, isGroupChild, isTrainChild, pickHeir, joinedMillis, newInviteCode };
