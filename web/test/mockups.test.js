// The hidden mockup gallery (#/mockups: src/mockups.js, views/mockups.js): who sees it (the server decides; anyone it
// refuses sees "Not found"), the grouping and version order, sending and reading feedback, and the viewer's zoom math.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { WORDS, VERDICTS, statusChip, newestFirst, dateLabel, whenLabel, versionChip, groupMockups, stepVersion,
  feedbackRequest, errorKind, zoomAt, clampView, swipeStep, makeMockupsModel, MAX_ZOOM } from '../src/mockups.js';

const LIST = {
  ok: true, role: 'reviewer', me: { firstName: 'Riley' },
  screens: [
    { id: 'plan-quick-add', title: 'Plan quick add', status: 'approved', statusBy: 'Todd', statusAt: '2026-12-02T10:00:00Z' },
    { id: 'recipes-tab', title: 'Recipes tab', status: 'open' },
    { id: 'cook-mode', title: 'Cook mode', status: 'open' },
  ],
  versions: [
    { id: 'recipes-tab--v10', screen: 'recipes-tab', version: 'v10', title: 'Ten', createdAt: '2026-12-03T09:00:00Z' },
    { id: 'recipes-tab--v9', screen: 'recipes-tab', version: 'v9', title: 'Nine', createdAt: '2026-12-03T09:00:00Z' },
    { id: 'recipes-tab--v1', screen: 'recipes-tab', version: 'v1', title: 'One', createdAt: '2026-12-01T09:00:00Z' },
    { id: 'plan-quick-add--v1', screen: 'plan-quick-add', version: 'v1', title: 'Plan', createdAt: '2026-12-03T11:00:00Z' },
    { id: 'orphan--v1', screen: 'orphan', version: 'v1', title: 'No screen doc', createdAt: '2026-11-30T09:00:00Z' },
  ],
  feedback: [
    { id: 'f3', mockupId: 'recipes-tab--v10', firstName: 'Todd', verdict: 'good', comment: '', at: '2026-12-03T12:00:00Z', mine: false },
    { id: 'f2', mockupId: 'recipes-tab--v10', firstName: 'Riley', verdict: 'change', comment: 'Bigger +', at: '2026-12-03T10:00:00Z', mine: true },
    { id: 'f1', mockupId: 'recipes-tab--v1', firstName: 'Riley', verdict: null, comment: 'Hmm', at: '2026-12-01T10:00:00Z', mine: true },
  ],
};

/** A fake firebase call: answers from [routes] by step, records what was asked. */
function fakeCall(routes) {
  const asked = [];
  const fn = async (name, data) => {
    asked.push([name, data]);
    const r = routes[data.step];
    if (r instanceof Error) throw r;
    return typeof r === 'function' ? r(data) : r;
  };
  fn.asked = asked;
  return fn;
}
const err = (code, message = '') => Object.assign(new Error(message), { code });

test('the gate: anyone the server refuses sees "Not found"; a network failure is not "Not found"', async () => {
  for (const code of ['functions/not-found', 'functions/permission-denied', 'functions/unauthenticated']) {
    const m = makeMockupsModel(fakeCall({ list: err(code) }));
    assert.equal(await m.load(), 'notfound', code);
    assert.deepEqual(m.groups, []);
  }
  const down = makeMockupsModel(fakeCall({ list: err('functions/unavailable') }));
  assert.equal(await down.load(), 'failed');
  const ok = makeMockupsModel(fakeCall({ list: LIST }));
  assert.equal(await ok.load(), 'ready');
  assert.equal(ok.role, 'reviewer');
  assert.equal(makeMockupsModel(fakeCall({ list: { ...LIST, role: 'owner' } })).role, null);
  assert.equal(WORDS.notFoundTitle, 'Not found');
});

test('the page is not in the nav, and the not-found page names nothing', () => {
  const app = readFileSync(new URL('../src/app.js', import.meta.url), 'utf8');
  const nav = /const NAV = \[([\s\S]*?)\];/.exec(app)[1];
  assert.doesNotMatch(nav, /mockup/i);
  assert.match(app, /mockups: \(\) => renderMockups\(main, r\.arg\)/);
  const view = readFileSync(new URL('../src/views/mockups.js', import.meta.url), 'utf8');
  const nf = /function notFound\(page\) \{([\s\S]*?)\n\}/.exec(view)[1];
  assert.doesNotMatch(nf, /mockup|owner|review/i);
  // Server text is only ever text in this page (no innerHTML, no links built from server values but our own route).
  assert.doesNotMatch(view, /innerHTML|insertAdjacentHTML|outerHTML/);
});

