// Is this person on the family allowlist (the server's "Plus")? config/familyAllowlist {emails: [...], uids: [...]}
// (edited only by Todd; see rules). An email only counts when the sign-in token says the email is verified.
//
// AI economics review (Todd 2026-12-02, "your recommendations"): the dormant Play-subscription path is gone. It read
// users/{uid}/entitlements/play, which nothing ever wrote (no purchase verifier was built), so it granted nothing; it
// went so "No subscription, ever" is true in the code too. Coquina sells consumable action packs only
// (lib/ledger.js, lib/revenueCat.js). A leftover entitlements/play doc, if one exists anywhere, is simply never read.
'use strict';

const { PATHS } = require('../config');

/** Pure check on already-read data, for unit tests. {plus, source: 'FAMILY' | 'NONE'}. */
function plusFrom({ uid, email, emailVerified, allowlist }) {
  if (allowlist) {
    const uids = Array.isArray(allowlist.uids) ? allowlist.uids : [];
    const emails = Array.isArray(allowlist.emails) ? allowlist.emails.map((e) => String(e).trim().toLowerCase()) : [];
    if (uid && uids.includes(uid)) return { plus: true, source: 'FAMILY' };
    if (email && emailVerified === true && emails.includes(String(email).trim().toLowerCase())) {
      return { plus: true, source: 'FAMILY' };
    }
  }
  return { plus: false, source: 'NONE' };
}

/** Reads the allowlist with the Admin SDK (rules do not apply to it). */
async function resolvePlus(db, auth) {
  const token = auth.token || {};
  const allowSnap = await db.doc(PATHS.familyAllowlist).get();
  return plusFrom({
    uid: auth.uid,
    email: token.email,
    emailVerified: token.email_verified,
    allowlist: allowSnap.exists ? allowSnap.data() : null,
  });
}

module.exports = { plusFrom, resolvePlus };
