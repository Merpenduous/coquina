// In-app invites on the website (2026-12-01): who can be invited, the email check, and the reply that never says
// whether an email has an account.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { invitablePeople, looksLikeEmail, emailInviteSent } from '../src/model.js';

test('invitablePeople: members of your other groups and your family, minus who is in and you, by name', () => {
  const groups = [
    { id: 'g2', members: { me: { name: 'Me' }, bob: { name: 'bob' }, cat: { name: 'Cat' } } },
    { id: 'g3', members: { dan: { name: 'Dan' }, bob: { name: 'Bob again' } } },
  ];
  const family = { members: { me: { name: 'Me' }, eve: { name: 'Eve' }, dan: {} } };
  assert.deepEqual(invitablePeople(groups, family, ['cat'], 'me'), [
    { uid: 'bob', name: 'bob' }, { uid: 'dan', name: 'Dan' }, { uid: 'eve', name: 'Eve' },
  ]);
  assert.deepEqual(invitablePeople([], null, [], 'me'), []);
});

test('looksLikeEmail and the reply', () => {
  assert.equal(looksLikeEmail(' ann@example.com '), true);
  for (const bad of ['', 'ann', 'ann@x', 'a b@x.com', null]) assert.equal(looksLikeEmail(bad), false, String(bad));
  assert.match(emailInviteSent('ann@example.com'), /^If ann@example\.com uses Coquina, they'll see your invite in the app\./);
});
