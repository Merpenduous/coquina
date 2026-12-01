// Pure tests: no emulator needed. `npm run test:unit`.
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const { AI_LIMITS, AI_KINDS } = require('../functions/config');
const quota = require('../functions/lib/quota');
const { plusFrom } = require('../functions/lib/plus');
const { callModel } = require('../functions/lib/model');

const NOV = new Date(Date.UTC(2026, 10, 22, 15, 0, 0));
const DEC31 = new Date(Date.UTC(2026, 11, 31, 23, 59, 0));

test('limits are the agreed numbers', () => {
  assert.equal(AI_LIMITS.freePerMonth, 15);
  assert.equal(AI_LIMITS.freeGlobalPerMonth, 300);
  assert.equal(AI_LIMITS.plusPerMonth, 300);
  assert.equal(AI_LIMITS.globalPerMonth, null, 'no app-wide count since 2026-12-01');
  assert.equal(AI_LIMITS.freePerDay, 15);
  assert.equal(AI_LIMITS.plusPerDay, null, 'no Plus/family daily cap since 2026-12-01');
});

test('decide: daily soft cap comes after the monthly limit and before the global cap', () => {
  assert.equal(quota.decide({ userCount: 3, globalCount: 0, plus: false, dayCount: 15 }).reason, 'daily');
  assert.equal(quota.decide({ userCount: 3, globalCount: 0, plus: false, dayCount: 14 }).allowed, true);
  assert.equal(quota.decide({ userCount: 3, globalCount: 0, plus: true, dayCount: 15 }).allowed, true);
  assert.equal(quota.decide({ userCount: 3, globalCount: 0, plus: true, source: 'FAMILY', dayCount: 5000 }).allowed, true);
  assert.equal(quota.decide({ userCount: 15, globalCount: 0, plus: false, dayCount: 15 }).reason, 'limit');
  assert.equal(quota.decide({ userCount: 3, globalCount: 2325, plus: false, dayCount: 15 }).reason, 'daily');
  assert.equal(quota.dayKey(NOV), '2026-11-22');
  assert.equal(quota.dayCountOf({ day: '2026-11-22', dayCount: 4 }, NOV), 4);
  assert.equal(quota.dayCountOf({ day: '2026-11-21', dayCount: 4 }, NOV), 0);
  assert.equal(quota.dayCountOf(null, NOV), 0);
});

test('identity key: stable across case/space, verified email only, else Google id, never the raw value', () => {
  const k = quota.identityKey({ email: 'Ann@Example.com ', email_verified: true });
  assert.match(k, /^[0-9a-f]{64}$/);
  assert.equal(quota.identityKey({ email: 'ann@example.com', email_verified: true }), k);
  assert.equal(quota.identityKey({ email: 'ann@example.com', email_verified: false }), null);
  assert.equal(quota.identityKey({}), null);
  assert.equal(quota.identityKey(undefined), null);
  const g = quota.identityKey({ firebase: { identities: { 'google.com': ['1234567890'] } } });
  assert.match(g, /^[0-9a-f]{64}$/);
  assert.notEqual(g, k);
  assert.equal(quota.identityUsageId(k, NOV), `id_${k}_2026-11`);
  assert.ok(!quota.identityUsageId(k, NOV).includes('ann'));
});

test('deleteAccount picks the heir by joinedAt whether it is a Timestamp, a number or missing', () => {
  const { pickHeir, newInviteCode } = require('../functions/lib/deleteAccount');
  const ts = (ms) => ({ toMillis: () => ms });
  const members = { z: { joinedAt: ts(10) }, a: { joinedAt: ts(20) }, n: { joinedAt: 5 }, m: {} };
  assert.equal(pickHeir(members, ['z', 'a', 'm']), 'z');
  assert.equal(pickHeir(members, ['z', 'a', 'n', 'm']), 'n');
  assert.equal(pickHeir(members, ['m', 'a']), 'a');
  for (let i = 0; i < 50; i++) assert.match(newInviteCode(), /^[A-HJKMNP-Z2-9]{8}$/);
});

