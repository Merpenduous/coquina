// AI economics review (Todd 2026-12-02): tools/model-side-by-side.js, the Adapt / Snap test on Sonnet 5.5 vs Opus 5.5.
// Pure parts and a FAKE Anthropic client only: nothing here calls the real API (Todd runs the tool with his own key).
'use strict';

const { describe, it } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const tool = require('../tools/model-side-by-side');
const fixture = require('../tools/fixtures/side-by-side-adapt.json');

const SONNET = 'claude-sonnet-5-5';
const OPUS = 'claude-opus-5-5';

/** A fake SDK client: answer(req) gives the JSON body for a request (by req.model and its payload). */
function fakeClient(answer) {
  const calls = [];
  return {
    calls,
    beta: { messages: { create: async (req) => {
      calls.push(req);
      const body = answer(req);
      return { model: req.model, stop_reason: 'end_turn', content: [{ type: 'text', text: JSON.stringify(body) }],
        usage: { input_tokens: 2000, output_tokens: 1500 } };
    } } },
  };
}

const payloadOf = (req) => JSON.parse(String(req.messages[0].content).replace(/^<payload>\n/, '').replace(/\n<\/payload>[\s\S]*$/, ''));

/** An Adapt answer in the server's schema: "not" for cheesecake, a plain swap otherwise. */
function adaptAnswer(req, notFor = /Cheesecake/) {
  const p = payloadOf(req);
  if (notFor.test(p.title)) {
    return { verdict: 'not', reason: 'Cheesecake depends on cream cheese.', unmetPreferences: [], title: '', ingredients: [], steps: [], changes: [] };
  }
  return { verdict: 'adaptable', reason: '', unmetPreferences: [], title: p.title, ingredients: p.ingredients, steps: p.steps,
    changes: ['Swapped one ingredient.'] };
}