test('grouped by screen: open screens first, newest version first ("v10" before "v9" at the same time)', async () => {
  const m = makeMockupsModel(fakeCall({ list: LIST }));
  await m.load();
  assert.deepEqual(m.groups.map((g) => [g.id, g.status]), [['recipes-tab', 'open'], ['orphan', 'open'], ['plan-quick-add', 'approved']],
    'cook-mode has no versions; an orphan version still shows; approved last');
  const r = m.groups[0];
  assert.deepEqual(r.versions.map((v) => v.version), ['v10', 'v9', 'v1']);
  assert.equal(r.latestAt, '2026-12-03T09:00:00Z');
  assert.deepEqual(r.versions[0].feedback.map((f) => f.id), ['f2', 'f3'], 'feedback in the order it was said');
  assert.deepEqual(r.versions[0].counts, { good: 1, change: 1 });
  assert.deepEqual(r.versions[2].counts, { good: 0, change: 0 });
  assert.equal(m.groups[2].statusBy, 'Todd');
  assert.ok(newestFirst({ createdAt: '2026-12-02T00:00:00Z' }, { createdAt: '2026-12-01T00:00:00Z' }) < 0);
  assert.deepEqual(groupMockups({}), []);
});

test('versions: labels, dates and stepping between them (newest first: +1 older, -1 newer)', () => {
  const vs = [{ id: 'a' }, { id: 'b' }, { id: 'c' }];
  assert.equal(stepVersion(vs, 'a', 1), 'b');
  assert.equal(stepVersion(vs, 'c', 1), null);
  assert.equal(stepVersion(vs, 'b', -1), 'a');
  assert.equal(stepVersion(vs, 'a', -1), null);
  assert.equal(stepVersion(vs, 'zz', 1), null);
  assert.equal(dateLabel('2026-12-03T09:00:00Z', 'en-US', 'UTC'), 'Dec 3, 2026');
  assert.equal(dateLabel(null), '');
  assert.equal(whenLabel('2026-12-03T15:04:00Z', 'en-US', 'UTC'), 'Dec 3, 2026, 3:04 PM');
  assert.equal(whenLabel(null), 'just now');
  assert.equal(versionChip({ version: 'v2', createdAt: '2026-12-03T09:00:00Z' }, 'en-US', 'UTC'), 'v2 · Dec 3, 2026');
  assert.deepEqual(statusChip('approved'), { label: 'Approved (locked)', cls: 'approved' });
  assert.deepEqual(statusChip('open'), { label: 'Open', cls: 'open' });
  assert.deepEqual(statusChip(undefined), { label: 'Open', cls: 'open' });
  assert.equal(VERDICTS.good, '👍 Looks good');
  assert.equal(VERDICTS.change, '✏️ Needs changes');
});

test('feedback: checked before sending, sent as asked, then read back in its version', async () => {
  assert.equal(feedbackRequest({ id: 'x--v1' }).ok, false);
  assert.equal(feedbackRequest({ id: 'x--v1', comment: '   ' }).ok, false);
  assert.equal(feedbackRequest({ id: 'x--v1', verdict: 'meh' }).ok, false);
  assert.deepEqual(feedbackRequest({ id: 'x--v1', verdict: 'good' }).data, { step: 'feedback', id: 'x--v1', verdict: 'good', comment: '' });
  assert.equal(feedbackRequest({ id: 'x--v1', comment: 'y'.repeat(3000) }).data.comment.length, 1000);

  const call = fakeCall({ list: LIST, feedback: (d) => ({ ok: true, feedback: { id: 'f9', mockupId: d.id, firstName: 'Riley', verdict: d.verdict,
    comment: d.comment, at: '2026-12-03T13:00:00Z', mine: true } }) });
  const m = makeMockupsModel(call);
  await m.load();
  const r = await m.send({ id: 'recipes-tab--v9', verdict: 'change', comment: '  Move the filter chips up  ' });
  assert.equal(r.ok, true);
  assert.deepEqual(call.asked.at(-1), ['mockupReview', { step: 'feedback', id: 'recipes-tab--v9', verdict: 'change', comment: 'Move the filter chips up' }]);
  const v9 = m.groups[0].versions.find((v) => v.id === 'recipes-tab--v9');
  assert.deepEqual(v9.feedback.map((f) => [f.firstName, f.verdict, f.comment, f.mine]), [['Riley', 'change', 'Move the filter chips up', true]]);
  assert.deepEqual(v9.counts, { good: 0, change: 1 });
  assert.equal((await m.send({ id: 'recipes-tab--v9' })).kind, 'invalid', 'nothing to send: not asked');
  assert.equal(call.asked.filter(([, d]) => d.step === 'feedback').length, 1);
});