test('month keys, doc ids and reset dates (UTC)', () => {
  assert.equal(quota.monthKey(NOV), '2026-11');
  assert.equal(quota.userUsageId('abc', NOV), 'abc_2026-11');
  assert.equal(quota.globalUsageId(NOV), '_global_2026-11');
  assert.equal(quota.isoDate(quota.resetDate(NOV)), '2026-12-01');
  assert.equal(quota.isoDate(quota.resetDate(DEC31)), '2027-01-01');
});

test('limit message reads like the brief', () => {
  assert.equal(quota.limitMessage(30, NOV), "You've used all 30 advanced feature uses for November. They reset on December 1.");
  assert.equal(quota.limitMessage(300, DEC31), "You've used all 300 advanced feature uses for December. They reset on January 1.");
});

test('decide: free, plus and global cap', () => {
  assert.deepEqual(quota.decide({ userCount: 14, globalCount: 0, plus: false }), { allowed: true, limit: 15, dailyLimit: 15 });
  assert.equal(quota.decide({ userCount: 15, globalCount: 0, plus: false }).reason, 'limit');
  assert.equal(quota.decide({ userCount: 15, globalCount: 0, plus: true }).allowed, true);
  assert.equal(quota.decide({ userCount: 300, globalCount: 0, plus: true }).reason, 'limit');
  assert.equal(quota.decide({ userCount: 0, globalCount: 100000, plus: true, source: 'FAMILY' }).allowed, true, 'no count cap');
  // a person already at their own limit hears about their limit, not the global one
  assert.equal(quota.decide({ userCount: 15, globalCount: 2325, plus: false }).reason, 'limit');
});

test('spend: real dollars per call, and $175 a month stops everyone (Plus too)', () => {
  assert.equal(AI_LIMITS.monthlySpendDollars, 175);
  assert.equal(quota.spendCapMicros(), 175000000);
  // Todd's measured tidy: 1240 in + 433 out on Opus 5.5 = 0.4960c + 0.8660c = 13620 micro-dollars.
  assert.equal(quota.costMicros({ input_tokens: 1240, output_tokens: 433 }, 'claude-opus-5-5'), 13620);
  assert.equal(quota.costMicros({ input_tokens: 1000, cache_read_input_tokens: 1000, cache_creation_input_tokens: 1000 },
    'claude-opus-5-5'), 4000 + 200 + 5000);
  // unknown model or a fallback answer: the dearest row
  assert.equal(quota.costMicros({ input_tokens: 1000, output_tokens: 1000 }, 'claude-something-new'), 5000 + 25000);
  assert.equal(quota.costMicros({ input_tokens: 1000, output_tokens: 1000 }, 'claude-opus-5-5', true), 30000);
  // Todd 2026-12-01: the routed models (and nightly moderation on Haiku) are priced at their own rows.
  assert.equal(quota.costMicros({ input_tokens: 1000, output_tokens: 1000 }, 'claude-haiku-5-5'), 100 + 500);
  assert.equal(quota.costMicros({ input_tokens: 1000, output_tokens: 1000, cache_read_input_tokens: 1000 }, 'claude-sonnet-5-5'), 2000 + 10000 + 100);
  assert.equal(quota.costMicros(null, 'claude-opus-5-5'), 0);
  assert.equal(quota.costMicros({ input_tokens: -5, output_tokens: 'x' }, 'claude-opus-5-5'), 0);
  assert.equal(quota.decide({ userCount: 0, globalCount: 0, plus: true, spentMicros: 174999999 }).allowed, true);
  assert.equal(quota.decide({ userCount: 0, globalCount: 0, plus: true, spentMicros: 175000000 }).reason, 'global');
  assert.equal(quota.decide({ userCount: 0, globalCount: 0, plus: true, source: 'FAMILY', spentMicros: 175000000 }).reason, 'global');
  assert.equal(quota.decide({ userCount: 0, globalCount: 0, plus: false, spentMicros: 175000000 }).reason, 'global');
  assert.equal(quota.decide({ userCount: 15, globalCount: 0, plus: false, spentMicros: 175000000 }).reason, 'limit');
});

