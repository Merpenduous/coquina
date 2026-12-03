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
//
// Shopping mode (Todd 2026-12-03: "if someone adds something while you are shopping (regardless of store) it puts a
// huge popup on the screen and says <family member> added X"). A phone in Shopping mode on the family's list writes
// shoppingUntil (a timestamp, at most 2 hours on) on its own users/{uid}/devices/{id} document. Such a phone gets each
// add AT ONCE instead of after the minute's burst, "Sarah added eggs · Kroger" (the app's popup words, coquina-app
// core grocery/shoppingMode.ts AddPopup.text), at most one push per SHOP_GAP_MS: adds inside that gap wait and go
// together in the next one ("Sarah added eggs, milk and 2 more"). Its pending adds live in families/{fid}/notify/
// shop_{uid} (function-only, as the bursts). A shopping phone is left out of the burst, so it never hears an add twice.
'use strict';

const WAIT_MS = 60 * 1000;
const BURST_MS = 5 * 60 * 1000; // a pending burst older than this is stale (its sender died): start a new one
const MAX_NAMES = 30;
/** One push per shopper this often at most (coquina-app core SHOPPING_PUSH_GAP_MS). */
const SHOP_GAP_MS = 20 * 1000;
/** A shopper's waiting batch older than this lost its sender: the next add sends it. */
const SHOP_STALE_MS = SHOP_GAP_MS + 60 * 1000;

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

/** A Firestore Timestamp (or epoch ms) as epoch ms; anything else null. */
function millisOf(v) {
  if (typeof v === 'number' && Number.isFinite(v)) return v;
  if (v && typeof v.toMillis === 'function') return v.toMillis();
  return null;
}

/** Is this device in Shopping mode at [now]? */
const shoppingAt = (d, now) => d != null && now != null && (millisOf(d.shoppingUntil) ?? 0) > now;

/** The tokens to send to: every member but the writer, devices that did not turn it off. With [now]: not the devices
 * in Shopping mode then (they hear each add at once, notifyShoppers). */
function recipientTokens(memberUids, writer, devicesByUid, now = null) {
  const out = [];
  for (const uid of memberUids || []) {
    if (uid === writer) continue;
    for (const d of devicesByUid[uid] || []) {
      if (shoppingAt(d, now)) continue;
      if (d && typeof d.token === 'string' && d.token && d.familyNotify !== false) out.push({ uid, id: d.id, token: d.token });
    }
  }
  return out;
}

// ------------------------------------------------------------------------------------------------ Shopping mode

/** "Sarah Jane" -> "Sarah"; blank -> null. */
function firstName(name) {
  const w = String(name == null ? '' : name).trim().split(/\s+/)[0] || '';
  return w || null;
}

/** "eggs", "eggs and milk", "eggs, milk and 2 more" (core itemsText). */
function itemsText(names) {
  if (names.length === 0) return 'something';
  if (names.length === 1) return names[0];
  if (names.length === 2) return `${names[0]} and ${names[1]}`;
  return `${names[0]}, ${names[1]} and ${names.length - 2} more`;
}

/** adds [{who, name, store}] -> "Sarah added eggs · Kroger" / "Sarah and Tom added eggs and milk" / "Someone added
 * eggs": the app's popup line (core AddPopup.text), the store only when every line is for the same one. */
function shoppingText(adds) {
  const who = [];
  for (const a of adds) {
    const n = firstName(a.who) || 'Someone';
    if (!who.includes(n)) who.push(n);
  }
  const named = who.length > 1 ? who.filter((n) => n !== 'Someone') : who;
  const whoLine = named.length === 1 ? named[0] : named.length === 2 ? `${named[0]} and ${named[1]}` : `${named[0]}, ${named[1]} and others`;
  const stores = new Set(adds.map((a) => (typeof a.store === 'string' && a.store.trim()) || null));
  const store = stores.size === 1 ? [...stores][0] : null;
  return `${whoLine} added ${itemsText(adds.map((a) => a.name))}${store ? ` · ${store}` : ''}`;
}

/**
 * One add for one shopper, inside a transaction: `pending` is families/{fid}/notify/shop_{uid} ({lastAt, adds,
 * waitingSince}) or null. Answers { send } (send these adds now), { lead, waitMs } (wait, then send what gathered) or
 * { joined }, and the doc to write.
 */
function joinShopper(pending, add, now) {
  const p = pending && typeof pending === 'object' ? pending : {};
  const lastAt = typeof p.lastAt === 'number' ? p.lastAt : null;
  const waiting = typeof p.waitingSince === 'number' && now - p.waitingSince < SHOP_STALE_MS;
  const before = Array.isArray(p.adds) ? p.adds : [];
  const adds = before.length >= MAX_NAMES ? before : [...before, add];
  if (waiting) return { joined: true, write: { lastAt, adds, waitingSince: p.waitingSince } };
  if (lastAt === null || now - lastAt >= SHOP_GAP_MS) return { send: adds, write: { lastAt: now, adds: [], waitingSince: null } };
  return { lead: true, waitMs: lastAt + SHOP_GAP_MS - now, write: { lastAt, adds, waitingSince: now } };
}

