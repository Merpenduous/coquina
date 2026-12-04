// The website's minimum-version gate (src/update_gate.js): config/app parsing, what a build is asked, the callable
// field, the checks on load / tab back, and parity with the app's core (misc/appUpdate.ts) once coquina-core.ref has it.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { parseConfig, needFor, withClient, isUpdateRequired, startUpdateGate, WORDS, CHECK_EVERY_MS, DOC_PATH } from '../src/update_gate.js';
import { bundle, coreDir, web } from './core.js';

const tick = () => new Promise((r) => setTimeout(r, 0));

test('a missing or malformed doc asks nothing (fail open)', () => {
  for (const d of [null, undefined, 'x', [], {}, { minWeb: '2026', recommendWeb: -1, message: 3 }]) {
    const cfg = parseConfig(d);
    assert.equal(needFor(cfg, 202601010000), 'none');
    assert.equal(cfg.message, null);
  }
  assert.equal(needFor(null, 1), 'none');
});

test('minWeb blocks, recommendWeb asks; the app numbers do not apply to the website', () => {
  const cfg = parseConfig({ minWeb: 202612021200, recommendWeb: 202612030900, minBuild: { android: 99999 } });
  assert.equal(needFor(cfg, 202612011200), 'required');
  assert.equal(needFor(cfg, 202612021200), 'recommended');
  assert.equal(needFor(cfg, 202612030900), 'none');
  assert.equal(needFor(cfg, null), 'none');
  assert.equal(parseConfig({ message: '  New look.  ' }).message, 'New look.');
  assert.equal(parseConfig({ message: 'x'.repeat(500) }).message.length, 300);
});

test('withClient: the build goes with objects and no data; other shapes and no build go as they are', () => {
  assert.deepEqual(withClient({ a: 1 }, 202612021530), { a: 1, _client: { build: 202612021530, platform: 'web' } });
  assert.deepEqual(withClient(null, 202612021530), { _client: { build: 202612021530, platform: 'web' } });
  assert.deepEqual(withClient(undefined, 202612021530), { _client: { build: 202612021530, platform: 'web' } });
  assert.deepEqual(withClient([1], 202612021530), [1]);
  const d = { a: 1 };
  assert.equal(withClient(d, null), d);
  withClient(d, 202612021530);
  assert.deepEqual(d, { a: 1 });
});

test('isUpdateRequired: the web SDK code with the server reason only', () => {
  assert.equal(isUpdateRequired({ code: 'functions/failed-precondition', details: { reason: 'updateRequired' } }), true);
  assert.equal(isUpdateRequired({ code: 'failed-precondition', details: { reason: 'updateRequired' } }), true);
  assert.equal(isUpdateRequired({ code: 'functions/failed-precondition', details: { reason: 'x' } }), false);
  assert.equal(isUpdateRequired({ code: 'functions/unauthenticated', details: { reason: 'updateRequired' } }), false);
  assert.equal(isUpdateRequired(null), false);
});

test('the gate: looks on load, again on tab back after an hour (always while blocked), and fails open', async () => {
  let now = 1000;
  let doc = { recommendWeb: 202612030000 };
  let fail = false;
  let reads = 0;
  const shown = [];
  let visible = null;
  const gate = startUpdateGate({
    build: 202612020000,
    read: async () => { reads++; if (fail) throw new Error('offline'); return doc; },
    show: (need, cfg, later) => shown.push({ need, later }),
    now: () => now,
    onVisible: (fn) => { visible = fn; },
  });
  await tick();
  assert.equal(reads, 1);
  assert.deepEqual(shown.map((s) => s.need), ['recommended']);
  shown[0].later(); // Not now: not asked again in this page
  visible();
  await tick();
  assert.equal(reads, 1, 'tab back within the hour: no read');
  now += CHECK_EVERY_MS;
  visible();
  await tick();
  assert.equal(reads, 2);
  assert.equal(shown.length, 1, 'Not now holds for this page');
  // Todd raises the minimum: blocked, and checked on every tab back.
  doc = { minWeb: 202612030000 };
  now += CHECK_EVERY_MS;
  visible();
  await tick();
  assert.deepEqual(shown.map((s) => s.need), ['recommended', 'required']);
  fail = true;
  visible();
  await tick();
  assert.equal(reads, 4, 'while blocked, every tab back looks');
  assert.equal(shown.at(-1).need, 'required', 'a failed read changes nothing');
  // He lowers it again: the block lifts.
  fail = false;
  doc = {};
  visible();
  await tick();
  assert.equal(shown.at(-1).need, 'none');
  // A callable's "update required" blocks too.
  gate.refused();
  assert.equal(shown.at(-1).need, 'required');
});

