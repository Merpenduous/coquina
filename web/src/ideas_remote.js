// The ideas board, reports, blocks and the Terms of Use on Firestore, for the website: a port of the app's
// apps/mobile/src/services/ideasRemote.ts, safetyRemote.ts and cloud.ts agreementsRemote (coquina-app), over the same
// documents and the same firestore.rules: ideas/{id}, ideas/{id}/votes/{uid} {value: 1 | -1, at}, ideaPosts/{uid}
// (rate limit, written in the same batch), reports/{id} (create only), users/{uid}/blocked/{other} {name, at} and the
// users/{uid} termsVersion / termsAcceptedAt fields. The shapes and words come from the app's core (packages/core).
// Everything read here is other people's text: the views only ever put it in the page as text.
import {
  collection, doc, getDoc, increment, limit, onSnapshot, query, serverTimestamp, setDoc, updateDoc, where,
  writeBatch, addDoc, deleteDoc,
} from 'firebase/firestore';
import { db } from './firebase.js';
import { IdeaProblem, Ideas, IdeaVote } from '@coquina/core-src/ideas/ideas';
import { ContentReports, SafetyProblem, SafetyText } from '@coquina/core-src/safety/safety';
import { AccountAgreements } from '@coquina/core-src/ai/aiGate';

function ideaOf(d) {
  const m = d.data() ?? {};
  const at = m.createdAt;
  return Ideas.fromFields(d.id, m, at && typeof at.toMillis === 'function' ? at.toMillis() : null);
}

/** The app's IdeasRemote (packages/core/src/ideas/ideas.ts), on the web SDK. */
export const ideasRemote = {
  watch(all, onValue, onError) {
    const base = collection(db, 'ideas');
    // Sorted in the page: no composite index, and the board is small (as the app).
    const q = all ? query(base, limit(300)) : query(base, where('hidden', '==', false), limit(300));
    return onSnapshot(q, (s) => onValue(s.docs.map(ideaOf)), () => onError());
  },
  async myVotes(uid, ids) {
    const got = await Promise.all(ids.map(async (id) => {
      try {
        const d = await getDoc(doc(db, `ideas/${id}/votes/${uid}`));
        return d.exists() ? IdeaVote.of(d.data()?.value) : 0;
      } catch {
        return 0;
      }
    }));
    const out = new Map();
    ids.forEach((id, i) => { if (got[i] !== 0) out.set(id, got[i]); });
    return out;
  },
  async post(uid, firstName, title, detail) {
    const b = writeBatch(db);
    b.set(doc(collection(db, 'ideas')), {
      title: title.trim(), detail: detail.trim(), uid, firstName, createdAt: serverTimestamp(),
      votes: 0, up: 0, down: 0, score: 0, status: 'new', hidden: false,
    });
    b.set(doc(db, `ideaPosts/${uid}`), { last: serverTimestamp() });
    try {
      await b.commit();
    } catch (e) {
      const code = String(e?.code ?? '');
      throw new IdeaProblem(code.endsWith('permission-denied') ? 'One idea a minute, please. Try again shortly.' : "Couldn't post that just now. Check your connection.");
    }
  },
  async vote(uid, idea, from, to) {
    if (from === to) return;
    const b = writeBatch(db);
    const ref = doc(db, `ideas/${idea.id}`);
    if (idea.oldShape) {
      // An old-shape idea: its counts written out in full (the rules check them against up = votes, down = 0).
      const n = Ideas.withVote(idea, from, to);
      b.update(ref, { up: n.up, down: n.down, score: Ideas.score(n), votes: Ideas.score(n) });
    } else {
      const [du, dd] = IdeaVote.delta(from, to);
      b.update(ref, { up: increment(du), down: increment(dd), score: increment(du - dd), votes: increment(du - dd) });
    }
    const v = doc(db, `ideas/${idea.id}/votes/${uid}`);
    if (to === 0) b.delete(v);
    else b.set(v, { value: to, at: serverTimestamp() });
    try {
      await b.commit();
    } catch {
      throw new IdeaProblem("Couldn't count that vote just now.");
    }
  },
  // Todd's own decisions (the rules let only his verified account make them).
  async setStatus(ideaId, status) {
    await updateDoc(doc(db, `ideas/${ideaId}`), { status });
  },
  async setHidden(ideaId, hidden) {
    await updateDoc(doc(db, `ideas/${ideaId}`), { hidden });
  },
  watchMine(uid, onValue) {
    return onSnapshot(query(collection(db, 'ideas'), where('uid', '==', uid), limit(50)),
      (s) => onValue(s.docs.map(ideaOf)),
      () => {}); // refused: nothing of mine is waiting
  },
  async moderate(ideaId, approve) {
    await updateDoc(doc(db, `ideas/${ideaId}`), {
      moderation: approve ? 'approved' : 'rejected',
      moderationReason: approve ? 'ok' : 'todd',
      moderatedAt: serverTimestamp(),
      hidden: !approve,
    });
  },
};

const withTimeout = (p, ms) => new Promise((resolve, reject) => {
  const t = setTimeout(() => reject(new Error('timeout')), ms);
  p.then((v) => { clearTimeout(t); resolve(v); }, (e) => { clearTimeout(t); reject(e); });
});

/** The app's SafetyRemote (packages/core/src/safety/safety.ts) for the signed-in person [uid]. */
export const safetyRemote = {
  async report(uid, r) {
    try {
      await withTimeout(addDoc(collection(db, 'reports'), { ...ContentReports.fields(r, uid), createdAt: serverTimestamp() }), 15000);
    } catch {
      throw new SafetyProblem(SafetyText.reportFailed);
    }
  },
  /** uid -> the name shown when they were blocked, now and on every change. Returns the stop function. */
  watchBlocked(uid, onValue) {
    return onSnapshot(collection(db, `users/${uid}/blocked`), (s) => {
      const m = new Map();
      for (const d of s.docs) {
        const name = d.data()?.name;
        m.set(d.id, typeof name === 'string' ? name : '');
      }
      onValue(m);
    }, () => {});
  },
  async block(uid, other, name) {
    if (other === uid) throw new SafetyProblem(SafetyText.notYourself);
    try {
      await setDoc(doc(db, `users/${uid}/blocked/${other}`), { name: [...name].slice(0, 60).join(''), at: serverTimestamp() });
    } catch {
      throw new SafetyProblem(SafetyText.blockFailed);
    }
  },
  async unblock(uid, other) {
    try {
      await deleteDoc(doc(db, `users/${uid}/blocked/${other}`));
    } catch {
      throw new SafetyProblem(SafetyText.unblockFailed);
    }
  },
};

/** The Terms of Use and other agreements, on the person's own users/{uid} doc (the app's agreementsRemote). Kept in
 * memory for this visit; the account copy is what the app reads too, so agreeing here counts on the phone. */
export const agreements = new AccountAgreements(null, null, {
  read: async (uid) => (await getDoc(doc(db, `users/${uid}`))).data() ?? null,
  write: (uid, a) => setDoc(doc(db, `users/${uid}`), { [a.versionField]: a.version, [a.atField]: serverTimestamp() }, { merge: true }),
});
