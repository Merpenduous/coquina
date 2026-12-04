// lib/personName.js: the name the server writes for a family, friend group or Cooking Class member (and an invite's
// "from" name). The app's cases (coquina-app packages/core/test/account/personName.test.ts), word for word: keep the
// two in step. When an app checkout is at hand (COQUINA_CORE_DIR, web/.core or a coquina-app checkout beside this
// repo), its NO_NAME and maxLength are checked too. Fake names and addresses only.
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const P = require('../lib/personName');

const CASES = [
  ['Sam Example', 'Sam'],
  ['  Jo   Fakename  ', 'Jo'],
  ['José María', 'José'],
  ['Prince', 'Prince'],
  [null, P.NO_NAME],
  [undefined, P.NO_NAME],
  ['', P.NO_NAME],
  ['   ', P.NO_NAME],
  ['sam.example@example.com', P.NO_NAME],
  ['sam.example@example.com Example', P.NO_NAME],
  ['Sam sam@example.com', 'Sam'],
  ['x'.repeat(40), 'x'.repeat(30)],
];

test('first word of the sign-in name, cut to 30; no name or an @ -> "A Coquina cook"', () => {
  assert.equal(P.NO_NAME, 'A Coquina cook');
  for (const [given, want] of CASES) assert.deepEqual([given, P.firstName(given)], [given, want]);
  assert.equal(P.firstName(null, 'A member'), 'A member');
});

test('a token: its name only, never its email', () => {
  assert.equal(P.nameOfToken({ name: 'Ann Fakename', email: 'ann.fakename@example.com' }), 'Ann');
  assert.equal(P.nameOfToken({ email: 'cat.fakename@example.com' }), P.NO_NAME);
  assert.equal(P.nameOfToken({ name: '  ', email: 'cat.fakename@example.com' }), P.NO_NAME);
  assert.equal(P.nameOfToken({ name: 'cat.fakename@example.com', email: 'cat.fakename@example.com' }), P.NO_NAME);
  assert.equal(P.nameOfToken({}), P.NO_NAME);
  assert.equal(P.nameOfToken(undefined), P.NO_NAME);
  // The member-name rules allow 1..60 characters.
  for (const [given] of CASES) { const n = P.nameOfToken({ name: given }); assert.ok(n.length >= 1 && n.length <= 60); }
});

test('no callable makes a name out of an email address', () => {
  const dir = path.join(__dirname, '..');
  for (const f of ['families.js', 'groups.js', 'invites.js', 'owners.js']) {
    const s = fs.readFileSync(path.join(dir, f), 'utf8');
    assert.doesNotMatch(s, /email\.split\(\s*['"]@['"]\s*\)/, f);
  }
});

test('same NO_NAME and length as the app (when a coquina-app checkout is found)', (t) => {
  const root = path.join(__dirname, '..', '..', '..');
  const f = [process.env.COQUINA_CORE_DIR, path.join(root, 'web', '.core', 'packages', 'core'), path.join(root, '..', 'coquina-app', 'packages', 'core')]
    .filter(Boolean).map((d) => path.join(d, 'src', 'account', 'personName.ts')).find((p) => fs.existsSync(p));
  if (!f) { t.skip('no coquina-app checkout with account/personName.ts'); return; }
  const src = fs.readFileSync(f, 'utf8');
  assert.match(src, new RegExp(`export const NO_NAME = '${P.NO_NAME}';`));
  assert.match(src, new RegExp(`maxLength: ${P.MAX_LENGTH},`));
});
