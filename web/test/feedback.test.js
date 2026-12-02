// Website feedback must match firestore.rules feedbackOk (exact keys, sizes) and the app's limits.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { feedbackPayload, LIMITS, webVersionText } from '../src/feedback.js';

const user = { uid: 'u1', email: 'a@example.com' };
const browser = { device: 'Chrome (website)', os: 'Windows' };

test('builds the exact key set the rules accept (createdAt added by the sender)', () => {
  const p = feedbackPayload({ type: 'bug', message: '  It broke  ', screen: 'plan', includeScreen: true, user, browser });
  assert.deepEqual(Object.keys(p).sort(), ['appVersion', 'device', 'email', 'message', 'os', 'screen', 'status', 'type', 'uid'].sort());
  assert.equal(p.message, 'It broke');
  assert.equal(p.status, 'new');
  assert.equal(p.uid, 'u1');
  assert.equal(p.email, 'a@example.com');
  assert.equal(p.screen, 'plan');
  assert.equal(p.appVersion, 'web');
});

test('refuses blank, too long, or unknown type', () => {
  assert.equal(feedbackPayload({ type: 'idea', message: '   ', user, browser }), null);
  assert.equal(feedbackPayload({ type: 'idea', message: 'x'.repeat(LIMITS.message + 1), user, browser }), null);
  assert.equal(feedbackPayload({ type: 'praise', message: 'hi', user, browser }), null);
  assert.ok(feedbackPayload({ type: 'idea', message: 'x'.repeat(LIMITS.message), user, browser }));
});

test('screen left out on request; long fields clipped to the rules sizes; no email means null', () => {
  const p = feedbackPayload({ type: 'other', message: 'hi', screen: 'box', includeScreen: false, user: { uid: 'u2' },
    browser: { device: 'd'.repeat(300), os: 'o'.repeat(300) } });
  assert.equal(p.screen, '');
  assert.equal(p.device.length, LIMITS.device);
  assert.equal(p.os.length, LIMITS.os);
  assert.equal(p.email, null);
});

test('names the website build it came from, as the app names its update (Todd, 2026-12-02)', () => {
  const p = feedbackPayload({ type: 'bug', message: 'It broke', screen: 'plan', includeScreen: true, user, browser, build: 202612021530 });
  assert.equal(p.appVersion, 'web · build 202612021530');
  assert.ok(p.appVersion.length <= LIMITS.appVersion);
  // Same field, so the rules' key set is unchanged.
  assert.deepEqual(Object.keys(p).sort(), ['appVersion', 'device', 'email', 'message', 'os', 'screen', 'status', 'type', 'uid'].sort());
  // No stamp (an old build, or a test page): "web", as before.
  for (const b of [null, undefined, 0, -1, 1.5, '202612021530']) assert.equal(webVersionText(b), 'web');
});
