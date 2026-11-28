// Todd's change (app 1.0.37, Todd 2026-11-28 04:26Z: "Build the family shopping notify, deploy the server part"; the
// idea came from a family member: "Add a notification popup if a family member adds something while shopping").
//
// When someone adds an item to their family's shared grocery list (a NEW families/{fid}/grocery/{id} document), the
// other members' phones get one notification per burst: "Ann added milk, eggs and 2 more". A shopping trip adds many
// items at once, so the first add of a burst waits WAIT_MS and sends everything that person added meanwhile in one
// message; the later adds of the burst only join its list (families/{fid}/notify/{uid}, written by this function only:
// the family rules list the collections clients may touch, and `notify` is not one of them).
//
// Who wrote it comes from the trigger's auth context (no app change needed for that, and older apps' adds notify too).
// Recipients: every other member's devices (users/{uid}/devices/{id} {token, platform, familyNotify}); a device whose
// owner turned the switch off (familyNotify == false) is skipped; tokens FCM says are gone are deleted.
'use strict';

const WAIT_MS = 60 * 1000;
const BURST_MS = 5 * 60 * 1000; // a pending burst older than this is stale (its sender died): start a new one
const MAX_NAMES = 30;

/** The item's display name from a grocery sync document, or null for one that should not notify. */
function itemName(data) {
  if (!data || typeof data !== 'object') return null;
  if (data.isDeleted === true || data.checked === true) return null;
  const n = typeof data.name === 'string' ? data.name.trim().replace(/\s+/g, ' ') : '';
  return n ? n.slice(0, 60) : null;
}

/**
 * The burst decision for one add, inside a transaction: `pending` is the writer's notify doc (or null). Answers what
 * to write and whether this invocation leads (waits and sends).
 */
function joinBurst(pending, name, now) {
  if (pending && Array.isArray(pending.names) && typeof pending.at === 'number' && now - pending.at < BURST_MS) {
    const names = pending.names.includes(name) || pending.names.length >= MAX_NAMES
      ? pending.names : [...pending.names, name];
    const extra = pending.names.length >= MAX_NAMES ? (pending.extra || 0) + 1 : pending.extra || 0;
    return { lead: false, write: { names, at: pending.at, extra } };
  }
  return { lead: true, write: { names: [name], at: now, extra: 0 } };
}

/** "Ann added milk", "Ann added milk and eggs", "Ann added milk, eggs and 3 more". */
function messageText(who, names, extra = 0) {
  const n = names.length + extra;
  const shown = names.slice(0, 2);
  const rest = n - shown.length;
  let list;
  if (rest > 0) list = `${shown.join(', ')} and ${rest} more`;
  else if (shown.length === 2) list = `${shown[0]} and ${shown[1]}`;
  else list = shown[0] || 'something';
  return `${who || 'Someone'} added ${list} to the list`;
}

/** The tokens to send to: every member but the writer, devices that did not turn it off. */
function recipientTokens(memberUids, writer, devicesByUid) {
  const out = [];
  for (const uid of memberUids || []) {
    if (uid === writer) continue;
    for (const d of devicesByUid[uid] || []) {
      if (d && typeof d.token === 'string' && d.token && d.familyNotify !== false) out.push({ uid, id: d.id, token: d.token });
    }
  }
  return out;
}

/** FCM error codes that mean the token will never work again. */
const GONE = new Set(['messaging/registration-token-not-registered', 'messaging/invalid-registration-token',
  'messaging/invalid-argument']);

/**
 * The trigger's body. `deps` = { db, messaging, sleep(ms), now() } so tests can run it without Firebase.
 * Answers what happened (for logs and tests).
 */
async function onFamilyGroceryAdded({ fid, writer, data }, deps) {
  const { db, messaging, sleep, now } = deps;
  const name = itemName(data);
  if (!name || !writer) return { sent: 0, why: 'skip' };
  const famRef = db.doc(`families/${fid}`);
  const noteRef = db.doc(`families/${fid}/notify/${writer}`);
  const lead = await db.runTransaction(async (tx) => {
    const snap = await tx.get(noteRef);
    const d = joinBurst(snap.exists ? snap.data() : null, name, now());
    tx.set(noteRef, d.write);
    return d.lead;
  });
  if (!lead) return { sent: 0, why: 'joined' };
  await sleep(WAIT_MS);
  const burst = await db.runTransaction(async (tx) => {
    const snap = await tx.get(noteRef);
    if (!snap.exists) return null;
    tx.delete(noteRef);
    return snap.data();
  });
  if (!burst || !Array.isArray(burst.names) || burst.names.length === 0) return { sent: 0, why: 'empty' };
  const fam = await famRef.get();
  if (!fam.exists) return { sent: 0, why: 'no family' };
  const f = fam.data() || {};
  const memberUids = Array.isArray(f.memberUids) ? f.memberUids : [];
  if (!memberUids.includes(writer)) return { sent: 0, why: 'not a member' };
  const devicesByUid = {};
  await Promise.all(memberUids.filter((u) => u !== writer).map(async (u) => {
    const s = await db.collection(`users/${u}/devices`).get();
    devicesByUid[u] = s.docs.map((d) => ({ id: d.id, ...d.data() }));
  }));
  const to = recipientTokens(memberUids, writer, devicesByUid);
  if (to.length === 0) return { sent: 0, why: 'no devices' };
  const who = (f.members && f.members[writer] && f.members[writer].name) || 'Someone';
  const body = messageText(String(who).split(' ')[0], burst.names, burst.extra || 0);
  const res = await messaging.sendEachForMulticast({
    tokens: to.map((t) => t.token),
    notification: { title: f.name ? String(f.name).slice(0, 60) : 'Grocery list', body },
    data: { kind: 'familyGrocery', familyId: fid },
    android: { priority: 'high', notification: { tag: `family-grocery-${fid}` } },
    apns: { payload: { aps: { 'thread-id': `family-grocery-${fid}` } } },
  });
  const gone = [];
  (res.responses || []).forEach((r, i) => {
    if (!r.success && r.error && GONE.has(r.error.code)) gone.push(to[i]);
  });
  await Promise.all(gone.map((t) => db.doc(`users/${t.uid}/devices/${t.id}`).delete().catch(() => {})));
  return { sent: res.successCount || 0, pruned: gone.length, body };
}

module.exports = { WAIT_MS, BURST_MS, MAX_NAMES, itemName, joinBurst, messageText, recipientTokens, onFamilyGroceryAdded };
