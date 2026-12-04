// The name others see for the signed-in person (src/person_name.js, the app's core PersonNames): first name from the
// sign-in, or "A Coquina cook"; never any part of the email address. The group, box, Copy to and meal train views use
// it for member, sharer and volunteer names. Fake names and addresses only.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readdirSync, readFileSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { bundle, coreTest, web } from './core.js';

const mod = () => bundle("export * from './src/person_name.js'; export { NO_NAME, PersonNames } from '@coquina/core-src/account/personName';");

coreTest('first name from the sign-in; no name or an @ -> "A Coquina cook"; never the email', async () => {
  const { nameForOthers, NO_NAME } = await mod();
  assert.equal(NO_NAME, 'A Coquina cook');
  assert.equal(nameForOthers({ displayName: 'Sam Example', email: 'sam.example@example.com' }), 'Sam');
  assert.equal(nameForOthers({ displayName: null, email: 'cat.fakename@example.com' }), NO_NAME);
  assert.equal(nameForOthers({ displayName: '   ', email: 'cat.fakename@example.com' }), NO_NAME);
  assert.equal(nameForOthers({ displayName: 'cat.fakename@example.com', email: 'cat.fakename@example.com' }), NO_NAME);
  assert.equal(nameForOthers({ email: 'cat.fakename@example.com' }), NO_NAME);
  assert.equal(nameForOthers(null), NO_NAME);
  assert.equal(nameForOthers({ displayName: 'x'.repeat(40) }), 'x'.repeat(30));
});

/** Every .js file under web/src. */
function sources(dir = join(web, 'src')) {
  return readdirSync(dir).flatMap((n) => {
    const p = join(dir, n);
    return statSync(p).isDirectory() ? sources(p) : p.endsWith('.js') ? [p] : [];
  });
}

test('no website code makes a name out of an email address', () => {
  const offenders = sources().filter((p) => /email\??\.split\(\s*['"]@['"]\s*\)|email\??\.(?:substring|slice)\(\s*0\s*,\s*[^)]*indexOf\(\s*['"]@/.test(readFileSync(p, 'utf8')));
  assert.deepEqual(offenders, []);
});

test('the views that write a name for others use nameForOthers', () => {
  for (const f of ['views/groups.js', 'views/box.js', 'views/copy_to.js', 'views/mealtrain.js']) {
    const s = readFileSync(join(web, 'src', f), 'utf8');
    assert.match(s, /nameForOthers\(state\.user\)/, f);
    assert.doesNotMatch(s, /state\.user\?\.email/, f);
  }
});
