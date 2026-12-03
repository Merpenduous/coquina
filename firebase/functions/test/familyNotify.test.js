// Todd's change (app 1.0.37): family shopping notify (familyNotify.js), with an in-memory Firestore and FCM.
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const N = require('../familyNotify');

function fakeDb(initial = {}) {
  const docs = new Map(Object.entries(initial));
  const snap = (path) => { const d = docs.get(path); return { exists: docs.has(path), id: path.split('/').pop(), data: () => d }; };
  const doc = (path) => ({
    path,
    get: async () => snap(path),
    set: async (d) => { docs.set(path, d); },
    delete: async () => { docs.delete(path); },
  });
  return {
    docs,
    doc,
    collection: (path) => ({
      get: async () => ({
        docs: [...docs.keys()].filter((k) => k.startsWith(`${path}/`) && k.split('/').length === path.split('/').length + 1)
          .map(snap),
      }),
    }),
    runTransaction: async (fn) => fn({
      get: async (ref) => snap(ref.path),
      set: (ref, d) => docs.set(ref.path, d),
      delete: (ref) => docs.delete(ref.path),
    }),
  };
}

function fakeMessaging(fail = {}) {
  const sent = [];
  return {
    sent,
    sendEachForMulticast: async (m) => {
      sent.push(m);
      const responses = m.tokens.map((t) => (fail[t] ? { success: false, error: { code: fail[t] } } : { success: true }));
      return { successCount: responses.filter((r) => r.success).length, responses };
    },
  };
}

const family = {
  'families/f1': { name: 'Smith kitchen', memberUids: ['ann', 'bob', 'cy'], members: { ann: { name: 'Ann Smith' }, bob: { name: 'Bob' }, cy: { name: 'Cy' } } },
  'users/bob/devices/d1': { token: 'tok-bob', platform: 'android' },
  'users/cy/devices/d2': { token: 'tok-cy', platform: 'ios', familyNotify: false },
  'users/ann/devices/d3': { token: 'tok-ann', platform: 'android' },
};

test('itemName: a new, unchecked item with a name; deleted, checked and nameless ones never notify', () => {
  assert.equal(N.itemName({ name: '  Whole   milk ' }), 'Whole milk');
  assert.equal(N.itemName({ name: 'milk', checked: true }), null);
  assert.equal(N.itemName({ name: 'milk', isDeleted: true }), null);
  assert.equal(N.itemName({ name: '' }), null);
  assert.equal(N.itemName(null), null);
});

test('messageText: one, two, and many', () => {
  assert.equal(N.messageText('Ann', ['milk']), 'Ann added milk to the list');
  assert.equal(N.messageText('Ann', ['milk', 'eggs']), 'Ann added milk and eggs to the list');
  assert.equal(N.messageText('Ann', ['milk', 'eggs', 'bread', 'jam']), 'Ann added milk, eggs and 2 more to the list');
  assert.equal(N.messageText('Ann', ['milk'], 3), 'Ann added milk and 3 more to the list');
});

test('joinBurst: the first add leads; later adds join; a stale burst starts again; duplicates are kept once', () => {
  const a = N.joinBurst(null, 'milk', 1000);
  assert.equal(a.lead, true);
  const b = N.joinBurst(a.write, 'eggs', 2000);
  assert.equal(b.lead, false);
  assert.deepEqual(b.write.names, ['milk', 'eggs']);
  assert.deepEqual(N.joinBurst(b.write, 'milk', 3000).write.names, ['milk', 'eggs']);
  assert.equal(N.joinBurst(b.write, 'jam', 1000 + N.BURST_MS).lead, true);
});

