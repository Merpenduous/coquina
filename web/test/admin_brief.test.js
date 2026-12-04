// The morning brief page (/admin/brief: src/admin_brief_view.js, src/admin_brief.js, public/admin/brief.html): anyone the
// server refuses (signed out, not the owner) sees a plain "Not available" page with nothing about what is here; the owner
// sees the brief top to bottom, each review with an editable draft, a live 350 counter and Post / Redraft / Skip; a card
// collapses with the result; the auto-reply switch asks first. The view is drawn here with a plain-object h().
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { WORDS, gateOf, counter, starsOf, safeLink, siteLink, resultLine, makeBriefModel, pageView, notAvailableView, MAX_CHARS }
  from '../src/admin_brief_view.js';
import worker, { ADMIN_HOME } from '../src/worker.js';

// ------------------------------------------------------------------------------------------------ a plain-object h()

const V = Symbol('v');
function h(sel, attrs, ...children) {
  if (attrs == null || typeof attrs !== 'object' || Array.isArray(attrs) || attrs[V]) {
    children.unshift(attrs);
    attrs = {};
  }
  return { [V]: true, sel, attrs, children: children.flat(Infinity).filter((c) => c != null && c !== false) };
}
const textOf = (n) => (n && n[V] ? n.children.map(textOf).join(' ') : String(n));
const all = (n, pred, out = []) => {
  if (n && n[V]) {
    if (pred(n)) out.push(n);
    n.children.forEach((c) => all(c, pred, out));
  }
  return out;
};
const bySel = (n, s) => all(n, (x) => x.sel.startsWith(s));
const button = (n, label) => all(n, (x) => x.sel.startsWith('button') && textOf(x).trim() === label)[0];

// ------------------------------------------------------------------------------------------------ a fake server

const SIG = '— Todd, Coquina';
const DRAFT = `Thank you for the kind review! Happy cooking. ${SIG}`;
const card = (id, extra = {}) => ({ id, store: 'play', storeName: 'Google Play', rating: 5, title: '', text: 'Lovely app for the family',
  appVersion: '1.6.1 (1061)', date: '2026-12-04T13:13:00.000Z', link: `https://play.google.com/store/apps/details?id=x&reviewId=${id}`,
  category: 'praise', escalations: [], edited: false, reason: 'waiting', why: 'automatic replies are off', draft: DRAFT, draftNote: null,
  problems: [], ...extra });
const BRIEF = () => ({
  ok: true, generatedAt: '2026-12-04T14:00:00.000Z', day: '2026-12-04', label: 'Dec 4',
  headline: 'Coquina morning brief: 4 need you, 1 auto-replied',
  needsYou: { count: 4, more: 0,
    reviews: [card('play_p2', { rating: 1, text: 'It crashes <script>alert(1)</script>', reason: 'escalated', why: '1 star', category: 'bug' }), card('play_p1')],
    feedback: { urgent: 2, headline: 'Feedback digest for Dec 4: 2 urgent bugs', url: 'https://coquina.cooking/#/digest' },
    spend: { percent: 86 } },
  posted: [{ id: 'appstore_a1', store: 'appstore', storeName: 'App Store', rating: 5, title: 'Nice', text: 'Love it', replyText: DRAFT,
    at: '2026-12-04T13:14:00.000Z', by: 'auto' }],
  autoPostedCount: 1,
  stars: { total: 3, byStars: [{ stars: 5, count: 2 }, { stars: 4, count: 0 }, { stars: 3, count: 0 }, { stars: 2, count: 0 }, { stars: 1, count: 1 }],
    perStore: [{ store: 'play', storeName: 'Google Play', count: 2 }, { store: 'appstore', storeName: 'App Store', count: 1 }], edited: 0, avg: 3.7 },
  feedback: { headline: 'Feedback digest for Dec 4: 2 urgent bugs', day: '2026-12-04', today: true, urgent: 2, items: 9, url: 'https://coquina.cooking/#/digest' },
  spend: { micros: 150e6, capMicros: 175e6, dollars: 150, capDollars: 175, percent: 86, warn: true },
  autoReply: { enabled: false, maxPerDay: 25, postedToday: 0 },
  lastRunAt: '2026-12-04T13:13:00.000Z', running: false, limits: { maxChars: 350, signature: SIG },
});
const err = (code) => Object.assign(new Error(code), { code });

function fakeCall(routes) {
  const asked = [];
  const fn = async (name, data) => {
    asked.push([name, data]);
    const r = typeof routes[name] === 'function' ? routes[name](data) : routes[name];
    if (r instanceof Error) throw r;
    return structuredClone(r);
  };
  fn.asked = asked;
  return fn;
}
const noop = { act() {}, typed() {}, askAuto() {}, cancelAuto() {}, setAuto() {}, retry() {} };

