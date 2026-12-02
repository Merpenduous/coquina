// One block list for the whole website (block_list.js): the recipe pages, Cooking Class boxes, group cookbooks, the
// Ideas board and Account > Blocked people all read the same list, so a block or an Unblock anywhere shows everywhere.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createBlockList, blockedSummary } from '../src/block_list.js';

const src = join(dirname(fileURLToPath(import.meta.url)), '..', 'src');
const read = (p) => readFileSync(join(src, p), 'utf8');

function fakeWatch() {
  const calls = [];
  const watch = (uid, onValue) => {
    const c = { uid, onValue, stopped: false };
    calls.push(c);
    return () => { c.stopped = true; };
  };
  return { calls, watch };
}

test('one listener per person: follows, updates, adds and removes, and every reader hears it', () => {
  const w = fakeWatch();
  const list = createBlockList(w.watch);
  const heard = [];
  list.onChange((m) => heard.push([...m.keys()]));
  list.follow('me');
  list.follow('me');
  assert.equal(w.calls.length, 1, 'following the same person again opens no second listener');
  w.calls[0].onValue(new Map([['ann', 'Ann']]));
  assert.equal(list.has('ann'), true);
  assert.equal(list.has(null), false);
  list.add('bob', 'Bob');
  assert.deepEqual([...list.map.keys()].sort(), ['ann', 'bob']);
  list.remove('ann');
  assert.deepEqual([...list.map.keys()], ['bob']);
  assert.deepEqual(heard, [['ann'], ['ann', 'bob'], ['bob']]);
});

test('a new person (or signing out) drops the old list and its listener; a late answer for them is ignored', () => {
  const w = fakeWatch();
  const list = createBlockList(w.watch);
  list.follow('me');
  w.calls[0].onValue(new Map([['ann', 'Ann']]));
  list.follow('you');
  assert.equal(w.calls[0].stopped, true);
  assert.equal(list.has('ann'), false);
  w.calls[0].onValue(new Map([['zed', 'Zed']]));
  assert.equal(list.has('zed'), false, "the old person's answer never lands on the new list");
  list.follow(null);
  assert.equal(w.calls[1].stopped, true);
  assert.equal(list.map.size, 0);
  assert.equal(w.calls.length, 2, 'signed out: no listener');
});

test('the summary line', () => {
  assert.equal(blockedSummary(0), "You haven't blocked anyone.");
  assert.equal(blockedSummary(1), '1 person. Their ideas and shared recipes are hidden.');
  assert.equal(blockedSummary(3), '3 people. Their ideas and shared recipes are hidden.');
});

test('the site has ONE block list and ONE Blocked people panel', () => {
  const safety = read('safety.js');
  const viewsSafety = read('views/safety.js');
  const account = read('views/account.js');
  // One store, one users/{uid}/blocked listener: safety.js makes it; the Ideas side re-exports that same object.
  assert.match(safety, /export const blocked = createBlockList\(watchBlocked\)/);
  assert.match(viewsSafety, /import \{ blocked, blockedNow \} from '\.\.\/safety\.js'/);
  assert.doesNotMatch(viewsSafety, /watchBlocked|createBlockList|export function blockedPanel|export const blocked\b/);
  // Hiding reads it: Cooking Class boxes / cookbooks and the class recipe page (isBlocked), and the Ideas board.
  assert.match(read('views/groups.js'), /from '\.\.\/safety\.js'/);
  assert.match(read('views/group_recipe.js'), /isBlocked/);
  assert.match(read('views/ideas.js'), /import \{ blocked[^}]*\} from '\.\/safety\.js'/);
  // Account shows exactly one panel.
  assert.equal((account.match(/blockedPeoplePanel\(\)/g) || []).length, 1);
  assert.doesNotMatch(account, /blockedPanel\(/);
  // Nothing else in src builds its own Blocked people panel or listener.
  for (const f of ['views/ideas.js', 'views/groups.js', 'views/group_recipe.js', 'views/account.js']) {
    assert.doesNotMatch(read(f), /watchBlocked|'Blocked people'/, f);
  }
});
