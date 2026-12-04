// The morning brief page (https://coquina.cooking/admin/brief, Todd 2026-12-04): its model and its view, with no
// Firebase and no DOM of their own, so the tests run them with fakes. admin_brief.js is the page's entry: it signs in
// (the site's own sign-in, shared with the app on this address), calls the three owner-only callables
// (firebase/functions/reviewAdmin.js) and draws with dom.js h().
//
// Who sees what: the server decides. Signed out, or anyone the server refuses, sees the same plain "Not available" page,
// which names nothing and shows no data. Review text is public text written by strangers: it only ever goes in as text.

/** The words. */
export const WORDS = Object.freeze({
  title: 'Morning brief',
  notAvailableTitle: 'Not available',
  notAvailable: 'This page is not available.',
  home: 'Go to Coquina',
  failed: "Couldn't load. Check the connection and try again.",
  retry: 'Try again',
  loading: 'Coquina',
  needs: 'Needs you',
  nothingNeeds: 'Nothing needs you.',
  posted: 'Replies posted (last 24 hours)',
  noPosted: 'None in the last 24 hours.',
  stars: 'New reviews by stars',
  feedback: 'Feedback',
  noFeedback: 'No feedback digest yet.',
  readFeedback: 'Read the feedback digest',
  spend: 'AI spend',
  noSpend: "AI spend couldn't be read.",
  autoReply: 'Auto-reply',
  post: 'Post',
  redraft: 'Redraft',
  skip: 'Skip',
  open: 'Open in the store',
  draft: 'Reply',
  confirm: 'Yes, turn it',
  cancel: 'Cancel',
});

export const REASONS = Object.freeze({ escalated: 'Escalated', failed: 'Failed', posting: 'Posting', waiting: 'Waiting for your OK', nodraft: 'No draft' });
export const MAX_CHARS = 350;

