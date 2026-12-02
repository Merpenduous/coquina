// The owner-only feedback digest page (views/digest.js, digest_view.js): the order, the words, and text-only output.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { SECTIONS, itemMeta, plain, severityWord, flagWords, countWord, statTiles, platformLine, costLine, sectionsOf, isDay } from '../src/digest_view.js';

test('urgent bugs come first, then other bugs, requests, questions, praise', () => {
  assert.deepEqual(SECTIONS.map(([k]) => k), ['urgent', 'bugs', 'requests', 'questions', 'praise']);
  const d = { praise: [{ label: 'p', count: 1 }], urgent: [{ label: 'u', count: 2 }], requests: [], questions: [{ label: 'q', count: 1 }] };
  assert.deepEqual(sectionsOf(d).map((s) => s.key), ['urgent', 'questions', 'praise'], 'empty sections are left out');
  assert.deepEqual(sectionsOf(null), []);
});

test('the words', () => {
  assert.equal(countWord({ category: 'idea', count: 7 }), '7 people asked for this');
  assert.equal(countWord({ category: 'idea', count: 1 }), '1 person asked for this');
  assert.equal(countWord({ category: 'bug', count: 2 }), '2 reports');
  assert.equal(countWord({ category: 'question', count: 3 }), '3 people asked');
  assert.equal(severityWord('crash'), 'Crash');
  assert.equal(severityWord('broken_feature'), 'Broken feature');
  assert.equal(severityWord('<b>'), '');
  assert.deepEqual(flagWords(['instructions', 'money', 'other']).length, 2);
  assert.deepEqual(statTiles({ items: 14, urgent: 2 }).slice(0, 2), [['Items', 14], ['Urgent bugs', 2]]);
  assert.equal(platformLine({ platforms: ['Android', 'web'], versions: ['2.0.0 (1013) · update 12.02.26.9a', 'web · build 121'] }),
    'Android · 2.0.0 (1013) · update 12.02.26.9a; web · build 121', '"web" is in its version already');
  assert.equal(platformLine({ platforms: ['iOS', 'Android'], versions: ['2.0.0 (1013)'] }), 'iOS, Android · 2.0.0 (1013)');
  assert.equal(platformLine({ platforms: ['web'], versions: ['web · build 121'] }), 'web · build 121');
  assert.equal(itemMeta({ ref: 'abc', platform: 'web', appVersion: 'web · build 121' }), 'Feedback abc · web · build 121');
  assert.equal(itemMeta({ ref: 'abc', platform: 'iOS', appVersion: '2.0.0 (1013)' }), 'Feedback abc · iOS · 2.0.0 (1013)');
  assert.equal(costLine({ cost: { dollars: 0.0123, savedDollars: 0.0123 } }), 'Cost $0.0123 (batching saved $0.0123)');
  assert.equal(costLine({}), 'Cost $0.0000');
  assert.equal(isDay('2026-12-03'), true);
  assert.equal(isDay('../x'), false);
});

test('digest text is only ever text: capped strings, no HTML anywhere in the page', () => {
  assert.equal(plain({ toString: () => 'x' }), 'x');
  assert.equal(plain(null), '');
  assert.equal(plain('a'.repeat(5000)).length, 2000);
  const view = readFileSync(new URL('../src/views/digest.js', import.meta.url), 'utf8');
  assert.doesNotMatch(view, /innerHTML|outerHTML|insertAdjacentHTML|document\.write/);
  // Nothing in a digest becomes a link: the only hrefs are the page's stylesheet and its own day links.
  assert.deepEqual([...view.matchAll(/href: ('[^']*'|`[^`]*`|[^\s,]+)/g)].map((m) => m[1].trim()), ["'/digest.css'", '`#/digest/${encodeURIComponent(x.day)}`']);
});