test('feedback on a screen approved meanwhile: says so and shows it locked; other failures say try again', async () => {
  const m = makeMockupsModel(fakeCall({ list: LIST, feedback: err('functions/failed-precondition', 'approved') }));
  await m.load();
  const r = await m.send({ id: 'recipes-tab--v10', verdict: 'good' });
  assert.deepEqual([r.ok, r.kind, r.reason], [false, 'locked', WORDS.lockedNow]);
  assert.equal(m.groups.find((g) => g.id === 'recipes-tab').status, 'approved');
  const n = makeMockupsModel(fakeCall({ list: LIST, feedback: err('functions/internal') }));
  await n.load();
  assert.equal((await n.send({ id: 'recipes-tab--v10', verdict: 'good' })).reason, WORDS.sendFailed);
  assert.equal(errorKind(err('functions/invalid-argument')), 'invalid');
  assert.equal(errorKind(new Error('offline')), 'failed');
});

test('owner: approve and reopen; images are asked for once; upload reloads the list', async () => {
  let n = 0;
  const call = fakeCall({ list: () => ({ ...LIST, role: 'owner' }), status: (d) => ({ ok: true, screen: { id: d.screen, status: d.status, statusBy: 'Todd' } }),
    image: (d) => { n++; return { ok: true, id: d.id, mime: 'image/png', data: 'iVBORw0KGgo=' }; },
    upload: () => ({ ok: true, id: 'recipes-tab--v11', replaced: false, reopened: false }) });
  const m = makeMockupsModel(call);
  await m.load();
  assert.equal(m.role, 'owner');
  await m.setStatus('recipes-tab', 'approved');
  assert.equal(m.groups.find((g) => g.id === 'recipes-tab').status, 'approved');
  await m.setStatus('recipes-tab', 'open');
  assert.equal(m.groups[0].id, 'recipes-tab');
  const [a, b] = await Promise.all([m.image('recipes-tab--v10'), m.image('recipes-tab--v10')]);
  assert.deepEqual(a, { mime: 'image/png', data: 'iVBORw0KGgo=' });
  assert.equal(a, b);
  assert.equal(n, 1);
  const lists = () => call.asked.filter(([, d]) => d.step === 'list').length;
  const before = lists();
  await m.upload({ screen: 'Recipes tab', version: 'v11', data: 'iVBORw0KGgo=' });
  assert.equal(lists(), before + 1);
});

test('a failed image ask can be retried', async () => {
  let fail = true;
  const m = makeMockupsModel(fakeCall({ image: () => { if (fail) throw err('functions/unavailable'); return { mime: 'image/png', data: 'x' }; } }));
  await assert.rejects(m.image('a--v1'));
  await new Promise((r) => setTimeout(r));
  fail = false;
  assert.deepEqual(await m.image('a--v1'), { mime: 'image/png', data: 'x' });
});

test('viewer: zoom keeps the point under the fingers, panning stays on the picture, swipes step versions', () => {
  const v = zoomAt({ scale: 1, tx: 0, ty: 0 }, 2, 100, 50);
  assert.deepEqual(v, { scale: 2, tx: -100, ty: -50 }, 'the point at (100, 50) stays put');
  // The picture point under (100, 50) before and after: (p - t) / s.
  assert.deepEqual([(100 - v.tx) / v.scale, (50 - v.ty) / v.scale], [100, 50]);
  assert.equal(zoomAt({ scale: 1, tx: 0, ty: 0 }, 50, 0, 0).scale, MAX_ZOOM);
  assert.deepEqual(zoomAt({ scale: 2, tx: 10, ty: 10 }, 0.5, 0, 0).scale, 1);
  const img = { w: 300, h: 600 };
  const box = { w: 375, h: 700 };
  assert.deepEqual(clampView({ scale: 1, tx: 40, ty: 9 }, img, box), { scale: 1, tx: 0, ty: 0 }, 'not zoomed: centred');
  assert.deepEqual(clampView({ scale: 2, tx: 9999, ty: -9999 }, img, box), { scale: 2, tx: 112.5, ty: -250 });
  assert.equal(swipeStep(-120, 10), 1, 'swipe left = older');
  assert.equal(swipeStep(120, -5), -1, 'swipe right = newer');
  assert.equal(swipeStep(30, 0), 0, 'too short');
  assert.equal(swipeStep(-100, 90), 0, 'mostly vertical');
});
