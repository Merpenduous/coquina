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

/** Voices offered in the app (Neural2: natural, inside the free tier's voice family). */
const VOICES = Object.freeze({
  'en-US-Neural2-F': { languageCode: 'en-US', label: 'Ava (US)' },
  'en-US-Neural2-D': { languageCode: 'en-US', label: 'Ben (US)' },
  'en-US-Neural2-C': { languageCode: 'en-US', label: 'Cara (US)' },
  'en-GB-Neural2-B': { languageCode: 'en-GB', label: 'Hugh (UK)' },
  'en-GB-Neural2-A': { languageCode: 'en-GB', label: 'Rose (UK)' },
});

const LIMITS = Object.freeze({
  /** One line of a recipe (a step, its detail, or "Step 3."): longer is cut by the app into sentences first. */
  maxChars: 800,
  /** Characters synthesized (cache misses) per account per day. About 15 long recipes. */
  perUserDailyChars: 40000,
  /** Characters synthesized per month for the whole app. Neural2 is free for the first 1M a month. */
  globalMonthlyChars: 900000,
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

function voiceOf(voice) {
  return typeof voice === 'string' && Object.prototype.hasOwnProperty.call(VOICES, voice) ? voice : null;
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
  VOICES, LIMITS, MESSAGES, cleanText, voiceOf, recipeKeyOf, cacheKey, cachePath, voiceReadId, userDayId,
  globalMonthId, decideChars, synthesizeBody,
};
