// lib/aiConfig.js: config/ai, the no-deploy switch and model overrides (Todd 2026-12-01).
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const aiConfig = require('../lib/aiConfig');

test('settingsFrom: defaults, the off switch, and only priced models for known kinds', () => {
  assert.deepEqual(aiConfig.settingsFrom(null), { off: false, models: {}, cache: { off: false, kinds: {}, products: true } });
  assert.deepEqual(aiConfig.settingsFrom({ off: 'yes' }), { off: false, models: {}, cache: { off: false, kinds: {}, products: true } }, 'only true pauses');
  assert.equal(aiConfig.settingsFrom({ off: true }).off, true);
  assert.deepEqual(aiConfig.settingsFrom({ models: {
    simplify: 'claude-opus-5-5', // priced: kept
    tidy: 'claude-haiku-4-5', // no price row: ignored
    nosuchkind: 'claude-opus-5-5', // unknown kind: ignored
    organize: 42, // not a string: ignored
  } }).models, { simplify: 'claude-opus-5-5' });
  assert.deepEqual(aiConfig.settingsFrom({ models: ['x'] }).models, {});
});

test('aiSettings reads config/ai once per minute and falls back to defaults when the read fails', async () => {
  aiConfig.resetCache();
  let reads = 0;
  const db = { doc: (p) => ({ get: async () => { reads += 1; assert.equal(p, 'config/ai'); return { exists: true, data: () => ({ off: true }) }; } }) };
  assert.equal((await aiConfig.aiSettings(db, 1000)).off, true);
  assert.equal((await aiConfig.aiSettings(db, 1000 + aiConfig.TTL_MS - 1)).off, true);
  assert.equal(reads, 1, 'cached inside the minute');
  aiConfig.resetCache();
  const broken = { doc: () => ({ get: async () => { throw Object.assign(new Error('x'), { code: 'unavailable' }); } }) };
  assert.deepEqual(await aiConfig.aiSettings(broken, 5000), { off: false, models: {}, cache: { off: false, kinds: {}, products: true } });
  aiConfig.resetCache();
});
