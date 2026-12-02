// Family sync window (2026-12-02, AI economics review): 12 months after the family's last pack purchase by anyone,
// a reminder 30 days before, and a pause that deletes nothing. The same words as the app's core FamilySyncStatus.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { familySyncNote, familySyncsNow, syncUntilMs, syncDate, FAMILY_SYNC_MONTHS, FAMILY_SYNC_REMIND_DAYS } from '../src/model.js';

const DAY = 24 * 60 * 60 * 1000;
const NOW = Date.parse('2027-06-01T12:00:00Z');
const at = (ms) => ({ seconds: Math.floor(ms / 1000) });

test('constants and dates', () => {
  assert.equal(FAMILY_SYNC_MONTHS, 12);
  assert.equal(FAMILY_SYNC_REMIND_DAYS, 30);
  assert.equal(syncDate(Date.parse('2028-03-03T23:00:00Z')), 'March 3, 2028');
  assert.equal(syncUntilMs({ syncUntil: { toMillis: () => 5 } }), 5);
  assert.equal(syncUntilMs({ syncUntil: at(10000) }), 10000);
  assert.equal(syncUntilMs({ syncUntil: null }), null);
  assert.equal(syncUntilMs(null), null);
});

test('on, with the date; a reminder in the last 30 days; paused after; never; no end date', () => {
  const on = { entitled: true, syncUntil: at(Date.parse('2028-01-01T00:00:00Z')) };
  assert.deepEqual(familySyncNote(on, NOW), { kind: 'on', text: 'Sync on until January 1, 2028. Any pack purchase by anyone in the family extends it.' });
  assert.equal(familySyncsNow(on, NOW), true);
  const soon = { entitled: true, syncUntil: at(NOW + 20 * DAY) };
  assert.equal(familySyncNote(soon, NOW).kind, 'remind');
  assert.match(familySyncNote(soon, NOW).text, /^Family sync pauses on June 21, 2027\. Nothing will be deleted\./);
  // The doc still says entitled (nobody has opened the app since), but the date has passed: paused, nothing deleted.
  const over = { entitled: true, syncUntil: at(NOW - DAY) };
  assert.equal(familySyncsNow(over, NOW), false);
  assert.equal(familySyncNote(over, NOW).kind, 'paused');
  assert.match(familySyncNote(over, NOW).text, /Nothing was deleted/);
  assert.equal(familySyncNote({ entitled: false, syncUntil: at(NOW - DAY) }, NOW).kind, 'paused');
  assert.equal(familySyncNote({ entitled: false }, NOW).kind, 'never');
  assert.match(familySyncNote({ entitled: false }, NOW).text, /for 12 months after anyone in it buys a feature pack/);
  assert.deepEqual(familySyncNote({ entitled: true }, NOW), { kind: 'none', text: null });
  assert.equal(familySyncsNow({ entitled: true }, NOW), true, 'no end date (the allowlist): syncs');
  assert.equal(familySyncsNow(null, NOW), false);
  for (const f of [on, soon, over, { entitled: false }]) assert.doesNotMatch(familySyncNote(f, NOW).text, /unlimited/i);
});
