// tools/feedback-mark.js and the archived filter in tools/feedback-digest.js (2026-11-26: shipped feedback is marked
// and archived). Pure parts only: no Firestore, never a real project.
'use strict';

const { describe, it } = require('node:test');
const assert = require('node:assert/strict');
const { parseMark } = require('../tools/feedback-mark');
const { isArchived } = require('../tools/feedback-digest');

describe('feedback-mark parseMark', () => {
  it('shipped: status, version and archived; never anything else', () => {
    const m = parseMark(['--project', 'recipe-14bb2', '--shipped', '1.0.16', 'abcDEF123', 'x_y-z']);
    assert.equal(m.ok, true);
    assert.deepEqual(m.ids, ['abcDEF123', 'x_y-z']);
    assert.deepEqual(m.fields, { status: 'shipped', shippedIn: '1.0.16', archived: true });
    assert.equal(m.stampField, 'shippedAt');
    assert.equal(m.dryRun, false);
  });

  it('closed with a reason, and --dry-run', () => {
    const m = parseMark(['--project', 'recipe-14bb2', '--closed', 'no action', '--dry-run', 'abc']);
    assert.deepEqual(m.fields, { status: 'closed', closedReason: 'no action', archived: true });
    assert.equal(m.stampField, 'closedAt');
    assert.equal(m.dryRun, true);
  });

  it('refuses unclear input', () => {
    assert.equal(parseMark(['--project', 'recipe-14bb2', 'abc']).ok, false); // neither flag
    assert.equal(parseMark(['--shipped', '1.0.16', '--closed', 'x', 'abc']).ok, false); // both
    assert.equal(parseMark(['--shipped', 'soon', 'abc']).ok, false); // not a version
    assert.equal(parseMark(['--shipped', '1.0.16']).ok, false); // no ids
    assert.equal(parseMark(['--shipped', '1.0.16', 'a/b']).ok, false); // a path, not an id
    assert.equal(parseMark(['--closed', '  ', 'abc']).ok, false); // empty reason
  });
});

describe('feedback-digest archived filter', () => {
  it('only archived: true counts as archived', () => {
    assert.equal(isArchived({ archived: true, status: 'shipped' }), true);
    assert.equal(isArchived({ status: 'shipped' }), false);
    assert.equal(isArchived({ archived: 'yes' }), false);
    assert.equal(isArchived(undefined), false);
  });
});
