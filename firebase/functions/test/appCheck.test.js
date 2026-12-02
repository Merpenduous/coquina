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
    { msg: 'coquina.appcheck', appcheck: 'missing', fn: 'aiRequest', client: 'app', action: 'allowed' },
    { msg: 'coquina.appcheck', appcheck: 'invalid', fn: 'getQuota', client: 'web', action: 'allowed' },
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
