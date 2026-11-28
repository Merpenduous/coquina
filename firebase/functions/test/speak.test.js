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
  assert.equal(s.voiceOf('en-US-Neural2-F'), 'en-US-Neural2-F');
  assert.equal(s.voiceOf('en-US-Studio-O'), null);
  assert.equal(s.voiceOf('__proto__'), null);
  assert.equal(s.recipeKeyOf('0123456789abcdef'), '0123456789abcdef');
  assert.equal(s.recipeKeyOf('0123456789ABCDEF'), null);
  assert.equal(s.recipeKeyOf('abc'), null);
  assert.equal(s.recipeKeyOf('../../etc/passwd0000'), null);
});

test('the cache key depends on the voice and the exact text', () => {
  const a = s.cacheKey('en-US-Neural2-F', 'Boil.');
  assert.match(a, /^[0-9a-f]{64}$/);
  assert.notEqual(a, s.cacheKey('en-US-Neural2-D', 'Boil.'));
  assert.notEqual(a, s.cacheKey('en-US-Neural2-F', 'Boil!'));
  assert.equal(s.cachePath('en-US-Neural2-F', 'Boil.'), `tts/v1/en-US-Neural2-F/${a}.mp3`);
});

test('character caps: per account per day, then the whole app per month', () => {
  const L = s.LIMITS;
  assert.deepEqual(s.decideChars({ userDayChars: 0, globalMonthChars: 0, chars: 100 }), { allowed: true });
  assert.equal(s.decideChars({ userDayChars: L.perUserDailyChars - 99, globalMonthChars: 0, chars: 100 }).reason, 'daily');
  assert.equal(s.decideChars({ userDayChars: 0, globalMonthChars: L.globalMonthlyChars - 99, chars: 100 }).reason, 'global');
  assert.ok(L.globalMonthlyChars <= 1000000, 'stays inside the Neural2 free tier');
});

test('the synthesize request names the voice and its language, MP3 out', () => {
  const b = s.synthesizeBody('en-GB-Neural2-B', 'Stir.');
  assert.deepEqual(b.voice, { languageCode: 'en-GB', name: 'en-GB-Neural2-B' });
  assert.equal(b.audioConfig.audioEncoding, 'MP3');
  assert.equal(b.input.text, 'Stir.');
});

test('every message reads as a fall-back to the phone voice, not an error code', () => {
  for (const m of Object.values(s.MESSAGES)) assert.ok(m.length > 10 && !/error/i.test(m), m);
});
