// Todd 2026-12-01 ("do your recommendations"): advanced-feature settings that change WITHOUT a deploy, read by the
// server only. Firestore doc config/ai (no rule matches it, so no client can read or write it; Todd edits it in the
// Firebase console):
//
//   off     true  = every aiRequest answers "paused" before anything is counted or sent (the kill switch)
//   models  {kind: model id}  = use this model for that kind instead of config.js AI_MODELS. Only ids with a
//           MODEL_PRICES row count (so the spend ceiling can price them); anything else is ignored.
//   cache   {off: true} = no answer or barcode cache at all; {kinds: {simplify: false}} = not for that kind;
//           {products: false} = no barcode cache (Todd 2026-12-02, "build caches"; lib/answerCache.js). Only `false`
//           (or off: true) changes anything: a kind config.js CACHE.kinds leaves out is never cached.
//
// No doc, a bad doc or a failed read = the defaults in config.js: AI stays on. Read at most once a minute per
// instance, so a change takes effect within about a minute.
'use strict';

const { MODEL_PRICES, AI_KINDS, AI_MODELS, ANTHROPIC } = require('../config');

const PATH = 'config/ai';
const TTL_MS = 60 * 1000;
const PAUSED_MESSAGE = 'Advanced features are paused for a little while. Nothing was used. Try again later.';

/** Pure: the settings a config/ai doc's data gives. Exported for tests. */
function settingsFrom(data) {
  const d = data && typeof data === 'object' ? data : {};
  const models = {};
  if (d.models && typeof d.models === 'object' && !Array.isArray(d.models)) {
    for (const [kind, id] of Object.entries(d.models)) {
      if (AI_KINDS.includes(kind) && typeof id === 'string' && Object.prototype.hasOwnProperty.call(MODEL_PRICES, id)) {
        models[kind] = id;
      }
    }
  }
  return { off: d.off === true, models, cache: cacheSettingsFrom(d.cache) };
}

/** Pure: the cache switches in config/ai's `cache` map: {off, kinds: {kind: false}, products}. */
function cacheSettingsFrom(raw) {
  const c = raw && typeof raw === 'object' && !Array.isArray(raw) ? raw : {};
  const kinds = {};
  if (c.kinds && typeof c.kinds === 'object' && !Array.isArray(c.kinds)) {
    for (const [kind, on] of Object.entries(c.kinds)) if (AI_KINDS.includes(kind) && on === false) kinds[kind] = false;
  }
  return { off: c.off === true, kinds, products: c.products !== false };
}

let cache = null; // { at, settings }

/** The current settings (cached for TTL_MS). Never throws. */
async function aiSettings(db, now = Date.now()) {
  if (cache && now - cache.at < TTL_MS) return cache.settings;
  let settings;
  try {
    const snap = await db.doc(PATH).get();
    settings = settingsFrom(snap.exists ? snap.data() : null);
  } catch (e) {
    console.warn('config/ai read failed; using defaults', (e && e.code) || 'error');
    settings = settingsFrom(null);
  }
  cache = { at: now, settings };
  return settings;
}

/**
 * The model a kind ACTUALLY runs on: config/ai's override ([settings] from aiSettings), else config.js AI_MODELS, else
 * ANTHROPIC.model (Sonnet 5.5 since the AI economics review, 2026-12-02). Pure. What a kind costs in actions follows
 * from it (lib/ledger.js actionCost), so flipping config/ai changes the model and the price together, with no deploy.
 */
function modelFor(kind, settings = null) {
  const override = settings && settings.models ? settings.models[kind] : null;
  return override || AI_MODELS[kind] || ANTHROPIC.model;
}

/** Tests only. */
function resetCache() {
  cache = null;
}

module.exports = { PATH, TTL_MS, PAUSED_MESSAGE, settingsFrom, cacheSettingsFrom, aiSettings, resetCache, modelFor };
