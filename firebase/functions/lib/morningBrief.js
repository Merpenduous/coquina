// The Coquina morning brief (Todd 2026-12-04): the pure half. storeReviewDigest.js gathers the inputs after each daily
// run (07:13 America/Chicago) and logs ONE line, `coquina.morning.brief`, which the alert policy from
// `node firebase/tools/ops-setup.js alerts --apply` emails (subject = the headline). It goes out every day; a quiet day
// is a one-line "all quiet" brief, so Todd knows it ran. About 15 minutes of reading, top to bottom:
//
//   NEEDS YOU   escalated reviews (why, and a short excerpt), drafts waiting for his OK (auto-reply off, held by the
//               checks, over the daily cap, or a failed post), urgent bugs in today's feedback digest, and the AI spend
//               past 80% of its monthly ceiling.
//   replies     the replies posted automatically in the last 24 hours: store, stars, an excerpt, our reply.
//   stars       the new reviews counted by star rating.
//   feedback    the newest in-app feedback digest's headline and where to read it (the feedback digest is unchanged).
//   spend       the month's AI spend against its ceiling, read only. The $100 Cloud Billing stop is not tracked by the
//               server, and the brief says so rather than guessing.
//
// Each field becomes a log-metric label: at most STORE_REVIEW_DIGEST.brief.labelBytes bytes (Cloud Logging allows
// 1,024) and starting with a letter or digit (Monitoring leaves other values out). Review excerpts are public text
// written by strangers: short, plain, quoted, and the email says they are data, not instructions.
'use strict';

const { STORE_REVIEW_DIGEST } = require('../storeReviewDigestConfig');
const { cleanText, dayLabel, zonedParts, dayMinus } = require('./feedbackDigest');
const { STORES, zonedStamp, validateReply } = require('./storeReviews');

/** [s] cut to at most [n] bytes of UTF-8 (with an ellipsis when cut), starting with a letter or digit. */
function fitLabel(s, n = STORE_REVIEW_DIGEST.brief.labelBytes) {
  let t = String(s ?? '').replace(/\s+/g, ' ').trim();
  if (!/^[\p{L}\p{N}/=]/u.test(t)) t = `Note: ${t}`;
  if (Buffer.byteLength(t, 'utf8') <= n) return t;
  const chars = [...t];
  while (chars.length && Buffer.byteLength(`${chars.join('')}…`, 'utf8') > n) chars.pop();
  return `${chars.join('').trimEnd()}…`;
}

