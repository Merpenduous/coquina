// App Check monitor (2026-12-02, lib/appCheck.js): status, the switch, the log line the metric counts, and that every
// callable goes through the gate. node --test (from functions/), no emulator.
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const AC = require('../lib/appCheck');
const { APP_CHECK } = require('../config');

const raw = (headers = {}) => {
  const h = Object.fromEntries(Object.entries(headers).map(([k, v]) => [k.toLowerCase(), v]));
  return { headers: h, header: (n) => h[n.toLowerCase()] };
};
const logs = () => {
  const lines = [];
  return { lines, warn: (msg, fields) => lines.push({ msg, ...fields }) };
};

test('status: valid with request.app, invalid with a header that did not verify, missing without one', () => {
  assert.equal(AC.appCheckStatus({ app: { appId: '1:2:android:3' }, rawRequest: raw() }), 'valid');
  assert.equal(AC.appCheckStatus({ rawRequest: raw({ 'X-Firebase-AppCheck': 'garbage' }) }), 'invalid');
  assert.equal(AC.appCheckStatus({ rawRequest: raw() }), 'missing');
  assert.equal(AC.appCheckStatus({}), 'missing');
  assert.equal(AC.appCheckStatus(undefined), 'missing');
});

test('the shipped switch is MONITOR with nothing enforced', () => {
  assert.equal(APP_CHECK.mode, 'monitor');
  assert.deepEqual([...APP_CHECK.enforce], []);
  for (const name of ['aiRequest', 'getQuota', 'deleteAccount', 'joinFamily', 'familyRecipe']) {
    assert.equal(AC.shouldEnforce(name, APP_CHECK), false, name);
  }
  // And the SDK-level flag stays off, or firebase-functions would refuse before anything is logged.
  assert.equal(require('../config').AI_ENFORCE_APP_CHECK, false);
});

test('shouldEnforce: global enforce, one callable at a time, nothing without a config', () => {
  assert.equal(AC.shouldEnforce('aiRequest', { mode: 'enforce', enforce: [] }), true);
  assert.equal(AC.shouldEnforce('aiRequest', { mode: 'monitor', enforce: ['aiRequest'] }), true);
  assert.equal(AC.shouldEnforce('getQuota', { mode: 'monitor', enforce: ['aiRequest'] }), false);
  assert.equal(AC.shouldEnforce('aiRequest', undefined), false);
});

test('monitor: a missing or invalid token is logged under the stable marker and allowed', () => {
  const log = logs();
  const cfg = { mode: 'monitor', enforce: [] };
  assert.equal(AC.gate({ rawRequest: raw() }, 'aiRequest', { cfg, log }), 'missing');
  assert.equal(AC.gate({ rawRequest: raw({ 'X-Firebase-AppCheck': 'x', Origin: 'https://coquina.classical.coffee' }) }, 'getQuota', { cfg, log }), 'invalid');
  assert.deepEqual(log.lines, [
    { msg: 'coquina.appcheck', appcheck: 'missing', fn: 'aiRequest', client: 'app', platform: 'unknown', build: 'unknown', action: 'allowed' },
    { msg: 'coquina.appcheck', appcheck: 'invalid', fn: 'getQuota', client: 'web', platform: 'unknown', build: 'unknown', action: 'allowed' },
  ]);
  assert.equal(AC.MARKER, 'coquina.appcheck'); // the log-based metric's filter depends on this exact string
});

test('a valid token is not logged', () => {
  const log = logs();
  assert.equal(AC.gate({ app: { appId: 'a' }, rawRequest: raw() }, 'aiRequest', { cfg: { mode: 'enforce' }, log }), 'valid');
  assert.equal(log.lines.length, 0);
});

test('enforce: refused with unauthenticated (logged as rejected); the emulator never refuses', () => {
  const log = logs();
  const cfg = { mode: 'monitor', enforce: ['aiRequest'] };
  assert.throws(() => AC.gate({ rawRequest: raw() }, 'aiRequest', { cfg, log }), (e) => e.code === 'unauthenticated');
  assert.equal(log.lines[0].action, 'rejected');
  assert.equal(AC.gate({ rawRequest: raw() }, 'getQuota', { cfg, log }), 'missing');
  assert.equal(AC.gate({ rawRequest: raw() }, 'aiRequest', { cfg, log, inEmulator: true }), 'missing');
  assert.equal(log.lines.at(-1).action, 'allowed');
});

test('callableName comes from FUNCTION_TARGET (the export name), then K_SERVICE', () => {
  assert.equal(AC.callableName({ FUNCTION_TARGET: 'aiRequest', K_SERVICE: 'airequest' }), 'aiRequest');
  assert.equal(AC.callableName({ K_SERVICE: 'airequest' }), 'airequest');
  assert.equal(AC.callableName({}), 'unknown');
});

