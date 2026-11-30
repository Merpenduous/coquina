import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  parseAdvancedOff, encodeAdvancedOff, advancedSettings, actionsLine, familyOwner, ownerTurnedOff, ADVANCED_FEATURES,
} from '../src/model.js';

test('advanced off list: parse ignores unknown names, encode keeps the app order', () => {
  assert.deepEqual([...parseAdvancedOff('snap, cleanUp,laser')], ['snap', 'cleanUp']);
  assert.equal(encodeAdvancedOff(new Set(['snap', 'cleanUp'])), 'cleanUp,snap');
  assert.equal(encodeAdvancedOff(new Set()), '');
  assert.equal(ADVANCED_FEATURES.length, 6);
});

test('account switches: a missing doc is everything on', () => {
  assert.deepEqual(advancedSettings(null), { enabled: true, off: new Set() });
  assert.deepEqual(advancedSettings({ enabled: false, off: 'adapt' }), { enabled: false, off: new Set(['adapt']) });
  assert.equal(advancedSettings({ enabled: true }).enabled, true);
});

test('actionsLine words getQuota the way the app does', () => {
  assert.equal(actionsLine(null), 'Checking…');
  assert.equal(actionsLine(null, true), "Couldn't check just now");
  assert.equal(actionsLine({ plus: true, source: 'family', balance: 0 }), 'Unlimited through your family');
  assert.equal(actionsLine({ plus: false, source: null, balance: 1 }), '1 action left');
  assert.equal(actionsLine({ plus: false, source: null, balance: 175 }), '175 actions left');
  assert.equal(actionsLine({ plus: false, source: null, balance: 0 }), '0 actions left');
  assert.equal(actionsLine({ plus: true, source: 'play', balance: 3 }), '3 actions left');
  assert.equal(actionsLine({ plus: false }), 'Not on sale yet');
});

test('familyOwner and ownerTurnedOff match the server', () => {
  const f = { createdBy: 'a', members: { a: { joinedAt: { seconds: 1 } }, b: { joinedAt: { seconds: 2 } } }, advancedOffUids: ['b'] };
  assert.equal(familyOwner(f), 'a');
  assert.equal(familyOwner({ ...f, createdBy: 'gone' }), 'a');
  assert.equal(familyOwner({ members: { c: { joinedAt: { seconds: 9 } }, b: { joinedAt: { seconds: 3 } } } }), 'b');
  assert.equal(familyOwner({ members: {} }), null);
  assert.equal(ownerTurnedOff(f, 'b'), true);
  assert.equal(ownerTurnedOff(f, 'a'), false);
  assert.equal(ownerTurnedOff({ ...f, advancedOffUids: [] }, 'b'), false);
  assert.equal(ownerTurnedOff(null, 'b'), false);
});
