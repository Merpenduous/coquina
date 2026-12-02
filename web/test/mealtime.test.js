// Open to the meal I'm about to cook on the website (src/mealtime.js, the app's core plan/mealtime.ts): what counts as
// opened by a link or a share, the pages that are "at rest", the switch and the once-per-window key per browser, and the
// Start cooking invite (wobbling, then still; carrying on across a re-draw).
import assert from 'node:assert/strict';
import { coreTest, load } from './core.js';

const memory = () => {
  const m = new Map();
  return { getItem: (k) => (m.has(k) ? m.get(k) : null), setItem: (k, v) => m.set(k, String(v)), removeItem: (k) => m.delete(k), m };
};
const blocked = { getItem: () => { throw new Error('blocked'); }, setItem: () => { throw new Error('blocked'); } };

coreTest('the tab pages are at rest; a recipe, Add, Account, a query or an invite are not', async () => {
  const { isRestRoute } = await load('mealtime.js');
  for (const h of ['', '#', '#/', '#/box', '#/plan', '#/pantry', '#/grocery', '#/groups', '#/familybox', '#/friends/f1', '#/grouprecipes/g1']) assert.equal(isRestRoute(h), true, h);
  for (const h of ['#/recipe/r1', '#/familybox/r1', '#/friends/f1/r1', '#/add', '#/add?url=x', '#/box?x=1', '#/account', '#/cookbook', '#/family/ABCD1234', '#/groups/join/ABCD1234', '#/planned/r1', '#/tidy', '#/digest'])
    assert.equal(isRestRoute(h), false, h);
});

coreTest('what opened the page: the front door or a tab page is normal; a share or any other link is not', async () => {
  const { landingLaunch } = await load('mealtime.js');
  assert.equal(landingLaunch({ path: '/', search: '', hash: '' }), 'normal');
  assert.equal(landingLaunch({ path: '/index.html', search: '', hash: '#/plan' }), 'normal');
  assert.equal(landingLaunch({ path: '/', search: '', hash: '#/familybox' }), 'normal');
  assert.equal(landingLaunch({ path: '/share', search: '?text=x', hash: '' }), 'share');
  assert.equal(landingLaunch({ path: '/family/ABCD1234', search: '', hash: '' }), 'link');
  assert.equal(landingLaunch({ path: '/join/ABCD1234', search: '', hash: '' }), 'link');
  assert.equal(landingLaunch({ path: '/', search: '', hash: '#/recipe/r1' }), 'link');
  assert.equal(landingLaunch({ path: '/', search: '', hash: '#/add?from=link&shared=x' }), 'link');
  assert.equal(landingLaunch({ path: '/', search: '?utm=x', hash: '' }), 'link');
  assert.equal(landingLaunch(null), 'normal');
});

coreTest('the switch: on by default, per browser; off stays off; blocked storage keeps it for the visit', async () => {
  const { mealtimeOn, setMealtimeOn, OPEN_KEY } = await load('mealtime.js');
  const s = memory();
  assert.equal(mealtimeOn(s), true);
  setMealtimeOn(false, s);
  assert.equal(s.m.get(OPEN_KEY), 'off');
  assert.equal(mealtimeOn(s), false);
  setMealtimeOn(true, s);
  assert.equal(mealtimeOn(s), true);
  setMealtimeOn(false, blocked);
  assert.equal(mealtimeOn(blocked), false);
  setMealtimeOn(true, blocked);
  assert.equal(mealtimeOn(blocked), true);
});

coreTest('once per meal window: the key is kept per account in this browser', async () => {
  const { shownFor, rememberShown, shownKeyFor, Mealtime } = await load('mealtime.js');
  const s = memory();
  assert.equal(shownFor('u1', s), null);
  rememberShown('u1', Mealtime.key(20424, 'DINNER'), s);
  assert.equal(s.m.get(shownKeyFor('u1')), '20424:DINNER');
  assert.equal(shownFor('u1', s), '20424:DINNER');
  assert.equal(shownFor('u2', s), null);
  rememberShown('u3', '20424:LUNCH', blocked);
  assert.equal(shownFor('u3', blocked), '20424:LUNCH');
});