// Todd's change (2026-11-30): "remove the monthly limit for family".
test('decide: family has no monthly cap; its daily cap and the app-wide caps still stop it', () => {
  assert.equal(AI_LIMITS.familyPerMonth, null);
  assert.equal(quota.limitFor(true, 'FAMILY'), null);
  assert.equal(quota.limitFor(true, 'PLAY'), 300, 'Play Plus keeps its 300');
  assert.equal(quota.limitFor(true), 300);
  assert.equal(quota.limitFor(false, 'NONE'), 15);
  assert.deepEqual(quota.decide({ userCount: 5000, globalCount: 0, plus: true, source: 'FAMILY' }),
    { allowed: true, limit: null, dailyLimit: null });
  assert.equal(quota.decide({ userCount: 300, globalCount: 0, plus: true, source: 'PLAY' }).reason, 'limit');
  assert.equal(quota.decide({ userCount: 5000, globalCount: 0, plus: true, source: 'FAMILY', dayCount: 60 }).allowed, true);
  assert.equal(quota.decide({ userCount: 5000, globalCount: 0, plus: true, source: 'FAMILY', spentMicros: 175000000 }).reason, 'global');
  // a FAMILY source without Plus means nothing
  assert.equal(quota.decide({ userCount: 15, globalCount: 0, plus: false, source: 'FAMILY' }).reason, 'limit');
});

test('decide: the app-wide free pool stops free helps only, and only after their own limits', () => {
  assert.equal(quota.freeGlobalUsageId(NOV), '_global_free_2026-11');
  assert.equal(quota.decide({ userCount: 0, globalCount: 0, plus: false, freeGlobalCount: 299 }).allowed, true);
  assert.equal(quota.decide({ userCount: 0, globalCount: 0, plus: false, freeGlobalCount: 300 }).reason, 'global');
  assert.equal(quota.decide({ userCount: 0, globalCount: 0, plus: true, freeGlobalCount: 300 }).allowed, true);
  assert.equal(quota.decide({ userCount: 15, globalCount: 0, plus: false, freeGlobalCount: 300 }).reason, 'limit');
});

test('plus: allowlist by uid or verified email, Play record when active and unexpired', () => {
  const allowlist = { emails: ['Fam@Example.com'], uids: ['u-kid'] };
  assert.equal(plusFrom({ uid: 'u-kid', allowlist }).plus, true);
  assert.equal(plusFrom({ uid: 'x', email: 'fam@example.com', emailVerified: true, allowlist }).source, 'FAMILY');
  assert.equal(plusFrom({ uid: 'x', email: 'fam@example.com', emailVerified: false, allowlist }).plus, false);
  assert.equal(plusFrom({ uid: 'x', email: 'other@example.com', emailVerified: true, allowlist }).plus, false);
  const now = 1_000_000;
  assert.equal(plusFrom({ uid: 'x', play: { active: true, expiresAt: now + 1 }, nowMs: now }).source, 'PLAY');
  assert.equal(plusFrom({ uid: 'x', play: { active: true, expiresAt: now - 1 }, nowMs: now }).plus, false);
  assert.equal(plusFrom({ uid: 'x', play: { active: false }, nowMs: now }).plus, false);
  assert.equal(plusFrom({ uid: 'x' }).plus, false);
});

test('stub model answers every kind as JSON marked stub', async () => {
  for (const kind of AI_KINDS) {
    const body = JSON.parse(await callModel(kind, '{}'));
    assert.equal(body.stub, true, kind);
    assert.equal(body.kind, kind);
  }
  await assert.rejects(callModel('nope', '{}'));
});

test('App Check stays enforced outside the emulator', () => {
  const src = fs.readFileSync(path.join(__dirname, '..', 'functions', 'index.js'), 'utf8');
  assert.match(src, /enforceAppCheck: !inEmulator/);
  assert.match(src, /const inEmulator = process\.env\.FUNCTIONS_EMULATOR === 'true'/);
});

