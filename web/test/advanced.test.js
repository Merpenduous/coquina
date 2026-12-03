import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  parseAdvancedOff, encodeAdvancedOff, advancedSettings, actionsLine, familyOwner, ownerTurnedOff, ADVANCED_FEATURES,
  STARTER_ACTIONS, STARTER_OFFER, starterFeatures, starterLine,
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
  assert.equal(actionsLine({ plus: true, source: 'family', balance: 0 }), 'Covered by your family');
  assert.equal(actionsLine({ plus: true, source: 'family' }), 'Covered by your family');
  assert.equal(actionsLine({ plus: true, source: 'family', balance: 75 }), 'Covered by your family · 75 bought actions saved for later');
  assert.equal(actionsLine({ plus: true, source: 'family', balance: 1 }), 'Covered by your family · 1 bought action saved for later');
  assert.equal(actionsLine({ plus: true, source: 'family', balance: 1240 }), 'Covered by your family · 1,240 bought actions saved for later');
  assert.equal(actionsLine({ plus: true, source: 'family', balance: 10, starterBalance: 10 }), 'Covered by your family');
  assert.equal(actionsLine({ plus: true, source: 'family', balance: 85, starterBalance: 10 }), 'Covered by your family · 75 bought actions saved for later');
  assert.equal(actionsLine({ plus: false, source: null, balance: 1 }), '1 action left');
  assert.equal(actionsLine({ plus: false, source: null, balance: 175 }), '175 actions left');
  assert.equal(actionsLine({ plus: false, source: null, balance: 75 }), '75 actions left');
  assert.equal(actionsLine({ plus: false, source: null, balance: 0 }), '0 actions left');
  assert.equal(actionsLine({ plus: true, source: 'play', balance: 3 }), '3 actions left');
  assert.equal(actionsLine({ plus: false }), 'Not on sale yet');
});

test('starter: the same words as the app (never unlimited)', () => {
  const kinds = ['simplify', 'organize', 'tidy', 'tidybatch', 'standardize', 'filecollections', 'compare'];
  assert.equal(STARTER_ACTIONS, 10);
  assert.equal(STARTER_OFFER, 'Every person gets 10 free actions to try, once, after signing in.');
  assert.deepEqual(starterFeatures(kinds), ['Clean up', 'Organize', 'File for me', 'Simplify', 'Standardize', 'Compare']);
  assert.equal(starterLine({ balance: 10, starterBalance: 10, starterKinds: kinds }),
    'These are free actions to try, for Clean up, Organize, File for me, Simplify, Standardize and Compare. Other features need a pack.');
  assert.equal(starterLine({ balance: 80, starterBalance: 3, starterKinds: ['simplify', 'adapt'] }),
    'Of these, 3 are free actions to try, for Simplify and Adapt. Other features need a pack.');
  assert.equal(starterLine({ balance: 1, starterBalance: 1, starterKinds: ['tidy'] }), 'This is a free action to try, for Clean up. Other features need a pack.');
  assert.equal(starterLine({ balance: 5, starterBalance: 0 }), null);
  assert.equal(starterLine({ balance: 5 }), null);
  assert.equal(starterLine(null), null);
  assert.equal(starterLine({ balance: 10, starterBalance: 10, starterKinds: [], starterPausedUntil: '2027-01-01' }),
    "Your 10 free actions are resting until January 1: this month's free allowance is used up. They don't expire.");
  for (const w of [STARTER_OFFER, starterLine({ balance: 10, starterBalance: 10, starterKinds: kinds })]) assert.doesNotMatch(w, /unlimited/i);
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
