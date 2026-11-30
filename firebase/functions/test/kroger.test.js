// Kroger (app 1.0.45): lib/kroger.js without Kroger or Firestore (fake fetch, fake db).
'use strict';

const { test } = require('node:test');
const assert = require('node:assert/strict');
const k = require('../lib/kroger');

class FakeHttpsError extends Error {
  constructor(code, message) { super(message); this.code = code; }
}

function fakeDb() {
  const docs = new Map();
  return {
    docs,
    collection: (c) => ({
      doc: (id) => {
        const path = `${c}/${id}`;
        return {
          get: async () => {
            const d = docs.get(path);
            return { exists: d !== undefined, data: () => ({ ...d }), get: (f) => (d ? d[f] : undefined) };
          },
          set: async (v, opts) => { docs.set(path, opts && opts.merge ? { ...(docs.get(path) || {}), ...v } : { ...v }); },
          delete: async () => { docs.delete(path); },
        };
      },
    }),
  };
}

/** A fetch that answers Kroger's token endpoint from [reply] and remembers every call. */
function fakeFetch(reply) {
  const calls = [];
  const fn = async (url, init) => {
    const form = Object.fromEntries(new URLSearchParams(init.body));
    calls.push({ url, init, form });
    const { status = 200, body } = reply(form);
    return { ok: status >= 200 && status < 300, status, json: async () => body };
  };
  fn.calls = calls;
  return fn;
}

const todd = { uid: 'u1', token: { email: 'todd@bluegrass.digital', email_verified: true } };
const other = { uid: 'u2', token: { email: 'someone@example.com', email_verified: true } };
const listOnly = { ...k.KROGER, everyone: false };

function setup(reply = () => ({ body: { access_token: 'AT', expires_in: 1800, refresh_token: 'RT1' } })) {
  const db = fakeDb();
  const fetchFn = fakeFetch(reply);
  let t = 1000000;
  // These tests pin the email-list mode (everyone off) so "only Todd" stays tested; the live setting is tested below.
  const handler = k.makeHandler({ db, fetchFn, HttpsError: FakeHttpsError, now: () => t, conf: listOnly,
    creds: () => ({ id: 'cid', secret: 'shh' }) });
  return { db, fetchFn, handler, tick: (ms) => { t += ms; } };
}

test('live setting: on for every signed-in account (Todd, 2026-11-30: "turn on for everyone")', async () => {
  assert.equal(k.KROGER.everyone, true);
  assert.equal(k.allowed(other), true);
  assert.equal(k.allowed(todd), true);
  assert.equal(k.allowed(undefined), false, 'still sign-in only');
  const handler = k.makeHandler({ db: fakeDb(), HttpsError: FakeHttpsError, creds: () => ({ id: 'cid', secret: 'shh' }),
    fetchFn: async () => ({ ok: true, status: 200, json: async () => ({ access_token: 'APP', expires_in: 1800 }) }) });
  const s = await handler({ auth: other, data: { action: 'status' } });
  assert.equal(s.enabled, true);
  assert.ok(!JSON.stringify(s).includes('shh'));
  assert.equal((await handler({ auth: other, data: { action: 'app' } })).accessToken, 'APP');
  await assert.rejects(handler({ data: { action: 'status' } }), (e) => e.code === 'unauthenticated');
});

test('email-list mode (everyone off): only Todd, verified', () => {
  assert.equal(k.allowed(todd, listOnly), true);
  assert.equal(k.allowed({ uid: 'x', token: { email: 'TODD@bluegrass.digital', email_verified: true } }, listOnly), true);
  assert.equal(k.allowed({ uid: 'x', token: { email: 'todd@bluegrass.digital', email_verified: false } }, listOnly), false);
  assert.equal(k.allowed(other, listOnly), false);
  assert.equal(k.allowed(undefined, listOnly), false);
});

test('the redirect addresses are exactly the three registered with Kroger', () => {
  assert.deepEqual([...k.KROGER.redirectUris], [
    'https://coquina.classical.coffee/kroger/callback',
    'https://recipe-14bb2.web.app/kroger/callback',
    'coquina://kroger/callback',
  ]);
});

test('status: off for others, on for Todd with the public client id and no secret', async () => {
  const { handler } = setup();
  assert.deepEqual(await handler({ auth: other, data: { action: 'status' } }), { ok: true, enabled: false });
  const s = await handler({ auth: todd, data: { action: 'status' } });
  assert.equal(s.enabled, true);
  assert.equal(s.clientId, 'cid');
  assert.equal(s.connected, false);
  assert.ok(!JSON.stringify(s).includes('shh'), 'the secret never goes to the app');
});

test('signed out, or not on the list: refused', async () => {
  const { handler } = setup();
  await assert.rejects(handler({ data: { action: 'status' } }), (e) => e.code === 'unauthenticated');
  await assert.rejects(handler({ auth: other, data: { action: 'app' } }), (e) => e.code === 'permission-denied');
});