// ---------------------------------------------------------------- seed-allowlist guard (no writes)
const { decideTarget, parseList } = require('../tools/seed-allowlist');

test('seed-allowlist: emulator by default, real project only with --project recipe-14bb2 --confirm', () => {
  const def = decideTarget([], {});
  assert.deepEqual({ ok: def.ok, project: def.project, real: def.real, host: def.emulatorHost },
    { ok: true, project: 'demo-coquina', real: false, host: '127.0.0.1:8080' });
  assert.equal(decideTarget([], { FIRESTORE_EMULATOR_HOST: '127.0.0.1:9999' }).emulatorHost, '127.0.0.1:9999');
  assert.equal(decideTarget(['--project', 'recipe-14bb2'], {}).ok, false, 'real project needs --confirm');
  assert.equal(decideTarget(['--project', 'life-ring-sos-89408', '--confirm'], {}).ok, false);
  assert.equal(decideTarget(['--project', 'anything-else', '--confirm'], {}).ok, false);
  assert.equal(decideTarget(['--project'], {}).ok, false);
  assert.equal(decideTarget(['--project', 'recipe-14bb2', '--confirm'], { FIRESTORE_EMULATOR_HOST: 'x:1' }).ok, false);
  const real = decideTarget(['--project', 'recipe-14bb2', '--confirm', '--dry-run'], {});
  assert.deepEqual({ ok: real.ok, real: real.real, dryRun: real.dryRun }, { ok: true, real: true, dryRun: true });
});

test('seed-allowlist: list file is normalised and validated', () => {
  assert.deepEqual(parseList('[" A@Example.com ", "a@example.com", "b@example.org"]'),
    { emails: ['a@example.com', 'b@example.org'], uids: [] });
  assert.deepEqual(parseList('{"emails":["c@example.com"],"uids":["u1","u1"]}'), { emails: ['c@example.com'], uids: ['u1'] });
  assert.throws(() => parseList('["not-an-email"]'));
  assert.throws(() => parseList('{"emails":"x"}'));
});

// Only on Todd's PC: the real list is never in the repo (CI has none), so the test skips where the file is absent.
const familyListFile = path.join(__dirname, '..', 'tools', 'family-allowlist.local.json');
test('the real family list file exists locally and is git-ignored', { skip: !fs.existsSync(familyListFile) && 'no local list (CI)' }, () => {
  const file = familyListFile;
  assert.ok(parseList(fs.readFileSync(file, 'utf8')).emails.length >= 1);
  const ignore = fs.readFileSync(path.join(__dirname, '..', '..', '..', '.gitignore'), 'utf8');
  assert.match(ignore, /^Claude\/firebase\/tools\/family-allowlist\.local\.json\r?$/m);
});

// ---------------------------------------------------------------- deleteAccount path helpers
const { isGroupChild, isTrainChild } = require('../functions/lib/deleteAccount');

/** Minimal stand-in for a Firestore DocumentReference built from a path. */
function fakeRef(p) {
  const parts = p.split('/');
  const make = (segs) => {
    if (segs.length === 0) return null;
    const docId = segs[segs.length - 1];
    const colSegs = segs.slice(0, -1);
    return { id: docId, parent: { id: colSegs[colSegs.length - 1], parent: make(colSegs.slice(0, -1)) } };
  };
  return make(parts);
}

test('deleteAccount only touches group-shared recipes and meal-train slots', () => {
  assert.equal(isGroupChild(fakeRef('groups/g1/recipes/r1'), 'recipes'), true);
  assert.equal(isGroupChild(fakeRef('users/u1/recipes/r1'), 'recipes'), false);
  assert.equal(isGroupChild(fakeRef('groups/g1/mealTrains/t1'), 'mealTrains'), true);
  assert.equal(isTrainChild(fakeRef('groups/g1/mealTrains/t1/slots/s1'), 'slots'), true);
  assert.equal(isTrainChild(fakeRef('users/u1/mealTrains/t1/slots/s1'), 'slots'), false);
});

