// Family sync window (lib/familySync.js; AI economics review, Todd 2026-12-02): 12 months after the family's last pack
// purchase, any member's purchase renews it, the allowlist has no end, and families that synced before are grandfathered.
// Pure; plus applyRevenueCatEvent keeping lastPurchaseAt right against a small fake Firestore.
'use strict';

const { describe, it } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('../lib/familySync');
const { FAMILY_SYNC } = require('../config');
const families = require('../families');

const D = (s) => Date.parse(s);
const GF = D(FAMILY_SYNC.grandfatherUntil);

describe('family sync window', () => {
  it('config: 12 months, a 30-day reminder, 20 people, grandfathered to 1 Jan 2028', () => {
    assert.deepEqual({ ...FAMILY_SYNC }, { months: 12, remindDays: 30, maxMembers: 20, grandfatherUntil: '2028-01-01T00:00:00Z' });
    assert.equal(families.MAX_FAMILY, FAMILY_SYNC.maxMembers);
    // At least 12 months from any December 2026 deploy.
    assert.ok(GF >= fs.addMonths(D('2026-12-31T23:59:59Z'), 12));
  });

  it('addMonths: calendar months in UTC, clamped to the month end', () => {
    assert.equal(fs.addMonths(D('2027-03-15T10:00:00Z'), 12), D('2028-03-15T10:00:00Z'));
    assert.equal(fs.addMonths(D('2027-01-31T00:00:00Z'), 1), D('2027-02-28T00:00:00Z'));
    assert.equal(fs.addMonths(D('2028-02-29T00:00:00Z'), 12), D('2029-02-28T00:00:00Z'));
  });

  it('memberUntil: last purchase + 12 months; the allowlist never ends; no pack, no date', () => {
    assert.equal(fs.memberUntil({ actions: null }), null);
    assert.equal(fs.memberUntil({ actions: { starterLeft: 10, starterGranted: 10 } }), null, 'a starter is not a pack');
    assert.equal(fs.memberUntil({ actions: null, allowlisted: true }), Infinity);
    const buy = D('2028-06-01T12:00:00Z');
    assert.equal(fs.memberUntil({ actions: { bought: 75, lastPurchaseAt: buy } }), D('2029-06-01T12:00:00Z'));
    assert.equal(fs.memberUntil({ actions: { bought: 75, lastPurchaseAt: { toMillis: () => buy } } }), D('2029-06-01T12:00:00Z'));
  });

  it('grandfathered: a pack on record from before the change keeps sync until the cut-over date', () => {
    assert.equal(fs.memberUntil({ actions: { bought: 75, used: 3, balance: 72 } }), GF, 'no lastPurchaseAt yet');
    assert.equal(fs.memberUntil({ actions: { used: 5 } }), null, 'only a real pack bought counts (not used or balance alone)');
    // An old purchase date never takes it below the cut-over; a new one goes past it.
    assert.equal(fs.memberUntil({ actions: { bought: 75, lastPurchaseAt: D('2026-01-10T00:00:00Z') } }), GF);
    assert.equal(fs.memberUntil({ actions: { bought: 150, lastPurchaseAt: D('2027-09-01T00:00:00Z') } }), D('2028-09-01T00:00:00Z'));
  });

  it('test packs (SANDBOX, e.g. TestFlight) never unlock family sync; real ones do', () => {
    assert.equal(fs.everBought({ bought: 75, testBought: 75, balance: 75 }), false, 'only test packs');
    assert.equal(fs.memberUntil({ actions: { bought: 75, testBought: 75, used: 10, balance: 65 } }), null);
    assert.equal(fs.everBought({ bought: 150, testBought: 75 }), true, 'one real pack');
    assert.equal(fs.everBought({ bought: 150, testBought: 75, refunded: 75 }), false, 'the real pack was refunded');
    assert.equal(fs.everBought({ bought: 75 }), true);
    assert.equal(fs.lastCountingPurchase([
      { id: 'a', data: { createdAt: 100, credited: true, refunded: false, environment: 'PRODUCTION' } },
      { id: 'b', data: { createdAt: 900, credited: true, refunded: false, environment: 'SANDBOX' } },
    ], 'x', false), 100);
  });

  it('familyUntil: any member\'s purchase counts, the latest wins', () => {
    assert.equal(fs.familyUntil([null, null]), null);
    assert.equal(fs.familyUntil([D('2028-01-01T00:00:00Z'), null, D('2029-03-01T00:00:00Z')]), D('2029-03-01T00:00:00Z'));
    assert.equal(fs.familyUntil([5, Infinity]), Infinity);
  });

  it('familyFields: entitled while the date is ahead; no end date stored as null', () => {
    const now = D('2028-05-01T00:00:00Z');
    assert.deepEqual(fs.familyFields(D('2028-06-01T00:00:00Z'), now), { entitled: true, syncUntilMs: D('2028-06-01T00:00:00Z') });
    assert.deepEqual(fs.familyFields(D('2028-04-30T00:00:00Z'), now), { entitled: false, syncUntilMs: D('2028-04-30T00:00:00Z') });
    assert.deepEqual(fs.familyFields(Infinity, now), { entitled: true, syncUntilMs: null });
    assert.deepEqual(fs.familyFields(null, now), { entitled: false, syncUntilMs: null });
  });

  it('lastCountingPurchase: refunded and uncredited packs do not count; the one changing now counts as told', () => {
    const docs = [
      { id: 'a', data: { createdAt: 100, credited: true, refunded: false } },
      { id: 'b', data: { createdAt: 300, credited: true, refunded: false } },
      { id: 'c', data: { createdAt: 500, credited: true, refunded: true } },
      { id: 'd', data: { createdAt: 700, credited: false, refunded: true } },
    ];
    assert.equal(fs.lastCountingPurchase(docs, 'b', false), 100, 'b refunded now: a is the newest left');
    assert.equal(fs.lastCountingPurchase(docs, 'c', true), 500, 'c refund reversed: it counts again');
    assert.equal(fs.lastCountingPurchase([docs[2]], 'c', false), null);
  });
});

