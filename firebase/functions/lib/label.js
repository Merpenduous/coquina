// Todd 2026-12-01 ("add that in place of the OCR we had"): kind 'label', the barcode scanner's AI read of a photo of a
// package label. It answers the pantry item's name (brand + product, Todd: "let it include the brand, but not slogan").
// Pure helpers (no Firebase) for index.js, model.js and the tests.
//
//   request   aiRequest({kind: 'label', payload: JSON {"images": [{"mediaType": "image/jpeg", "data": <base64>}]},
//             requestId}) : exactly ONE photo, payload at most AI_LIMITS.labelMaxPayloadChars characters.
//   answer    {ok: true, text: "Hunt's Diced Tomatoes", remaining, balance, labelReadsLeftInBlock}: `text` is the plain
//             name on one line (what the app's LabelRead.name reads), "" when the photo shows no readable product.
//
// Charging (Todd: "anything I have to pay for becomes an advanced feature", then "do something like 50 scans per
// action", then "Sonnet, 10 reads per action", 2026-12-01): only pack buyers (actions doc bought > 0) and the family allowlist. A pack buyer pays 1 action on the read
// that starts each block of AI_LIMITS.labelReadsPerAction (read #1, #11, #21, ...) and 0 on the others; the lifetime
// count is `labelReads` on users/{uid}/entitlements/actions (server-written only, like the rest of that doc).
// Everyone: at most AI_LIMITS.labelPerDay reads a UTC day (usage/label_<uid>_<YYYY-MM-DD> {count}).
'use strict';

const { AI_LIMITS } = require('../config');

const MAX_NAME = 50; // Todd 2026-12-01: "50 characters" (was 40)
const DAILY_MESSAGE = "That's a lot of labels today. Type or say the name, or try again tomorrow.";

/** usage/label_<uid>_<YYYY-MM-DD>: this account's label reads on one UTC day. */
const dayUsageId = (uid, day) => `label_${uid}_${day}`;

/** Why a label payload can't be used (not JSON, not exactly one usable photo), or null. */
function labelPayloadProblem(payload) {
  let p;
  try { p = JSON.parse(payload || '{}'); } catch (e) { return 'label payload was not JSON'; }
  const images = p && Array.isArray(p.images) ? p.images : [];
  if (images.length > AI_LIMITS.labelMaxImages) return 'too many photos';
  if (images.length === 0) return 'no photo';
  if (images.some((im) => !im || typeof im.data !== 'string' || im.data.length < 100)) return 'a photo was empty';
  return null;
}

/** Actions the read after [readsSoFar] lifetime reads costs: 1 when it starts a block of labelReadsPerAction, else 0. */
function readCost(readsSoFar) {
  const n = Math.max(0, Math.floor(Number(readsSoFar) || 0));
  return n % AI_LIMITS.labelReadsPerAction === 0 ? 1 : 0;
}

/** Reads still paid for in the current block after [reads] lifetime reads (0 = the next read costs an action). */
function readsLeftInBlock(reads) {
  const n = Math.max(0, Math.floor(Number(reads) || 0));
  const r = n % AI_LIMITS.labelReadsPerAction;
  return r === 0 ? 0 : AI_LIMITS.labelReadsPerAction - r;
}

/**
 * The name the app gets: trimmed, one line, outer quotes and a trailing period gone, at most MAX_NAME (50) characters
 * (cut at a word). "" for anything that is not a name: digits only (a barcode or a weight) or fewer than 2 letters.
 */
function cleanName(raw) {
  let s = typeof raw === 'string' ? raw : '';
  s = s.replace(/\s+/g, ' ').trim();
  s = s.replace(/^["'“”‘’`]+|["'“”‘’`]+$/g, '').trim();
  s = s.replace(/\.+$/, '').trim();
  if (s.length > MAX_NAME) {
    const cut = s.slice(0, MAX_NAME + 1);
    const space = cut.lastIndexOf(' ');
    s = (space >= 10 ? cut.slice(0, space) : s.slice(0, MAX_NAME)).replace(/[\s,;:&-]+$/, '').trim();
  }
  if (/^[\d\s.,/%-]*$/.test(s)) return '';
  if ((s.match(/\p{L}/gu) || []).length < 2) return '';
  return s;
}

/**
 * Emulator only (model.js checks FUNCTIONS_EMULATOR): a payload with "emulator": "fail" makes the stand-in fail like a
 * refused answer; "emulator": "<name>" answers that name (cleaned). Anything else = null (the plain stub).
 */
function emulatorAnswer(payload) {
  let p;
  try { p = JSON.parse(payload || '{}'); } catch (e) { return null; }
  const t = p && typeof p.emulator === 'string' ? p.emulator : '';
  if (!t) return null;
  if (t === 'fail') return 'fail';
  return JSON.stringify({ kind: 'label', name: cleanName(t) });
}

/** The `text` aiRequest answers: the plain name from the model's JSON answer ({kind, name}, or the stub's), else "". */
function answerText(json) {
  try {
    const p = JSON.parse(json);
    return p && !p.stub ? cleanName(p.name) : '';
  } catch (e) {
    return '';
  }
}

/** True for a never-paid ledger: the label read is an advanced feature (needs a bought pack or the family allowlist). */
function neverPaid(actionsData) {
  return !((Number(actionsData && actionsData.bought) || 0) > 0);
}

module.exports = { MAX_NAME, DAILY_MESSAGE, dayUsageId, labelPayloadProblem, readCost, readsLeftInBlock, cleanName, neverPaid, emulatorAnswer, answerText };
