// Todd 2026-12-01 (item 8): "Standardize ingredients" on one recipe (kind `standardize`, 1 use).
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { KINDS } = require('../lib/aiKinds');
const { createModel } = require('../lib/model');
const { payloadProblem, answerProblem, repairAnswer } = require('../lib/aiGuards');
const { AI_KINDS } = require('../config');

const payload = (extra = {}) => JSON.stringify({
  title: 'Pancakes',
  ingredients: ['½ C. flour', 'two eggs', '1 Tbsp sugar', 'Butter, for the pan'],
  steps: ['Beat the eggs with the sugar.', 'Stir in the flour.', 'Fry in butter.'],
  ...extra,
});
const ok = (body) => ({ model: 'claude-opus-5-5', stop_reason: 'end_turn', usage: { input_tokens: 1, output_tokens: 1 },
  content: [{ type: 'text', text: JSON.stringify(body) }] });
const ask = async (body, p = payload()) => {
  const client = { beta: { messages: { create: async () => ok(body) } } };
  return JSON.parse(await createModel({ clientFactory: () => client, forceReal: true }).callModel('standardize', p));
};

test('standardize is a kind with a house-style prompt and a from/line schema', () => {
  assert.ok(AI_KINDS.includes('standardize'));
  const k = KINDS.standardize;
  assert.match(k.prompt, /HOUSE STYLE/);
  assert.match(k.prompt, /order the steps\s+first use them/);
  assert.match(k.prompt, /never move a line to another section/);
  assert.match(k.prompt, /Never merge,\s+split, drop or add a line/);
  assert.deepEqual(k.schema.properties.ingredients.items.required, ['from', 'line']);
});

test('payloads: ingredients needed; sections must line up', () => {
  assert.equal(payloadProblem('standardize', payload()), null);
  assert.match(payloadProblem('standardize', JSON.stringify({ title: 'x', ingredients: [] })), /no ingredients/);
  assert.match(payloadProblem('standardize', payload({ sections: ['a'] })), /sections/);
});

test('a good answer is kept: house style, number words as digits, order of use', async () => {
  const body = await ask({ ingredients: [
    { from: 1, line: '2 eggs' }, { from: 2, line: '1 tbsp sugar' }, { from: 0, line: '1/2 cup flour' },
    { from: 3, line: 'butter, for the pan' }], changes: ['Wrote the units one way.', 'Put them in order of use.'] });
  assert.deepEqual(body.ingredients.map((i) => i.line), ['2 eggs', '1 tbsp sugar', '1/2 cup flour', 'butter, for the pan']);
  assert.deepEqual(body.ingredients.map((i) => i.from), [1, 2, 0, 3]);
  assert.equal(body.changes.length, 2);
  assert.equal(body.unchanged, undefined);
});

test('a line whose amount, unit or diet word changed keeps its original text; changes are then dropped', async () => {
  const body = await ask({ ingredients: [
    { from: 0, line: '1 cup flour' }, // 1/2 became 1
    { from: 1, line: '2 eggs' },
    { from: 2, line: '1 tsp sugar' }, // tbsp became tsp
    { from: 3, line: 'dairy-free butter, for the pan' }], changes: ['Tidied.'] });
  assert.deepEqual(body.ingredients.map((i) => i.line), ['½ C. flour', '2 eggs', '1 Tbsp sugar', 'Butter, for the pan']);
  assert.deepEqual(body.changes, []);
});

test('a lost, repeated or out-of-section line keeps the original order', async () => {
  const lost = await ask({ ingredients: [{ from: 1, line: '2 eggs' }, { from: 0, line: '1/2 cup flour' }], changes: [] });
  assert.deepEqual(lost.ingredients.map((i) => i.from), [0, 1, 2, 3]);
  assert.equal(lost.ingredients[0].line, '1/2 cup flour', 'a good rewrite still counts');
  const sectioned = payload({ sections: ['Batter', 'Batter', 'Batter', 'For frying'] });
  const crossed = await ask({ ingredients: [
    { from: 3, line: 'butter, for the pan' }, { from: 1, line: '2 eggs' }, { from: 2, line: '1 tbsp sugar' },
    { from: 0, line: '1/2 cup flour' }], changes: [] }, sectioned);
  assert.deepEqual(crossed.ingredients.map((i) => i.from), [0, 1, 2, 3]);
  const within = await ask({ ingredients: [
    { from: 1, line: '2 eggs' }, { from: 0, line: '1/2 cup flour' }, { from: 2, line: '1 tbsp sugar' },
    { from: 3, line: 'butter, for the pan' }], changes: [] }, sectioned);
  assert.deepEqual(within.ingredients.map((i) => i.from), [1, 0, 2, 3]);
});

test('nothing changed is marked unchanged (the use is given back)', async () => {
  const p = JSON.parse(payload());
  const body = await ask({ ingredients: p.ingredients.map((line, from) => ({ from, line })), changes: ['Nothing.'] });
  assert.equal(body.unchanged, true);
  assert.deepEqual(body.changes, []);
  const src = require('node:fs').readFileSync(require('node:path').join(__dirname, '..', 'index.js'), 'utf8');
  assert.match(src, /kind === 'standardize' && unchangedAnswer\(text\)/);
});

test('the checks refuse an unrepaired bad answer', () => {
  const p = payload();
  const bad = { ingredients: [{ from: 0, line: '1 cup flour' }, { from: 1, line: '2 eggs' }, { from: 2, line: '1 tbsp sugar' },
    { from: 3, line: 'Butter' }], changes: [] };
  assert.match(answerProblem('standardize', p, bad), /number, unit or diet/);
  assert.equal(answerProblem('standardize', p, repairAnswer('standardize', p, bad)), null);
});
