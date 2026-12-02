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
      return { model: 'claude-haiku-5-5', stop_reason: 'end_turn', content: [{ type: 'text', text: JSON.stringify(answer) }],
        usage: { input_tokens: 900, output_tokens: 12 } };
    } } },
  };
}

test('label is a kind, on Haiku 5.5, with a closed {brand, product, category} schema and a cached system prompt', () => {
  assert.ok(AI_KINDS.includes('label'));
  assert.equal(AI_MODELS.label, 'claude-haiku-5-5');
  assert.equal(model.modelFor('label'), 'claude-haiku-5-5');
  assert.deepEqual(KINDS.label.schema, { type: 'object', properties: { brand: { type: 'string' }, product: { type: 'string' },
      category: { type: 'string', enum: [...label.CATEGORIES, ''] } },
    required: ['brand', 'product', 'category'],
    additionalProperties: false });
  const req = model.buildRequest('label', payloadWith([photo()]));
  assert.equal(req.model, 'claude-haiku-5-5');
  assert.deepEqual(req.system[0].cache_control, { type: 'ephemeral' });
  assert.equal(req.fallbacks, undefined, 'Haiku has no refusal fallback');
  assert.equal(req.betas, undefined);
  // one image block and the one-line ask; nothing else from the payload is sent
  const content = req.messages[0].content;
  assert.equal(content.length, 2);
  assert.equal(content[0].type, 'image');
  assert.equal(content[0].source.media_type, 'image/jpeg');
  assert.equal(content[1].type, 'text');
  assert.ok(ANTHROPIC.model !== 'claude-haiku-5-5');
});

