// Todd's change (app 1.0.39): natural voices (lib/speak.js).
'use strict';

const { test } = require('node:test');
const assert = require('node:assert/strict');
const s = require('../lib/speak');

test('text is trimmed and single-spaced; empty or too long is refused', () => {
  assert.equal(s.cleanText('  Boil   the\nwater. '), 'Boil the water.');
  assert.equal(s.cleanText('   '), null);
  assert.equal(s.cleanText(42), null);
  assert.equal(s.cleanText('x'.repeat(s.LIMITS.maxChars)), 'x'.repeat(s.LIMITS.maxChars));
  assert.equal(s.cleanText('x'.repeat(s.LIMITS.maxChars + 1)), null);
});

test('only the listed voices; recipe keys are hex only', () => {
  assert.equal(s.voiceOf('en-US-Wavenet-F'), 'en-US-Wavenet-F');
  assert.equal(s.voiceOf('en-US-Studio-O'), null);
  assert.equal(s.voiceOf('en-US-Neural2-A'), null, 'only the five Neural2 ids older apps offered are read');
  assert.equal(s.voiceOf('__proto__'), null);
  assert.equal(s.recipeKeyOf('0123456789abcdef'), '0123456789abcdef');
  assert.equal(s.recipeKeyOf('0123456789ABCDEF'), null);
  assert.equal(s.recipeKeyOf('abc'), null);
  assert.equal(s.recipeKeyOf('../../etc/passwd0000'), null);
});

test('the cache key depends on the voice and the exact text', () => {
  const a = s.cacheKey('en-US-Wavenet-F', 'Boil.');
  assert.match(a, /^[0-9a-f]{64}$/);
  assert.notEqual(a, s.cacheKey('en-US-Wavenet-D', 'Boil.'));
  assert.notEqual(a, s.cacheKey('en-US-Wavenet-F', 'Boil!'));
  assert.equal(s.cachePath('en-US-Wavenet-F', 'Boil.'), `tts/v1/en-US-Wavenet-F/${a}.mp3`);
});

test('character caps: per account per day, then the whole app per month', () => {
  const L = s.LIMITS;
  assert.deepEqual(s.decideChars({ userDayChars: 0, globalMonthChars: 0, chars: 100 }), { allowed: true });
  assert.equal(s.decideChars({ userDayChars: L.perUserDailyChars - 99, globalMonthChars: 0, chars: 100 }).reason, 'daily');
  assert.equal(s.decideChars({ userDayChars: 0, globalMonthChars: L.globalMonthlyChars - 99, chars: 100 }).reason, 'global');
  assert.ok(L.globalMonthlyChars <= 4000000, 'stays inside the WaveNet free tier (4M characters a month)');
});

test('the synthesize request names the voice and its language, MP3 out', () => {
  const b = s.synthesizeBody('en-GB-Wavenet-B', 'Stir.');
  assert.deepEqual(b.voice, { languageCode: 'en-GB', name: 'en-GB-Wavenet-B' });
  assert.equal(b.audioConfig.audioEncoding, 'MP3');
  assert.equal(b.input.text, 'Stir.');
});

test('every message reads as a fall-back to the phone voice, not an error code', () => {
  for (const m of Object.values(s.MESSAGES)) assert.ok(m.length > 10 && !/error/i.test(m), m);
});

// AI economics review (Todd 2026-12-02): natural voices are WaveNet (a quarter of Neural2's price); older apps that
// still send a Neural2 id get its WaveNet twin: same language, same gender (Google's voice list), same label.
test('WaveNet voices; each Neural2 id an older app sends is read in its WaveNet twin', () => {
  const female = new Set(['en-US-Wavenet-F', 'en-US-Wavenet-C', 'en-GB-Wavenet-A']);
  const male = new Set(['en-US-Wavenet-D', 'en-GB-Wavenet-B']);
  for (const id of Object.keys(s.VOICES)) {
    assert.match(id, /^en-(US|GB)-Wavenet-[A-Z]$/);
    assert.equal(s.VOICES[id].languageCode, id.slice(0, 5));
    assert.ok(female.has(id) || male.has(id), id);
  }
  assert.equal(Object.keys(s.LEGACY_VOICES).length, 5);
  for (const [old, now] of Object.entries(s.LEGACY_VOICES)) {
    assert.match(old, /^en-(US|GB)-Neural2-[A-Z]$/);
    assert.equal(s.voiceOf(old), now);
    assert.equal(old.replace('Neural2', 'Wavenet'), now, 'same language and letter, so the same gender');
    assert.ok(s.VOICES[now]);
    assert.equal(s.synthesizeBody(s.voiceOf(old), 'Stir.').voice.name, now);
    assert.equal(s.cachePath(s.voiceOf(old), 'Stir.'), s.cachePath(now, 'Stir.'), 'one cached sound for both ids');
  }
  assert.deepEqual(Object.values(s.VOICES).map((v) => v.label), ['Ava (US)', 'Ben (US)', 'Cara (US)', 'Hugh (UK)', 'Rose (UK)']);
});
