// The minimum-version gate's server side (2026-12-02, Todd: "only the real app can call the AI"; docs/APP_CHECK.md).
//
// 1. Which build called: the app and the website add `_client: {build, platform}` to every callable request's data
//    (coquina-app core misc/appUpdate.ts withClient; web/src/firebase.js). takeClient() reads it and takes it OFF the
//    data before the function runs, so no function ever sees it. Requests from builds before this (store build 1012
//    without the update, scripts) have none: build and platform are then null ("unknown" in the log).
// 2. config/app (Firestore; the app and the website read it directly, firestore.rules lets anyone get it; Todd edits it
//    in the Firebase console, no deploy):
//      minBuild {android, ios}, recommendBuild {android, ios}, minWeb, recommendWeb (website build stamps), message.
//    The server reads it only when it needs to refuse (VERSION_GATE in config.js on, or an App Check refusal), at most
//    once every TTL_MS per instance.
// 3. With VERSION_GATE.refuseBelowMin (config.js; off), a request from a build below minBuild / minWeb is refused with
//    failed-precondition, details {reason: 'updateRequired'}: the app and the website turn that into their update
//    screen. A request with no build (unknown) is never refused by this; App Check is what stops those.
'use strict';

const PATH = 'config/app';
const TTL_MS = 5 * 60 * 1000;
const REASON = 'updateRequired';
const MESSAGE = 'This version of Coquina is too old to keep using. Update Coquina to carry on.';
const PLATFORMS = Object.freeze(['android', 'ios', 'web']);

/** A whole, positive build number (an app build like 1012, a website stamp like 202612021530), or null. */
function buildOf(v) {
  return typeof v === 'number' && Number.isSafeInteger(v) && v > 0 ? v : null;
}

/** Pure: {build, platform} from a request's data (each null when absent or malformed). */
function clientFrom(data) {
  const c = data && typeof data === 'object' && !Array.isArray(data) ? data._client : null;
  if (!c || typeof c !== 'object' || Array.isArray(c)) return { build: null, platform: null };
  return { build: buildOf(c.build), platform: PLATFORMS.includes(c.platform) ? c.platform : null };
}

/**
 * Reads the build from [request].data and removes `_client` from it (in place: the function gets the data exactly as
 * before this existed). `{_client}` alone (a callable sent no data) becomes {}; every callable reads `request.data || {}`.
 */
function takeClient(request) {
  const data = request && request.data;
  const client = clientFrom(data);
  if (data && typeof data === 'object' && !Array.isArray(data) && Object.prototype.hasOwnProperty.call(data, '_client')) {
    const { _client, ...rest } = data; // eslint-disable-line no-unused-vars
    request.data = rest;
  }
  return client;
}

/** Pure: the minimums a config/app doc's data gives (the rest of the doc is for the app and the website). */
function settingsFrom(data) {
  const d = data && typeof data === 'object' && !Array.isArray(data) ? data : {};
  const per = d.minBuild && typeof d.minBuild === 'object' && !Array.isArray(d.minBuild) ? d.minBuild : {};
  return { min: { android: buildOf(per.android), ios: buildOf(per.ios), web: buildOf(d.minWeb) } };
}

/** Pure: is [client] below the minimum for its platform? Unknown build or platform: false. */
function isBelowMin(client, settings) {
  if (!client || client.build === null || client.platform === null || !settings) return false;
  const min = settings.min[client.platform];
  return min !== null && min !== undefined && client.build < min;
}

let cache = null; // { at, settings }

/** config/app's minimums (cached TTL_MS). Never throws: a failed read refuses nothing. */
async function versionSettings(db, now = Date.now()) {
  if (cache && now - cache.at < TTL_MS) return cache.settings;
  let settings;
  try {
    const snap = await db.doc(PATH).get();
    settings = settingsFrom(snap.exists ? snap.data() : null);
  } catch (e) {
    console.warn('config/app read failed; refusing nothing by version', (e && e.code) || 'error');
    settings = settingsFrom(null);
  }
  cache = { at: now, settings };
  return settings;
}

/** The error a too-old build gets. */
function updateRequiredError(HttpsError) {
  return new HttpsError('failed-precondition', MESSAGE, { reason: REASON });
}

/** Tests only. */
function resetCache() {
  cache = null;
}

module.exports = { PATH, TTL_MS, REASON, MESSAGE, PLATFORMS, buildOf, clientFrom, takeClient, settingsFrom, isBelowMin,
  versionSettings, updateRequiredError, resetCache };
