// Todd's change (2026-12-01): the cost ledger (functions/lib/costLog.js) and its read-only report (tools/ai-costs.js).
// Pure parts and a fake Firestore always run; the rules check and the end-to-end report need the emulator (skip without).
'use strict';

const { describe, it } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync } = require('node:child_process');

const costLog = require('../functions/lib/costLog');
const counters = require('../functions/lib/shardedCounter');
const { AI_LIMITS } = require('../functions/config');
const { decideTarget, render, daysOf } = require('../tools/ai-costs');
const { PROJECT_ID, firestoreEmulator } = require('./helpers');

/** A fake Firestore + FieldValue: increments are summed into plain objects, so the docs can be checked. */
function fakeDb() {
  const docs = new Map();
  const isInc = (v) => v && typeof v === 'object' && '__inc' in v;
  const merge = (into, body) => {
    for (const [k, v] of Object.entries(body)) {
      if (isInc(v)) into[k] = (Number(into[k]) || 0) + v.__inc;
      else if (v && typeof v === 'object' && !(v instanceof Date) && !v.__ts) into[k] = merge(into[k] || {}, v);
      else into[k] = v;
    }
    return into;
  };
  const ref = (p) => ({
    path: p,
    collection: (c) => ({ doc: (id) => ref(`${p}/${c}/${id}`) }),
    get: async () => {
      const copy = docs.has(p) ? JSON.parse(JSON.stringify(docs.get(p))) : null; // a snapshot does not change later
      return { exists: copy !== null, get: (f) => (copy || {})[f], data: () => copy };
    },
    set: async (body) => { docs.set(p, merge(docs.get(p) || {}, body)); },
  });
  return {
    docs,
    db: { collection: (c) => ({ doc: (id) => ref(`${c}/${id}`) }), getAll: (...refs) => Promise.all(refs.map((r) => r.get())) },
    /** A sharded month doc (db review DM-4) as a reader sees it: the doc and its shards, summed. */
    total: (p) => counters.sum([...docs].filter(([k]) => k === p || k.startsWith(`${p}/shards/`)).map(([, v]) => v)),
    FieldValue: { increment: (n) => ({ __inc: n }), serverTimestamp: () => ({ __ts: true }) },
  };
}