test('a burst of adds sends ONE notification to the other members, skipping a switched-off phone', async () => {
  const db = fakeDb(family);
  const messaging = fakeMessaging();
  let wake;
  const sleeping = new Promise((r) => { wake = r; });
  let t = 1000;
  const deps = { db, messaging, now: () => t, sleep: () => sleeping };
  const first = N.onFamilyGroceryAdded({ fid: 'f1', writer: 'ann', data: { name: 'milk' } }, deps);
  await new Promise((r) => setImmediate(r));
  t += 5000;
  assert.deepEqual(await N.onFamilyGroceryAdded({ fid: 'f1', writer: 'ann', data: { name: 'eggs' } }, deps), { sent: 0, why: 'joined' });
  assert.deepEqual(await N.onFamilyGroceryAdded({ fid: 'f1', writer: 'ann', data: { name: 'bread' } }, deps), { sent: 0, why: 'joined' });
  wake();
  const r = await first;
  assert.equal(r.sent, 1);
  assert.equal(messaging.sent.length, 1);
  assert.deepEqual(messaging.sent[0].tokens, ['tok-bob']);
  assert.equal(messaging.sent[0].notification.title, 'Smith kitchen');
  assert.equal(messaging.sent[0].notification.body, 'Ann added milk, eggs and 1 more to the list');
  assert.equal(db.docs.has('families/f1/notify/ann'), false, 'the burst is cleared');
});

test('a token FCM says is gone is deleted; a non-member writer and an unknown family send nothing', async () => {
  const db = fakeDb(family);
  const messaging = fakeMessaging({ 'tok-bob': 'messaging/registration-token-not-registered' });
  const deps = { db, messaging, now: () => 1, sleep: async () => {} };
  const r = await N.onFamilyGroceryAdded({ fid: 'f1', writer: 'ann', data: { name: 'milk' } }, deps);
  assert.equal(r.pruned, 1, JSON.stringify(r));
  assert.equal(db.docs.has('users/bob/devices/d1'), false);
  assert.equal((await N.onFamilyGroceryAdded({ fid: 'f1', writer: 'zed', data: { name: 'x' } }, deps)).why, 'not a member');
  assert.equal((await N.onFamilyGroceryAdded({ fid: 'f9', writer: 'ann', data: { name: 'x' } }, deps)).why, 'no family');
  assert.equal((await N.onFamilyGroceryAdded({ fid: 'f1', writer: 'ann', data: { name: 'x', checked: true } }, deps)).why, 'skip');
});

// ------------------------------------------------------------------------------------------------ Shopping mode
// Todd 2026-12-03: a phone in Shopping mode (its device doc's shoppingUntil is ahead) hears a member's add at once,
// at most one push per SHOP_GAP_MS, and is left out of the minute's burst.
const ts = (ms) => ({ toMillis: () => ms });
const shopFamily = (until) => ({
  ...family,
  'users/bob/devices/d1': { token: 'tok-bob', platform: 'android', shoppingUntil: ts(until) },
});

test('shoppingText: the app popup\'s words (core AddPopup.text)', () => {
  assert.equal(N.shoppingText([{ who: 'Sarah', name: 'eggs', store: 'Kroger' }]), 'Sarah added eggs · Kroger');
  assert.equal(N.shoppingText([{ who: 'Sarah', name: 'eggs', store: 'Kroger' }, { who: 'Sarah', name: 'milk', store: null }]), 'Sarah added eggs and milk');
  assert.equal(N.shoppingText(['eggs', 'milk', 'bread', 'jam'].map((name) => ({ who: 'Sarah', name, store: null }))), 'Sarah added eggs, milk and 2 more');
  assert.equal(N.shoppingText([{ who: 'Sarah', name: 'eggs' }, { who: 'Tom', name: 'milk' }]), 'Sarah and Tom added eggs and milk');
  assert.equal(N.shoppingText([{ who: null, name: 'eggs' }]), 'Someone added eggs');
  assert.equal(N.firstName('Ann Smith'), 'Ann');
  assert.equal(N.millisOf(ts(5)), 5);
  assert.equal(N.millisOf('x'), null);
});

test('joinShopper: sends at once, then gathers for the rest of the gap; a stale wait is taken over', () => {
  const a = { who: 'Ann', name: 'milk', store: null };
  const first = N.joinShopper(null, a, 1000);
  assert.deepEqual(first.send, [a]);
  const lead = N.joinShopper(first.write, { ...a, name: 'eggs' }, 5000);
  assert.equal(lead.lead, true);
  assert.equal(lead.waitMs, 1000 + N.SHOP_GAP_MS - 5000);
  const joined = N.joinShopper(lead.write, { ...a, name: 'jam' }, 6000);
  assert.equal(joined.joined, true);
  assert.deepEqual(joined.write.adds.map((x) => x.name), ['eggs', 'jam']);
  assert.equal(N.joinShopper(joined.write, a, 5000 + N.SHOP_STALE_MS + 1).send.length, 3, 'stale: sent with this one');
  assert.ok(N.joinShopper(first.write, a, 1000 + N.SHOP_GAP_MS).send, 'after the gap: at once again');
});