test('the gate fails open when config/app cannot be read on load, and does nothing without a build stamp', async () => {
  const shown = [];
  startUpdateGate({ build: 202612020000, read: async () => { throw new Error('permission-denied'); }, show: (n) => shown.push(n), onVisible: () => {} });
  let reads = 0;
  startUpdateGate({ build: null, read: async () => { reads++; return { minWeb: 9e11 }; }, show: (n) => shown.push(n), onVisible: () => {} });
  await tick();
  assert.deepEqual(shown, []);
  assert.equal(reads, 0);
});

test('every callable goes through runCallable (the build goes along); the site key has a place in the config', () => {
  const src = join(web, 'src');
  const files = [];
  const walk = (d) => { for (const f of readdirSync(d, { withFileTypes: true })) f.isDirectory() ? walk(join(d, f.name)) : f.name.endsWith('.js') && files.push(join(d, f.name)); };
  walk(src);
  for (const f of files) {
    const s = readFileSync(f, 'utf8');
    const calls = (s.match(/httpsCallable\(/g) || []).length;
    if (f.endsWith('firebase.js')) assert.equal(calls, 1, 'firebase.js: only runCallable calls httpsCallable');
    // The morning brief page is its own small bundle (no firebase.js); its one call sends the build the same way.
    else if (f.endsWith('admin_brief.js')) assert.ok(calls === 1 && /httpsCallable\([^)]*\)\(withClient\(data, webBuild\)\)/.test(s), f);
    else assert.equal(calls, 0, `${f} calls httpsCallable itself; use call / callWithin from firebase.js`);
  }
  const cfg = JSON.parse(readFileSync(join(web, 'config', 'firebase-web.json'), 'utf8'));
  assert.ok('appCheckSiteKey' in cfg, 'config/firebase-web.json keeps an appCheckSiteKey entry (empty = App Check off)');
  assert.equal(DOC_PATH, 'config/app');
});

// Parity with the app: runs once the core at coquina-core.ref has misc/appUpdate.ts (coquina-app PR "minimum-version gate").
const hasAppUpdate = coreDir && existsSync(join(coreDir, 'src', 'misc', 'appUpdate.ts'));
test('same rules and words as the app core (AppUpdate / AppUpdateWords)', { skip: hasAppUpdate ? false : "the core at coquina-core.ref has no misc/appUpdate.ts yet" }, async () => {
  const m = await bundle("export { AppUpdate, AppUpdateWords } from '@coquina/core-src/misc/appUpdate';");
  const { AppUpdate, AppUpdateWords } = m;
  assert.equal(AppUpdate.DOC_PATH, DOC_PATH);
  assert.equal(AppUpdate.CHECK_EVERY_MS, CHECK_EVERY_MS);
  for (const k of ['readyTitle', 'requiredTitle', 'webReadyBody', 'webRequiredBody', 'reload', 'later']) assert.equal(WORDS[k], AppUpdateWords[k], k);
  for (const d of [null, {}, { minWeb: 202612021200, recommendWeb: 202612030900, message: ' hi ' }, { minWeb: 'x' }]) {
    const core = AppUpdate.parse(d);
    const mine = parseConfig(d);
    assert.deepEqual({ minWeb: core.minWeb, recommendWeb: core.recommendWeb, message: core.message }, mine);
    for (const b of [1, 202612021200, 202612030900, 999999999999]) assert.equal(needFor(mine, b), AppUpdate.need(core, 'web', b));
  }
  assert.deepEqual(withClient({ a: 1 }, 5), AppUpdate.withClient({ a: 1 }, { build: 5, platform: 'web' }));
});
