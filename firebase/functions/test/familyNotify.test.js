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