test('a shopper hears an add at once, with the store; the writer and non-shoppers do not', async () => {
  const db = fakeDb(shopFamily(10_000));
  const messaging = fakeMessaging();
  const r = await N.notifyShoppers({ fid: 'f1', writer: 'ann', data: { name: 'Eggs', store: 'Kroger' } }, { db, messaging, now: () => 1000, sleep: async () => {} });
  assert.equal(r.sent, 1);
  assert.deepEqual(messaging.sent[0].tokens, ['tok-bob']);
  assert.equal(messaging.sent[0].notification.body, 'Ann added Eggs · Kroger');
  assert.equal(messaging.sent[0].data.kind, 'shoppingAdd');
  // Nobody shopping (the time has passed), or the writer is the only shopper: nothing.
  assert.equal((await N.notifyShoppers({ fid: 'f1', writer: 'ann', data: { name: 'x' } }, { db, messaging, now: () => 20_000, sleep: async () => {} })).why, 'no shoppers');
  assert.equal((await N.notifyShoppers({ fid: 'f1', writer: 'bob', data: { name: 'x' } }, { db, messaging, now: () => 1000, sleep: async () => {} })).why, 'no shoppers');
  assert.equal((await N.notifyShoppers({ fid: 'f1', writer: 'zed', data: { name: 'x' } }, { db, messaging, now: () => 1000, sleep: async () => {} })).why, 'not a member');
  assert.equal((await N.notifyShoppers({ fid: 'f1', writer: 'ann', data: { name: 'x', checked: true } }, { db, messaging, now: () => 1000, sleep: async () => {} })).why, 'skip');
});

test('quiet: one push per gap per shopper; the adds in between go together in the next', async () => {
  const db = fakeDb(shopFamily(10 ** 9));
  const messaging = fakeMessaging();
  let t = 1000;
  let wake;
  const waiting = new Promise((r) => { wake = r; });
  const deps = { db, messaging, now: () => t, sleep: () => waiting };
  assert.equal((await N.notifyShoppers({ fid: 'f1', writer: 'ann', data: { name: 'milk' } }, deps)).sent, 1);
  t = 3000;
  const lead = N.notifyShoppers({ fid: 'f1', writer: 'ann', data: { name: 'eggs' } }, deps);
  await new Promise((r) => setImmediate(r));
  await new Promise((r) => setImmediate(r));
  t = 4000;
  assert.equal((await N.notifyShoppers({ fid: 'f1', writer: 'ann', data: { name: 'bread' } }, deps)).sent, 0);
  t = 5000;
  assert.equal((await N.notifyShoppers({ fid: 'f1', writer: 'ann', data: { name: 'jam' } }, deps)).sent, 0);
  assert.equal(messaging.sent.length, 1, 'nothing more inside the gap');
  t = 1000 + N.SHOP_GAP_MS;
  wake();
  assert.equal((await lead).sent, 1);
  assert.equal(messaging.sent.length, 2);
  assert.equal(messaging.sent[1].notification.body, 'Ann added eggs, bread and 1 more');
});

test('a shopping phone is left out of the minute\'s burst (it heard each add already)', async () => {
  const db = fakeDb({ ...shopFamily(10 ** 9), 'users/cy/devices/d2': { token: 'tok-cy', platform: 'ios' } });
  const messaging = fakeMessaging();
  const r = await N.onFamilyGroceryAdded({ fid: 'f1', writer: 'ann', data: { name: 'milk' } }, { db, messaging, now: () => 1, sleep: async () => {} });
  assert.equal(r.sent, 1);
  assert.deepEqual(messaging.sent[0].tokens, ['tok-cy']);
  assert.deepEqual(N.recipientTokens(['ann', 'bob'], 'ann', { bob: [{ id: 'd1', token: 't', shoppingUntil: ts(5) }] }), [{ uid: 'bob', id: 'd1', token: 't' }], 'without now: as before');
});