describe('cost ledger (pure + fake Firestore)', () => {
  const NOW = new Date(Date.UTC(2026, 11, 3, 15, 0, 0));

  it('entryOf sums tokens over every API call, keeps kind/source safe, and counts recipes in a batch', () => {
    const e = costLog.entryOf({ kind: 'tidybatch', source: 'FAMILY', micros: 41234.6, units: 6, now: NOW,
      usages: [{ input_tokens: 1000, output_tokens: 300 }, { input_tokens: 500, output_tokens: 'x', cache_read_input_tokens: 7 }] });
    assert.deepEqual(e, { micros: 41235, calls: 2, units: 6, kind: 'tidybatch', source: 'family', day: '03',
      tokens: { input: 1500, output: 300, cacheRead: 7, cacheWrite: 0 } });
    assert.equal(costLog.safeKey('a.b/c d'), 'a_b_c_d');
    assert.equal(costLog.safeKey(null), 'unknown');
    assert.deepEqual(costLog.keys(NOW), { month: '2026-12', day: '03' });
  });

  it('recordCost writes the month and the person, by feature, by payer and by day; adds up across calls', async () => {
    const f = fakeDb();
    await costLog.recordCost(f.db, f.FieldValue, { uid: 'u1', kind: 'tidybatch', source: 'FAMILY', micros: 30000, units: 6,
      usages: [{ input_tokens: 2000, output_tokens: 1000 }], now: NOW });
    await costLog.recordCost(f.db, f.FieldValue, { uid: 'u1', kind: 'simplify', source: 'FAMILY', micros: 12000,
      usages: [{ input_tokens: 800, output_tokens: 400 }], now: NOW });
    await costLog.recordCost(f.db, f.FieldValue, { uid: null, kind: 'moderation', source: 'app', micros: 5000, units: 20,
      usages: [{ input_tokens: 900, output_tokens: 100 }], now: NOW });
    const m = f.total('aiCosts/2026-12');
    assert.equal(m.micros, 47000);
    assert.ok([...f.docs.keys()].some((k) => k.startsWith('aiCosts/2026-12/shards/')), 'the month is counted in shards');
    assert.equal(m.calls, 3);
    assert.equal(m.units, 27);
    assert.deepEqual(m.tokens, { input: 3700, output: 1500, cacheRead: 0, cacheWrite: 0 });
    assert.deepEqual(m.byKind.tidybatch, { micros: 30000, calls: 1, units: 6 });
    assert.deepEqual(m.bySource, { family: { micros: 42000, calls: 2 }, app: { micros: 5000, calls: 1 } });
    assert.deepEqual(m.byDay['03'], { micros: 47000, calls: 3 });
    const p = f.docs.get('aiCosts/2026-12/people/u1');
    assert.equal(p.micros, 42000);
    assert.equal(p.uid, 'u1');
    assert.deepEqual(Object.keys(p.byKind).sort(), ['simplify', 'tidybatch']);
    assert.equal([...f.docs.keys()].filter((k) => k.includes('/people/')).length, 1, 'moderation is nobody\'s');
    // nothing personal: only numbers, the kind, the payer type and the uid
    assert.ok(!JSON.stringify([...f.docs.values()]).match(/@|payload|text|email/));
  });

  it('a zero-cost call writes nothing; a failed write is logged, never thrown', async () => {
    const f = fakeDb();
    await costLog.recordCost(f.db, f.FieldValue, { uid: 'u1', kind: 'ask', source: 'FAMILY', micros: 0, usages: [], now: NOW });
    assert.equal(f.docs.size, 0);
    const broken = { collection: () => ({ doc: () => ({ collection: () => ({ doc: () => ({ get: async () => { throw new Error('x'); } }) }),
      get: async () => { throw new Error('down'); }, set: async () => { throw new Error('down'); } }) }) };
    await costLog.recordCost(broken, f.FieldValue, { uid: 'u1', kind: 'ask', source: 'FAMILY', micros: 10, usages: [{}], now: NOW });
  });

  it('warns once when one account passes its month warning and once when the day passes its warning', async () => {
    const f = fakeDb();
    const warnings = [];
    const orig = console.warn;
    console.warn = (...a) => warnings.push(a[0]);
    try {
      const big = Math.round(AI_LIMITS.costWarnPersonDollars * 1e6 * 0.6);
      for (let i = 0; i < 3; i++) {
        await costLog.recordCost(f.db, f.FieldValue, { uid: 'heavy', kind: 'tidybatch', source: 'FAMILY', micros: big, units: 6, usages: [{}], now: NOW });
      }
    } finally {
      console.warn = orig;
    }
    assert.equal(warnings.filter((w) => /one account/.test(w)).length, 1);
    // DB review RO-6: a structured line with the marker the alert policy matches (lib/opsLog.js).
    const line = JSON.parse(warnings.find((w) => /one account/.test(w)));
    assert.deepEqual({ ops: line.coquinaOps, severity: line.severity, uid: line.uid },
      { ops: 'cost_account_warning', severity: 'WARNING', uid: 'heavy' });
    assert.ok(AI_LIMITS.costWarnDayDollars > AI_LIMITS.costWarnPersonDollars);
    assert.equal(costLog.crosses(9, 1, 10), true);
    assert.equal(costLog.crosses(10, 1, 10), false);
    assert.equal(costLog.crosses(0, 5, 0), false);
  });

  // AI economics review (Todd 2026-12-02): Adapt "not" answers are given back to the person but still paid for.
  it('Adapt verdicts are counted by kind (calls and cost), and the report prints the "not" share with its 15% line', async () => {
    const f = fakeDb();
    const ask = (verdict, micros) => costLog.recordCost(f.db, f.FieldValue, { uid: 'u1', kind: 'adapt', source: 'paid', micros,
      usages: [{ input_tokens: 1000, output_tokens: 1000 }], now: NOW, verdict });
    for (let i = 0; i < 6; i++) await ask('adaptable', 30000);
    await ask('partly', 30000);
    await ask('not', 25000);
    await ask('not', 25000);
    await ask('surprise', 1000); // anything else is filed under 'none'
    await costLog.recordCost(f.db, f.FieldValue, { uid: 'u1', kind: 'simplify', source: 'paid', micros: 9000, usages: [{}], now: NOW });
    const m = f.total('aiCosts/2026-12');
    assert.deepEqual(m.byKind.adapt.verdicts, { adaptable: 6, partly: 1, not: 2, none: 1 });
    assert.deepEqual(m.byKind.adapt.verdictMicros, { adaptable: 180000, partly: 30000, not: 50000, none: 1000 });
    assert.equal(m.byKind.adapt.calls, 10);
    assert.equal(m.byKind.simplify.verdicts, undefined, 'only Adapt has verdicts');
    assert.deepEqual(f.docs.get('aiCosts/2026-12/people/u1').byKind.adapt.verdicts, { adaptable: 6, partly: 1, not: 2, none: 1 });
    const { adaptVerdicts, ADAPT_NOT_WARN } = require('../tools/ai-costs');
    assert.equal(ADAPT_NOT_WARN, 0.15);
    const line = adaptVerdicts(m.byKind.adapt);
    assert.match(line, /10 answers: 6 adaptable, 1 partly, 2 not, 1 without a verdict/);
    assert.match(line, /"Not" share: 20%\*\* \(\$0\.05 of model calls given back free\)/);
    assert.match(line, /Above 15%/);
    assert.match(adaptVerdicts({ verdicts: { adaptable: 9, not: 1 } }), /Under the 15% line/);
    assert.equal(adaptVerdicts(undefined), null);
    const md = render({ month: '2026-12', now: NOW, monthDoc: m, people: [], ceiling: {} });
    assert.match(md, /## Adapt verdicts/);
  });

  it('recordTts keeps the characters, for the month and the person', async () => {
    const f = fakeDb();
    await costLog.recordTts(f.db, f.FieldValue, { uid: 'u1', chars: 120, now: NOW });
    await costLog.recordTts(f.db, f.FieldValue, { uid: 'u1', chars: 80, now: NOW });
    assert.deepEqual(f.total('aiCosts/2026-12').tts, { chars: 200, calls: 2, byDay: { '03': { chars: 200 } } });
    assert.equal(f.docs.get('aiCosts/2026-12/people/u1').tts.chars, 200);
  });

  // Todd 2026-12-02 ("build caches"): hits (no cost, one write) and misses (in the cost write) on the month doc only.
  it('cache hits and misses are counted on the month, with what the hits saved; the report prints them', async () => {
    const f = fakeDb();
    await costLog.recordCost(f.db, f.FieldValue, { uid: 'u1', kind: 'simplify', source: 'paid', micros: 11500,
      usages: [{ input_tokens: 1 }], now: NOW, cache: 'miss' });
    await costLog.recordCacheHit(f.db, f.FieldValue, { kind: 'simplify', savedMicros: 11500, now: NOW });
    await costLog.recordCacheHit(f.db, f.FieldValue, { kind: 'label', savedMicros: 300, now: NOW });
    const c = f.total('aiCosts/2026-12').cache;
    assert.deepEqual({ hits: c.hits, misses: c.misses, saved: c.savedMicros }, { hits: 2, misses: 1, saved: 11800 });
    assert.deepEqual(c.byKind.simplify, { hits: 1, misses: 1, savedMicros: 11500 });
    assert.deepEqual(c.byDay['03'], { hits: 2, savedMicros: 11800 });
    assert.equal(f.total('aiCosts/2026-12').calls, 1, 'a hit is not a model call');
    assert.equal(f.docs.get('aiCosts/2026-12/people/u1').cache, undefined, 'never on the person');
    const { cacheSection } = require('../tools/ai-costs');
    assert.equal(cacheSection(null), null);
    const text = cacheSection(c);
    assert.match(text, /2 answers from the cache, 1 asked fresh\*\* \(hit rate 66\.7%\); about \$0\.01/);
    assert.match(text, /\| simplify \| 1 \| 1 \| 50% \| \$0\.01 \|/);
    assert.match(render({ month: '2026-12', monthDoc: { cache: c }, people: [], ceiling: {}, now: NOW }), /## Cache/);
  });
});

describe('ai-costs report (pure)', () => {
  const NOW = new Date(Date.UTC(2026, 11, 10, 12, 0, 0));

  it('the same project guard as the feedback digest; --month and --top checked', () => {
    assert.equal(decideTarget([], {}, NOW).ok, false);
    assert.equal(decideTarget(['--project', 'life-ring-sos-89408', '--emulator'], {}, NOW).ok, false);
    assert.equal(decideTarget(['--project', 'demo-coquina'], {}, NOW).ok, false);
    assert.equal(decideTarget(['--project', 'recipe-14bb2'], { FIRESTORE_EMULATOR_HOST: 'x:1' }, NOW).ok, false);
    const real = decideTarget(['--project', 'recipe-14bb2'], {}, NOW);
    assert.equal(real.ok, true);
    assert.equal(real.month, '2026-12');
    assert.match(real.out.replace(/\\/g, '/'), /Outputs\/costs\/ai-costs-2026-12\.md$/);
    assert.equal(decideTarget(['--project', 'recipe-14bb2', '--month', '2026-13'], {}, NOW).ok, false);
    assert.equal(decideTarget(['--project', 'recipe-14bb2', '--top', '0'], {}, NOW).ok, false);
    assert.equal(decideTarget(['--project', 'demo-coquina', '--emulator', '--month', '2026-11'], {}, NOW).month, '2026-11');
    assert.deepEqual(daysOf('2026-12', NOW), { total: 31, elapsed: 10, thisMonth: true });
    assert.deepEqual(daysOf('2026-11', NOW), { total: 30, elapsed: 30, thisMonth: false });
  });

  it('renders the limit, the pace, features with cost per recipe, days and the top accounts by cost', () => {
    const md = render({
      month: '2026-12', now: NOW, top: 1,
      ceiling: { spentMicros: 40_000_000, capMicros: 175_000_000 },
      monthDoc: { micros: 40_000_000, calls: 2000, units: 9000, tokens: { input: 5, output: 6 },
        byKind: { tidybatch: { micros: 30_000_000, calls: 1500, units: 9000 }, ask: { micros: 10_000_000, calls: 500, units: 500 } },
        bySource: { family: { micros: 40_000_000, calls: 2000 } }, byDay: { '02': { micros: 1, calls: 1 }, '01': { micros: 2, calls: 2 } },
        tts: { chars: 1234, calls: 5 } },
      people: [{ id: 'small', data: { micros: 1_000_000 } }, { id: 'big|x', data: { micros: 39_000_000, calls: 1990, units: 8990,
        byKind: { tidybatch: { micros: 30_000_000 } }, byDay: { '05': { micros: 20_000_000 } } } }],
      emails: new Map([['big|x', 'big@example.com']]),
    });
    assert.match(md, /\$40\.00 of \$175\.00 used \(23%\)/);
    assert.match(md, /about \$124\.00 by the end of the month/);
    assert.match(md, /\| tidybatch \| \$30\.00 \| 1,500 \| 9,000 \| 0\.33¢ \|/);
    assert.ok(md.indexOf('2026-12-01') < md.indexOf('2026-12-02'));
    assert.match(md, /Top accounts \(1 of 2\)/);
    assert.match(md, /big@example\.com \(`bigx`\) \| \$39\.00 \| 98%/);
    assert.ok(!md.includes('small'), 'only the top N');
    assert.match(md, /1,234 characters/);
    assert.match(render({ month: '2026-12', now: NOW, monthDoc: null, people: [], ceiling: {} }), /Nobody used advanced features/);
  });
});

const host = firestoreEmulator();
describe('aiCosts in the emulator', { skip: host ? false : 'no Firestore emulator' }, () => {
  it('no client can read or write the cost ledger', async () => {
    const { initializeTestEnvironment, assertFails } = require('@firebase/rules-unit-testing');
    const { doc, getDoc, setDoc, collection, getDocs } = require('firebase/firestore');
    const [h, p] = host.split(':');
    const env = await initializeTestEnvironment({ projectId: PROJECT_ID,
      firestore: { host: h, port: Number(p), rules: fs.readFileSync(path.join(__dirname, '..', 'firestore.rules'), 'utf8') } });
    try {
      await env.withSecurityRulesDisabled(async (c) => {
        await setDoc(doc(c.firestore(), 'aiCosts/2026-12'), { micros: 1 });
        await setDoc(doc(c.firestore(), 'aiCosts/2026-12/people/alice'), { micros: 1 });
      });
      const alice = env.authenticatedContext('alice', { email: 'alice@example.com', email_verified: true }).firestore();
      await assertFails(getDoc(doc(alice, 'aiCosts/2026-12')));
      await assertFails(getDoc(doc(alice, 'aiCosts/2026-12/people/alice')));
      await assertFails(getDocs(collection(alice, 'aiCosts')));
      await assertFails(setDoc(doc(alice, 'aiCosts/2026-12/people/alice'), { micros: 0 }));
    } finally {
      await env.cleanup();
    }
  });

  it('the report reads the emulator end to end and writes the Markdown file', () => {
    const out = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'aicosts-')), 'r.md');
    execFileSync(process.execPath, [path.join(__dirname, '..', 'tools', 'ai-costs.js'), '--project', PROJECT_ID, '--emulator', host,
      '--month', '2026-12', '--out', out], { env: { ...process.env, FIREBASE_AUTH_EMULATOR_HOST: '' } });
    const md = fs.readFileSync(out, 'utf8');
    assert.match(md, /# Coquina AI costs, 2026-12/);
  });
});
