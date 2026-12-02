// App Check on the callables (2026-12-02, "prepare for 500,000 users"): MONITOR first, enforce later.
//
// Every callable in this codebase is made with the onCall exported here (a test fails if a file takes onCall straight
// from firebase-functions). Before the handler runs, the request's App Check status is read:
//
//   valid    the request carried an App Check token that verified (request.app is set)
//   missing  no X-Firebase-AppCheck header at all (an app build without App Check, the website without a site key,
//            a script calling the endpoint by hand)
//   invalid  a header that did not verify (expired, wrong project, forged). firebase-functions has already let it
//            through because the SDK-level enforceAppCheck flag stays false (config.js AI_ENFORCE_APP_CHECK)
//
// missing and invalid are logged as ONE structured line with the stable marker `coquina.appcheck` (a log-based metric
// counts them: docs/SCALE.md). Valid requests are not logged (cost: Cloud Logging bills ingestion; the denominator is
// the function's own execution count). Whether the request is then refused is decided by APP_CHECK in config.js:
//
//   mode 'monitor'   (now) log only, never refuse
//   mode 'enforce'   refuse missing / invalid on every callable with 'unauthenticated'
//   enforce: [...]   names of callables refused while mode is still 'monitor' (turn enforcement on one at a time)
//
// The emulator never refuses (it has no App Check), whatever the switch says.
'use strict';

const https = require('firebase-functions/v2/https');
const logger = require('firebase-functions/logger');
const { APP_CHECK } = require('../config');

const MARKER = 'coquina.appcheck';

/** The App Check status of a callable request: 'valid' | 'missing' | 'invalid'. */
function appCheckStatus(request) {
  if (request && request.app) return 'valid';
  const raw = request && request.rawRequest;
  const header = raw && typeof raw.header === 'function' ? raw.header('X-Firebase-AppCheck')
    : raw && raw.headers ? raw.headers['x-firebase-appcheck'] : undefined;
  return header ? 'invalid' : 'missing';
}

/** Should callable [name] refuse a request without a valid token under [cfg] (config.js APP_CHECK)? */
function shouldEnforce(name, cfg) {
  if (!cfg) return false;
  if (cfg.mode === 'enforce') return true;
  return Array.isArray(cfg.enforce) && cfg.enforce.includes(name);
}

/** 'web' when the browser sent an Origin (the website), 'app' otherwise. A label for the metric, not a security check. */
function clientOf(request) {
  const raw = request && request.rawRequest;
  const origin = raw && typeof raw.header === 'function' ? raw.header('Origin')
    : raw && raw.headers ? raw.headers.origin : undefined;
  return origin ? 'web' : 'app';
}

/** The callable's name: its export name, which Cloud Functions (and the emulator) put in FUNCTION_TARGET. */
function callableName(env = process.env) {
  return env.FUNCTION_TARGET || env.K_SERVICE || 'unknown';
}

/**
 * Checks one request. Logs a missing / invalid token under the marker; throws 'unauthenticated' only when [name] is
 * enforced and this is not the emulator. Returns the status.
 */
function gate(request, name, { cfg, inEmulator = false, log = logger } = {}) {
  const status = appCheckStatus(request);
  if (status === 'valid') return status;
  const enforce = shouldEnforce(name, cfg) && !inEmulator;
  log.warn(MARKER, { appcheck: status, fn: name, client: clientOf(request), action: enforce ? 'rejected' : 'allowed' });
  if (enforce) throw new https.HttpsError('unauthenticated', 'This app could not be verified. Update Coquina and try again.');
  return status;
}

/** onCall with the App Check gate in front of [handler]. Same signature as firebase-functions' onCall. */
function onCall(opts, handler) {
  if (typeof opts === 'function') return onCall({}, opts);
  const inEmulator = process.env.FUNCTIONS_EMULATOR === 'true';
  return https.onCall(opts, (request, response) => {
    gate(request, callableName(), { cfg: APP_CHECK, inEmulator });
    return handler(request, response);
  });
}

module.exports = { MARKER, appCheckStatus, shouldEnforce, clientOf, callableName, gate, onCall };
