// Is this person on Coquina Plus? Two ways in:
//   1. The family allowlist, config/familyAllowlist {emails: [...], uids: [...]} (edited only by Todd; see rules).
//      An email only counts when the sign-in token says the email is verified.
//   2. A verified Play subscription record users/{uid}/entitlements/play {active, expiresAt}.
//      NOT WRITTEN BY ANYTHING YET. It is meant to be written only by a future server-side verifier that checks the
//      purchase token with the Google Play Developer API (purchases.subscriptionsv2.get). That needs a service
//      account linked in Play Console, which does not exist yet, so Play purchases do not grant Plus on the
//      server today. Clients can never write it (firestore.rules).
'use strict';

const { PATHS } = require('../config');

function toMillis(v) {
  if (v == null) return null;
  if (typeof v === 'number') return v;
  if (typeof v.toMillis === 'function') return v.toMillis(); // Firestore Timestamp
  if (v instanceof Date) return v.getTime();
  return null;
}

/** Pure check on already-read data, for unit tests. */
function plusFrom({ uid, email, emailVerified, allowlist, play, nowMs = Date.now() }) {
  if (allowlist) {
    const uids = Array.isArray(allowlist.uids) ? allowlist.uids : [];
    const emails = Array.isArray(allowlist.emails) ? allowlist.emails.map((e) => String(e).trim().toLowerCase()) : [];
    if (uid && uids.includes(uid)) return { plus: true, source: 'FAMILY' };
    if (email && emailVerified === true && emails.includes(String(email).trim().toLowerCase())) {
      return { plus: true, source: 'FAMILY' };
    }
  }
  if (play && play.active === true) {
    const expires = toMillis(play.expiresAt);
    if (expires == null || expires > nowMs) return { plus: true, source: 'PLAY' };
  }
  return { plus: false, source: 'NONE' };
}

/** Reads the allowlist and the Play record with the Admin SDK (rules do not apply to it). */
async function resolvePlus(db, auth) {
  const uid = auth.uid;
  const token = auth.token || {};
  const [allowSnap, playSnap] = await Promise.all([
    db.doc(PATHS.familyAllowlist).get(),
    db.doc(PATHS.playEntitlement(uid)).get(),
  ]);
  return plusFrom({
    uid,
    email: token.email,
    emailVerified: token.email_verified,
    allowlist: allowSnap.exists ? allowSnap.data() : null,
    play: playSnap.exists ? playSnap.data() : null,
  });
}

module.exports = { plusFrom, resolvePlus };
