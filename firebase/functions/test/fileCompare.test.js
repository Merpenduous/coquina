// Todd 2026-12-01 (collector build plan): "File these for me" (kind `filecollections`, 3 actions per 20 recipes) and
// the comparison lab's "What makes each one different?" (kind `compare`, 1 action).
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { KINDS } = require('../lib/aiKinds');
const { createModel } = require('../lib/model');
const { payloadProblem, answerProblem } = require('../lib/aiGuards');
const { AI_KINDS, AI_MODELS } = require('../config');
const ledger = require('../lib/ledger');

const filePayload = (n = 2) => JSON.stringify({
  collections: ['Italian/Pasta'],
  recipes: Array.from({ length: n }, (_, i) => ({ id: `r${i}`, title: `Dish ${i}`, ingredients: ['pasta'], tags: [], source: '' })),
});
const comparePayload = (n = 2) => JSON.stringify({
  recipes: Array.from({ length: n }, (_, i) => ({ label: `Version ${i + 1}`, title: 'Chocolate chip cookies', ingredients: ['2 cups flour', '1 cup butter'], steps: ['Bake at 350°F for 10 minutes.'] })),
});
const ok = (body) => ({ model: 'claude-haiku-5-5', stop_reason: 'end_turn', usage: { input_tokens: 1, output_tokens: 1 },
  content: [{ type: 'text', text: JSON.stringify(body) }] });
const ask = async (kind, body, p) => {
  const client = { beta: { messages: { create: async () => ok(body) } } };
  return createModel({ clientFactory: () => client, forceReal: true }).callModel(kind, p);
};

test('both kinds exist, with their models, schemas and costs', () => {
  assert.ok(AI_KINDS.includes('filecollections'));
  assert.ok(AI_KINDS.includes('compare'));
  assert.equal(AI_MODELS.filecollections, 'claude-haiku-5-5');
  assert.equal(AI_MODELS.compare, 'claude-sonnet-5-5');
  assert.deepEqual(KINDS.filecollections.schema.properties.recipes.items.required, ['id', 'path']);
  assert.deepEqual(KINDS.compare.schema.required, ['summary', 'differences']);
  assert.equal(ledger.actionCost('filecollections', filePayload(2)), 3);
  assert.equal(ledger.actionCost('filecollections', filePayload(21)), 6);
  assert.equal(ledger.actionCost('compare', comparePayload(3)), 1);
});

test('filecollections payloads and answers', () => {
  assert.equal(payloadProblem('filecollections', filePayload()), null);
  assert.match(payloadProblem('filecollections', filePayload(21)), /too many/);
  assert.match(payloadProblem('filecollections', JSON.stringify({ recipes: [] })), /no recipes/);
  const p = filePayload();
  assert.equal(answerProblem('filecollections', p, { recipes: [{ id: 'r0', path: 'Italian/Pasta' }, { id: 'r1', path: '' }] }), null);
  assert.match(answerProblem('filecollections', p, { recipes: [{ id: 'r0', path: 'Italian/Pasta' }] }), /left out/);
  assert.match(answerProblem('filecollections', p, { recipes: [{ id: 'r0', path: 'a/b/c/d' }, { id: 'r1', path: '' }] }), /bad path/);
  assert.match(answerProblem('filecollections', p, { recipes: [{ id: 'r0', path: 'Vegan/Pasta' }, { id: 'r1', path: '' }] }), /diet or allergy/);
  assert.match(answerProblem('filecollections', p, { recipes: [{ id: 'zz', path: '' }, { id: 'r1', path: '' }] }), /unknown id/);
});

test('compare payloads and answers', () => {
  assert.equal(payloadProblem('compare', comparePayload(2)), null);
  assert.match(payloadProblem('compare', comparePayload(1)), /at least two/);
  assert.match(payloadProblem('compare', comparePayload(6)), /more than five/);
  const p = comparePayload(2);
  assert.equal(answerProblem('compare', p, { summary: 'Version 2 uses more butter.', differences: [{ point: 'Butter', detail: 'More butter spreads more.' }] }), null);
  assert.match(answerProblem('compare', p, { summary: ' ', differences: [] }), /no summary/);
  assert.match(answerProblem('compare', p, { summary: 'Version 1 is gluten-free.', differences: [] }), /diet or allergy/);
});

test('a good answer comes through the model call', async () => {
  const filed = JSON.parse(await ask('filecollections', { recipes: [{ id: 'r0', path: 'Italian/Pasta' }, { id: 'r1', path: 'Weeknight' }] }, filePayload()));
  assert.deepEqual(filed.recipes.map((r) => r.path), ['Italian/Pasta', 'Weeknight']);
  const compared = JSON.parse(await ask('compare', { summary: 'They differ in butter.', differences: [] }, comparePayload()));
  assert.equal(compared.summary, 'They differ in butter.');
});