/** Server refusals (signed out, not the owner, nothing there) all look the same: "Not available". */
export function gateOf(e) {
  const code = String((e && e.code) || '').replace(/^functions\//, '');
  return ['unauthenticated', 'permission-denied', 'not-found'].includes(code) ? 'notavailable' : 'failed';
}

/** "123/350", and whether it is over. */
export function counter(text, max = MAX_CHARS) {
  const n = String(text ?? '').length;
  return { text: `${n}/${max}`, over: n > max };
}

export const starsOf = (n) => (Number.isInteger(n) && n >= 1 && n <= 5 ? `${'★'.repeat(n)}${'☆'.repeat(5 - n)}` : 'no stars');

/** Only a store's own https address becomes a link. */
export function safeLink(url) {
  return typeof url === 'string' && /^https:\/\/(play\.google\.com|appstoreconnect\.apple\.com|apps\.apple\.com)\//.test(url) ? url : null;
}

/** The site's own pages only (the feedback digest's address). */
export function siteLink(url) {
  return typeof url === 'string' && /^https:\/\/coquina\.cooking\//.test(url) ? url : null;
}

/** "Dec 4, 7:13 AM" in Chicago (the brief's time zone), or ''. */
export function when(iso, timeZone = 'America/Chicago') {
  const t = Date.parse(iso || '');
  if (!Number.isFinite(t)) return '';
  return new Intl.DateTimeFormat('en-US', { timeZone, month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' }).format(new Date(t));
}

/** What a finished action says on its collapsed card. */
export function resultLine(r, storeName = 'the store') {
  if (!r) return '';
  if (r.already === 'posted') return 'Already posted.';
  if (r.already === 'skipped') return 'Already skipped.';
  if (r.already === 'replied') return `Already answered in ${storeName}.`;
  if (r.status === 'posted') return `Posted to ${storeName}.`;
  if (r.status === 'skipped') return 'Skipped: no reply.';
  return '';
}

/**
 * The page's state and actions around [call](name, data) (a callable; throws the SDK's errors). state.status:
 * 'loading' | 'notavailable' | 'failed' | 'ready'. Each review card: {status: 'open' | 'busy' | 'done', text, problems,
 * message, result}.
 */
export function makeBriefModel(call) {
  const m = {
    status: 'loading',
    brief: null,
    cards: {},
    auto: { confirming: false, busy: false, message: '' },
    async load() {
      m.status = 'loading';
      try {
        const b = await call('adminMorningBrief', {});
        if (!b || b.ok !== true) throw Object.assign(new Error('no brief'), { code: 'failed' });
        m.brief = b;
        for (const r of b.needsYou.reviews) {
          const old = m.cards[r.id];
          m.cards[r.id] = old && old.status === 'done' ? old
            : { status: 'open', text: old ? old.text : r.draft || '', problems: r.problems || [], message: '', result: null };
        }
        m.status = 'ready';
      } catch (e) {
        m.brief = null;
        m.status = gateOf(e);
      }
      return m.status;
    },
    typed(id, text) {
      if (m.cards[id]) m.cards[id].text = String(text ?? '');
      return counter(text);
    },
    /** Post, Skip or Redraft one review. Answers the card. */
    async act(id, action) {
      const c = m.cards[id];
      if (!c || c.status !== 'open') return c;
      c.status = 'busy';
      c.message = '';
      try {
        const data = { id, action };
        if (action === 'post') data.text = c.text;
        const r = await call('adminReviewAction', data);
        if (r && r.ok && (r.already || r.status === 'posted' || r.status === 'skipped')) {
          c.status = 'done';
          c.result = r;
        } else if (r && r.ok && r.status === 'redrafted') {
          c.status = 'open';
          c.text = r.draft;
          c.problems = r.problems || [];
          c.message = 'New draft.';
        } else {
          c.status = 'open';
          c.problems = (r && r.problems) || c.problems;
          c.message = (r && r.reason === 'invalid') ? 'Not posted: the reply did not pass the checks.' : (r && r.message) || 'Not done.';
        }
      } catch (e) {
        c.status = 'open';
        c.message = gateOf(e) === 'notavailable' ? 'Not available.' : "Couldn't reach the server. Try again.";
      }
      return c;
    },
    askAuto() {
      m.auto.confirming = true;
      m.auto.message = '';
    },
    cancelAuto() {
      m.auto.confirming = false;
    },
    async setAuto() {
      const want = !(m.brief && m.brief.autoReply.enabled);
      m.auto.busy = true;
      try {
        const r = await call('adminSetAutoReply', { enabled: want });
        m.brief.autoReply.enabled = r.enabled === true;
        m.auto.message = `Auto-reply is ${r.enabled ? 'on' : 'off'}.`;
      } catch (e) {
        m.auto.message = gateOf(e) === 'notavailable' ? 'Not available.' : "Couldn't reach the server. Try again.";
      }
      m.auto.busy = false;
      m.auto.confirming = false;
      return m.brief.autoReply.enabled;
    },
  };
  return m;
}

// ------------------------------------------------------------------------------------------------------- the view
// [h] is dom.js h() in the browser (strings become text nodes) and a plain-object builder in the tests. [on] the
// handlers: {act(id, action), typed(id, text, event), askAuto(), cancelAuto(), setAuto(), retry()}.

/** The page anyone but the owner sees: nothing about what is here. */
export function notAvailableView(h) {
  return h('section.ab-na',
    h('h1', WORDS.notAvailableTitle),
    h('p', WORDS.notAvailable),
    h('p', h('a.btn', { href: '/' }, WORDS.home)));
}

export function failedView(h, on) {
  return h('section.ab-na',
    h('h1', WORDS.notAvailableTitle),
    h('p', WORDS.failed),
    h('p', h('button.btn', { type: 'button', onclick: () => on.retry() }, WORDS.retry)));
}

function reviewMeta(r) {
  return [r.storeName, starsOf(r.rating), r.appVersion ? `v${r.appVersion}` : null, when(r.date), r.category, r.edited ? 'edited' : null]
    .filter(Boolean).join(' · ');
}

function cardView(h, r, c, on) {
  if (c.status === 'done') {
    return h('article.ab-card.done', { 'data-id': r.id },
      h('p.ab-meta', reviewMeta(r)),
      h('p.ab-result', resultLine(c.result, r.storeName)));
  }
  const busy = c.status === 'busy';
  const count = counter(c.text);
  const link = safeLink(r.link);
  const n = encodeURIComponent(r.id);
  return h('article.ab-card', { 'data-id': r.id, class: r.reason },
    h('p.ab-meta', reviewMeta(r)),
    h('p.ab-why', h('strong', `${REASONS[r.reason] || 'Open'}: `), r.why),
    r.title ? h('p.ab-title', r.title) : null,
    h('p.ab-text', r.text || '(stars only, no text)'),
    link ? h('p.small', h('a', { href: link, target: '_blank', rel: 'noopener noreferrer' }, WORDS.open)) : null,
    h('label.ab-label', { for: `draft-${n}` }, WORDS.draft),
    h('textarea.ab-draft', { id: `draft-${n}`, rows: 5, maxlength: 2000, disabled: busy, value: c.text, 'data-keep': `draft-${n}`,
      oninput: (e) => on.typed(r.id, e && e.target ? e.target.value : '', e) }),
    h('p.ab-count', { id: `count-${n}`, class: count.over ? 'over' : '', 'aria-live': 'polite' }, count.text),
    (c.problems || []).length ? h('p.ab-problems', `The checks: ${c.problems.join(', ')}.`) : null,
    r.draftNote && !c.text ? h('p.muted.small', r.draftNote) : null,
    c.message ? h('p.ab-message', { role: 'status' }, c.message) : null,
    h('div.ab-actions',
      h('button.btn', { type: 'button', disabled: busy, onclick: () => on.act(r.id, 'post') }, WORDS.post),
      h('button.btn.ghost', { type: 'button', disabled: busy, onclick: () => on.act(r.id, 'redraft') }, WORDS.redraft),
      h('button.btn.ghost', { type: 'button', disabled: busy, onclick: () => on.act(r.id, 'skip') }, WORDS.skip)));
}

function section(h, key, title, ...body) {
  return h(`section.ab-section#ab-${key}`, h('h2', title), ...body);
}

/** The whole brief, top to bottom: Needs you, Replies posted, New reviews by stars, Feedback, AI spend, Auto-reply. */
export function briefView(h, m, on) {
  const b = m.brief;
  const N = b.needsYou;
  const fb = siteLink(b.feedback && b.feedback.url) || siteLink(N.feedback && N.feedback.url);
  const needs = [
    N.feedback ? h('p.ab-alert', `${N.feedback.urgent} urgent bug${N.feedback.urgent === 1 ? '' : 's'} in today's feedback. `,
      fb ? h('a', { href: fb }, WORDS.readFeedback) : null) : null,
    N.spend ? h('p.ab-alert', `AI spend is at ${N.spend.percent}% of this month's ceiling.`) : null,
    ...N.reviews.map((r) => cardView(h, r, m.cards[r.id] || { status: 'open', text: r.draft, problems: r.problems }, on)),
    N.more > 0 ? h('p.muted.small', `${N.more} more not shown: answer these first.`) : null,
  ].filter(Boolean);
  const auto = b.autoReply;
  return h('div.ab-brief',
    h('header.ab-head',
      h('h1', WORDS.title),
      h('p.muted.small', [b.label, b.lastRunAt ? `run ${when(b.lastRunAt)}` : null, b.running ? 'a run is working now' : null].filter(Boolean).join(' · ')),
      h('p.ab-headline', b.headline)),
    section(h, 'needs', `${WORDS.needs} (${N.count})`, ...(needs.length ? needs : [h('p.muted', WORDS.nothingNeeds)])),
    section(h, 'posted', WORDS.posted, b.posted.length ? h('ul.ab-list', b.posted.map((p) => h('li',
      h('p.ab-meta', [p.storeName, starsOf(p.rating), p.by === 'you' ? 'by you' : 'automatic', when(p.at)].join(' · ')),
      h('p.ab-quote', p.text || p.title || '(stars only)'),
      h('p.ab-reply', p.replyText)))) : h('p.muted', WORDS.noPosted)),
    section(h, 'stars', WORDS.stars,
      h('ul.ab-stars', b.stars.byStars.map((s) => h('li', h('span', `${s.stars}★`), h('strong', String(s.count))))),
      h('p.muted.small', [`${b.stars.total} new`, ...b.stars.perStore.map((s) => `${s.storeName} ${s.count}`),
        b.stars.edited ? `${b.stars.edited} edited` : null, b.stars.avg != null ? `avg ${b.stars.avg}★` : null].filter(Boolean).join(' · '))),
    section(h, 'feedback', WORDS.feedback, b.feedback
      ? [h('p', b.feedback.headline || 'Feedback digest'), b.feedback.today ? null : h('p.muted.small', 'No newer digest: no new feedback since.'),
        fb ? h('p', h('a', { href: fb }, WORDS.readFeedback)) : null]
      : h('p.muted', WORDS.noFeedback)),
    section(h, 'spend', WORDS.spend, b.spend
      ? [h('p', `$${b.spend.dollars.toFixed(2)} of $${b.spend.capDollars} this month (${b.spend.percent}%)`),
        h('div.ab-bar', { role: 'img', 'aria-label': `${b.spend.percent}% of the ceiling`, class: b.spend.warn ? 'warn' : '' },
          h('span', { style: { width: `${Math.min(100, Math.max(0, b.spend.percent))}%` } }))]
      : h('p.muted', WORDS.noSpend)),
    section(h, 'autoreply', WORDS.autoReply,
      h('p', `Automatic replies are ${auto.enabled ? 'on' : 'off'}`, auto.enabled ? ` (${auto.postedToday} of ${auto.maxPerDay} today)` : '', '.'),
      m.auto.confirming
        ? h('div.ab-confirm', { role: 'group' },
          h('p', auto.enabled ? 'Turn automatic replies off? Drafts will wait for you here.'
            : `Turn automatic replies on? Each morning, drafts that pass every check and are not escalated are posted, up to ${auto.maxPerDay} a day.`),
          h('div.ab-actions',
            h('button.btn', { type: 'button', disabled: m.auto.busy, onclick: () => on.setAuto() }, `${WORDS.confirm} ${auto.enabled ? 'off' : 'on'}`),
            h('button.btn.ghost', { type: 'button', disabled: m.auto.busy, onclick: () => on.cancelAuto() }, WORDS.cancel)))
        : h('button.btn.ab-toggle', { type: 'button', 'aria-pressed': auto.enabled ? 'true' : 'false', onclick: () => on.askAuto() },
          `${WORDS.autoReply}: ${auto.enabled ? 'On' : 'Off'}`),
      m.auto.message ? h('p.ab-message', { role: 'status' }, m.auto.message) : null));
}

/** The page for the model's state. */
export function pageView(h, m, on) {
  if (m.status === 'loading') return h('p.ab-loading', WORDS.loading);
  if (m.status === 'ready' && m.brief) return briefView(h, m, on);
  if (m.status === 'failed') return failedView(h, on);
  return notAvailableView(h);
}
