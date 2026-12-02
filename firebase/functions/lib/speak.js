// Todd's change (app 1.0.39): natural voices for Cook mode. The callable `speak` turns one line of a recipe into
// speech with Google Cloud Text-to-Speech and hands back MP3 bytes.
//
//   speak({text, voice, recipeKey}) -> {ok:true, audio: <base64 mp3>, cached, counted, remaining?}
//                                    | {ok:false, reason, message, counted:false}
//
// Cost: the first natural read of a recipe costs 1 advanced feature use (kind 'voice'); every later line of that
// recipe, a re-read, or a line that changed is free. "Already paid" is voiceReads/{uid}_{recipeKey}, a top-level
// collection no client can read or write (the users/{uid} tree is client-writable). recipeKey is the phone's own
// hash of its recipe id, so no recipe id leaves the phone.
//
// Spend: audio is cached in Storage at tts/v1/{voice}/{sha256(voice + text)}.mp3 (server only: storage.rules deny
// all of tts/), so the same line in the same voice is synthesized once for everybody. Only a cache miss counts
// characters: a per-account daily cap and an app-wide monthly cap (usage/tts_* docs) bound the bill.
//
// Pure helpers here; Firestore, Storage and the HTTP call are in index.js.
'use strict';

const { createHash } = require('node:crypto');

/**
 * Voices offered in the app. AI economics review (Todd 2026-12-02, "your recommendations"): WaveNet, not Neural2.
 * Google Cloud TTS lists WaveNet at US$4 per million characters after 4 million free a month, against Neural2's $16
 * after 1 million (pricing page read 2026-12-02), so a natural first read of a recipe (~2,200 characters) costs about
 * 0.9c instead of 3.5c: well inside what 1 action brings in, so it stays 1 action. Each voice keeps its name, language
 * and voice (the same letter is the same gender in both families: en-US F, C female and D male; en-GB A female, B male).
 */
const VOICES = Object.freeze({
  'en-US-Wavenet-F': { languageCode: 'en-US', label: 'Ava (US)' },
  'en-US-Wavenet-D': { languageCode: 'en-US', label: 'Ben (US)' },
  'en-US-Wavenet-C': { languageCode: 'en-US', label: 'Cara (US)' },
  'en-GB-Wavenet-B': { languageCode: 'en-GB', label: 'Hugh (UK)' },
  'en-GB-Wavenet-A': { languageCode: 'en-GB', label: 'Rose (UK)' },
});

/**
 * The Neural2 ids app builds up to the WaveNet switch send (store build 1012 and its OTA updates): each is read in its
 * WaveNet twin, so those phones keep their natural voice and every read costs the WaveNet price. Keep these for as long
 * as such builds are installed.
 */
const LEGACY_VOICES = Object.freeze({
  'en-US-Neural2-F': 'en-US-Wavenet-F',
  'en-US-Neural2-D': 'en-US-Wavenet-D',
  'en-US-Neural2-C': 'en-US-Wavenet-C',
  'en-GB-Neural2-B': 'en-GB-Wavenet-B',
  'en-GB-Neural2-A': 'en-GB-Wavenet-A',
});

const LIMITS = Object.freeze({
  /** One line of a recipe (a step, its detail, or "Step 3."): longer is cut by the app into sentences first. */
  maxChars: 800,
  /** Characters synthesized (cache misses) per account per day. About 15 long recipes. */
  perUserDailyChars: 40000,
  /** Characters synthesized per month for the whole app. Packs-only economics (Todd 2026-12-02): 900,000 (Neural2's
   *  free 1M) -> 4,000,000, WaveNet's free tier, so it still costs nothing. */
  globalMonthlyChars: 4000000,
});

const MESSAGES = Object.freeze({
  tooLong: 'That line is too long to read out.',
  badVoice: "That voice isn't available.",
  daily: "You've used today's natural voice reading. The phone's own voice reads the rest.",
  global: 'Natural voices are resting until next month. The phone\'s own voice reads instead.',
  down: "Natural voice isn't available right now. The phone's own voice reads instead.",
});

/** Trimmed, single-spaced text, or null when it is empty or too long. */
function cleanText(text) {
  if (typeof text !== 'string') return null;
  const t = text.replace(/\s+/g, ' ').trim();
  if (!t || t.length > LIMITS.maxChars) return null;
  return t;
}

/** The voice to synthesize: a VOICES id, or the WaveNet twin of an older app's Neural2 id; null for anything else. */
function voiceOf(voice) {
  if (typeof voice !== 'string') return null;
  if (Object.prototype.hasOwnProperty.call(VOICES, voice)) return voice;
  return Object.prototype.hasOwnProperty.call(LEGACY_VOICES, voice) ? LEGACY_VOICES[voice] : null;
}

/** The phone's hash of its recipe id: 16-64 lowercase hex characters, or null. */
function recipeKeyOf(key) {
  return typeof key === 'string' && /^[0-9a-f]{16,64}$/.test(key) ? key : null;
}

function cacheKey(voice, text) {
  return createHash('sha256').update(`${voice}\n${text}`).digest('hex');
}

function cachePath(voice, text) {
  return `tts/v1/${voice}/${cacheKey(voice, text)}.mp3`;
}

function voiceReadId(uid, recipeKey) {
  return `${uid}_${recipeKey}`;
}

function userDayId(uid, day) {
  return `tts_${uid}_${day}`;
}

function globalMonthId(month) {
  return `_tts_${month}`;
}

/** Whether a cache miss of [chars] fits under both caps, given what was synthesized so far. */
function decideChars({ userDayChars, globalMonthChars, chars }) {
  if (userDayChars + chars > LIMITS.perUserDailyChars) return { allowed: false, reason: 'daily' };
  if (globalMonthChars + chars > LIMITS.globalMonthlyChars) return { allowed: false, reason: 'global' };
  return { allowed: true };
}

/** The Text-to-Speech request body. */
function synthesizeBody(voice, text) {
  return {
    input: { text },
    voice: { languageCode: VOICES[voice].languageCode, name: voice },
    audioConfig: { audioEncoding: 'MP3', speakingRate: 1.0 },
  };
}

module.exports = {
  VOICES, LEGACY_VOICES, LIMITS, MESSAGES, cleanText, voiceOf, recipeKeyOf, cacheKey, cachePath, voiceReadId, userDayId,
  globalMonthId, decideChars, synthesizeBody,
};
