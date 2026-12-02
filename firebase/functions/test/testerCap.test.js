// Todd 2026-12-01 ("add a $5 limit to testers"): test (SANDBOX / TestFlight) packs credit actions but are marked,
// never raise the app-wide caps, and an account with only test packs stops at AI_LIMITS.testerMonthlyDollars a month.
// Pure helpers plus applyRevenueCatEvent against a small fake Firestore (no emulator): node --test (from functions/).
'use strict';

const { describe, it } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const ledger = require('../lib/ledger');
const quota = require('../lib/quota');
const { applyRevenueCatEvent } = require('../lib/revenueCat');
const { AI_LIMITS, PAID_LIMITS } = require('../config');

const cap = Math.round(AI_LIMITS.testerMonthlyDollars * 1e6);

/** Just enough of Firestore for applyRevenueCatEvent: docs by path, transactions, merges with increments. */
function fakeDb(seed = {}) {
  const docs = new Map(Object.entries(seed));
  const writes = [];
  const ref = (p) => ({ path: p });
  const apply = (p, data) => {
    const cur = { ...(docs.get(p) || {}) };
    for (const [k, v] of Object.entries(data)) {
      if (v && typeof v === 'object' && 'operand' in v) cur[k] = (Number(cur[k]) || 0) + v.operand;
      else if (v && typeof v === 'object' && v.constructor && /Transform|Sentinel/.test(v.constructor.name)) cur[k] = 'ts';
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
      set: (r, data) => { writes.push(r.path); apply(r.path, data); },
    }),
  };
  return { db, docs, writes };
}

let tx = 0;
const event = (environment, extra = {}) => ({
  type: 'NON_RENEWING_PURCHASE', id: `ev${tx}`, app_user_id: 'u1', product_id: 'coquina_pack_75',
  transaction_id: `T${tx++}`, store: 'APP_STORE', environment, ...extra,
});
const resolveUid = async () => 'u1';
const refreshFamilies = async () => 0; // the family sync refresh (families.js) is the emulator tests' business
const globalPath = `usage/${quota.globalUsageId(new Date())}`;
const actionsPath = 'users/u1/entitlements/actions';

describe('test purchases (RevenueCat SANDBOX)', () => {
  it('config: $5 a month for testers, quoted', () => {
    assert.equal(AI_LIMITS.testerMonthlyDollars, 5);
    const src = fs.readFileSync(path.join(__dirname, '..', 'config.js'), 'utf8');
    assert.match(src, /add a \$5 limit to testers/);
  });

  it('isTestEnvironment: SANDBOX only', () => {
    assert.equal(ledger.isTestEnvironment('SANDBOX'), true);
    assert.equal(ledger.isTestEnvironment('sandbox'), true);
    assert.equal(ledger.isTestEnvironment('PRODUCTION'), false);
    assert.equal(ledger.isTestEnvironment(''), false);
    assert.equal(ledger.isTestEnvironment(undefined), false);
  });

  it('a sandbox credit gives the actions, marks testBought, and leaves the app-wide caps alone', async () => {
    const { db, docs } = fakeDb();
    const r = await applyRevenueCatEvent(db, event('SANDBOX'), { resolveUid, refreshFamilies });
    assert.deepEqual({ status: r.status, delta: r.delta, test: r.test }, { status: 'credit', delta: 75, test: true });
    const a = docs.get(actionsPath);
    assert.deepEqual({ balance: a.balance, bought: a.bought, testBought: a.testBought }, { balance: 75, bought: 75, testBought: 75 });
    assert.equal(docs.has(globalPath), false, 'no packActions / bonusMicros for a test pack');
    assert.equal(ledger.isTesterOnly(a), true);
  });

  it('a production credit is unchanged: no test marker, the caps go up', async () => {
    const { db, docs } = fakeDb();
    const r = await applyRevenueCatEvent(db, event('PRODUCTION'), { resolveUid, refreshFamilies });
    assert.equal(r.test, false);
    const a = docs.get(actionsPath);
    assert.deepEqual({ balance: a.balance, bought: a.bought, testBought: a.testBought }, { balance: 75, bought: 75, testBought: undefined });
    const g = docs.get(globalPath);
    assert.deepEqual({ packActions: g.packActions, bonusMicros: g.bonusMicros }, { packActions: 75, bonusMicros: ledger.bonusMicrosFor(75) });
    assert.equal(ledger.isTesterOnly(a), false);
  });

  it('a sandbox refund (and its reversal) is symmetric: testRefunded / testBought, caps never touched', async () => {
    const { db, docs } = fakeDb();
    const e = event('SANDBOX', { product_id: 'coquina_pack_400' });
    await applyRevenueCatEvent(db, e, { resolveUid, refreshFamilies });
    assert.equal((await applyRevenueCatEvent(db, { ...e, type: 'CANCELLATION', id: 'r1' }, { resolveUid, refreshFamilies })).status, 'refund');
    let a = docs.get(actionsPath);
    assert.deepEqual({ balance: a.balance, refunded: a.refunded, testRefunded: a.testRefunded }, { balance: 0, refunded: 400, testRefunded: 400 });
    assert.equal((await applyRevenueCatEvent(db, { ...e, type: 'REFUND_REVERSED', id: 'u1' }, { resolveUid, refreshFamilies })).status, 'unrefund');
    a = docs.get(actionsPath);
    assert.deepEqual({ balance: a.balance, bought: a.bought, testBought: a.testBought }, { balance: 400, bought: 800, testBought: 800 });
    assert.equal(docs.has(globalPath), false);
  });

  it('a production refund still lowers the caps', async () => {
    const { db, docs } = fakeDb();
    const e = event('PRODUCTION');
    await applyRevenueCatEvent(db, e, { resolveUid, refreshFamilies });
    await applyRevenueCatEvent(db, { ...e, type: 'CANCELLATION', id: 'r2' }, { resolveUid, refreshFamilies });
    assert.equal(docs.get(globalPath).packActions, 0);
    assert.equal(docs.get(actionsPath).testRefunded, undefined);
  });
});

