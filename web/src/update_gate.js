// The minimum-version gate on the website (2026-12-02; the app's core misc/appUpdate.ts, server doc config/app).
// The site's build stamp (yyyymmddHHMM, UTC, put in by build.mjs; the Account page shows it) against config/app:
//   minWeb        below it, a screen that stays until the page is reloaded (the reload brings the new site)
//   recommendWeb  below it, "A new version of Coquina is ready" with Reload or Not now
//   message       optional words shown above the usual ones (the same field the app shows)
// Looked at on load and when the tab comes back into view (at most hourly, every time while blocked). A doc that
// cannot be read asks nothing (fail open). Callables also carry the stamp (`_client`, firebase.js), and the server's
// "update required" answer brings up the same screen.
//
// Same rules and words as the app's core AppUpdate / AppUpdateWords (test/update_gate.test.js compares them once the
// core at coquina-core.ref has them); the website says Reload where the phone says Update.

export const DOC_PATH = 'config/app';
export const CHECK_EVERY_MS = 60 * 60 * 1000;
const MESSAGE_MAX = 300;
const REFUSED_CODE = 'failed-precondition';
const REFUSED_REASON = 'updateRequired';

export const WORDS = Object.freeze({
  readyTitle: 'A new version of Coquina is ready',
  requiredTitle: 'Time to update Coquina',
  webReadyBody: 'Reload the page to get the newest features and fixes.',
  webRequiredBody: 'This version of the Coquina website is too old to keep using. Reload the page to carry on. Everything you have saved is kept.',
  reload: 'Reload',
  later: 'Not now',
});

function buildOf(v) {
  return typeof v === 'number' && Number.isSafeInteger(v) && v > 0 ? v : null;
}

/** The website's part of a config/app doc: {minWeb, recommendWeb, message}. Anything missing or bad asks nothing. */
export function parseConfig(data) {
  const d = data && typeof data === 'object' && !Array.isArray(data) ? data : {};
  const raw = typeof d.message === 'string' ? d.message.trim() : '';
  return { minWeb: buildOf(d.minWeb), recommendWeb: buildOf(d.recommendWeb), message: raw === '' ? null : raw.slice(0, MESSAGE_MAX) };
}

/** 'none' | 'recommended' | 'required' for this site's [build] (null = unknown: never asked). */
export function needFor(cfg, build) {
  if (!cfg || build === null || build === undefined) return 'none';
  if (cfg.minWeb !== null && build < cfg.minWeb) return 'required';
  if (cfg.recommendWeb !== null && build < cfg.recommendWeb) return 'recommended';
  return 'none';
}

/** [data] for a callable with the site's build added (plain objects and no data only; see the app's withClient). */
export function withClient(data, build) {
  if (!buildOf(build)) return data;
  const _client = { build, platform: 'web' };
  if (data === null || data === undefined) return { _client };
  if (typeof data !== 'object' || Array.isArray(data)) return data;
  return { ...data, _client };
}

/** Is [e] (a callable's error) the server's "this build is too old"? The web SDK's codes start with "functions/". */
export function isUpdateRequired(e) {
  if (!e || typeof e !== 'object') return false;
  const code = typeof e.code === 'string' ? e.code.replace(/^functions\//, '') : '';
  return code === REFUSED_CODE && !!e.details && typeof e.details === 'object' && e.details.reason === REFUSED_REASON;
}

/**
 * Runs the gate. [read]: async () => config/app data (or null; may throw). [show]: (need, cfg) => void, called with
 * 'recommended' / 'required' (and 'none' once a block is lifted). [now], [onVisible]: for tests.
 * Returns {check, refused}: check() looks now; refused() is the server's "update required" from a callable.
 */
export function startUpdateGate({ build, read, show, now = () => Date.now(), onVisible = defaultOnVisible }) {
  let last = 0;
  let cfg = null;
  let shown = 'none';
  let laterSaid = false;
  let refusedByServer = false;
  const apply = () => {
    let need = refusedByServer ? 'required' : needFor(cfg, build);
    if (need === 'recommended' && laterSaid) need = 'none';
    if (need === shown) return;
    shown = need;
    show(need, cfg, () => { laterSaid = true; shown = 'none'; });
  };
  const check = async () => {
    last = now();
    let data;
    try {
      data = await read();
    } catch {
      return; // offline, rules, anything: ask nothing new
    }
    cfg = parseConfig(data);
    if (needFor(cfg, build) !== 'required') refusedByServer = false; // Todd lowered it again
    apply();
  };
  if (buildOf(build)) {
    void check();
    onVisible(() => {
      if (shown === 'required' || now() - last >= CHECK_EVERY_MS) void check();
    });
  }
  return {
    check,
    refused() {
      refusedByServer = true;
      apply();
    },
  };
}

function defaultOnVisible(fn) {
  if (typeof document === 'undefined') return;
  document.addEventListener('visibilitychange', () => { if (document.visibilityState === 'visible') fn(); });
}