describe('the webhook keeps lastPurchaseAt', () => {
  const { applyRevenueCatEvent } = require('../lib/revenueCat');
  function fakeDb() {
    const docs = new Map();
    const ref = (p) => ({ path: p });
    const apply = (p, data) => {
      const cur = { ...(docs.get(p) || {}) };
      for (const [k, v] of Object.entries(data)) {
        const name = v && typeof v === 'object' && v.constructor ? v.constructor.name : '';
        if (v && typeof v === 'object' && 'operand' in v) cur[k] = (Number(cur[k]) || 0) + v.operand;
        else if (/Delete/.test(name)) delete cur[k];
        else if (/ServerTimestamp|Transform|Sentinel/.test(name)) cur[k] = Date.now();
        else if (v && typeof v.toMillis === 'function') cur[k] = v.toMillis();
        else cur[k] = v;
      }
      docs.set(p, cur);
    };
    const db = {
      collection: (c) => ({ doc: (id) => ref(`${c}/${id}`), where: (f, op, v) => ({ query: { c, f, v } }) }),
      doc: (p) => ref(p),
      runTransaction: async (fn) => fn({
        get: async (r) => (r.query
          ? { docs: [...docs.entries()].filter(([p, d]) => p.startsWith(`${r.query.c}/`) && d[r.query.f] === r.query.v)
            .map(([p, d]) => ({ id: p.slice(r.query.c.length + 1), data: () => d })) }
          : { exists: docs.has(r.path), data: () => docs.get(r.path) }),
        set: (r, data) => apply(r.path, data),
      }),
    };
    return { db, docs };
  }
  let n = 0;
  const ev = (extra = {}) => ({ type: 'NON_RENEWING_PURCHASE', id: `e${n}`, app_user_id: 'u1', product_id: 'coquina_pack_75',
    transaction_id: `T${n++}`, store: 'APP_STORE', environment: 'PRODUCTION', ...extra });

  it('a purchase sets it and refreshes the buyer\'s families; a refund moves it back; a reversal restores it', async () => {
    const { db, docs } = fakeDb();
    const refreshed = [];
    const o = { resolveUid: async () => 'u1', refreshFamilies: async (uid) => refreshed.push(uid) };
    const first = ev();
    await applyRevenueCatEvent(db, first, o);
    const firstAt = docs.get('users/u1/entitlements/actions').lastPurchaseAt;
    assert.equal(typeof firstAt, 'number');
    // the purchase docs need a createdAt the fake can sort by
    for (const [p, d] of docs) if (p.startsWith('purchases/')) d.createdAt = 1000;
    const second = ev();
    await applyRevenueCatEvent(db, second, o);
    docs.get(`purchases/APP_STORE_${second.transaction_id}`).createdAt = 2000;
    assert.deepEqual(refreshed, ['u1', 'u1']);
    await applyRevenueCatEvent(db, { ...second, type: 'CANCELLATION', id: 'r2' }, o);
    assert.equal(docs.get('users/u1/entitlements/actions').lastPurchaseAt, 1000, 'back to the first pack');
    await applyRevenueCatEvent(db, { ...second, type: 'REFUND_REVERSED', id: 'u2' }, o);
    assert.equal(docs.get('users/u1/entitlements/actions').lastPurchaseAt, 2000);
    await applyRevenueCatEvent(db, { ...second, type: 'CANCELLATION', id: 'r3' }, o);
    await applyRevenueCatEvent(db, { ...first, type: 'CANCELLATION', id: 'r1' }, o);
    assert.equal(docs.get('users/u1/entitlements/actions').lastPurchaseAt, undefined, 'every pack refunded: no date');
    assert.equal(refreshed.length, 6);
    // A test (SANDBOX) pack credits actions but never sets the family sync date.
    const sandbox = { db: fakeDb() };
    await applyRevenueCatEvent(sandbox.db.db, ev({ environment: 'SANDBOX' }), o);
    assert.equal(sandbox.db.docs.get('users/u1/entitlements/actions').lastPurchaseAt, undefined);
    assert.equal(sandbox.db.docs.get('users/u1/entitlements/actions').balance, 75);
    refreshed.pop();
    // A repeat changes nothing and refreshes nothing.
    await applyRevenueCatEvent(db, first, o);
    assert.equal(refreshed.length, 6);
  });
});
