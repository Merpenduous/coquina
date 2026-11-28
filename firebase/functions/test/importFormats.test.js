// Security review (1.0.38): shared import formats may not carry patterns that can hang every phone's import.
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { regexOk, cleanMapping } = require('../lib/importFormats');

test('patterns that can backtrack forever are refused; ordinary ones pass', () => {
  const refused = ['(a+)+$', '(\\w*)*x', '(?:ab+)+', '(x+){3}', '(a)\\1', '(?<n>a)\\k<n>', '([a-z]+\\s?)+$'];
  const allowed = ['', '^Ingredients\\s*$', '(\\d+) cups', '^(\\w+)\\s+(\\w+)$', '(a|b){2,}c', '\\(a+\\)+',
    '^Serves:?\\s*(\\d+)', '^(?:Method|Directions)\\b'];
  for (const p of refused) assert.equal(regexOk(p), false, p);
  for (const p of allowed) assert.equal(regexOk(p), true, p);
});

test('a text mapping with a dangerous heading pattern is not stored', () => {
  const base = { formatName: 'Card', container: 'text', extensions: ['txt'], mustContain: ['Recipe:'],
    recordStart: '^Recipe:', ingredientsHeading: '^Ingredients', stepsHeading: '', fields: { title: '^Recipe:\\s*(.+)' } };
  assert.ok(cleanMapping(base));
  assert.equal(cleanMapping({ ...base, ingredientsHeading: '^(\\s*\\w+)+:$' }), null);
});
