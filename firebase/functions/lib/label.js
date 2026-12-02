// Todd 2026-12-01 ("add that in place of the OCR we had"): kind 'label', the barcode scanner's AI read of a photo of a
// package label. It answers the maker's brand and the product apart (Todd: "could the scanner figure out Lawry's as the
// brand, and Seasoned Salt as the thing?" - "product as the item name, brand in the note").
// Pure helpers (no Firebase) for index.js, model.js and the tests.
//
//   request   aiRequest({kind: 'label', payload: JSON {"images": [{"mediaType": "image/jpeg", "data": <base64>}]},
//             requestId}) : exactly ONE photo, payload at most AI_LIMITS.labelMaxPayloadChars characters.
//   answer    {ok: true, text: "Seasoned Salt", brand: "Lawry's", remaining, balance, labelReadsLeftInBlock}: `text` is
//             the product on one line (what the app's LabelRead.name reads), "" when the photo shows no readable
//             product; `brand` is the maker as printed (at most 30 characters), "" when none or when text is ""; `category` is
//             the pantry shelf (HERBS, SPICES, BASICS, BAKING, PANTRY, FRIDGE, FREEZER, PRODUCE or OTHER), "" if unsure.
//
// Charging (Todd: "anything I have to pay for becomes an advanced feature", then "do something like 50 scans per
// action"; "stay on haiku", 2026-12-02): only pack buyers (actions doc bought > 0) and the family allowlist. A pack
// buyer pays 1 action on the read that starts each block of AI_LIMITS.labelReadsPerAction (read #1, #51, #101, ...)
// and 0 on the others; the lifetime
// count is `labelReads` on users/{uid}/entitlements/actions (server-written only, like the rest of that doc).
// Everyone: at most AI_LIMITS.labelPerDay reads a UTC day (usage/label_<uid>_<YYYY-MM-DD> {count}).
'use strict';

const { AI_LIMITS } = require('../config');

const MAX_NAME = 50; // Todd 2026-12-01: "50 characters" (was 40): the product
/** The app's PantryCategory values (coquina-app packages/core/src/model/models.ts); anything else becomes "". */
const CATEGORIES = Object.freeze(['HERBS', 'SPICES', 'BASICS', 'BAKING', 'PANTRY', 'FRIDGE', 'FREEZER', 'PRODUCE', 'OTHER']);
const MAX_BRAND = 30; // the brand as printed ("Lawry's", "Simple Truth")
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
function cleanName(raw, max = MAX_NAME) {
  let s = typeof raw === 'string' ? raw : '';
  s = s.replace(/\s+/g, ' ').trim();
  s = s.replace(/^["'“”‘’`]+|["'“”‘’`]+$/g, '').trim();
  s = s.replace(/\.+$/, '').trim();
  if (s.length > max) {
    const cut = s.slice(0, max + 1);
    const space = cut.lastIndexOf(' ');
    s = (space >= 10 ? cut.slice(0, space) : s.slice(0, max)).replace(/[\s,;:&-]+$/, '').trim();
  }
  if (/^[\d\s.,/%-]*$/.test(s)) return '';
  if ((s.match(/\p{L}/gu) || []).length < 2) return '';
  return s;
}

/** The brand as printed: same cleaning as the name, at most MAX_BRAND (30) characters, "" when not usable. */
function cleanBrand(raw) {
  return cleanName(raw, MAX_BRAND);
}

/** One of CATEGORIES (case and spaces forgiven), else "". */
function cleanCategory(raw) {
  const s = typeof raw === 'string' ? raw.trim().toUpperCase() : '';
  return CATEGORIES.includes(s) ? s : '';
}

/**
 * Todd 2026-12-01 ("product as the item name, brand in the note"; "put in Fridge but should be a spice"):
 * {brand, product, category} cleaned; no product = no brand and no category.
 */
function cleanLabel(brand, product, category) {
  const p = cleanName(product);
  return p ? { brand: cleanBrand(brand), product: p, category: cleanCategory(category) }
    : { brand: '', product: '', category: '' };
}

/**
 * Emulator only (model.js checks FUNCTIONS_EMULATOR): a payload with "emulator": "fail" makes the stand-in fail like a
 * refused answer; "emulator": "<name>" answers that name as the product (cleaned), with "emulatorBrand" and "emulatorCategory" as
 * its brand and category. Anything else = null (the plain stub).
 */
function emulatorAnswer(payload) {
  let p;
  try { p = JSON.parse(payload || '{}'); } catch (e) { return null; }
  const t = p && typeof p.emulator === 'string' ? p.emulator : '';
  if (!t) return null;
  if (t === 'fail') return 'fail';
  return JSON.stringify({ kind: 'label', ...cleanLabel(p.emulatorBrand, t, p.emulatorCategory) });
}

/**
 * What aiRequest answers for a label read: {text, brand, category}. `text` = the product, one plain line (backward compatible:
 * the app's LabelRead.name), `brand` = the maker as printed, "" if none; `category` is a PantryCategory name or "";
 * all "" when no usable product (the stub too).
 */
function answerParts(json) {
  try {
    const p = JSON.parse(json);
    if (!p || p.stub) return { text: '', brand: '', category: '' };
    const r = cleanLabel(p.brand, p.product, p.category);
    return { text: r.product, brand: r.brand, category: r.category };
  } catch (e) {
    return { text: '', brand: '', category: '' };
  }
}

/** The `text` aiRequest answers: the product from the model's JSON answer ({kind, brand, product}), else "". */
function answerText(json) {
  return answerParts(json).text;
}

/** True for a never-paid ledger: the label read is an advanced feature (needs a bought pack or the family allowlist). */
function neverPaid(actionsData) {
  return !((Number(actionsData && actionsData.bought) || 0) > 0);
}

module.exports = { MAX_NAME, MAX_BRAND, CATEGORIES, DAILY_MESSAGE, dayUsageId, labelPayloadProblem, readCost, readsLeftInBlock, cleanName, cleanBrand, cleanCategory, cleanLabel, neverPaid, emulatorAnswer, answerText, answerParts };