// ------------------------------------------------------------------------------------------------ not the owner

test('signed out or not the owner: "Not available", with nothing about the page and no data', async () => {
  for (const code of ['functions/unauthenticated', 'functions/permission-denied', 'functions/not-found']) {
    const m = makeBriefModel(fakeCall({ adminMorningBrief: err(code) }));
    assert.equal(await m.load(), 'notavailable', code);
    assert.equal(m.brief, null);
    const page = pageView(h, m, noop);
    assert.equal(textOf(page).replace(/\s+/g, ' ').trim(), 'Not available This page is not available. Go to Coquina');
  }
  // The same page, word for word, before anything is asked (the entry shows it signed out without calling the server).
  const fresh = makeBriefModel(fakeCall({}));
  fresh.status = 'notavailable';
  assert.deepEqual(textOf(pageView(h, fresh, noop)), textOf(notAvailableView(h)));
  const words = textOf(notAvailableView(h)).toLowerCase();
  for (const hint of ['brief', 'review', 'reply', 'admin', 'owner', 'sign in', 'todd', 'store']) assert.ok(!words.includes(hint), hint);
  assert.deepEqual(all(notAvailableView(h), (x) => x.attrs.href).map((x) => x.attrs.href), ['/']);
  // A network failure is not "Not available" (but names nothing either).
  const down = makeBriefModel(fakeCall({ adminMorningBrief: err('functions/unavailable') }));
  assert.equal(await down.load(), 'failed');
  assert.doesNotMatch(textOf(pageView(h, down, noop)), /brief|review/i);
  assert.equal(gateOf(err('internal')), 'failed');
});

test('the page is not linked from the app or the public site, not in the sitemap, and says noindex', () => {
  const html = readFileSync(new URL('../public/admin/brief.html', import.meta.url), 'utf8');
  assert.match(html, /<meta name="robots" content="noindex, nofollow">/);
  assert.match(html, /<title>Coquina<\/title>/, 'the tab names nothing');
  assert.doesNotMatch(html.replace(/\/admin\/brief\.(js|css)/g, ''), /brief|review|owner/i, 'the HTML itself names nothing');
  for (const f of ['../src/app.js', '../site/build_site.js', '../site/layout.js', '../public/index.html']) {
    assert.doesNotMatch(readFileSync(new URL(f, import.meta.url), 'utf8'), /\/admin/, f);
  }
  const view = readFileSync(new URL('../src/admin_brief_view.js', import.meta.url), 'utf8')
    + readFileSync(new URL('../src/admin_brief.js', import.meta.url), 'utf8');
  assert.doesNotMatch(view, /innerHTML|outerHTML|insertAdjacentHTML|document\.write/, 'review text only ever goes in as text');
  assert.doesNotMatch(view, /localStorage\.setItem|sessionStorage/, 'nothing kept in the browser');
});

test('the Worker: /admin opens /admin/brief; the page is never indexed or cached', async () => {
  assert.ok(ADMIN_HOME.test('/admin') && ADMIN_HOME.test('/admin/') && !ADMIN_HOME.test('/admin/brief') && !ADMIN_HOME.test('/administrator'));
  const seen = [];
  const ASSETS = { fetch: async (req) => {
    seen.push(new URL(req.url).pathname);
    return new Response('<!doctype html>brief', { headers: { 'Content-Type': 'text/html; charset=utf-8' } });
  } };
  for (const p of ['/admin', '/admin/']) {
    const res = await worker.fetch(new Request(`https://coquina.cooking${p}`), { ASSETS });
    assert.equal(res.status, 302, p);
    assert.equal(res.headers.get('Location'), 'https://coquina.cooking/admin/brief');
  }
  assert.deepEqual(seen, []);
  const page = await worker.fetch(new Request('https://coquina.cooking/admin/brief'), { ASSETS });
  assert.equal(page.status, 200);
  assert.equal(page.headers.get('X-Robots-Tag'), 'noindex, nofollow');
  assert.equal(page.headers.get('Cache-Control'), 'no-store');
  assert.match(page.headers.get('Content-Security-Policy'), /script-src 'self'/);
  const other = await worker.fetch(new Request('https://coquina.cooking/features'), { ASSETS });
  assert.equal(other.headers.get('X-Robots-Tag'), null);
});

// ------------------------------------------------------------------------------------------------ the owner