test('the prompt asks for brand and product apart, no slogans or sizes, 30 / 50 characters, "" for no product', () => {
  const p = systemPrompt('label');
  assert.match(p, /"brand": the maker's brand as printed/);
  assert.match(p, /Lawry's/);
  assert.match(p, /Seasoned Salt/);
  assert.match(p, /Crunchy Peanut Butter/);
  assert.match(p, /at most 30 characters/);
  assert.match(p, /Nutella/);
  assert.match(p, /Ferrero/);
  assert.match(p, /slogans/);
  assert.match(p, /sizes, weights/);
  assert.match(p, /at most 50 characters/);
  assert.match(p, /drop the variety first, never the core product/);
  assert.match(p, /"product" is "" and "brand" is "" and "category" is ""/);
  for (const c of label.CATEGORIES) assert.match(p, new RegExp(`${c} \\(`), `the prompt describes ${c}`);
  assert.match(p, /Seasoning blends are SPICES/);
  assert.match(p, /If unsure, "category" is ""/);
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

test('real path (fake client): the answer is post-processed; digits become ""; no product means no brand', async () => {
  const run = async (brand, product, category = '') => {
    const { callModel } = model.createModel({ clientFactory: () => fakeClient({ brand, product, category }), forceReal: true });
    return JSON.parse(await callModel('label', payloadWith([photo()])));
  };
  assert.deepEqual(await run("Lawry's", '"Seasoned Salt."'), { kind: 'label', brand: "Lawry's", product: 'Seasoned Salt', category: '' });
  assert.deepEqual(await run('', 'Nutella'), { kind: 'label', brand: '', product: 'Nutella', category: '' }, 'product known by its brand');
  assert.deepEqual(await run('Ferrero', 'Nutella'), { kind: 'label', brand: 'Ferrero', product: 'Nutella', category: '' });
  assert.deepEqual(await run("Hunt's", '041196010725'), { kind: 'label', brand: '', product: '', category: '' });
  assert.deepEqual(await run("Lawry's", ''), { kind: 'label', brand: '', product: '', category: '' });
  assert.deepEqual(await run('', ''), { kind: 'label', brand: '', product: '', category: '' });
  assert.deepEqual(await run('0123', 'Diced Tomatoes'), { kind: 'label', brand: '', product: 'Diced Tomatoes', category: '' }, 'a digits-only brand is dropped');
  assert.deepEqual(await run('McCormick', 'Montreal Chicken Seasoning', 'SPICES'),
    { kind: 'label', brand: 'McCormick', product: 'Montreal Chicken Seasoning', category: 'SPICES' });
  assert.deepEqual(await run("Hunt's", 'Diced Tomatoes', 'pantry'), { kind: 'label', brand: "Hunt's", product: 'Diced Tomatoes', category: 'PANTRY' }, 'case forgiven');
  assert.equal((await run("Hunt's", 'Diced Tomatoes', 'CANNED')).category, '', 'not in the list -> ""');
  assert.equal((await run('', 'Diced Tomatoes', 'SPICES ')).category, 'SPICES');
  assert.equal((await run('McCormick', '', 'SPICES')).category, '', 'no product, no category');
  const longBrand = 'The Very Long Brand Name Company Of America Incorporated';
  assert.ok(label.cleanBrand(longBrand).length <= 30);
});

test('real path: two photos are never sent (refused before the API)', async () => {
  const client = fakeClient({ brand: '', product: 'x' });
  const { callModel } = model.createModel({ clientFactory: () => client, forceReal: true });
  await assert.rejects(callModel('label', payloadWith([photo(), photo()])), (e) => e instanceof model.ModelAnswerError);
  assert.equal(client.calls.length, 0);
});

test('answerParts: `text` is the product on one line (coquina-app LabelRead.name), `brand` the maker, `category` the shelf', () => {
  const j = (o) => JSON.stringify({ kind: 'label', ...o });
  const none = { text: '', brand: '', category: '' };
  assert.deepEqual(label.answerParts(j({ brand: "Lawry's", product: 'Seasoned Salt', category: 'SPICES' })),
    { text: 'Seasoned Salt', brand: "Lawry's", category: 'SPICES' });
  assert.deepEqual(label.answerParts(j({ brand: 'McCormick', product: 'Montreal Chicken Seasoning', category: 'SPICES' })),
    { text: 'Montreal Chicken Seasoning', brand: 'McCormick', category: 'SPICES' });
  assert.deepEqual(label.answerParts(j({ brand: "Hunt's", product: 'Diced Tomatoes', category: 'PANTRY' })),
    { text: 'Diced Tomatoes', brand: "Hunt's", category: 'PANTRY' });
  assert.deepEqual(label.answerParts(j({ brand: '', product: 'Nutella', category: 'nonsense' })), { text: 'Nutella', brand: '', category: '' }, 'invalid -> ""');
  assert.deepEqual(label.answerParts(j({ brand: '', product: 'Nutella' })), { text: 'Nutella', brand: '', category: '' }, 'an old-shape answer');
  assert.deepEqual(label.answerParts(j({ brand: "Hunt's", product: '041196010725', category: 'PANTRY' })), none);
  assert.deepEqual(label.answerParts(j({ brand: "Lawry's", product: '', category: 'SPICES' })), none);
  assert.deepEqual(label.answerParts(JSON.stringify({ stub: true, kind: 'label', brand: 'Not', product: 'real', category: 'SPICES' })), none, 'never a stub name');
  assert.deepEqual(label.answerParts('not json'), none);
  assert.equal(label.answerText(j({ product: 'A\nB' })).includes('\n'), false, 'one line');
  assert.equal(label.answerText(j({ brand: "Lawry's", product: 'Seasoned Salt' })), 'Seasoned Salt');
  assert.deepEqual(label.CATEGORIES, ['HERBS', 'SPICES', 'BASICS', 'BAKING', 'PANTRY', 'FRIDGE', 'FREEZER', 'PRODUCE', 'OTHER']);
});

test('stub and emulator stand-in', async () => {
  const { callModel } = model.createModel({ env: {}, enabled: false });
  assert.deepEqual(JSON.parse(await callModel('label', '{}')), { stub: true, kind: 'label', brand: '', product: '', category: '' });
  const emu = model.createModel({ env: { FUNCTIONS_EMULATOR: 'true' } });
  assert.deepEqual(JSON.parse(await emu.callModel('label', JSON.stringify({ emulator: 'Jif Peanut Butter.' }))),
    { kind: 'label', brand: '', product: 'Jif Peanut Butter', category: '' });
  assert.deepEqual(JSON.parse(await emu.callModel('label', JSON.stringify({ emulator: 'Seasoned Salt', emulatorBrand: "Lawry's", emulatorCategory: 'SPICES' }))),
    { kind: 'label', brand: "Lawry's", product: 'Seasoned Salt', category: 'SPICES' });
  await assert.rejects(emu.callModel('label', JSON.stringify({ emulator: 'fail' })), (e) => e instanceof model.ModelAnswerError);
  assert.equal(label.emulatorAnswer('{}'), null);
});

test('charging: 1 action on read #1, #51, #101 ...; 0 on the others (Todd: "50 scans per action", "stay on haiku")', () => {
  assert.equal(AI_LIMITS.labelReadsPerAction, 50);
  const costs = Array.from({ length: 101 }, (_, i) => label.readCost(i)); // the cost of read #i+1
  assert.equal(costs[0], 1, 'read #1');
  assert.ok(costs.slice(1, 50).every((c) => c === 0), 'reads #2-#50');
  assert.equal(costs[50], 1, 'read #51');
  assert.equal(costs[100], 1, 'read #101');
  assert.equal(costs.reduce((a, b) => a + b, 0), 3);
  assert.equal(label.readsLeftInBlock(0), 0);
  assert.equal(label.readsLeftInBlock(1), 49);
  assert.equal(label.readsLeftInBlock(50), 0);
  assert.equal(label.readsLeftInBlock(51), 49);
  // a buyer mid-block (counter 37): 13 reads left, next charge at read #51; only the counter and the constant matter
  assert.equal(label.readsLeftInBlock(37), 13);
  assert.equal(label.readCost(37), 0);
  assert.equal(label.readCost(50), 1);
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