test('the wrapped onCall runs the gate, then the handler with the same arguments', async () => {
  const fn = AC.onCall({ region: 'us-central1' }, async (request) => ({ uid: request.auth.uid }));
  assert.equal(typeof fn.run, 'function');
  const out = await fn.run({ auth: { uid: 'u1' }, data: {}, rawRequest: raw() });
  assert.deepEqual(out, { uid: 'u1' });
});

test('every callable goes through lib/appCheck (no file takes onCall straight from firebase-functions)', () => {
  const dir = path.join(__dirname, '..');
  const files = fs.readdirSync(dir).filter((f) => f.endsWith('.js'))
    .concat(fs.readdirSync(path.join(dir, 'lib')).filter((f) => f.endsWith('.js') && f !== 'appCheck.js').map((f) => `lib/${f}`));
  for (const f of files) {
    const src = fs.readFileSync(path.join(dir, f), 'utf8');
    const direct = /\{[^}]*\bonCall\b[^}]*\}\s*=\s*require\(\s*['"]firebase-functions(\/v2)?\/https['"]\s*\)/.test(src)
      || /require\(\s*['"]firebase-functions(\/v2)?\/https['"]\s*\)\.onCall\b/.test(src);
    assert.equal(direct, false, `${f} takes onCall from firebase-functions; use require('./lib/appCheck').onCall`);
    if (/\bonCall\(/.test(src)) assert.match(src, /require\(\s*['"]\.\.?\/(lib\/)?appCheck['"]\s*\)/, `${f} calls onCall without lib/appCheck`);
  }
});

// ---------------------------------------------------------------- the minimum-version gate (lib/appVersion.js)
const AV = require('../lib/appVersion');

const settingsOf = (doc) => async () => AV.settingsFrom(doc);

test('the shipped version switch refuses nothing', () => {
  assert.deepEqual({ ...require('../config').VERSION_GATE }, { refuseBelowMin: false });
});

test('takeClient reads _client and takes it off the data, leaving the rest exactly as sent', () => {
  const req = { data: { kind: 'tags', payload: '{}', _client: { build: 1012, platform: 'android' } } };
  assert.deepEqual(AV.takeClient(req), { build: 1012, platform: 'android' });
  assert.deepEqual(req.data, { kind: 'tags', payload: '{}' });
  // No data sent: the app sends {_client}; the function gets {}.
  const none = { data: { _client: { build: 202612021530, platform: 'web' } } };
  assert.deepEqual(AV.takeClient(none), { build: 202612021530, platform: 'web' });
  assert.deepEqual(none.data, {});
  // Older builds and scripts: nothing to take, nothing changed.
  const old = { data: { kind: 'tags' } };
  assert.deepEqual(AV.takeClient(old), { build: null, platform: null });
  assert.deepEqual(old.data, { kind: 'tags' });
  for (const data of [null, undefined, 'x', [1]]) {
    const r = { data };
    assert.deepEqual(AV.takeClient(r), { build: null, platform: null });
    assert.deepEqual(r.data, data);
  }
  // Malformed values are unknown (but still taken off).
  const bad = { data: { a: 1, _client: { build: '1012', platform: 'windows' } } };
  assert.deepEqual(AV.takeClient(bad), { build: null, platform: null });
  assert.deepEqual(bad.data, { a: 1 });
  assert.deepEqual(AV.clientFrom({ _client: { build: 1012.5, platform: 'ios' } }), { build: null, platform: 'ios' });
});

test('settingsFrom / isBelowMin: per platform, the website by its stamp, unknown never below', () => {
  const s = AV.settingsFrom({ minBuild: { android: 1013, ios: 1012 }, minWeb: 202612021200, recommendBuild: { android: 1014 } });
  assert.deepEqual(s, { min: { android: 1013, ios: 1012, web: 202612021200 } });
  assert.equal(AV.isBelowMin({ build: 1012, platform: 'android' }, s), true);
  assert.equal(AV.isBelowMin({ build: 1013, platform: 'android' }, s), false);
  assert.equal(AV.isBelowMin({ build: 1012, platform: 'ios' }, s), false);
  assert.equal(AV.isBelowMin({ build: 202612011200, platform: 'web' }, s), true);
  assert.equal(AV.isBelowMin({ build: null, platform: 'android' }, s), false);
  assert.equal(AV.isBelowMin({ build: 1, platform: null }, s), false);
  for (const d of [null, {}, { minBuild: 'x', minWeb: '1' }]) {
    assert.equal(AV.isBelowMin({ build: 1, platform: 'android' }, AV.settingsFrom(d)), false);
  }
});

test('versionSettings: cached, and a failed read refuses nothing', async () => {
  AV.resetCache();
  let reads = 0;
  const db = { doc: (p) => ({ get: async () => { reads++; assert.equal(p, 'config/app'); return { exists: true, data: () => ({ minBuild: { android: 1013 } }) }; } }) };
  assert.equal((await AV.versionSettings(db, 1000)).min.android, 1013);
  await AV.versionSettings(db, 1000 + AV.TTL_MS - 1);
  assert.equal(reads, 1);
  AV.resetCache();
  const broken = { doc: () => ({ get: async () => { throw Object.assign(new Error('x'), { code: 'unavailable' }); } }) };
  assert.deepEqual(await AV.versionSettings(broken, 1), { min: { android: null, ios: null, web: null } });
  AV.resetCache();
});

test('guard logs the build with the marker and strips _client; monitor refuses nothing', async () => {
  const log = logs();
  let read = 0;
  const req = { data: { kind: 'tags', _client: { build: 1012, platform: 'android' } }, rawRequest: raw() };
  const st = await AC.guard(req, 'aiRequest', { cfg: { mode: 'monitor', enforce: [] }, versionCfg: { refuseBelowMin: false }, log,
    settings: async () => { read++; return AV.settingsFrom({ minBuild: { android: 2000 } }); } });
  assert.equal(st, 'missing');
  assert.deepEqual(req.data, { kind: 'tags' });
  assert.deepEqual(log.lines, [{ msg: 'coquina.appcheck', appcheck: 'missing', fn: 'aiRequest', client: 'app', platform: 'android', build: '1012', action: 'allowed' }]);
  assert.equal(read, 0, 'config/app is not read when nothing can be refused');
});

test('App Check enforced: a build below the minimum is told to update; others get unauthenticated', async () => {
  const cfg = { mode: 'monitor', enforce: ['aiRequest'] };
  const settings = settingsOf({ minBuild: { android: 1013 } });
  const old = { data: { _client: { build: 1012, platform: 'android' } }, rawRequest: raw() };
  await assert.rejects(AC.guard(old, 'aiRequest', { cfg, log: logs(), settings }),
    (e) => e.code === 'failed-precondition' && e.details && e.details.reason === 'updateRequired');
  const current = { data: { _client: { build: 1013, platform: 'android' } }, rawRequest: raw() };
  await assert.rejects(AC.guard(current, 'aiRequest', { cfg, log: logs(), settings }), (e) => e.code === 'unauthenticated');
  const unknown = { data: {}, rawRequest: raw() };
  await assert.rejects(AC.guard(unknown, 'aiRequest', { cfg, log: logs(), settings }), (e) => e.code === 'unauthenticated');
  // A valid token passes whatever the build (the version switch is off).
  const valid = { app: { appId: 'a' }, data: { _client: { build: 1, platform: 'ios' } }, rawRequest: raw() };
  assert.equal(await AC.guard(valid, 'aiRequest', { cfg, log: logs(), settings }), 'valid');
});

test('VERSION_GATE on: a build below the minimum is refused even with a valid token (logged); unknown builds pass', async () => {
  const cfg = { mode: 'monitor', enforce: [] };
  const versionCfg = { refuseBelowMin: true };
  const settings = settingsOf({ minBuild: { ios: 1013 }, minWeb: 202612021200 });
  const log = logs();
  const old = { app: { appId: 'a' }, data: { _client: { build: 1012, platform: 'ios' } }, rawRequest: raw() };
  await assert.rejects(AC.guard(old, 'getQuota', { cfg, versionCfg, log, settings }),
    (e) => e.code === 'failed-precondition' && e.message === AV.MESSAGE && e.details.reason === 'updateRequired');
  assert.deepEqual(log.lines, [{ msg: 'coquina.appversion', fn: 'getQuota', client: 'app', platform: 'ios', build: '1012', action: 'rejected' }]);
  const web = { data: { _client: { build: 202612011200, platform: 'web' } }, rawRequest: raw({ Origin: 'https://coquina.classical.coffee' }) };
  await assert.rejects(AC.guard(web, 'getQuota', { cfg, versionCfg, log: logs(), settings }), (e) => e.code === 'failed-precondition');
  for (const data of [{}, { _client: { build: 1013, platform: 'ios' } }, { _client: { build: 1, platform: 'android' } }]) {
    assert.equal(await AC.guard({ data, rawRequest: raw() }, 'getQuota', { cfg, versionCfg, log: logs(), settings }), 'missing');
  }
});

test('the wrapped onCall hands the handler the data without _client', async () => {
  const fn = AC.onCall({ region: 'us-central1' }, async (request) => ({ data: request.data }));
  const out = await fn.run({ auth: { uid: 'u1' }, data: { a: 1, _client: { build: 1012, platform: 'android' } }, rawRequest: raw() });
  assert.deepEqual(out, { data: { a: 1 } });
});