/** The devices of [uid] in Shopping mode at [now], with a token. */
async function shoppingDevices(db, uid, now) {
  const s = await db.collection(`users/${uid}/devices`).get();
  return s.docs.map((d) => ({ id: d.id, ...d.data() }))
    .filter((d) => typeof d.token === 'string' && d.token && shoppingAt(d, now))
    .map((d) => ({ uid, id: d.id, token: d.token }));
}

async function sendShopping(db, messaging, fid, title, to, adds) {
  if (to.length === 0 || adds.length === 0) return { sent: 0, pruned: 0 };
  const res = await messaging.sendEachForMulticast({
    tokens: to.map((t) => t.token),
    notification: { title, body: shoppingText(adds) },
    data: { kind: 'shoppingAdd', familyId: fid },
    android: { priority: 'high', notification: { tag: `shopping-${fid}` } },
    apns: { payload: { aps: { 'thread-id': `shopping-${fid}` } } },
  });
  const gone = [];
  (res.responses || []).forEach((r, i) => {
    if (!r.success && r.error && GONE.has(r.error.code)) gone.push(to[i]);
  });
  await Promise.all(gone.map((t) => db.doc(`users/${t.uid}/devices/${t.id}`).delete().catch(() => {})));
  return { sent: res.successCount || 0, pruned: gone.length };
}

/**
 * Shopping mode: the add goes at once to every OTHER member's phone that is shopping, at most one push per SHOP_GAP_MS
 * per shopper (the rest wait and go together). `deps` as onFamilyGroceryAdded's. Answers what happened.
 */
async function notifyShoppers({ fid, writer, data }, deps) {
  const { db, messaging, sleep, now } = deps;
  const name = itemName(data);
  if (!name || !writer) return { sent: 0, why: 'skip' };
  const fam = await db.doc(`families/${fid}`).get();
  if (!fam.exists) return { sent: 0, why: 'no family' };
  const f = fam.data() || {};
  const memberUids = Array.isArray(f.memberUids) ? f.memberUids : [];
  if (!memberUids.includes(writer)) return { sent: 0, why: 'not a member' };
  const t0 = now();
  const shoppers = [];
  await Promise.all(memberUids.filter((u) => u !== writer).map(async (u) => {
    const devs = await shoppingDevices(db, u, t0);
    if (devs.length > 0) shoppers.push(u);
  }));
  if (shoppers.length === 0) return { sent: 0, why: 'no shoppers' };
  const who = (f.members && f.members[writer] && f.members[writer].name) || null;
  const store = typeof data.store === 'string' && data.store.trim() ? data.store.trim().slice(0, 60) : null;
  const add = { who: firstName(who), name, store };
  const title = f.name ? String(f.name).slice(0, 60) : 'Grocery list';
  let sent = 0;
  let pruned = 0;
  await Promise.all(shoppers.map(async (uid) => {
    const ref = db.doc(`families/${fid}/notify/shop_${uid}`);
    const d = await db.runTransaction(async (tx) => {
      const snap = await tx.get(ref);
      const r = joinShopper(snap.exists ? snap.data() : null, add, now());
      tx.set(ref, r.write);
      return r;
    });
    let adds = d.send || null;
    if (d.lead) {
      await sleep(Math.max(0, d.waitMs));
      adds = await db.runTransaction(async (tx) => {
        const snap = await tx.get(ref);
        const p = snap.exists ? snap.data() : {};
        tx.set(ref, { lastAt: now(), adds: [], waitingSince: null });
        return Array.isArray(p.adds) ? p.adds : [];
      });
    }
    if (!adds || adds.length === 0) return;
    // Still shopping now (after the wait)?
    const r = await sendShopping(db, messaging, fid, title, await shoppingDevices(db, uid, now()), adds);
    sent += r.sent;
    pruned += r.pruned;
  }));
  return { sent, pruned };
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
  // Phones in Shopping mode had each add at once (notifyShoppers): not again here.
  const to = recipientTokens(memberUids, writer, devicesByUid, now());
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

module.exports = {
  WAIT_MS, BURST_MS, MAX_NAMES, SHOP_GAP_MS, SHOP_STALE_MS, itemName, joinBurst, messageText, recipientTokens, onFamilyGroceryAdded,
  millisOf, firstName, shoppingText, joinShopper, notifyShoppers,
};
