// Firestore rules for the ideas board (ideas/{id}, .../votes/{uid}, ideaPosts/{uid}). Needs the Firestore emulator:
// (Todd's change (1.0.22): up / down votes with a net score; the tests above the 1.0.22 ones are the old app's shape.)
//   firebase emulators:exec --only firestore,functions,auth --project demo-coquina "npm test"
'use strict';

const { describe, it, before, after, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');
const {
  doc, getDoc, getDocs, collection, query, where, writeBatch, serverTimestamp, increment, updateDoc, deleteDoc, setDoc,
  Timestamp, setLogLevel,
} = require('firebase/firestore');

setLogLevel('silent');
const { PROJECT_ID, RULES, firestoreEmulator } = require('./helpers');

const skip = firestoreEmulator() ? false : 'Firestore emulator not running (use firebase emulators:exec)';

describe('firestore.rules: ideas board', { skip }, () => {
  let env;

  before(async () => {
    const [host, port] = firestoreEmulator().split(':');
    env = await initializeTestEnvironment({ projectId: PROJECT_ID, firestore: { rules: RULES, host, port: Number(port) } });
  });
  after(async () => { if (env) await env.cleanup(); });
  beforeEach(async () => { await env.clearFirestore(); });

  const alice = () => env.authenticatedContext('alice', { email: 'alice@example.com', email_verified: true }).firestore();
  const bob = () => env.authenticatedContext('bob', { email: 'bob@example.com', email_verified: true }).firestore();
  const todd = () => env.authenticatedContext('todd', { email: 'todd@bluegrass.digital', email_verified: true }).firestore();
  const fakeTodd = () => env.authenticatedContext('t2', { email: 'todd@bluegrass.digital', email_verified: false }).firestore();
  const anon = () => env.unauthenticatedContext().firestore();
  const seed = (fn) => env.withSecurityRulesDisabled((ctx) => fn(ctx.firestore()));

  const idea = (over = {}) => ({
    title: 'Dark mode for Cook mode',
    detail: 'Easier on the eyes at night.',
    uid: 'alice',
    firstName: 'Alice',
    createdAt: serverTimestamp(),
    votes: 0,
    status: 'new',
    hidden: false,
    ...over,
  });

  /** Posts the way the app does: the idea plus the rate-limit stamp, in one batch. */
  const post = (db, uid, id, data) => {
    const b = writeBatch(db);
    b.set(doc(db, `ideas/${id}`), data);
    b.set(doc(db, `ideaPosts/${uid}`), { last: serverTimestamp() });
    return b.commit();
  };

  const vote = (db, uid, id) => {
    const b = writeBatch(db);
    b.update(doc(db, `ideas/${id}`), { votes: increment(1) });
    b.set(doc(db, `ideas/${id}/votes/${uid}`), { at: serverTimestamp() });
    return b.commit();
  };

  const unvote = (db, uid, id) => {
    const b = writeBatch(db);
    b.update(doc(db, `ideas/${id}`), { votes: increment(-1) });
    b.delete(doc(db, `ideas/${id}/votes/${uid}`));
    return b.commit();
  };

  const seeded = (over = {}) => seed((db) => setDoc(doc(db, 'ideas/i1'), { ...idea(), createdAt: Timestamp.now(), ...over }));

  it('a signed-in person posts an idea with the stamp; signed out cannot', async () => {
    await assertSucceeds(post(alice(), 'alice', 'i1', idea()));
    await assertFails(post(anon(), 'alice', 'i2', idea()));
  });

  it('only as yourself, with the exact shape and sizes', async () => {
    await assertFails(post(alice(), 'alice', 'a', idea({ uid: 'bob' })));
    await assertFails(post(alice(), 'alice', 'b', idea({ votes: 5 })));
    await assertFails(post(alice(), 'alice', 'c', idea({ status: 'planned' })));
    await assertFails(post(alice(), 'alice', 'd', idea({ hidden: true })));
    await assertFails(post(alice(), 'alice', 'e', idea({ title: 'ab' })));
    await assertFails(post(alice(), 'alice', 'f', idea({ title: 'x'.repeat(81) })));
    await assertFails(post(alice(), 'alice', 'g', idea({ title: '      ' })));
    await assertFails(post(alice(), 'alice', 'h', idea({ detail: 'x'.repeat(501) })));
    await assertFails(post(alice(), 'alice', 'i', idea({ firstName: '' })));
    await assertFails(post(alice(), 'alice', 'j', { ...idea(), email: 'alice@example.com' }));
  });

  it('without the stamp in the same batch it is refused (no rate-limit bypass)', async () => {
    await assertFails(setDoc(doc(alice(), 'ideas/x'), idea()));
  });

  // Todd's change (2026-11-28): one idea per 10 minutes (was one a minute).
  it('one idea per 10 minutes', async () => {
    await assertSucceeds(post(alice(), 'alice', 'i1', idea()));
    await assertFails(post(alice(), 'alice', 'i2', idea({ title: 'Another idea' })));
    await seed((db) => setDoc(doc(db, 'ideaPosts/alice'), { last: Timestamp.fromMillis(Date.now() - 61000) }));
    await assertFails(post(alice(), 'alice', 'i2', idea({ title: 'Another idea' })));
    await seed((db) => setDoc(doc(db, 'ideaPosts/alice'), { last: Timestamp.fromMillis(Date.now() - 601000) }));
    await assertSucceeds(post(alice(), 'alice', 'i3', idea({ title: 'Another idea' })));
  });

  it('nobody writes another person\'s stamp', async () => {
    await assertFails(setDoc(doc(bob(), 'ideaPosts/alice'), { last: serverTimestamp() }));
  });

  it('one vote each; a second tap takes it back; the count always matches', async () => {
    await seeded();
    await assertSucceeds(vote(bob(), 'bob', 'i1'));
    await assertFails(vote(bob(), 'bob', 'i1')); // twice
    await assertSucceeds(vote(alice(), 'alice', 'i1'));
    await assertSucceeds(unvote(bob(), 'bob', 'i1'));
    await assertFails(unvote(bob(), 'bob', 'i1')); // no vote to take back
    let votes = -1;
    await env.withSecurityRulesDisabled(async (ctx) => { votes = (await getDoc(doc(ctx.firestore(), 'ideas/i1'))).data().votes; });
    if (votes !== 1) throw new Error(`votes = ${votes}`);
  });

  it('the count cannot move without the vote doc, or by more than one, or for someone else', async () => {
    await seeded();
    await assertFails(updateDoc(doc(bob(), 'ideas/i1'), { votes: increment(1) }));
    await assertFails(setDoc(doc(bob(), 'ideas/i1/votes/bob'), { at: serverTimestamp() }));
    const db = bob();
    const b = writeBatch(db);
    b.update(doc(db, 'ideas/i1'), { votes: increment(2) });
    b.set(doc(db, 'ideas/i1/votes/bob'), { at: serverTimestamp() });
    await assertFails(b.commit());
    await assertFails(vote(bob(), 'alice', 'i1'));
    await assertFails(updateDoc(doc(bob(), 'ideas/i1'), { title: 'Mine now' }));
  });

  it('reading: signed in, visible ideas; lists must ask for hidden == false', async () => {
    await seeded();
    await seed((db) => setDoc(doc(db, 'ideas/h'), { ...idea({ title: 'Hidden one' }), createdAt: Timestamp.now(), hidden: true }));
    await assertSucceeds(getDocs(query(collection(bob(), 'ideas'), where('hidden', '==', false))));
    await assertFails(getDocs(collection(bob(), 'ideas')));
    await assertFails(getDoc(doc(bob(), 'ideas/h')));
    await assertFails(getDoc(doc(anon(), 'ideas/i1')));
    await assertSucceeds(getDocs(collection(todd(), 'ideas')));
  });

  it('a vote doc is read only by its owner (and Todd)', async () => {
    await seeded();
    await vote(bob(), 'bob', 'i1');
    await assertSucceeds(getDoc(doc(bob(), 'ideas/i1/votes/bob')));
    await assertFails(getDoc(doc(alice(), 'ideas/i1/votes/bob')));
  });

  it('Todd sets the status, hides and deletes; nobody else can, not even an unverified Todd email', async () => {
    await seeded();
    await assertSucceeds(updateDoc(doc(todd(), 'ideas/i1'), { status: 'planned' }));
    await assertFails(updateDoc(doc(todd(), 'ideas/i1'), { status: 'maybe' }));
    await assertSucceeds(updateDoc(doc(todd(), 'ideas/i1'), { hidden: true }));
    await assertFails(updateDoc(doc(todd(), 'ideas/i1'), { title: 'Edited' }));
    await assertFails(updateDoc(doc(alice(), 'ideas/i1'), { status: 'shipped' }));
    await assertFails(updateDoc(doc(fakeTodd(), 'ideas/i1'), { status: 'shipped' }));
    await assertFails(deleteDoc(doc(alice(), 'ideas/i1')));
    await assertSucceeds(deleteDoc(doc(todd(), 'ideas/i1')));
  });

  // ---------------------------------------------------------------- Todd's change (1.0.22): up / down votes, net score
  const newIdea = (over = {}) => ({ ...idea(), up: 0, down: 0, score: 0, ...over });
  const seededNew = (over = {}) => seed((db) => setDoc(doc(db, 'ideas/i1'), { ...newIdea(), createdAt: Timestamp.now(), ...over }));

  /** The 1.0.22 app's write: the person's vote goes [from] -> [to] (1, -1 or 0 = none), counts by increment. */
  const cast = (db, uid, id, from, to, { voteDoc, ideaDoc } = {}) => {
    const up = (to === 1 ? 1 : 0) - (from === 1 ? 1 : 0);
    const down = (to === -1 ? 1 : 0) - (from === -1 ? 1 : 0);
    const b = writeBatch(db);
    if (ideaDoc !== false) {
      b.update(doc(db, `ideas/${id}`), ideaDoc || {
        up: increment(up), down: increment(down), score: increment(up - down), votes: increment(up - down),
      });
    }
    if (voteDoc !== false) {
      const v = doc(db, `ideas/${id}/votes/${uid}`);
      if (to === 0) b.delete(v); else b.set(v, voteDoc || { value: to, at: serverTimestamp() });
    }
    return b.commit();
  };

  const counts = async (id = 'i1') => {
    let d = null;
    await env.withSecurityRulesDisabled(async (ctx) => { d = (await getDoc(doc(ctx.firestore(), `ideas/${id}`))).data(); });
    return { up: d.up, down: d.down, score: d.score, votes: d.votes };
  };

  const expectCounts = async (want, id = 'i1') => {
    const got = await counts(id);
    for (const k of Object.keys(want)) {
      if (got[k] !== want[k]) throw new Error(`${k} = ${got[k]}, want ${want[k]} (${JSON.stringify(got)})`);
    }
  };

  it('1.0.22: a new idea starts at 0 up, 0 down, score 0; faked counts are refused', async () => {
    await assertSucceeds(post(alice(), 'alice', 'i1', newIdea()));
    await seed((db) => setDoc(doc(db, 'ideaPosts/alice'), { last: Timestamp.fromMillis(Date.now() - 61000) }));
    await assertFails(post(alice(), 'alice', 'a', newIdea({ up: 1 })));
    await assertFails(post(alice(), 'alice', 'b', newIdea({ down: 1 })));
    await assertFails(post(alice(), 'alice', 'c', newIdea({ score: 3 })));
    await assertFails(post(alice(), 'alice', 'd', newIdea({ votes: 3, score: 3, up: 3 })));
    await assertFails(post(alice(), 'alice', 'e', { ...idea(), up: 0, down: 0 })); // part of the new shape
  });

  it('1.0.22: vote up, vote down, switch, clear; the counts follow every step', async () => {
    await seededNew();
    await assertSucceeds(cast(bob(), 'bob', 'i1', 0, 1)); // up
    await expectCounts({ up: 1, down: 0, score: 1, votes: 1 });
    await assertSucceeds(cast(alice(), 'alice', 'i1', 0, -1)); // down
    await expectCounts({ up: 1, down: 1, score: 0, votes: 0 });
    await assertSucceeds(cast(bob(), 'bob', 'i1', 1, -1)); // switch up -> down
    await expectCounts({ up: 0, down: 2, score: -2, votes: -2 });
    await assertSucceeds(cast(alice(), 'alice', 'i1', -1, 1)); // switch down -> up
    await expectCounts({ up: 1, down: 1, score: 0, votes: 0 });
    await assertSucceeds(cast(bob(), 'bob', 'i1', -1, 0)); // clear a down vote
    await expectCounts({ up: 1, down: 0, score: 1, votes: 1 });
    await assertSucceeds(cast(alice(), 'alice', 'i1', 1, 0)); // clear an up vote
    await expectCounts({ up: 0, down: 0, score: 0, votes: 0 });
  });

  it('1.0.22: one vote each: the same vote twice, or a second fresh vote, is refused', async () => {
    await seededNew();
    await assertSucceeds(cast(bob(), 'bob', 'i1', 0, 1));
    await assertFails(cast(bob(), 'bob', 'i1', 0, 1)); // as if new again: counts would say 2
    await assertFails(cast(bob(), 'bob', 'i1', 1, 1)); // no change at all
    await assertFails(cast(bob(), 'bob', 'i1', 0, -1)); // a second vote the other way
    await assertFails(cast(bob(), 'bob', 'i1', -1, 0)); // clearing a vote that isn't there
    await expectCounts({ up: 1, down: 0, score: 1, votes: 1 });
  });

  it("1.0.22: nobody writes or reads someone else's vote", async () => {
    await seededNew();
    await assertFails(cast(bob(), 'alice', 'i1', 0, 1));
    await assertSucceeds(cast(alice(), 'alice', 'i1', 0, 1));
    await assertFails(cast(bob(), 'alice', 'i1', 1, 0)); // take alice's back
    await assertFails(cast(bob(), 'alice', 'i1', 1, -1)); // switch alice's
    await assertFails(getDoc(doc(bob(), 'ideas/i1/votes/alice')));
    await assertSucceeds(getDoc(doc(alice(), 'ideas/i1/votes/alice')));
    await assertSucceeds(getDoc(doc(todd(), 'ideas/i1/votes/alice')));
    await expectCounts({ up: 1, down: 0, score: 1, votes: 1 });
  });

  it('1.0.22: the counts must match the vote doc, in the same batch', async () => {
    await seededNew();
    // a vote doc with no count change, and a count change with no vote doc
    await assertFails(cast(bob(), 'bob', 'i1', 0, 1, { ideaDoc: false }));
    await assertFails(cast(bob(), 'bob', 'i1', 0, 1, { voteDoc: false }));
    // up by two; up counted as down; score or votes left behind
    await assertFails(cast(bob(), 'bob', 'i1', 0, 1, { ideaDoc: { up: increment(2), score: increment(2), votes: increment(2) } }));
    await assertFails(cast(bob(), 'bob', 'i1', 0, 1, { ideaDoc: { down: increment(1), score: increment(-1), votes: increment(-1) } }));
    await assertFails(cast(bob(), 'bob', 'i1', 0, 1, { ideaDoc: { up: increment(1) } }));
    await assertFails(cast(bob(), 'bob', 'i1', 0, 1, { ideaDoc: { up: increment(1), score: increment(1) } }));
    // a value other than 1 / -1, or extra fields on the vote
    await assertFails(cast(bob(), 'bob', 'i1', 0, 1, { voteDoc: { value: 2, at: serverTimestamp() } }));
    await assertFails(cast(bob(), 'bob', 'i1', 0, 1, { voteDoc: { value: 1, at: serverTimestamp(), weight: 5 } }));
    await assertFails(cast(bob(), 'bob', 'i1', 0, 1, { voteDoc: { value: 1 } }));
    // a vote doc on its own
    await assertFails(setDoc(doc(bob(), 'ideas/i1/votes/bob'), { value: 1, at: serverTimestamp() }));
    await expectCounts({ up: 0, down: 0, score: 0, votes: 0 });
    // and a switch must move both counts
    await assertSucceeds(cast(bob(), 'bob', 'i1', 0, 1));
    await assertFails(cast(bob(), 'bob', 'i1', 1, -1, { ideaDoc: { down: increment(1), score: increment(-1), votes: increment(-1) } }));
    await expectCounts({ up: 1, down: 0, score: 1, votes: 1 });
  });

  it('1.0.22: the score cannot be faked, and voters change nothing else', async () => {
    await seededNew();
    await assertFails(updateDoc(doc(bob(), 'ideas/i1'), { score: 50 }));
    await assertFails(updateDoc(doc(bob(), 'ideas/i1'), { score: 50, votes: 50, up: 50 }));
    await assertFails(updateDoc(doc(alice(), 'ideas/i1'), { score: 50 })); // not even the idea's owner
    await assertFails(cast(bob(), 'bob', 'i1', 0, 1, {
      ideaDoc: { up: increment(1), score: increment(1), votes: increment(1), title: 'Mine now' },
    }));
    await assertFails(cast(bob(), 'bob', 'i1', 0, 1, {
      ideaDoc: { up: increment(1), score: increment(1), votes: increment(1), status: 'planned' },
    }));
    await assertFails(cast(bob(), 'bob', 'i1', 0, 1, {
      ideaDoc: { up: increment(1), score: increment(1), votes: increment(1), hidden: true },
    }));
    // Todd too: status and hidden only, never the counts
    await assertFails(updateDoc(doc(todd(), 'ideas/i1'), { score: 9 }));
    await expectCounts({ up: 0, down: 0, score: 0, votes: 0 });
  });

  it('1.0.22: hidden ideas stay unreadable and take no votes; Todd still moderates', async () => {
    await seededNew({ hidden: true });
    await assertFails(getDoc(doc(bob(), 'ideas/i1')));
    await assertFails(getDocs(collection(bob(), 'ideas')));
    await assertFails(cast(bob(), 'bob', 'i1', 0, 1));
    await assertFails(cast(bob(), 'bob', 'i1', 0, -1));
    await assertFails(cast(todd(), 'todd', 'i1', 0, 1));
    await expectCounts({ up: 0, down: 0, score: 0, votes: 0 });
    await assertSucceeds(updateDoc(doc(todd(), 'ideas/i1'), { hidden: false, status: 'considering' }));
    await assertSucceeds(cast(bob(), 'bob', 'i1', 0, 1));
    await assertSucceeds(updateDoc(doc(todd(), 'ideas/i1'), { hidden: true }));
    await assertFails(cast(bob(), 'bob', 'i1', 1, 0)); // hidden again: frozen
    await expectCounts({ up: 1, down: 0, score: 1, votes: 1 });
  });

  it('1.0.22: an old-shape idea (and its old {at} votes) converts on the first new vote', async () => {
    await seeded({ votes: 2 }); // posted by 1.0.21: no up / down / score
    await seed(async (db) => {
      await setDoc(doc(db, 'ideas/i1/votes/bob'), { at: Timestamp.now() });
      await setDoc(doc(db, 'ideas/i1/votes/carol'), { at: Timestamp.now() });
    });
    const db = alice();
    // the 1.0.22 app writes the numbers out in full for an old-shape idea; anything else is refused
    await assertFails(cast(db, 'alice', 'i1', 0, -1, { ideaDoc: { up: 0, down: 1, score: -1, votes: -1 } }));
    await assertFails(cast(db, 'alice', 'i1', 0, -1, { ideaDoc: { up: 2, down: 1, score: 2, votes: 1 } }));
    await assertSucceeds(cast(db, 'alice', 'i1', 0, -1, { ideaDoc: { up: 2, down: 1, score: 1, votes: 1 } }));
    await expectCounts({ up: 2, down: 1, score: 1, votes: 1 });
    // bob's old {at} vote counts as up: he switches it to down, then clears it
    await assertSucceeds(cast(bob(), 'bob', 'i1', 1, -1));
    await expectCounts({ up: 1, down: 2, score: -1, votes: -1 });
    await assertSucceeds(cast(bob(), 'bob', 'i1', -1, 0));
    await expectCounts({ up: 1, down: 1, score: 0, votes: 0 });
  });

  it("1.0.22: an app up to 1.0.21 still votes on old-shape ideas, but can't touch a new-shape count", async () => {
    await seeded();
    await assertSucceeds(vote(bob(), 'bob', 'i1'));
    await assertSucceeds(unvote(bob(), 'bob', 'i1'));
    await env.clearFirestore();
    await seededNew();
    await assertFails(vote(bob(), 'bob', 'i1'));
    await assertSucceeds(cast(alice(), 'alice', 'i1', 0, 1));
    await assertFails(unvote(alice(), 'alice', 'i1')); // the old take-back leaves up / score behind
    await expectCounts({ up: 1, down: 0, score: 1, votes: 1 });
  });

  it('1.0.22: an old app cannot strip the new counts off an idea', async () => {
    await seededNew({ up: 3, score: 3, votes: 3 });
    const db = bob();
    const b = writeBatch(db);
    b.set(doc(db, 'ideas/i1'), { ...idea(), createdAt: Timestamp.now(), votes: 4 }); // a full overwrite, old shape
    b.set(doc(db, 'ideas/i1/votes/bob'), { at: serverTimestamp() });
    await assertFails(b.commit());
    await expectCounts({ up: 3, down: 0, score: 3, votes: 3 });
  });

  it('1.0.22: after deleteAccount lowered `votes` alone, the idea still takes votes (votes moves with the score)', async () => {
    await seededNew({ up: 2, score: 2, votes: 1 }); // deleteAccount (Admin SDK) took one off `votes` only
    await assertSucceeds(cast(bob(), 'bob', 'i1', 0, -1));
    await expectCounts({ up: 2, down: 1, score: 1, votes: 0 });
    await assertFails(cast(alice(), 'alice', 'i1', 0, 1, { ideaDoc: { up: increment(1), score: increment(1), votes: increment(2) } }));
  });

  // Todd's change (moderation, 2026-11-27): a new idea is hidden until checked; its author still sees it; only Todd
  // writes the moderation fields; votes only on visible ideas; the old apps' list query still works.
  it('moderation: the author reads their own hidden idea (asking for uid == theirs); others cannot', async () => {
    await seededNew({ hidden: true, moderation: 'pending', moderationReason: '' });
    await assertSucceeds(getDoc(doc(alice(), 'ideas/i1')));
    await assertSucceeds(getDocs(query(collection(alice(), 'ideas'), where('uid', '==', 'alice'))));
    await assertFails(getDoc(doc(bob(), 'ideas/i1')));
    await assertFails(getDocs(query(collection(bob(), 'ideas'), where('uid', '==', 'alice'))));
    // apps up to 1.0.24 list with hidden == false: still allowed, and the pending idea is not in it
    const visible = await assertSucceeds(getDocs(query(collection(bob(), 'ideas'), where('hidden', '==', false))));
    assert.equal(visible.size, 0);
    await assertFails(cast(bob(), 'bob', 'i1', 0, 1));
    await assertFails(cast(alice(), 'alice', 'i1', 0, 1));
  });

  it('moderation: only Todd approves or rejects; authors and voters cannot touch the moderation fields', async () => {
    await seededNew({ hidden: true, moderation: 'needs_human', moderationReason: 'link' });
    await assertFails(updateDoc(doc(alice(), 'ideas/i1'), { moderation: 'approved', hidden: false }));
    await assertFails(updateDoc(doc(fakeTodd(), 'ideas/i1'), { moderation: 'approved', hidden: false }));
    await assertFails(updateDoc(doc(todd(), 'ideas/i1'), { moderation: 'whatever' }));
    await assertFails(updateDoc(doc(todd(), 'ideas/i1'), { title: 'edited' }));
    await assertSucceeds(updateDoc(doc(todd(), 'ideas/i1'),
      { moderation: 'approved', moderationReason: 'ok', moderatedAt: serverTimestamp(), hidden: false }));
    await assertSucceeds(getDoc(doc(bob(), 'ideas/i1')));
    await assertSucceeds(cast(bob(), 'bob', 'i1', 0, 1));
    await assertSucceeds(updateDoc(doc(todd(), 'ideas/i1'), { moderation: 'rejected', moderationReason: 'spam', hidden: true }));
    await assertFails(getDoc(doc(bob(), 'ideas/i1')));
  });

  it('moderation: an app cannot post an idea that claims to be approved already', async () => {
    await assertFails(post(alice(), 'alice', 'i9', { ...idea(), up: 0, down: 0, score: 0, moderation: 'approved' }));
    await assertSucceeds(post(alice(), 'alice', 'i9', { ...idea(), up: 0, down: 0, score: 0 }));
  });

  it('the private feedback is still unreadable', async () => {
    await seed((db) => setDoc(doc(db, 'feedback/f1'), { message: 'secret' }));
    await assertFails(getDoc(doc(alice(), 'feedback/f1')));
  });
});

describe('firestore.rules: learned import formats', { skip }, () => {
  let env;
  before(async () => {
    const [host, port] = firestoreEmulator().split(':');
    env = await initializeTestEnvironment({ projectId: PROJECT_ID, firestore: { rules: RULES, host, port: Number(port) } });
  });
  after(async () => { if (env) await env.cleanup(); });
  beforeEach(async () => { await env.clearFirestore(); });

  it('signed-in people read; nobody writes from the app; Todd deletes', async () => {
    await env.withSecurityRulesDisabled((ctx) => setDoc(doc(ctx.firestore(), 'importFormats/f1'), { formatName: 'X' }));
    const alice = env.authenticatedContext('alice', { email: 'alice@example.com', email_verified: true }).firestore();
    const todd = env.authenticatedContext('todd', { email: 'todd@bluegrass.digital', email_verified: true }).firestore();
    await assertSucceeds(getDoc(doc(alice, 'importFormats/f1')));
    await assertFails(getDoc(doc(env.unauthenticatedContext().firestore(), 'importFormats/f1')));
    await assertFails(setDoc(doc(alice, 'importFormats/f2'), { formatName: 'Mine' }));
    await assertFails(updateDoc(doc(alice, 'importFormats/f1'), { formatName: 'Y' }));
    await assertFails(deleteDoc(doc(alice, 'importFormats/f1')));
    await assertSucceeds(deleteDoc(doc(todd, 'importFormats/f1')));
  });
});