describe('model-side-by-side (fake client only)', () => {
  it('arguments: two priced models, a key only when it really runs, scan needs photos', () => {
    const dry = tool.parseArgs(['adapt'], {});
    assert.equal(dry.ok, true);
    assert.deepEqual([dry.candidate, dry.baseline, dry.run], [SONNET, OPUS, false]);
    assert.match(dry.recipes, /fixtures[\\/]side-by-side-adapt\.json$/);
    assert.match(tool.parseArgs(['adapt', '--run'], {}).reason, /ANTHROPIC_API_KEY/);
    assert.equal(tool.parseArgs(['adapt', '--run'], { ANTHROPIC_API_KEY: 'k' }).run, true);
    assert.match(tool.parseArgs(['scan'], {}).reason, /--photos/);
    assert.match(tool.parseArgs(['adapt', '--models', 'gpt-x,claude-opus-5-5'], {}).reason, /MODEL_PRICES/);
    assert.match(tool.parseArgs(['tidy'], {}).reason, /adapt or scan/);
    assert.equal(tool.parseArgs(['scan', '--photos', 'x', '--mode', 'cookbook'], {}).mode, 'cookbook');
  });

  it('the sample recipes become Adapt payloads in the app\'s shape', () => {
    const cases = tool.adaptCases(fixture);
    assert.equal(cases.length, 12);
    for (const c of cases) {
      const p = JSON.parse(c.payload);
      assert.deepEqual(Object.keys(p), ['title', 'ingredients', 'steps', 'preferences']);
      assert.ok(p.ingredients.length && p.steps.length && p.preferences.length);
    }
    assert.equal(tool.adaptCases(fixture, 3).length, 3);
    assert.throws(() => tool.adaptCases([{ title: 'x', ingredients: ['a'] }]), /preferences/);
  });

  it('runs every case on both models through the server path; agreeing answers PASS, at about half the cost', async () => {
    const client = fakeClient((req) => adaptAnswer(req));
    const cases = tool.adaptCases(fixture, 4);
    const results = await tool.runCases({ kind: 'adapt', cases, models: [SONNET, OPUS], clientFactory: () => client });
    assert.equal(client.calls.length, 8);
    assert.deepEqual(client.calls.map((c) => c.model).slice(0, 2), [SONNET, OPUS]);
    // the same request the server sends: cached system prompt, the schema, the refusal fallback
    assert.deepEqual(client.calls[0].system[0].cache_control, { type: 'ephemeral' });
    assert.equal(client.calls[0].output_config.format.type, 'json_schema');
    const s = tool.summarize('adapt', results, SONNET, OPUS);
    assert.equal(s.pass, true, s.reasons.join('; '));
    assert.equal(s.agreement, 1);
    assert.deepEqual(s.cand.verdicts, { adaptable: 3, not: 1 });
    assert.ok(Math.abs(s.saving - 0.5) < 0.01, 'Sonnet 5.5 is half Opus 5.5\'s price');
    assert.match(tool.verdictLines(s).join('\n'), /AUTOMATIC CHECKS PASS[\s\S]*config\/ai \{models: \{adapt: "claude-sonnet-5-5"\}\}[\s\S]*1 action/);
  });

  it('different verdicts, extra "not" answers or answers the checks refuse make it FAIL', async () => {
    const cases = tool.adaptCases(fixture);
    const picky = fakeClient((req) => adaptAnswer(req, req.model === SONNET ? /Cheesecake|Chili|Bread|Pancakes/ : /Cheesecake/));
    const s = tool.summarize('adapt', await tool.runCases({ kind: 'adapt', cases, models: [SONNET, OPUS], clientFactory: () => picky }), SONNET, OPUS);
    assert.equal(s.pass, false);
    assert.match(s.reasons.join(' '), /same verdict on/);
    assert.match(tool.verdictLines(s).join('\n'), /AUTOMATIC CHECKS FAIL[\s\S]*Keep adapt on claude-opus-5-5/);
    // an answer that adds a diet claim is refused by the server's own check
    const claims = fakeClient((req) => {
      const a = adaptAnswer(req);
      return req.model === SONNET && a.verdict === 'adaptable' ? { ...a, title: `Vegan ${a.title}` } : a;
    });
    const r = await tool.runCases({ kind: 'adapt', cases: cases.slice(0, 3), models: [SONNET, OPUS], clientFactory: () => claims });
    assert.match(r[0].answers[SONNET].why, /refused by the checks: adapt added a diet or allergy claim/);
    const s2 = tool.summarize('adapt', r, SONNET, OPUS);
    assert.equal(s2.pass, false);
    assert.match(s2.reasons.join(' '), /failed the checks/);
  });

  it('stops before --max-dollars and says so; a stopped run never passes', async () => {
    const client = fakeClient((req) => adaptAnswer(req));
    const results = await tool.runCases({ kind: 'adapt', cases: tool.adaptCases(fixture), models: [SONNET, OPUS], clientFactory: () => client,
      maxDollars: 0.1 });
    assert.ok(client.calls.length < 24);
    assert.ok(results.some((r) => r.answers[OPUS].skipped || r.answers[SONNET].skipped));
    assert.equal(tool.summarize('adapt', results, SONNET, OPUS).pass, false);
    assert.ok(tool.estimateDollars('adapt', tool.adaptCases(fixture), [SONNET, OPUS]) > 0.3);
  });

  it('Snap: photos are made as the app makes them (1568 px JPEG), and the numbers and counts decide', async () => {
    const sharp = require(require.resolve('sharp', { paths: [path.join(__dirname, '..', 'functions')] }));
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'sbs-'));
    try {
      await sharp({ create: { width: 3000, height: 2000, channels: 3, background: '#fff' } }).png().toFile(path.join(dir, 'a-card.png'));
      fs.mkdirSync(path.join(dir, 'b-two-sides'));
      for (const side of ['1.png', '2.png']) {
        await sharp({ create: { width: 800, height: 600, channels: 3, background: '#eee' } }).png().toFile(path.join(dir, 'b-two-sides', side));
      }
      fs.writeFileSync(path.join(dir, 'notes.txt'), 'not a photo');
      const cards = tool.photoCards(dir);
      assert.deepEqual(cards.map((c) => [c.name, c.files.length]), [['a-card.png', 1], ['b-two-sides', 2]]);
      const one = await tool.scanCase(cards[0], 'handwritten', 0);
      const p = JSON.parse(one.payload);
      assert.equal(p.mode, 'handwritten');
      const meta = await sharp(Buffer.from(p.images[0].data, 'base64')).metadata();
      assert.deepEqual([meta.format, Math.max(meta.width, meta.height)], ['jpeg', 1568]);

      const card = (title, ingredients, steps) => ({ title, servings: '', prepTime: '', cookTime: '', totalTime: '', description: '',
        source: '', tags: [], ingredients: ingredients.map((text) => ({ text, unsure: false })),
        steps: steps.map((text) => ({ text, unsure: false })), notes: '', unclear: [] });
      const cases = [one, await tool.scanCase(cards[1], 'handwritten', 1)];
      const same = fakeClient(() => card('Cake', ['2 cups flour', '1 cup sugar'], ['Bake at 350°F for 30 minutes.']));
      const ok = tool.summarize('scan', await tool.runCases({ kind: 'scan', cases, models: [SONNET, OPUS], clientFactory: () => same }), SONNET, OPUS);
      assert.equal(ok.pass, true, ok.reasons.join('; '));
      assert.equal(ok.numbersKept, 1);
      const misread = fakeClient((req) => (req.model === SONNET
        ? card('Cake', ['3 cups flour', '1 cup sugar'], ['Bake at 350°F for 30 minutes.'])
        : card('Cake', ['2 cups flour', '1 cup sugar'], ['Bake at 350°F for 30 minutes.'])));
      const bad = tool.summarize('scan', await tool.runCases({ kind: 'scan', cases, models: [SONNET, OPUS], clientFactory: () => misread }), SONNET, OPUS);
      assert.equal(bad.pass, false);
      assert.match(bad.reasons.join(' '), /numbers/);
    } finally {
      fs.rmSync(dir, { recursive: true, force: true });
    }
  });

  it('the HTML report escapes every answer', async () => {
    const client = fakeClient((req) => ({ ...adaptAnswer(req), changes: ['<script>alert(1)</script>'] }));
    const cases = tool.adaptCases(fixture, 1);
    const results = await tool.runCases({ kind: 'adapt', cases, models: [SONNET, OPUS], clientFactory: () => client });
    const html = tool.renderHtml(tool.summarize('adapt', results, SONNET, OPUS), results, cases);
    assert.ok(!html.includes('<script>'));
    assert.match(html, /&lt;script&gt;/);
    assert.match(html, /<title>Side by side: adapt<\/title>/);
  });
});