// ---------------------------------------------------------------- hosting: Play's "delete without the app" page
test('hosting has a delete-account page (in-app path, email route, 30 days) and the privacy policy links it', () => {
  const pub = path.join(__dirname, '..', '..', 'hosting', 'public');
  const page = fs.readFileSync(path.join(pub, 'delete-account', 'index.html'), 'utf8');
  assert.match(page, /Settings &gt; Delete account/);
  assert.match(page, /mailto:todd@bluegrass\.digital\?subject=Delete%20my%20Coquina%20account/);
  assert.match(page, /Delete my Coquina account/);
  assert.match(page, /within 30 days/);
  assert.match(page, /Google account/);
  const privacy = fs.readFileSync(path.join(pub, 'privacy', 'index.html'), 'utf8');
  assert.match(privacy, /href="\/delete-account"/);
});

// Todd's change (2026-12-01): "Lift limits on daily and monthly advanced features".
test('no daily or app-wide count cap: only the spend ceiling stops family use; uses left come from it', () => {
  const ledger = require('../functions/lib/ledger');
  assert.equal(quota.dailyLimitFor(true), null);
  assert.equal(quota.dailyLimitFor(false), 15);
  assert.equal(ledger.caps({ packActions: 75 }).count, null);
  assert.equal(ledger.caps({ bonusMicros: 1575000 }).spendMicros, 176575000);
  assert.deepEqual(ledger.decideLedger({ balance: 5, cost: 1, globalCount: 999999, spentMicros: 0 }), { allowed: true });
  assert.equal(ledger.decideLedger({ balance: 5, cost: 1, globalCount: 0, spentMicros: 175000000 }).reason, 'global');
  assert.equal(quota.usesLeftBySpend(0, 175000000), 5833);
  assert.equal(quota.usesLeftBySpend(174990000, 175000000), 0);
  assert.equal(quota.usesLeftBySpend(200000000, 175000000), 0);
});

// Todd's change (2026-12-01): "if someone is trying to run a tidy everything, let them".
test('isBulk: only a family account, only marked everything, only a Tidy kind', () => {
  const e = { bulk: 'everything' };
  for (const k of ['tidy', 'tidybatch', 'organize', 'simplify']) assert.equal(quota.isBulk(e, k, true, 'FAMILY'), true, k);
  assert.equal(quota.isBulk(e, 'learnformat', true, 'FAMILY'), false);
  assert.equal(quota.isBulk(e, 'scan', true, 'FAMILY'), false);
  assert.equal(quota.isBulk(e, 'tidy', true, 'PLAY'), false);
  assert.equal(quota.isBulk(e, 'tidy', false, 'NONE'), false);
  assert.equal(quota.isBulk({ bulk: true }, 'tidy', true, 'FAMILY'), false);
  assert.equal(quota.isBulk({}, 'tidy', true, 'FAMILY'), false);
  assert.equal(quota.isBulk(null, 'tidy', true, 'FAMILY'), false);
  // uses left under the spend ceiling at 3c a use
  assert.equal(quota.bulkUsesLeft(0, 175000000), 5833);
  assert.equal(quota.bulkUsesLeft(174990000, 175000000), 0);
  assert.equal(quota.bulkUsesLeft(180000000, 175000000), 0);
  assert.equal(quota.bulkUsesLeft(undefined, 30000), 1);
});

test('per-account month cap (Todd 2026-12-01): $10 by default, uses left by spend, the message', () => {
  assert.equal(AI_LIMITS.accountMonthlyDollars, 10);
  assert.equal(quota.accountCapMicros(), 10000000);
  assert.equal(quota.accountCapReached(9999999), false);
  assert.equal(quota.accountCapReached(10000000), true);
  assert.equal(quota.accountCapReached(undefined), false);
  assert.equal(quota.accountUsesLeft(0), Math.floor(10000000 / Math.round(AI_LIMITS.useEstimateDollars * 1e6)));
  assert.equal(quota.accountUsesLeft(10000000), 0);
  assert.equal(quota.accountMessage(new Date(Date.UTC(2026, 11, 15))),
    "You've used this month's advanced features on your account. They come back on January 1.");
});