test('app token: client credentials with Basic auth, cached until near expiry', async () => {
  const { handler, fetchFn, tick } = setup(() => ({ body: { access_token: 'APP', expires_in: 1800 } }));
  const a = await handler({ auth: todd, data: { action: 'app' } });
  assert.equal(a.accessToken, 'APP');
  assert.equal(fetchFn.calls.length, 1);
  const c = fetchFn.calls[0];
  assert.equal(c.url, 'https://api.kroger.com/v1/connect/oauth2/token');
  assert.equal(c.init.headers.Authorization, `Basic ${Buffer.from('cid:shh').toString('base64')}`);
  assert.deepEqual(c.form, { grant_type: 'client_credentials', scope: 'product.compact' });
  await handler({ auth: todd, data: { action: 'app' } });
  assert.equal(fetchFn.calls.length, 1, 'served from the cache');
  tick(1800 * 1000 - 60000);
  await handler({ auth: todd, data: { action: 'app' } });
  assert.equal(fetchFn.calls.length, 2, 'refetched inside the margin');
});

test('exchange: registered redirect only; the refresh token stays on the server', async () => {
  const { handler, db, fetchFn } = setup();
  await assert.rejects(handler({ auth: todd, data: { action: 'exchange', code: 'C', redirectUri: 'https://evil.example/cb' } }),
    (e) => e.code === 'invalid-argument');
  const r = await handler({ auth: todd, data: { action: 'exchange', code: 'C', redirectUri: 'coquina://kroger/callback' } });
  assert.equal(r.ok, true);
  assert.equal(r.accessToken, 'AT');
  assert.equal(r.refreshToken, undefined, 'never handed to the app');
  assert.deepEqual(fetchFn.calls[0].form, { grant_type: 'authorization_code', code: 'C', redirect_uri: 'coquina://kroger/callback' });
  assert.equal(db.docs.get('krogerTokens/u1').refreshToken, 'RT1');
  const s = await handler({ auth: todd, data: { action: 'status' } });
  assert.equal(s.connected, true);
});

test('customer: refreshes from the stored token, keeps a rotated one, forgets a dead one', async () => {
  let n = 0;
  const { handler, db } = setup((form) => {
    if (form.grant_type === 'authorization_code') return { body: { access_token: 'AT', expires_in: 1800, refresh_token: 'RT1' } };
    n += 1;
    if (n === 1) return { body: { access_token: 'AT2', expires_in: 1800, refresh_token: 'RT2' } };
    return { status: 400, body: { error: 'invalid_grant' } };
  });
  assert.equal((await handler({ auth: todd, data: { action: 'customer' } })).needsSignIn, true, 'not connected yet');
  await handler({ auth: todd, data: { action: 'exchange', code: 'C', redirectUri: 'coquina://kroger/callback' } });
  const a = await handler({ auth: todd, data: { action: 'customer' } });
  assert.equal(a.accessToken, 'AT2');
  assert.equal(db.docs.get('krogerTokens/u1').refreshToken, 'RT2');
  const b = await handler({ auth: todd, data: { action: 'customer' } });
  assert.deepEqual([b.ok, b.needsSignIn], [false, true]);
  assert.equal(db.docs.get('krogerTokens/u1').refreshToken, null);
});

test('Kroger down: a plain message, not a crash, and nothing about the secret', async () => {
  const db = fakeDb();
  const handler = k.makeHandler({ db, HttpsError: FakeHttpsError, creds: () => ({ id: 'cid', secret: 'shh' }),
    fetchFn: async () => { throw new Error('ECONNRESET'); } });
  const r = await handler({ auth: todd, data: { action: 'app' } });
  assert.equal(r.ok, false);
  assert.match(r.message, /Couldn't reach Kroger/);
});

test('no secret set yet: status says off, token calls refuse', async () => {
  const handler = k.makeHandler({ db: fakeDb(), HttpsError: FakeHttpsError, creds: () => null, fetchFn: async () => { throw new Error('no'); } });
  assert.equal((await handler({ auth: todd, data: { action: 'status' } })).enabled, false);
  await assert.rejects(handler({ auth: todd, data: { action: 'app' } }), (e) => e.code === 'failed-precondition');
});

test('setStore keeps a tidy store; nonsense ids are refused; disconnect forgets the token', async () => {
  const { handler, db } = setup();
  await assert.rejects(handler({ auth: todd, data: { action: 'setStore', locationId: '../x' } }), (e) => e.code === 'invalid-argument');
  const r = await handler({ auth: todd, data: { action: 'setStore', locationId: '01400943', name: ' Kroger Main ', address: '1 Main St' } });
  assert.deepEqual(r.store, { locationId: '01400943', name: 'Kroger Main', address: '1 Main St' });
  await handler({ auth: todd, data: { action: 'exchange', code: 'C', redirectUri: 'coquina://kroger/callback' } });
  await handler({ auth: todd, data: { action: 'disconnect' } });
  const d = db.docs.get('krogerTokens/u1');
  assert.equal(d.refreshToken, null);
  assert.equal(d.store.locationId, '01400943', 'the store choice survives a disconnect');
  assert.equal((await handler({ auth: todd, data: { action: 'status' } })).store.locationId, '01400943');
});
