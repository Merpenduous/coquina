// Todd 2026-12-01 ("add that in place of the OCR we had"): kind 'label', the barcode scanner's read of a package label
// photo. Pure helpers (lib/label.js) and the real model path with a FAKE client (never the network).
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');

const { AI_KINDS, AI_LIMITS, AI_MODELS, ANTHROPIC } = require('../config');
const { KINDS, systemPrompt } = require('../lib/aiKinds');
const label = require('../lib/label');
const model = require('../lib/model');
const ledger = require('../lib/ledger');

const photo = (n = 200) => ({ mediaType: 'image/jpeg', data: 'A'.repeat(n) });
const payloadWith = (images) => JSON.stringify({ images });

function fakeClient(answer) {
  const calls = [];
  return {
    calls,
    beta: { messages: { create: async (req) => {
      calls.push(req);
      return { model: 'claude-sonnet-5-5', stop_reason: 'end_turn', content: [{ type: 'text', text: JSON.stringify(answer) }],
        usage: { input_tokens: 900, output_tokens: 12 } };
    } } },
  };
}

test('label is a kind, on Sonnet 5.5, with a closed {name} schema and a cached system prompt', () => {
  assert.ok(AI_KINDS.includes('label'));
  assert.equal(AI_MODELS.label, 'claude-sonnet-5-5');
  assert.equal(model.modelFor('label'), 'claude-sonnet-5-5');
  assert.deepEqual(KINDS.label.schema, { type: 'object', properties: { name: { type: 'string' } }, required: ['name'],
    additionalProperties: false });
  const req = model.buildRequest('label', payloadWith([photo()]));
  assert.equal(req.model, 'claude-sonnet-5-5');
  assert.deepEqual(req.system[0].cache_control, { type: 'ephemeral' });
  assert.equal(req.fallbacks, 'default', 'Sonnet gets the server-side refusal fallback like simplify');
  assert.deepEqual(req.betas, [ANTHROPIC.fallbackBeta]);
  // one image block and the one-line ask; nothing else from the payload is sent
  const content = req.messages[0].content;
  assert.equal(content.length, 2);
  assert.equal(content[0].type, 'image');
  assert.equal(content[0].source.media_type, 'image/jpeg');
  assert.equal(content[1].type, 'text');
  assert.ok(ANTHROPIC.model !== 'claude-sonnet-5-5');
});

