// What pages hold for the signed-in person is dropped when the person changes (src/user_resets.js). 2026-12-12: on a
// shared browser the next person saw the last person's private marks on a family or class recipe, and the family
// owner's approval list, when both were in the same family or class.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { onUserChange, runUserResets } from '../src/user_resets.js';

const code = (f) => readFileSync(new URL(`../src/${f}`, import.meta.url), 'utf8').replace(/\r\n/g, '\n');

test('every reset runs each time, even after one throws', () => {
  const err = console.error;
  console.error = () => {};
  try {
    const ran = [];
    onUserChange(() => ran.push('a'));
    onUserChange(() => { throw new Error('boom'); });
    onUserChange(() => ran.push('c'));
    runUserResets();
    runUserResets();
    assert.deepEqual(ran, ['a', 'c', 'a', 'c']);
  } finally {
    console.error = err;
  }
});

test('the store runs the resets first thing when the signed-in person changes', () => {
  assert.match(code('store.js'), /export function setUser\(user\) \{\n\s*runUserResets\(\);/);
});

test('the family box and class recipe pages forget the last person', () => {
  const fam = code('views/family_box.js');
  const reset = fam.slice(fam.indexOf('onUserChange(() => {'), fam.indexOf('function loadOthers('));
  for (const part of ['watch(null)', 'watchMine(null)', 'Object.assign(queue,', 'opened.clear()', 'openedWaiting.clear()', 'others.clear()']) {
    assert.ok(reset.includes(part), part);
  }
  const grp = code('views/group_recipe.js');
  const greset = grp.slice(grp.indexOf('onUserChange(() => {'), grp.indexOf('function watchVotes('));
  for (const part of ['mine.unsub?.()', 'marks: NO_MARKS', 'votes.unsub?.()', 'shared.clear()']) {
    assert.ok(greset.includes(part), part);
  }
});
