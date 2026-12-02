// Todd's change (1.0.22): "Adapt to my preferences" after the model answered (index.js aiRequest).
//
// The adapt answer starts with a verdict (lib/aiKinds.js):
//   adaptable  rewritten; the person paid one action when asking (as in 1.0.21)
//   partly     rewritten, but some preferences could not be met: the action is given back at once and the answer
//              carries a `saveToken`; the person pays one action only when they tap Save (aiRequest kind
//              'adaptsave' with {"token"}, no model call, idempotent per token)
//   not        nothing rewritten: a refusal ({ok:false, reason:'notAdaptable', why}), the action given back
// An answer without a verdict (the stand-in, or a test) is passed on as before.
'use strict';

const { ADAPT_VERDICTS } = require('./aiGuards');

const NOT_ADAPTABLE_MESSAGE = "This recipe can't be adapted for that.";
const CONSENT_MESSAGE = 'Read and accept the note about adapted recipes first (update Coquina if you do not see it). '
  + 'No use was counted.';
const EXPIRED_MESSAGE = "This adapted recipe can't be saved any more. Adapt it again. No use was counted.";
const BUSY_MESSAGE = 'Still saving the last one. Try again in a moment.';

/** One line, at most 300 characters. */
function oneLine(s) {
  const t = String(s || '').replace(/\s+/g, ' ').trim();
  return t.length > 300 ? `${t.slice(0, 297).trim()}...` : t;
}

/** {verdict, reason, unmet} of an adapt answer's JSON text, or null when it has no verdict (stub, older shape). */
function verdictOf(text) {
  let o;
  try { o = JSON.parse(text); } catch (e) { return null; }
  if (!o || typeof o !== 'object' || o.stub === true || !ADAPT_VERDICTS.includes(o.verdict)) return null;
  const unmet = Array.isArray(o.unmetPreferences)
    ? o.unmetPreferences.filter((s) => typeof s === 'string' && s.trim()).map(oneLine) : [];
  return { verdict: o.verdict, reason: oneLine(o.reason), unmet };
}

/**
 * AI economics review (2026-12-02): one word for the cost ledger's verdict count (lib/costLog.js): 'adaptable',
 * 'partly', 'not', or 'none' (no verdict: the stand-in, or an answer the checks will refuse).
 */
function verdictLabel(text) {
  const v = verdictOf(text);
  return v ? v.verdict : 'none';
}

function notAdaptableMessage(reason) {
  return [NOT_ADAPTABLE_MESSAGE, reason, 'No use was counted.'].filter(Boolean).join(' ');
}

/** The saveToken of an 'adaptsave' payload, or ''. */
function saveTokenOf(payload) {
  try {
    const p = JSON.parse(payload || '{}');
    return p && typeof p.token === 'string' && /^[A-Za-z0-9-]{16,64}$/.test(p.token) ? p.token : '';
  } catch (e) {
    return '';
  }
}

/**
 * EMULATOR TESTS ONLY (model.js calls this only when FUNCTIONS_EMULATOR is "true", where the real model is never
 * called): a preference "emulator:not" / "emulator:partly" / "emulator:adaptable" makes the stand-in answer with that
 * verdict, so the emulator suite can drive index.js's verdict handling. Null otherwise (the normal stub).
 */
function emulatorAnswer(payload) {
  let p;
  try { p = JSON.parse(payload || '{}'); } catch (e) { return null; }
  const prefs = p && Array.isArray(p.preferences) ? p.preferences : [];
  const v = ['not', 'partly', 'adaptable'].find((x) => prefs.includes(`emulator:${x}`));
  if (!v) return null;
  const rewrite = v === 'not'
    ? { title: '', ingredients: [], steps: [], changes: [] }
    : { title: String(p.title || 'Recipe'), ingredients: ['1 cup oat milk'], steps: ['Stir.'], changes: ['Swapped the milk.'] };
  return JSON.stringify({
    kind: 'adapt',
    verdict: v,
    reason: v === 'adaptable' ? '' : 'Cheesecake depends on cream cheese; without dairy it would be a different recipe.',
    unmetPreferences: v === 'partly' ? ['No nuts'] : [],
    ...rewrite,
  });
}

module.exports = {
  verdictOf, verdictLabel, notAdaptableMessage, saveTokenOf, emulatorAnswer, oneLine,
  NOT_ADAPTABLE_MESSAGE, CONSENT_MESSAGE, EXPIRED_MESSAGE, BUSY_MESSAGE,
};