test('the prompt asks for brand + product, no slogans or sizes, at most 50 characters, "" for no product', () => {
  const p = systemPrompt('label');
  assert.match(p, /Hunt's Diced Tomatoes/);
  assert.match(p, /Jif Peanut Butter/);
  assert.match(p, /Nutella/);
  assert.match(p, /slogans/);
  assert.match(p, /sizes, weights/);
  assert.match(p, /at most 50 characters/);
  assert.match(p, /drop the variety first, never the brand or the core product/);
  assert.match(p, /"name" is ""/);
});

test('payload: exactly one usable photo', () => {
  assert.equal(label.labelPayloadProblem(payloadWith([photo()])), null);
  assert.equal(label.labelPayloadProblem(payloadWith([photo(), photo()])), 'too many photos');
  assert.equal(label.labelPayloadProblem(payloadWith([])), 'no photo');
  assert.equal(label.labelPayloadProblem('{}'), 'no photo');
  assert.equal(label.labelPayloadProblem(payloadWith([photo(10)])), 'a photo was empty');
  assert.equal(label.labelPayloadProblem('not json'), 'label payload was not JSON');
  assert.equal(AI_LIMITS.labelMaxImages, 1);
  assert.ok(AI_LIMITS.labelMaxPayloadChars <= 600000 && AI_LIMITS.labelMaxPayloadChars < AI_LIMITS.scanMaxPayloadChars);
});

test('cleanName: trims, strips quotes and a trailing period, caps 50 at a word, digits or < 2 letters -> ""', () => {
  assert.equal(label.cleanName('  "Bush\'s Black Beans."  '), "Bush's Black Beans");
  assert.equal(label.cleanName('“Jif Peanut Butter”'), 'Jif Peanut Butter');
  assert.equal(label.cleanName('Swanson\nChicken   Broth'), 'Swanson Chicken Broth');
  assert.equal(label.cleanName('012345678905'), '');
  assert.equal(label.cleanName('16 g.'), '', 'one letter is not a name');
  assert.equal(label.cleanName('12.5'), '');
  assert.equal(label.cleanName('A'), '');
  assert.equal(label.cleanName(''), '');
  assert.equal(label.cleanName(null), '');
  assert.equal(label.cleanName('Nutella'), 'Nutella');
  const long = "Great Value Organic Fire Roasted Diced Tomatoes With Garlic And Onion";
  const cut = label.cleanName(long);
  assert.ok(cut.length <= 50, cut);
  assert.equal(cut, 'Great Value Organic Fire Roasted Diced Tomatoes');
  assert.equal(label.MAX_NAME, 50);
});

test('real path (fake client): the answer is post-processed; digits become ""', async () => {
  const run = async (name) => {
    const { callModel } = model.createModel({ clientFactory: () => fakeClient({ name }), forceReal: true });
    return JSON.parse(await callModel('label', payloadWith([photo()])));
  };
  assert.deepEqual(await run('"Hunt\'s Diced Tomatoes."'), { kind: 'label', name: "Hunt's Diced Tomatoes" });
  assert.deepEqual(await run('041196010725'), { kind: 'label', name: '' });
  assert.deepEqual(await run(''), { kind: 'label', name: '' });
});

test('real path: two photos are never sent (refused before the API)', async () => {
  const client = fakeClient({ name: 'x' });
  const { callModel } = model.createModel({ clientFactory: () => client, forceReal: true });
  await assert.rejects(callModel('label', payloadWith([photo(), photo()])), (e) => e instanceof model.ModelAnswerError);
  assert.equal(client.calls.length, 0);
});

test('answerText: what aiRequest sends as `text` is the plain name on one line (coquina-app LabelRead.name)', () => {
  assert.equal(label.answerText(JSON.stringify({ kind: 'label', name: "Hunt's Diced Tomatoes" })), "Hunt's Diced Tomatoes");
  assert.equal(label.answerText(JSON.stringify({ kind: 'label', name: '041196010725' })), '');
  assert.equal(label.answerText(JSON.stringify({ stub: true, kind: 'label', name: '' })), '');
  assert.equal(label.answerText(JSON.stringify({ stub: true, kind: 'label', name: 'Not real' })), '', 'never a stub name');
  assert.equal(label.answerText('not json'), '');
  assert.equal(label.answerText(JSON.stringify({ name: 'A\nB' })).includes('\n'), false, 'one line');
});

test('stub and emulator stand-in', async () => {
  const { callModel } = model.createModel({ env: {}, enabled: false });
  assert.deepEqual(JSON.parse(await callModel('label', '{}')), { stub: true, kind: 'label', name: '' });
  const emu = model.createModel({ env: { FUNCTIONS_EMULATOR: 'true' } });
  assert.deepEqual(JSON.parse(await emu.callModel('label', JSON.stringify({ emulator: 'Jif Peanut Butter.' }))),
    { kind: 'label', name: 'Jif Peanut Butter' });
  await assert.rejects(emu.callModel('label', JSON.stringify({ emulator: 'fail' })), (e) => e instanceof model.ModelAnswerError);
  assert.equal(label.emulatorAnswer('{}'), null);
});

test('charging: 1 action on read #1, #11, #21 ...; 0 on the others (Todd: "Sonnet, 10 reads per action")', () => {
  assert.equal(AI_LIMITS.labelReadsPerAction, 10);
  const costs = Array.from({ length: 31 }, (_, i) => label.readCost(i)); // the cost of read #i+1
  assert.equal(costs[0], 1, 'read #1');
  assert.ok(costs.slice(1, 10).every((c) => c === 0), 'reads #2-#10');
  assert.equal(costs[10], 1, 'read #11');
  assert.equal(costs[20], 1, 'read #21');
  assert.equal(costs[30], 1, 'read #31');
  assert.equal(costs.reduce((a, b) => a + b, 0), 4);
  assert.equal(label.readsLeftInBlock(0), 0);
  assert.equal(label.readsLeftInBlock(1), 9);
  assert.equal(label.readsLeftInBlock(10), 0);
  assert.equal(label.readsLeftInBlock(11), 9);
  // a buyer already mid-block under the old 50-read size (counter 37, 45, 50, 51): only the counter and the constant matter
  assert.deepEqual([37, 45, 50, 51].map((n) => label.readCost(n)), [0, 0, 1, 0]);
  assert.deepEqual([37, 45, 50, 51].map((n) => label.readsLeftInBlock(n)), [3, 5, 0, 9]);
});

test('advanced feature: a never-paid ledger is refused even though a 0-action read passes the balance check', () => {
  assert.equal(label.neverPaid(null), true);
  assert.equal(label.neverPaid({ balance: 5 }), true, 'a balance with no bought pack is not a purchase');
  assert.equal(label.neverPaid({ balance: 0, bought: 75 }), false);
  // why the explicit guard is needed: decidePaid lets a 0 cost through at balance 0
  assert.equal(ledger.decidePaid({ balance: 0, cost: 0 }).allowed, true);
  // a 0-action read still meets the tester cap
  assert.equal(ledger.decidePaid({ balance: 10, cost: 0, tester: true, accountSpentMicros: 99e6 }).reason, 'tester');
});

test('daily limit and its message', () => {
  assert.equal(AI_LIMITS.labelPerDay, 100);
  assert.equal(label.DAILY_MESSAGE, "That's a lot of labels today. Type or say the name, or try again tomorrow.");
  assert.equal(label.dayUsageId('u1', '2026-12-01'), 'label_u1_2026-12-01');
});