test('the brief top to bottom: Needs you, Replies posted, New reviews by stars, Feedback, AI spend, Auto-reply', async () => {
  const m = makeBriefModel(fakeCall({ adminMorningBrief: BRIEF() }));
  assert.equal(await m.load(), 'ready');
  const page = pageView(h, m, noop);
  assert.deepEqual(bySel(page, 'section.ab-section').map((s) => s.sel.split('#')[1]),
    ['ab-needs', 'ab-posted', 'ab-stars', 'ab-feedback', 'ab-spend', 'ab-autoreply']);
  const text = textOf(page);
  assert.match(text, /Morning brief/);
  assert.match(text, /Needs you \(4\)/);
  assert.match(text, /2 urgent bugs in today's feedback/);
  assert.match(text, /AI spend is at 86% of this month's ceiling/);
  assert.match(text, /Replies posted \(last 24 hours\)/);
  assert.match(text, /App Store · ★★★★★ · automatic/);
  assert.match(text, /\$150\.00 of \$175 this month \(86%\)/);
  assert.match(text, /Auto-reply: Off/);
  const [needs] = bySel(page, 'section.ab-section#ab-needs');
  const cards = bySel(needs, 'article.ab-card');
  assert.deepEqual(cards.map((c) => c.attrs['data-id']), ['play_p2', 'play_p1']);
  const c = cards[0];
  const t = textOf(c);
  assert.match(t, /Google Play · ★☆☆☆☆ · v1\.6\.1 \(1061\) · Dec 4, 7:13 AM · bug/);
  assert.match(t, /Escalated: {2}1 star/);
  assert.ok(c.children.some((x) => x[V] && x.children.includes('It crashes <script>alert(1)</script>')), 'review text as a text child');
  const [ta] = bySel(c, 'textarea');
  assert.equal(ta.attrs.value, DRAFT);
  assert.equal(textOf(bySel(c, 'p.ab-count')[0]), `${DRAFT.length}/350`);
  assert.deepEqual(bySel(c, 'button').map((b) => textOf(b)), ['Post', 'Redraft', 'Skip']);
  const [link] = all(c, (x) => x.sel === 'a');
  assert.equal(link.attrs.href, 'https://play.google.com/store/apps/details?id=x&reviewId=play_p2');
  assert.equal(link.attrs.rel, 'noopener noreferrer');
  // The feedback digest link is the site's own page.
  assert.ok(all(page, (x) => x.attrs.href === 'https://coquina.cooking/#/digest').length >= 1);
});

test('nothing waiting: "Nothing needs you."', async () => {
  const b = BRIEF();
  b.needsYou = { count: 0, more: 0, reviews: [], feedback: null, spend: null };
  b.posted = [];
  const m = makeBriefModel(fakeCall({ adminMorningBrief: b }));
  await m.load();
  const text = textOf(pageView(h, m, noop));
  assert.match(text, /Needs you \(0\) Nothing needs you\./);
  assert.match(text, /None in the last 24 hours\./);
});

test('the live counter: 350 characters, over is marked', () => {
  assert.deepEqual(counter('a'.repeat(350)), { text: '350/350', over: false });
  assert.deepEqual(counter('a'.repeat(351)), { text: '351/350', over: true });
  assert.deepEqual(counter(''), { text: '0/350', over: false });
  assert.equal(MAX_CHARS, 350);
  const m = makeBriefModel(fakeCall({}));
  m.cards.x = { status: 'open', text: '' };
  assert.deepEqual(m.typed('x', 'abc'), { text: '3/350', over: false });
  assert.equal(m.cards.x.text, 'abc', 'the edit is kept for Post and across redraws');
});

test('Post sends the edited text; the card collapses with the result', async () => {
  const call = fakeCall({ adminMorningBrief: BRIEF(), adminReviewAction: (d) => ({ ok: true, status: 'posted', text: d.text }) });
  const m = makeBriefModel(call);
  await m.load();
  m.typed('play_p1', `Thanks a lot! ${SIG}`);
  const c = await m.act('play_p1', 'post');
  assert.deepEqual(call.asked.at(-1), ['adminReviewAction', { id: 'play_p1', action: 'post', text: `Thanks a lot! ${SIG}` }]);
  assert.equal(c.status, 'done');
  const page = pageView(h, m, noop);
  const done = bySel(page, 'article.ab-card.done');
  assert.equal(done.length, 1);
  assert.match(textOf(done[0]), /Posted to Google Play\./);
  assert.equal(bySel(done[0], 'textarea').length, 0, 'collapsed');
  assert.equal(await m.act('play_p1', 'post'), c, 'a collapsed card does nothing more');
  assert.equal(call.asked.filter(([n]) => n === 'adminReviewAction').length, 1);
});

test('a reply the checks refuse stays open with why; a redraft replaces the text; Skip collapses', async () => {
  let n = 0;
  const call = fakeCall({ adminMorningBrief: BRIEF(), adminReviewAction: (d) => {
    n += 1;
    if (d.action === 'post') return { ok: false, reason: 'invalid', problems: ['a promise to ship, fix or add something'] };
    if (d.action === 'redraft') return { ok: true, status: 'redrafted', draft: `A fresh draft. ${SIG}`, problems: [] };
    return { ok: true, status: 'skipped' };
  } });
  const m = makeBriefModel(call);
  await m.load();
  m.typed('play_p2', `We will fix it soon! ${SIG}`);
  let c = await m.act('play_p2', 'post');
  assert.equal(c.status, 'open');
  let t = textOf(bySel(pageView(h, m, noop), 'article.ab-card')[0]);
  assert.match(t, /The checks: a promise to ship, fix or add something\./);
  assert.match(t, /Not posted: the reply did not pass the checks\./);
  c = await m.act('play_p2', 'redraft');
  assert.deepEqual([c.status, c.text, c.message], ['open', `A fresh draft. ${SIG}`, 'New draft.']);
  assert.equal(bySel(bySel(pageView(h, m, noop), 'article.ab-card')[0], 'textarea')[0].attrs.value, `A fresh draft. ${SIG}`);
  c = await m.act('play_p2', 'skip');
  assert.equal(c.status, 'done');
  t = textOf(bySel(pageView(h, m, noop), 'article.ab-card.done')[0]);
  assert.match(t, /Skipped: no reply\./);
  assert.equal(n, 3);
  // A failure of the connection keeps the card and says so.
  const down = makeBriefModel(fakeCall({ adminMorningBrief: BRIEF(), adminReviewAction: err('functions/unavailable') }));
  await down.load();
  const d = await down.act('play_p1', 'skip');
  assert.deepEqual([d.status, d.message], ['open', "Couldn't reach the server. Try again."]);
});

test('results: already posted, skipped or answered in the store', () => {
  assert.equal(resultLine({ ok: true, already: 'posted' }), 'Already posted.');
  assert.equal(resultLine({ ok: true, already: 'skipped' }), 'Already skipped.');
  assert.equal(resultLine({ ok: true, already: 'replied' }, 'App Store'), 'Already answered in App Store.');
  assert.equal(resultLine({ ok: true, status: 'posted' }, 'App Store'), 'Posted to App Store.');
});

test('Auto-reply: On/Off asks first, then writes the switch', async () => {
  let enabled = false;
  const call = fakeCall({ adminMorningBrief: BRIEF(), adminSetAutoReply: (d) => { enabled = d.enabled; return { ok: true, enabled }; } });
  const m = makeBriefModel(call);
  await m.load();
  let auto = bySel(pageView(h, m, noop), 'section.ab-section#ab-autoreply')[0];
  assert.ok(button(auto, 'Auto-reply: Off'));
  m.askAuto();
  auto = bySel(pageView(h, m, noop), 'section.ab-section#ab-autoreply')[0];
  assert.match(textOf(auto), /Turn automatic replies on\?.*up to 25 a day/);
  assert.ok(button(auto, 'Yes, turn it on'));
  assert.ok(button(auto, 'Cancel'));
  assert.equal(call.asked.filter(([nm]) => nm === 'adminSetAutoReply').length, 0, 'nothing written before the confirm');
  m.cancelAuto();
  assert.equal(m.auto.confirming, false);
  m.askAuto();
  assert.equal(await m.setAuto(), true);
  assert.deepEqual(call.asked.at(-1), ['adminSetAutoReply', { enabled: true }]);
  auto = bySel(pageView(h, m, noop), 'section.ab-section#ab-autoreply')[0];
  assert.ok(button(auto, 'Auto-reply: On'));
  assert.match(textOf(auto), /Auto-reply is on\./);
  m.askAuto();
  assert.ok(button(bySel(pageView(h, m, noop), 'section.ab-section#ab-autoreply')[0], 'Yes, turn it off'));
  assert.equal(await m.setAuto(), false);
  assert.deepEqual(call.asked.at(-1), ['adminSetAutoReply', { enabled: false }]);
});

test('only store and site addresses become links; stars', () => {
  assert.equal(safeLink('https://play.google.com/store/apps/details?id=x'), 'https://play.google.com/store/apps/details?id=x');
  assert.equal(safeLink('https://appstoreconnect.apple.com/apps/1/x'), 'https://appstoreconnect.apple.com/apps/1/x');
  for (const bad of ['javascript:alert(1)', 'http://play.google.com/x', 'https://play.google.com.evil.io/x', null]) assert.equal(safeLink(bad), null, String(bad));
  assert.equal(siteLink('https://coquina.cooking/#/digest'), 'https://coquina.cooking/#/digest');
  assert.equal(siteLink('https://evil.io/#/digest'), null);
  assert.equal(starsOf(4), '★★★★☆');
  assert.equal(starsOf(null), 'no stars');
  assert.equal(WORDS.notAvailableTitle, 'Not available');
});
