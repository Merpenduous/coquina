'use strict';

const fs = require('node:fs');
const path = require('node:path');

const PROJECT_ID = 'demo-coquina';
const RULES = fs.readFileSync(path.join(__dirname, '..', 'firestore.rules'), 'utf8');

/** Set by `firebase emulators:exec`. When missing, emulator tests skip instead of failing. */
function firestoreEmulator() {
  return process.env.FIRESTORE_EMULATOR_HOST || null;
}

/** Host:port of the Storage emulator, set by `firebase emulators:exec` when storage runs; null otherwise (tests skip). */
function storageEmulator() {
  return process.env.FIREBASE_STORAGE_EMULATOR_HOST || null;
}

function functionsEmulatorBase() {
  // emulators:exec sets FIREBASE_EMULATOR_HUB but not a functions host; firebase.json pins 5001.
  const host = process.env.FUNCTIONS_EMULATOR_HOST || '127.0.0.1:5001';
  return `http://${host}/${PROJECT_ID}/us-central1`;
}

function b64url(obj) {
  return Buffer.from(JSON.stringify(obj)).toString('base64url');
}

/** Unsigned id token; the functions emulator decodes it without verifying (skipTokenVerification). */
function fakeIdToken({ uid, email, emailVerified = true, name }) {
  const now = Math.floor(Date.now() / 1000);
  const payload = {
    iss: `https://securetoken.google.com/${PROJECT_ID}`, aud: PROJECT_ID, sub: uid, user_id: uid,
    iat: now, exp: now + 3600, auth_time: now, firebase: { sign_in_provider: 'google.com' },
  };
  if (email) { payload.email = email; payload.email_verified = emailVerified; }
  if (name) payload.name = name;
  return `${b64url({ alg: 'none', typ: 'JWT' })}.${b64url(payload)}.`;
}

/** Calls a callable over the wire protocol, like the Android SDK does. Returns {status, body}.
 *  [user] = {uid, email?, emailVerified?} (unsigned token) or {idToken} from the Auth emulator. */
async function callCallable(name, data, user) {
  const headers = { 'Content-Type': 'application/json' };
  if (user) headers.Authorization = `Bearer ${user.idToken || fakeIdToken(user)}`;
  const res = await fetch(`${functionsEmulatorBase()}/${name}`, {
    method: 'POST', headers, body: JSON.stringify({ data: data ?? null }),
  });
  return { status: res.status, body: await res.json() };
}

async function functionsReachable() {
  try {
    const r = await callCallable('getQuota', null, null);
    return r.status > 0;
  } catch {
    return false;
  }
}

/** Auth emulator host, set by `firebase emulators:exec` when auth runs; null otherwise (tests skip). */
function authEmulator() {
  return process.env.FIREBASE_AUTH_EMULATOR_HOST || null;
}

/** Creates an email/password user in the Auth emulator. Returns {uid, idToken, email}. */
async function createAuthUser(email) {
  const res = await fetch(`http://${authEmulator()}/identitytoolkit.googleapis.com/v1/accounts:signUp?key=fake-api-key`, {
    method: 'POST', headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ email, password: 'emulator-only-pw', returnSecureToken: true }),
  });
  const body = await res.json();
  if (!res.ok) throw new Error(`signUp failed: ${JSON.stringify(body.error)}`);
  return { uid: body.localId, idToken: body.idToken, email };
}

/** True while the Auth emulator still has [uid] (admin lookup, emulator "owner" credential). */
async function authUserExists(uid) {
  const res = await fetch(`http://${authEmulator()}/identitytoolkit.googleapis.com/v1/projects/${PROJECT_ID}/accounts:lookup`, {
    method: 'POST', headers: { 'Content-Type': 'application/json', Authorization: 'Bearer owner' },
    body: JSON.stringify({ localId: [uid] }),
  });
  const body = await res.json();
  return Array.isArray(body.users) && body.users.length > 0;
}

module.exports = {
  PROJECT_ID, RULES, firestoreEmulator, storageEmulator, callCallable, functionsReachable, authEmulator, createAuthUser, authUserExists,
};
