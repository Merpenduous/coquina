// The website's recent searches follow the phone's rules (coquina-app recentSearches.ts).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  RECENT_SEARCHES_MAX, addRecent, removeRecent, decodeRecent, recentSearches, noteRecentSearch, forgetRecentSearch, clearRecentSearches,
} from '../src/recent_searches.js';

const memory = () => {
  const m = new Map();
  return { getItem: (k) => (m.has(k) ? m.get(k) : null), setItem: (k, v) => m.set(k, String(v)), removeItem: (k) => m.delete(k), m };
};

test('newest on top, an earlier copy in any case dropped, spaces folded, short ones ignored', () => {
  let list = [];
  list = addRecent(list, 'chicken');
  list = addRecent(list, 'soup');
  list = addRecent(list, '  Chicken ');
  assert.deepEqual(list, ['Chicken', 'soup']);
  assert.deepEqual(addRecent([], 'x'), []);
  assert.deepEqual(addRecent([], 'green   beans'), ['green beans']);
});

test('keeps at most the max, removes one, reads junk as empty', () => {
  let list = [];
  for (let i = 0; i < 20; i++) list = addRecent(list, `term ${i}`);
  assert.equal(list.length, RECENT_SEARCHES_MAX);
  assert.equal(list[0], 'term 19');
  assert.deepEqual(removeRecent(['Soup', 'tacos'], 'soup'), ['tacos']);
  assert.deepEqual(decodeRecent('{bad'), []);
  assert.deepEqual(decodeRecent('["ok", 3, ""]'), ['ok']);
});

test('stored per account in this browser', () => {
  const s = memory();
  noteRecentSearch('u1', 'tacos', s);
  noteRecentSearch('u1', 'soup', s);
  noteRecentSearch('u2', 'cake', s);
  assert.deepEqual(recentSearches('u1', s), ['soup', 'tacos']);
  assert.deepEqual(recentSearches('u2', s), ['cake']);
  forgetRecentSearch('u1', 'SOUP', s);
  assert.deepEqual(recentSearches('u1', s), ['tacos']);
  clearRecentSearches('u1', s);
  assert.deepEqual(recentSearches('u1', s), []);
  assert.equal(s.m.has('coquina.recentSearches.u1'), false);
});
