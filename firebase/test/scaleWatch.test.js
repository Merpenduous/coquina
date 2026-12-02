// Scale reminders (Todd 2026-12-02): functions/lib/scaleWatch.js, the daily scaleWatch job, run against seeded month
// counters in the Firestore emulator (sharded like the real ones). Skips without the emulator. Never touches a real
// project. Uses a month far in the future so it shares no counter with any other test.
'use strict';

const { describe, it, before, after } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');

const { PROJECT_ID, firestoreEmulator } = require('./helpers');

const functionsDir = path.join(__dirname, '..', 'functions');
const sw = require(path.join(functionsDir, 'lib', 'scaleWatch'));
const speakLib = require(path.join(functionsDir, 'lib', 'speak'));
const { SCALE_WATCH } = require(path.join(functionsDir, 'scaleConfig'));

const MONTH = '2031-05';
const day = (d) => new Date(`2031-05-${String(d).padStart(2, '0')}T10:20:00Z`);
const M = 1e6;

/** A logger double: what the job would have written to Cloud Logging. */
function capture() {
  const lines = [];
  return { lines, info: (message, fields) => lines.push({ severity: 'INFO', message, ...fields }),
    warn: (message, fields) => lines.push({ severity: 'WARNING', message, ...fields }) };
}

const skip = firestoreEmulator() ? false : 'Firestore emulator not running (use firebase emulators:exec)';

describe('scaleWatch against the emulator', { skip }, () => {
  let db;
  const voiceLimit = speakLib.LIMITS.globalMonthlyChars;
  const written = [];
  const put = async (p, data) => {
    written.push(p);
    await db.doc(p).set(data, { merge: true });
  };

  before(async () => {
    const fromFunctions = (id) => require(require.resolve(id, { paths: [functionsDir] }));
    const { initializeApp } = fromFunctions('firebase-admin/app');
    const { getFirestore } = fromFunctions('firebase-admin/firestore');
    db = getFirestore(initializeApp({ projectId: PROJECT_ID }, `scale-watch-test-${Date.now()}`));
    await db.doc(SCALE_WATCH.stateDoc).delete();
    // The month so far, split between each counter doc and its shards as the real writers leave it.
    await put(`usage/_global_${MONTH}`, { spentMicros: 40 * M, packNetMicros: 850 * M, month: MONTH });
    await put(`usage/_global_${MONTH}/shards/3`, { spentMicros: 10 * M });
    await put(`usage/_paid_${MONTH}/shards/1`, { spentMicros: 300 * M });
    await put(`usage/_paid_${MONTH}/shards/7`, { spentMicros: 420 * M }); // 720 of the 1,000 ceiling: 72%
    await put(`usage/_tts_${MONTH}/shards/0`, { chars: Math.round(voiceLimit * 0.5) });
    await put(`aiCosts/${MONTH}/shards/2`, { micros: 300 * M, calls: 900 });
    for (const uid of ['sw-a', 'sw-b', 'sw-c']) await put(`aiCosts/${MONTH}/people/${uid}`, { micros: 1 * M, uid, month: MONTH });
  });

  after(async () => {
    if (!db) return;
    for (const p of [...written, SCALE_WATCH.stateDoc]) await db.doc(p).delete().catch(() => {});
  });

  it('day 1: one coquina.scale line per metric, one reminder for what passed 70%, and the state saved', async () => {
    const log = capture();
    const { rows, alerts } = await sw.runScaleWatch(db, { now: day(3), log });
    const lines = log.lines.filter((l) => l.message === 'coquina.scale');
    assert.equal(lines.length, rows.length);
    assert.deepEqual(new Set(lines.map((l) => l.metric)).size, rows.length, 'one line per metric');
    const m = Object.fromEntries(lines.map((l) => [l.metric, l]));
    assert.equal(m.free_family_ai.value, 50, 'the doc and its shards summed');
    assert.equal(m.paid_ai_ceiling.value, 720);
    assert.equal(m.paid_ai_ceiling.pct, 72);
    assert.equal(m.voice_chars.pct, 50);
    assert.equal(m.anthropic_month.value, 300);
    assert.equal(m.revenuecat_free.value, 1000);
    assert.equal(m.mau_floor.value, 3, 'people counted with count(), not read');
    assert.equal(m.mau_floor.tier, '1k');
    for (const l of lines) {
      assert.equal(l.month, MONTH);
      for (const f of ['metric', 'value', 'limit', 'pct', 'tier', 'nextStep']) assert.ok(f in l, `${l.metric}.${f}`);
    }

    const sent = log.lines.filter((l) => l.message === 'coquina.scale.alert');
    const expected = rows.filter((r) => r.pct >= 70).map((r) => r.metric).sort();
    assert.ok(expected.includes('paid_ai_ceiling'));
    assert.deepEqual(sent.map((l) => l.metric).sort(), expected);
    assert.deepEqual(alerts.map((a) => a.metric).sort(), expected);
    const paid = sent.find((l) => l.metric === 'paid_ai_ceiling');
    assert.equal(paid.level, 70);
    assert.equal(paid.severity, 'WARNING');
    assert.match(paid.nextStep, /raise it to 2500/);

    const state = (await db.doc(SCALE_WATCH.stateDoc).get()).data();
    assert.equal(state.month, MONTH);
    assert.equal(state.sent.paid_ai_ceiling_25k_70, '2031-05-03');
  });

  it('day 2, same numbers: the daily lines again, but no repeated reminder', async () => {
    const log = capture();
    const { alerts } = await sw.runScaleWatch(db, { now: day(4), log });
    assert.deepEqual(alerts, []);
    assert.equal(log.lines.filter((l) => l.message === 'coquina.scale.alert').length, 0);
    assert.ok(log.lines.filter((l) => l.message === 'coquina.scale').length >= 6);
  });

  it('voice jumps past 90%: exactly one 90% reminder for it', async () => {
    await put(`usage/_tts_${MONTH}/shards/9`, { chars: Math.round(voiceLimit * 0.45) });
    const log = capture();
    const { alerts } = await sw.runScaleWatch(db, { now: day(5), log });
    assert.deepEqual(alerts.map((a) => `${a.metric}:${a.level}`), ['voice_chars:90']);
    const state = (await db.doc(SCALE_WATCH.stateDoc).get()).data();
    assert.ok(state.sent[sw.stateKey(alerts[0], 70)] && state.sent[sw.stateKey(alerts[0], 90)]);
    const again = await sw.runScaleWatch(db, { now: day(6), log: capture() });
    assert.deepEqual(again.alerts, []);
  });

  it('reads nothing under users/', async () => {
    // The job only takes the db handle; a read of users/ would need a path. Guard against one creeping in.
    const reads = [];
    const spy = new Proxy(db, { get(target, prop) {
      const v = target[prop];
      if (prop === 'collection' || prop === 'doc') return (p, ...rest) => { reads.push(p); return v.call(target, p, ...rest); };
      return typeof v === 'function' ? v.bind(target) : v;
    } });
    await sw.runScaleWatch(spy, { now: day(7), log: capture() });
    assert.ok(reads.length > 0);
    for (const p of reads) assert.doesNotMatch(String(p), /^users(\/|$)/);
  });
});