describe('who is a tester', () => {
  it('only test packs = tester; any real pack held = not; no marker = not', () => {
    assert.equal(ledger.isTesterOnly({ bought: 75, testBought: 75 }), true);
    assert.equal(ledger.isTesterOnly({ bought: 150, testBought: 75 }), false, 'one real pack');
    assert.equal(ledger.isTesterOnly({ bought: 150, testBought: 75, refunded: 75 }), true, 'the real pack was refunded');
    assert.equal(ledger.isTesterOnly({ bought: 150, testBought: 75, refunded: 75, testRefunded: 75 }), false,
      'the test pack was refunded; the real one is held');
    assert.equal(ledger.isTesterOnly({ bought: 75 }), false, 'old purchases (no marker) count as real');
    assert.equal(ledger.isTesterOnly({ balance: 20 }), false);
    assert.equal(ledger.isTesterOnly(null), false);
  });
});

describe('the $5 tester month (aiCosts people micros)', () => {
  it('a tester under $5 goes; at $5 is refused with reason tester; the balance still comes first', () => {
    assert.deepEqual(ledger.decidePaid({ balance: 9, cost: 1, tester: true, accountSpentMicros: cap - 1 }), { allowed: true });
    assert.deepEqual(ledger.decidePaid({ balance: 9, cost: 1, tester: true, accountSpentMicros: cap }), { allowed: false, reason: 'tester' });
    assert.equal(ledger.decidePaid({ balance: 0, cost: 1, tester: true, accountSpentMicros: cap }).reason, 'balance');
  });

  it('a real buyer is not capped at $5 (only the paid backstops)', () => {
    assert.deepEqual(ledger.decidePaid({ balance: 9, cost: 1, tester: false, accountSpentMicros: cap * 10 }), { allowed: true });
    assert.equal(ledger.decidePaid({ balance: 9, cost: 1, tester: false,
      userDaySpentMicros: Math.round(PAID_LIMITS.perUserDailyDollars * 1e6) }).reason, 'paused');
  });

  it('quota helpers: cap, room in uses at the estimate, calm message with the reset date', () => {
    assert.equal(quota.testerCapMicros(), 5000000);
    assert.equal(quota.testerCapReached(cap - 1), false);
    assert.equal(quota.testerCapReached(cap), true);
    assert.equal(quota.testerUsesLeft(0), Math.floor(5 / AI_LIMITS.useEstimateDollars));
    assert.equal(quota.testerUsesLeft(cap), 0);
    assert.equal(quota.testerMessage(new Date(Date.UTC(2026, 11, 15))),
      'Test packs include up to $5 of advanced features a month. This resets on January 1.');
  });

  it('index.js: paid requests pass the tester flag and the cost ledger; family keeps its own $10 path', () => {
    const src = fs.readFileSync(path.join(__dirname, '..', 'index.js'), 'utf8');
    assert.match(src, /tester: ledger\.isTesterOnly\(/);
    assert.match(src, /reason: 'limit', message: quota\.testerMessage\(now\)/);
    // The tester cap lives only in the paid (non-Plus) branch: the family branches never call it.
    const plusBranches = src.slice(src.indexOf('if (plus && bulk)'), src.indexOf("const isLabel = kind === 'label';"));
    assert.doesNotMatch(plusBranches, /tester/i);
  });
});
