// Storage rules guard (review finding RO-2). deploy.yml now deploys storage.rules, so CI must prove they compile and
// are tested before a merge reaches production:
//  - with COQUINA_REQUIRE_STORAGE_EMULATOR=1 (ci.yml's emulator job) a missing Storage emulator FAILS here, instead of
//    storage.rules.test.js and feedbackImages.test.js silently skipping;
//  - the rules are loaded into the Storage emulator, which refuses rules that do not compile;
//  - every top-level path the rules allow anything on is named in at least one emulator test file.
'use strict';

const { describe, it } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { initializeTestEnvironment } = require('@firebase/rules-unit-testing');
const { PROJECT_ID, storageEmulator } = require('./helpers');

const RULES = fs.readFileSync(path.join(__dirname, '..', 'storage.rules'), 'utf8');

describe('storage.rules guard', () => {
  it('the Storage emulator is running when CI requires it', () => {
    if (process.env.COQUINA_REQUIRE_STORAGE_EMULATOR !== '1') return;
    assert.ok(storageEmulator(), 'FIREBASE_STORAGE_EMULATOR_HOST is not set: the Storage rules tests would skip. '
      + 'Run with firebase emulators:exec --only firestore,functions,auth,storage');
  });

  it('storage.rules compile (the emulator loads them)', { skip: storageEmulator() ? false : 'Storage emulator not running' }, async () => {
    const [host, port] = storageEmulator().split(':');
    const env = await initializeTestEnvironment({ projectId: PROJECT_ID, storage: { rules: RULES, host, port: Number(port) } });
    await env.cleanup();
  });

  it('every top-level path in storage.rules has an emulator test', () => {
    const tops = [...RULES.matchAll(/^\s{4}match \/([A-Za-z0-9_-]+)\//gm)].map((m) => m[1]);
    assert.ok(tops.length >= 2, `expected the users and feedbackImages paths, found ${tops.join(', ')}`);
    const tests = fs.readdirSync(__dirname).filter((f) => f.endsWith('.test.js') && f !== path.basename(__filename))
      .map((f) => fs.readFileSync(path.join(__dirname, f), 'utf8'))
      .filter((t) => t.includes('storage.rules'));
    for (const top of tops) {
      assert.ok(tests.some((t) => t.includes(`${top}/`)), `no emulator test loads storage.rules and uses the ${top}/ path`);
    }
  });
});
