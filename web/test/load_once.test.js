// Code loaded when needed (src/load_once.js). 2026-12-12: a failed load was started again by the redraw it caused,
// for as long as the page stayed open.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { loadOnce } from '../src/load_once.js';

const tick = () => new Promise((r) => setTimeout(r, 0));

test('a load that works is started once and its value kept', async () => {
  let starts = 0;
  let settled = 0;
  const once = loadOnce(async () => { starts++; return { ok: true }; }, () => { settled++; });
  assert.equal(once.get(), null);
  assert.equal(once.get(), null);
  await tick();
  assert.deepEqual(once.get(), { ok: true });
  assert.equal(starts, 1);
  assert.equal(settled, 1);
  assert.equal(once.failed(), false);
});

test('a load that fails is not started again by the redraw it causes', async () => {
  const err = console.error;
  console.error = () => {};
  try {
    let starts = 0;
    const once = loadOnce(async () => { starts++; throw new Error('offline'); }, () => { once.get(); });
    once.get();
    await tick();
    await tick();
    assert.equal(starts, 1);
    assert.equal(once.get(), null);
    assert.equal(once.failed(), true);
  } finally {
    console.error = err;
  }
});

test('Tidy up and the pantry load this way', () => {
  for (const f of ['../src/tidy_web.js', '../src/views/pantry.js']) {
    const s = readFileSync(new URL(f, import.meta.url), 'utf8');
    assert.match(s, /const coreOnce = loadOnce\(/, f);
    assert.doesNotMatch(s, /coreLoading/, f);
  }
});
