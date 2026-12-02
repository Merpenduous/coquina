// App Check MONITOR over the real callable wire protocol (2026-12-02, functions/lib/appCheck.js): a request with no
// App Check token (store build 1012, the website today) or a forged one must still be answered exactly as before.
// Skips without the emulators:  firebase emulators:exec --only firestore,functions,auth,storage --project demo-coquina "npm test"
'use strict';

const { describe, it, before } = require('node:test');
const assert = require('node:assert/strict');
const { PROJECT_ID, firestoreEmulator, callCallable, functionsReachable } = require('./helpers');

const skip = firestoreEmulator() ? false : 'Firestore/Functions emulators not running (use firebase emulators:exec)';

function b64url(obj) {
  return Buffer.from(JSON.stringify(obj)).toString('base64url');
}
function fakeIdToken(uid) {
  const now = Math.floor(Date.now() / 1000);
  const payload = { iss: `https://securetoken.google.com/${PROJECT_ID}`, aud: PROJECT_ID, sub: uid, user_id: uid,
    iat: now, exp: now + 3600, auth_time: now, firebase: { sign_in_provider: 'google.com' } };
  return `${b64url({ alg: 'none', typ: 'JWT' })}.${b64url(payload)}.`;
}

/** getQuota with extra headers (an App Check header) and the data the caller sends (null, as store build 1012 does). */
async function getQuota(uid, headers, data = null) {
  const host = process.env.FUNCTIONS_EMULATOR_HOST || '127.0.0.1:5001';
  const res = await fetch(`http://${host}/${PROJECT_ID}/us-central1/getQuota`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${fakeIdToken(uid)}`, ...headers },
    body: JSON.stringify({ data }),
  });
  return { status: res.status, body: await res.json() };
}

describe('App Check monitor on the callables (nothing is refused)', { skip }, () => {
  before(async () => {
    assert.ok(await functionsReachable(), 'functions emulator should answer on 5001');
  });

  it('no token or a forged token gets the same answer as before', async () => {
    const uid = `appcheck${Date.now().toString(36)}`;
    const plain = await getQuota(uid, {});
    assert.equal(plain.status, 200, JSON.stringify(plain.body));
    assert.ok(plain.body.result, 'getQuota answers without App Check');
    const forged = await getQuota(uid, { 'X-Firebase-AppCheck': 'not-a-real-app-check-token' });
    assert.equal(forged.status, 200, JSON.stringify(forged.body));
    assert.deepEqual(Object.keys(forged.body.result).sort(), Object.keys(plain.body.result).sort());
    // A well-formed but unsigned JWT is invalid too.
    const unsigned = await getQuota(uid, { 'X-Firebase-AppCheck': `${b64url({ alg: 'none' })}.${b64url({ app_id: 'x' })}.` });
    assert.equal(unsigned.status, 200, JSON.stringify(unsigned.body));
  });

  it('the build in the data (_client, the minimum-version gate) changes nothing in the answer', async () => {
    const uid = `appver${Date.now().toString(36)}`;
    const plain = await getQuota(uid, {});
    for (const data of [{ _client: { build: 1012, platform: 'android' } }, { _client: { build: 202612021530, platform: 'web' } },
      { _client: { build: 'x', platform: 'nope' } }]) {
      const r = await getQuota(uid, {}, data);
      assert.equal(r.status, 200, JSON.stringify(r.body));
      assert.deepEqual(Object.keys(r.body.result).sort(), Object.keys(plain.body.result).sort());
    }
  });

  it('signed out is still refused by sign-in, not by App Check', async () => {
    const r = await callCallable('aiRequest', { kind: 'tags', payload: '{}' }, null);
    assert.notEqual(r.status, 200);
    assert.equal(r.body.error && r.body.error.status, 'UNAUTHENTICATED');
  });
});
