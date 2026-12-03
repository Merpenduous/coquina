#!/usr/bin/env node
// Who besides the owner may use the website's hidden mockup gallery (#/mockups; docs/MOCKUPS.md). Todd runs it.
// The list is ops/mockups reviewerUids in Firestore: server-only (no rule matches ops/*), never in this public repo.
// The owner (the verified address every owner-only feature uses) is always in and is not on this list.
//
//   node tools/mockups-reviewers.js list --project recipe-14bb2
//   node tools/mockups-reviewers.js add <their sign-in email> --project recipe-14bb2 --write --confirm recipe-14bb2
//   node tools/mockups-reviewers.js remove <their sign-in email> --project recipe-14bb2 --write --confirm recipe-14bb2
//
// add / remove are DRY RUNS without --write. The person must have signed in to Coquina once (the app or the website),
// so their account exists. Takes effect on their next page load; nothing to redeploy. Prints first names and counts,
// never uids. Credentials and the emulator: as tools/mockups-upload.js.
'use strict';

const path = require('node:path');
const { decideTarget, admin } = require('./mockups-upload');
const lib = require(path.join(__dirname, '..', 'functions', 'lib', 'mockups'));

/** Pure: the command and its email, or why not. */
function decideCommand(positional) {
  const [cmd, email] = positional;
  if (cmd === 'list') return { ok: true, cmd };
  if (cmd !== 'add' && cmd !== 'remove') return { ok: false, reason: 'Say list, add <email> or remove <email>.' };
  if (typeof email !== 'string' || !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) return { ok: false, reason: `${cmd} needs the email they sign in with.` };
  return { ok: true, cmd, email: email.toLowerCase() };
}

const firstOf = (user) => lib.firstNameOf({ name: user?.displayName }) || 'someone without a display name';

async function main() {
  const t = decideTarget(process.argv.slice(2), process.env);
  if (!t.ok) { console.error(t.reason); process.exit(2); }
  const c = decideCommand(t.positional);
  if (!c.ok) { console.error(c.reason); process.exit(2); }
  const a = admin(t);
  const ref = a.db.doc(lib.MOCKUPS.configDoc);
  const snap = await ref.get();
  const now = Array.isArray(snap.get('reviewerUids')) ? snap.get('reviewerUids') : [];
  if (c.cmd === 'list') {
    const names = await Promise.all(now.map((uid) => a.auth.getUser(uid).then(firstOf, () => '(account deleted)')));
    console.log(`${now.length} reviewer${now.length === 1 ? '' : 's'} besides the owner${names.length ? `: ${names.join(', ')}` : ''}.`);
    return;
  }
  let user;
  try {
    user = await a.auth.getUserByEmail(c.email);
  } catch (e) {
    console.error(e && e.code === 'auth/user-not-found' ? 'No Coquina account with that email yet: ask them to sign in once.' : `Lookup failed: ${e && e.code}`);
    process.exit(1);
  }
  const next = lib.reviewersAfter(now, user.uid, c.cmd);
  const changed = next.length !== now.length;
  if (!changed) { console.log(`${firstOf(user)} is ${c.cmd === 'add' ? 'already' : 'not'} a reviewer.`); return; }
  if (!t.write) { console.log(`DRY RUN: would ${c.cmd} ${firstOf(user)} (${next.length} reviewer(s) after). Add --write --confirm ${t.project}.`); return; }
  await ref.set({ reviewerUids: next, updatedAt: a.FieldValue.serverTimestamp() }, { merge: true });
  console.log(`${c.cmd === 'add' ? 'Added' : 'Removed'} ${firstOf(user)}. ${next.length} reviewer(s) besides the owner.`);
}

if (require.main === module) main().catch((e) => { console.error(e && (e.code || e.message)); process.exit(1); });

module.exports = { decideCommand };