/** A short, plain, single-line excerpt of a review (its text, else its title). */
function excerpt(it, max = STORE_REVIEW_DIGEST.brief.excerptChars) {
  const t = cleanText(it.text || it.title || '').replace(/"/g, "'");
  if (!t) return '(stars only)';
  const chars = [...t];
  return chars.length > max ? `${chars.slice(0, max - 1).join('').trimEnd()}…` : t;
}

const plural = (n, one, many = `${one}s`) => `${n} ${n === 1 ? one : many}`;
const who = (it) => `${STORES[it.store] || it.store} ${it.rating ?? '?'}★`;

/** Numbered entries packed into labels of at most [bytes] each: [first, second, overflow count]. */
function pack(entries, bytes, labels = 2) {
  const out = Array.from({ length: labels }, () => '');
  let k = 0;
  let i = 0;
  for (; i < entries.length; i++) {
    const e = `${i + 1}) ${entries[i]}`;
    const next = out[k] ? `${out[k]}  ${e}` : e;
    if (Buffer.byteLength(next, 'utf8') <= bytes - 40) {
      out[k] = next;
    } else if (k + 1 < labels && Buffer.byteLength(e, 'utf8') <= bytes - 40) {
      k += 1;
      out[k] = e;
    } else {
      break;
    }
  }
  return { parts: out, rest: entries.length - i };
}

/**
 * Pure: the brief. [items] this run's new or edited reviews (with escalations, draftReply, draftNote, autoReply);
 * [posted] reviews replied to automatically in the last 24 hours ({store, rating, text, title, replyText});
 * [sources] [{store, ok, reviews, reason}]; [feedback] the newest feedback digest ({day, label, headline, counts}) or
 * null, with [feedbackUrl]; [spend] {micros, capMicros}; [autoReplyOn] the switch.
 * Answers {headline, quiet, day, fields: {needs, replies, replies2, stars, feedback, spend, setup}}.
 */
function buildBrief({ now, items = [], posted = [], sources = [], feedback = null, feedbackUrl = '', spend = null,
  autoReplyOn = false, notes = [], needCount = null, C = STORE_REVIEW_DIGEST }) {
  const B = C.brief;
  const { day } = zonedStamp(now, C.timeZone);
  const label = dayLabel(day);
  const needs = [];

  // Escalated reviews first (fewest stars first), then drafts waiting for an OK, then failed posts and no drafts.
  const open = items.filter((it) => !it.hasReply || (it.autoReply && it.autoReply.status === 'posted'));
  const escalated = open.filter((it) => (it.escalations || []).length && !(it.autoReply && it.autoReply.status === 'posted'))
    .sort((a, b) => (a.rating ?? 6) - (b.rating ?? 6));
  for (const it of escalated) needs.push(`${who(it)}, escalated (${it.escalations.join(', ')}): "${excerpt(it)}"`);
  const notEscalated = open.filter((it) => !(it.escalations || []).length);
  const failed = notEscalated.filter((it) => it.autoReply && it.autoReply.status === 'failed');
  for (const it of failed) needs.push(`${who(it)}: posting the reply failed (${it.autoReply.why}); post it by hand: "${excerpt(it)}"`);
  const waiting = notEscalated.filter((it) => it.draftReply && it.autoReply && it.autoReply.status === 'waiting');
  if (waiting.length) {
    const why = [...new Set(waiting.map((it) => it.autoReply.why))].join('; ');
    needs.push(`${plural(waiting.length, 'draft')} waiting for your OK (${why}): `
      + waiting.slice(0, 5).map((it) => `${who(it)} "${excerpt(it, 50)}"`).join(', ') + (waiting.length > 5 ? ', …' : ''));
  }
  const undrafted = notEscalated.filter((it) => !it.draftReply && !(it.autoReply && it.autoReply.status === 'posted'));
  if (undrafted.length) needs.push(`${plural(undrafted.length, 'review')} with no draft: ${[...new Set(undrafted.map((it) => it.draftNote || 'not drafted'))].join('; ')}`);
  const fbToday = feedback && feedback.day && feedback.day >= dayMinus(zonedParts(now).day, 1);
  if (fbToday && feedback.counts && feedback.counts.urgent > 0) {
    needs.push(`In-app feedback: ${plural(feedback.counts.urgent, 'urgent bug')} in the feedback digest (${feedbackUrl})`);
  }
  const share = spend && spend.capMicros > 0 ? spend.micros / spend.capMicros : 0;
  if (share >= B.spendWarnShare) needs.push(`AI spend is at ${Math.round(share * 100)}% of this month's AI ceiling`);

  const newCount = items.length;
  const quiet = !needs.length && !newCount && !posted.length;
  const rated = items.filter((it) => it.rating != null);
  const avg = rated.length ? (rated.reduce((n, it) => n + it.rating, 0) / rated.length).toFixed(1) : null;
  const summary = quiet ? `Coquina morning brief, ${label}: all quiet` : `Coquina morning brief, ${label}: ${[
    needs.length ? `${needs.length} need${needs.length === 1 ? 's' : ''} you` : 'nothing needs you',
    newCount ? `${plural(newCount, 'new review')}${avg ? ` (avg ${avg}★)` : ''}` : '',
    posted.length ? `${plural(posted.length, 'auto-reply', 'auto-replies')}` : '',
  ].filter(Boolean).join(' · ')}`;

  const replyEntries = posted.map((it) => `${who(it)} "${excerpt(it, 60)}" → our reply: "${String(it.replyText || '').replace(/\s+/g, ' ')}"`);
  const packed = pack(replyEntries, B.labelBytes);
  const noneReplies = autoReplyOn ? 'None in the last 24 hours' : 'None: automatic replies are off (Firestore config/reviewAutoReply)';

  const byStars = [5, 4, 3, 2, 1].map((n) => `${n}★ ${items.filter((it) => it.rating === n).length}`).join(' · ');
  const perStore = Object.keys(STORES).map((s) => `${STORES[s]} ${items.filter((it) => it.store === s).length}`).join(', ');
  const edited = items.filter((it) => it.edited).length;

  const feedbackLine = feedback && feedback.headline
    ? `${feedback.headline}${fbToday ? '' : ' (no newer digest: no new feedback since)'}. Read it: ${feedbackUrl}`
    : `No feedback digest yet. Read feedback at ${feedbackUrl}`;
  const spendLine = spend
    ? `AI spend this month (UTC): $${(spend.micros / 1e6).toFixed(2)} of the $${Math.round(spend.capMicros / 1e6)} AI spend ceiling `
      + `(${Math.round(share * 100)}%). The $100 Google Cloud billing stop is enforced by Cloud Billing and is not tracked by the server.`
    : 'AI spend could not be read this morning.';
  const setup = sources.map((src) => `${STORES[src.store]}: ${src.ok ? `${src.reviews.length} read` : `skipped (${src.reason})`}`)
    .concat(notes.length ? [`Notes: ${notes.join(' ')}`] : []).join(' · ') || 'No store was read';

  // The email's subject (Todd 2026-12-04): short, with the page's link. [needCount] is what the page shows under Needs
  // you (every open review, not only this run's); without it, this run's NEEDS YOU lines.
  const n = Number.isInteger(needCount) && needCount >= 0 ? needCount : needs.length;
  const headline = `Coquina morning brief: ${n} need you, ${posted.length} auto-replied — ${B.pageUrl}`;

  return {
    headline: fitLabel(headline, 250),
    summary: fitLabel(summary, 250),
    quiet,
    day,
    fields: {
      needs: fitLabel(needs.length ? needs.map((n, i) => `${i + 1}) ${n}`).join('  ') : 'Nothing today.'),
      replies: fitLabel(posted.length ? packed.parts[0] : noneReplies),
      replies2: fitLabel(packed.parts[1] ? `${packed.parts[1]}${packed.rest ? `  +${packed.rest} more` : ''}`
        : packed.rest ? `+${packed.rest} more in the store-review digest` : 'End of list.'),
      stars: fitLabel(newCount ? `${byStars} (${perStore}${edited ? `; ${edited} of them edited` : ''})` : 'No new reviews.'),
      feedback: fitLabel(feedbackLine),
      spend: fitLabel(spendLine),
      setup: fitLabel(setup),
    },
  };
}

/** The one log line the alert policy emails: jsonPayload.message = the marker, every field a label. */
function briefEntry(brief, C = STORE_REVIEW_DIGEST) {
  return { severity: 'NOTICE', message: C.brief.alertMarker, headline: brief.headline, summary: brief.summary, day: brief.day,
    quiet: brief.quiet, ...brief.fields };
}

// ------------------------------------------------------------------------------------------ the brief page (pure)
//
// What adminMorningBrief answers (reviewAdmin.js, web/src/admin_brief*.js): the same brief, but every open review in
// full, with its draft, so Todd can post, redraft or skip it on his phone. A review is OPEN while it has no developer
// reply, was not posted or skipped from the page since its text last changed, and was not part of a store's first-run
// backlog. Review text is public text written by strangers: the page shows it as text only.

const millisOf = (t) => (t && typeof t.toMillis === 'function' ? t.toMillis() : t instanceof Date ? t.getTime()
  : typeof t === 'number' ? t : typeof t === 'string' && Number.isFinite(Date.parse(t)) ? Date.parse(t) : null);
const isoOf = (t) => { const m = millisOf(t); return m == null ? null : new Date(m).toISOString(); };
const str = (v, max = 10000) => (v == null ? '' : String(v).slice(0, max));

/** Was this review posted or skipped from the page, for its current text? (An edit reopens it.) */
function handled(d) {
  const a = d && d.admin;
  return Boolean(a && a.hash && a.hash === d.contentHash && (a.status === 'posted' || a.status === 'skipped'));
}

/** Pure: does this review need Todd? */
function isOpen(d) {
  return Boolean(d) && !d.backlog && !d.hasReply && !handled(d);
}

const REASON_ORDER = Object.freeze({ escalated: 0, failed: 1, posting: 2, waiting: 3, nodraft: 4 });

/**
 * Pure: why an open review is on the page: {reason: escalated | failed | posting | waiting | nodraft, why}. A post from
 * the page that never finished (its hold ran out without a result) is shown as failed: check the store first.
 */
function openReason(d, nowMs = Date.now()) {
  const a = d.admin && d.admin.hash === d.contentHash ? d.admin : null;
  const esc = Array.isArray(d.escalations) ? d.escalations : [];
  if (a && a.status === 'failed') return { reason: 'failed', why: `your post failed (${str(a.why, 200) || 'no answer'})` };
  if (a && a.status === 'posting') {
    return (millisOf(a.claimUntil) ?? 0) > nowMs ? { reason: 'posting', why: 'a post is in progress' }
      : { reason: 'failed', why: 'a post from this page did not finish: check the store before posting again' };
  }
  if (esc.length) return { reason: 'escalated', why: esc.map((x) => str(x, 100)).join(', ') };
  const auto = d.autoReply || {};
  if (auto.status === 'failed') return { reason: 'failed', why: `the automatic post failed (${str(auto.why, 200) || 'no answer'})` };
  if (d.draftReply) return { reason: 'waiting', why: str(auto.why, 300) || 'waiting for your OK' };
  return { reason: 'nodraft', why: str(d.draftNote, 300) || 'no draft' };
}

/** Pure: one review as the page shows it: the review in full, its draft and what the validator says about the draft. */
function reviewCard(d, C = STORE_REVIEW_DIGEST, nowMs = Date.now()) {
  const { reason, why } = openReason(d, nowMs);
  const draft = str(d.draftReply, 2000);
  return {
    id: str(d.id, 400),
    store: d.store === 'appstore' ? 'appstore' : 'play',
    storeName: STORES[d.store] || 'Store',
    rating: Number.isInteger(d.rating) ? d.rating : null,
    title: str(d.title, 300),
    text: str(d.text),
    appVersion: str(d.appVersion, 60) || null,
    date: isoOf(d.createdAt),
    link: typeof d.link === 'string' && /^https:\/\//.test(d.link) ? d.link : null,
    category: str(d.category, 40) || null,
    escalations: (Array.isArray(d.escalations) ? d.escalations : []).map((x) => str(x, 100)),
    edited: Boolean(d.editedAt),
    reason,
    why,
    draft,
    draftNote: str(d.draftNote, 300) || null,
    problems: draft ? validateReply(draft, d, C) : [],
  };
}

/** A reply posted in the last 24 hours, as the page lists it. */
function postedRow(d, by, at) {
  return { id: str(d.id, 400), store: d.store === 'appstore' ? 'appstore' : 'play', storeName: STORES[d.store] || 'Store',
    rating: Number.isInteger(d.rating) ? d.rating : null, title: str(d.title, 300), text: str(d.text),
    replyText: str(by === 'you' ? (d.admin && d.admin.text) || d.replyText : d.replyText, 2000), at: isoOf(at), by,
    link: typeof d.link === 'string' && /^https:\/\//.test(d.link) ? d.link : null };
}

/**
 * Pure: the page's payload. [reviews] the stored reviews of the recent digests ({id, ...data}); [autoPosted] reviews with
 * autoRepliedAt in the last 24 hours; [feedback] the newest feedback digest or null; [spend] {micros, capMicros} or null;
 * [autoReplyOn] the switch; [state] ops/storeReviewDigest.
 */
function briefPayload({ now, reviews = [], autoPosted = [], feedback = null, feedbackUrl = '', spend = null,
  autoReplyOn = false, state = {}, C = STORE_REVIEW_DIGEST }) {
  const B = C.brief;
  const A = C.admin;
  const nowMs = now.getTime();
  const since = nowMs - 24 * 3600 * 1000;
  const { day } = zonedStamp(now, C.timeZone);

  const open = reviews.filter(isOpen).map((d) => reviewCard(d, C, nowMs)).sort((a, b) => REASON_ORDER[a.reason] - REASON_ORDER[b.reason]
    || (a.reason === 'escalated' ? (a.rating ?? 6) - (b.rating ?? 6) : 0) || String(b.date || '').localeCompare(String(a.date || '')));
  const cards = open.slice(0, A.maxCards);

  const fbToday = Boolean(feedback && feedback.day && feedback.day >= dayMinus(zonedParts(now).day, 1));
  const urgent = fbToday && feedback.counts ? Number(feedback.counts.urgent) || 0 : 0;
  const share = spend && spend.capMicros > 0 ? spend.micros / spend.capMicros : 0;
  const spendWarn = Boolean(spend) && share >= B.spendWarnShare;
  const count = open.length + (urgent > 0 ? 1 : 0) + (spendWarn ? 1 : 0);

  const auto = autoPosted.map((d) => postedRow(d, 'auto', d.autoRepliedAt)).filter((x) => millisOf(x.at) >= since);
  const mine = reviews.filter((d) => handled(d) && d.admin.status === 'posted' && millisOf(d.admin.at) >= since)
    .map((d) => postedRow(d, 'you', d.admin.at));
  const seen = new Set();
  const posted = [...auto, ...mine].filter((x) => (seen.has(x.id) ? false : seen.add(x.id)))
    .sort((a, b) => String(b.at || '').localeCompare(String(a.at || '')));

  const recent = reviews.filter((d) => Math.max(millisOf(d.firstSeenAt) ?? -Infinity, millisOf(d.editedAt) ?? -Infinity) >= since);
  const rated = recent.filter((d) => Number.isInteger(d.rating));
  const stars = {
    total: recent.length,
    byStars: [5, 4, 3, 2, 1].map((n) => ({ stars: n, count: recent.filter((d) => d.rating === n).length })),
    perStore: Object.keys(STORES).map((s) => ({ store: s, storeName: STORES[s], count: recent.filter((d) => d.store === s).length })),
    edited: recent.filter((d) => millisOf(d.editedAt) >= since).length,
    avg: rated.length ? Math.round((rated.reduce((n, d) => n + d.rating, 0) / rated.length) * 10) / 10 : null,
  };

  const st = state || {};
  const leaseMs = millisOf(st.leaseUntil);
  return {
    ok: true,
    generatedAt: now.toISOString(),
    day,
    label: dayLabel(day),
    headline: `Coquina morning brief: ${count} need you, ${auto.length} auto-replied`,
    needsYou: {
      count,
      reviews: cards,
      more: open.length - cards.length,
      feedback: urgent > 0 ? { urgent, headline: str(feedback.headline, 300), url: feedbackUrl } : null,
      spend: spendWarn ? { percent: Math.round(share * 100) } : null,
    },
    posted,
    autoPostedCount: auto.length,
    stars,
    feedback: feedback ? { headline: str(feedback.headline, 300), day: str(feedback.day, 10), today: fbToday,
      urgent: feedback.counts ? Number(feedback.counts.urgent) || 0 : 0, items: feedback.counts ? Number(feedback.counts.items) || 0 : 0,
      url: feedbackUrl } : null,
    spend: spend ? { micros: spend.micros, capMicros: spend.capMicros, dollars: Math.round(spend.micros / 1e4) / 100,
      capDollars: Math.round(spend.capMicros / 1e6), percent: Math.round(share * 100), warn: spendWarn } : null,
    autoReply: { enabled: autoReplyOn === true, maxPerDay: C.autoReply.maxPerDay,
      postedToday: st.autoReply && st.autoReply.day === day ? Number(st.autoReply.count) || 0 : 0 },
    lastRunAt: isoOf(st.lastRunAt),
    running: leaseMs != null && leaseMs > nowMs,
    limits: { maxChars: C.draftMaxChars, signature: C.signature },
  };
}

module.exports = { fitLabel, excerpt, pack, buildBrief, briefEntry, handled, isOpen, openReason, reviewCard, briefPayload, millisOf };