coreTest("the website's plan documents through the app's rules (no kind, any case, its own meal reading)", async () => {
  const { Mealtime } = await load('mealtime.js');
  const ask = { enabled: true, launch: 'normal', midFlow: false, awayMs: null, epochDay: 20424, minuteOfDay: 17 * 60, lastShown: null };
  const docs = [
    { id: 'a', epochDay: 20424, title: 'Takeout', kind: 'NOTE', course: 'DINNER' },
    { id: 'b', epochDay: 20424, title: 'Chili', recipeId: 'chili' }, // an old document: no kind, no course
    { id: 'c', epochDay: 20424, title: 'Soup', kind: 'RECIPE', recipeId: 'soup', course: 'lunch' },
  ];
  assert.equal(Mealtime.decide({ ...ask, entries: docs }).recipeId, 'chili');
  assert.equal(Mealtime.decide({ ...ask, minuteOfDay: 12 * 60, entries: docs }).recipeId, 'soup');
  // The page's own reading of a document without a course (its recipe's meals).
  assert.equal(Mealtime.decide({ ...ask, minuteOfDay: 12 * 60, entries: [docs[1]], slotOf: () => 'LUNCH' }).recipeId, 'chili');
  assert.equal(Mealtime.decide({ ...ask, entries: [docs[0]] }).kind, 'plan');
  assert.equal(Mealtime.decide({ ...ask, launch: 'share', entries: docs }).kind, 'none');
});

coreTest('the invite: on its page only, wobbling three times then still, carrying on across a re-draw; leaving ends it', async () => {
  const m = await load('mealtime.js');
  const t0 = 1_000_000;
  m.setInvite('#/recipe/chili', 'DINNER', 'Chili', t0);
  assert.equal(m.inviteFor('#/recipe/other', t0), null);
  const first = m.inviteFor('#/recipe/chili', t0);
  assert.deepEqual(first, { slot: 'DINNER', meal: 'Dinner', title: 'Chili', wobbling: true, delayMs: m.WOBBLE_DELAY_MS });
  // Re-drawn 1.2 s in: the animation picks up where it was.
  assert.equal(m.inviteFor('#/recipe/chili', t0 + 1200).delayMs, m.WOBBLE_DELAY_MS - 1200);
  assert.equal(m.WOBBLE_TOTAL_MS, m.WOBBLE_DELAY_MS + 3 * m.WOBBLE_CYCLE_MS);
  assert.equal(m.inviteFor('#/recipe/chili', t0 + m.WOBBLE_TOTAL_MS - 1).wobbling, true);
  assert.equal(m.inviteFor('#/recipe/chili', t0 + m.WOBBLE_TOTAL_MS).wobbling, false);
  m.followRoute('#/recipe/chili');
  assert.notEqual(m.inviteFor('#/recipe/chili', t0), null);
  m.followRoute('#/box');
  assert.equal(m.inviteFor('#/recipe/chili', t0), null);
  m.setInvite('#/familybox/x', 'LUNCH', '', t0);
  m.clearInvite();
  assert.equal(m.inviteFor('#/familybox/x', t0), null);
});

coreTest('the words', async () => {
  const m = await load('mealtime.js');
  assert.equal(m.inviteText('Dinner'), "Dinner is on today's plan.");
  assert.equal(m.INVITE_BUTTON, 'Start cooking');
  assert.equal(m.inviteHint('Lunch'), 'Lunch is planned for now. Start cooking takes you to the ingredients.');
  assert.equal(m.Mealtime.SETTING_LABEL, "Open to the meal I'm about to cook");
  assert.equal(m.MEALTIME_AWAY_MS, 30 * 60 * 1000);
});
