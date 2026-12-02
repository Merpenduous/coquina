// Todd's change (app 1.0.39): the `speak` callable (natural voices) against the Functions + Firestore + Storage
// emulators. In the emulator the function never calls Google: it answers "FAKE-MP3:<voice>:<length>".
'use strict';

const { describe, it, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { initializeTestEnvironment } = require('@firebase/rules-unit-testing');
const { doc, setDoc, getDoc, deleteDoc, setLogLevel } = require('firebase/firestore');

setLogLevel('silent');
const { PROJECT_ID, RULES, firestoreEmulator, storageEmulator, callCallable, functionsReachable } = require('./helpers');
const quota = require('../functions/lib/quota');
const speakLib = require('../functions/lib/speak');

const skip = firestoreEmulator() && storageEmulator() ? false
  : 'Firestore/Functions/Storage emulators not running (use firebase emulators:exec)';

let n = 0;
const newUser = () => ({ uid: `sp${Date.now().toString(36)}${n++}` });
const VOICE = 'en-US-Wavenet-F';
const key = (i) => `${'ab'.repeat(8)}${String(i).padStart(4, '0')}`;

describe('callable speak', { skip }, () => {
  let env;
  before(async () => {
    const [host, port] = firestoreEmulator().split(':');
    env = await initializeTestEnvironment({ projectId: PROJECT_ID, firestore: { rules: RULES, host, port: Number(port) } });
    assert.ok(await functionsReachable());
  });
  after(async () => { if (env) await env.cleanup(); });

  const seed = (fn) => env.withSecurityRulesDisabled((ctx) => fn(ctx.firestore()));
  const read = async (path) => {
    let data = null;
    await seed(async (f) => { const s = await getDoc(doc(f, path)); data = s.exists() ? s.data() : null; });
    return data;
  };
  const giveActions = (u, balance) => seed((f) => setDoc(doc(f, `users/${u.uid}/entitlements/actions`), { balance }));
  const balance = async (u) => (await read(`users/${u.uid}/entitlements/actions`)).balance;
  const say = async (u, text, recipe = key(1), voice = VOICE) =>
    (await callCallable('speak', { text, voice, recipeKey: recipe }, u)).body;

  it('requires sign-in and a recipe key', async () => {
    assert.equal((await callCallable('speak', { text: 'Hi.', voice: VOICE, recipeKey: key(1) }, null)).body.error?.status,
      'UNAUTHENTICATED');
    const u = newUser();
    assert.equal((await callCallable('speak', { text: 'Hi.', voice: VOICE }, u)).body.error?.status, 'INVALID_ARGUMENT');
  });

  it('a bad voice or a too-long line is refused without charging', async () => {
    const u = newUser();
    await giveActions(u, 3);
    assert.equal((await say(u, 'Stir.', key(1), 'en-US-Studio-O')).result.reason, 'voice');
    assert.equal((await say(u, 'x'.repeat(speakLib.LIMITS.maxChars + 1))).result.reason, 'tooLong');
    assert.equal(await balance(u), 3);
  });

  it('the first line of a recipe costs one use; the rest of it is free; a repeat comes from the cache', async () => {
    const u = newUser();
    await giveActions(u, 2);
    const unique = `Boil the water ${u.uid}.`;
    const first = (await say(u, unique)).result;
    assert.equal(first.ok, true);
    assert.equal(first.counted, true);
    assert.equal(first.cached, false);
    assert.equal(Buffer.from(first.audio, 'base64').toString(), `FAKE-MP3:${VOICE}:${unique.length}`);
    assert.equal(await balance(u), 1);

    const second = (await say(u, `Add the pasta ${u.uid}.`)).result;
    assert.equal(second.ok, true);
    assert.equal(second.counted, false);
    assert.equal(await balance(u), 1, 'same recipe: free');

    const again = (await say(u, unique)).result;
    assert.equal(again.cached, true);
    const day = await read(`usage/${speakLib.userDayId(u.uid, quota.dayKey(new Date()))}`);
    assert.equal(day.chars, unique.length + `Add the pasta ${u.uid}.`.length, 'a cache hit costs no characters');
  });

  // AI economics review (Todd 2026-12-02): WaveNet, not Neural2. Store build 1012 and its OTA updates still send the
  // Neural2 id they offered: it is read in its WaveNet twin, costs the same one use, and shares the twin's cached sound.
  it("an older app's Neural2 voice is read in its WaveNet twin, at the same price, from the same cache", async () => {
    const u = newUser();
    await giveActions(u, 2);
    const line = `Whisk the eggs ${u.uid}.`;
    const old = (await say(u, line, key(8), 'en-US-Neural2-F')).result;
    assert.equal(old.ok, true);
    assert.equal(old.counted, true);
    assert.equal(Buffer.from(old.audio, 'base64').toString(), `FAKE-MP3:en-US-Wavenet-F:${line.length}`);
    assert.equal(await balance(u), 1);
    const now = (await say(u, line, key(8), 'en-US-Wavenet-F')).result;
    assert.deepEqual({ ok: now.ok, cached: now.cached, counted: now.counted }, { ok: true, cached: true, counted: false });
    const uk = (await say(u, `Fold ${u.uid}.`, key(8), 'en-GB-Neural2-A')).result;
    assert.equal(Buffer.from(uk.audio, 'base64').toString(), `FAKE-MP3:en-GB-Wavenet-A:${`Fold ${u.uid}.`.length}`);
    assert.equal(await balance(u), 1, 'same recipe: free');
  });

  it('with no uses left a new recipe is refused and nothing is said', async () => {
    const u = newUser();
    await giveActions(u, 1);
    assert.equal((await say(u, `One ${u.uid}.`, key(2))).result.ok, true);
    const r = (await say(u, `Two ${u.uid}.`, key(3))).result;
    assert.equal(r.ok, false);
    assert.equal(r.counted, false);
    assert.equal(r.audio, undefined);
  });

  it('over the daily character cap: refused, and the use is given back', async () => {
    const u = newUser();
    await giveActions(u, 2);
    await seed((f) => setDoc(doc(f, `usage/${speakLib.userDayId(u.uid, quota.dayKey(new Date()))}`),
      { chars: speakLib.LIMITS.perUserDailyChars - 2, uid: u.uid }));
    const r = (await say(u, `Too much today ${u.uid}.`, key(4))).result;
    assert.equal(r.reason, 'daily');
    assert.equal(await balance(u), 2);
    assert.equal(await read(`voiceReads/${speakLib.voiceReadId(u.uid, key(4))}`), null, 'not marked paid');
  });

  // db review DM-4: the month's characters are sharded; near the cap every shard is read in the transaction.
  it('the month character cap counts every shard: refused at the edge, the use given back', async () => {
    const u = newUser();
    await giveActions(u, 2);
    const path = `usage/${speakLib.globalMonthId(quota.monthKey(new Date()))}`;
    const counters = require('../functions/lib/shardedCounter');
    const shards = Array.from({ length: counters.SHARDS }, (_, k) => `${path}/shards/${k}`);
    const saved = await Promise.all([path, ...shards].map(read));
    const text = `Near the edge ${u.uid}.`;
    try {
      const cap = speakLib.LIMITS.globalMonthlyChars;
      await seed(async (f) => {
        await setDoc(doc(f, path), { chars: 1 });
        for (const [k, p] of shards.entries()) await setDoc(doc(f, p), { chars: k === 0 ? cap - text.length - 9 : 1 });
      });
      // one character too many in total: refused, nothing charged
      const r = (await say(u, text, key(6))).result;
      assert.equal(r.reason, 'global');
      assert.equal(await balance(u), 2);
      // with room for exactly this line: it goes, and its characters land on a shard
      await seed((f) => setDoc(doc(f, shards[0]), { chars: cap - text.length - 10 }));
      assert.equal((await say(u, text, key(7))).result.ok, true);
      const after = counters.sum(await Promise.all([path, ...shards].map(read)));
      assert.equal(after.chars, cap);
    } finally {
      await seed(async (f) => {
        for (const [k, p] of [path, ...shards].entries()) await (saved[k] ? setDoc(doc(f, p), saved[k]) : deleteDoc(doc(f, p)));
      });
    }
  });

  it('the server switch config/speak {off: true} stops it without charging', async () => {
    const u = newUser();
    await giveActions(u, 2);
    await seed((f) => setDoc(doc(f, 'config/speak'), { off: true }));
    try {
      const r = (await say(u, `Off ${u.uid}.`, key(5))).result;
      assert.equal(r.reason, 'off');
      assert.equal(await balance(u), 2);
    } finally {
      await seed((f) => deleteDoc(doc(f, 'config/speak')));
    }
  });

  it('no client can read or write the paid marks', async () => {
    const u = newUser();
    await giveActions(u, 1);
    await say(u, `Mark ${u.uid}.`, key(6));
    const f = env.authenticatedContext(u.uid).firestore();
    const path = `voiceReads/${speakLib.voiceReadId(u.uid, key(6))}`;
    await assert.rejects(getDoc(doc(f, path)));
    await assert.rejects(setDoc(doc(f, `voiceReads/${speakLib.voiceReadId(u.uid, key(7))}`), { uid: u.uid }));
  });
});
