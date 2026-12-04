// The Coquina morning brief (Todd 2026-12-04): the pure half. storeReviewDigest.js gathers the inputs after each daily
// run (07:13 America/New_York) and logs ONE line, `coquina.morning.brief`, which the alert policy from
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
const { STORES, zonedStamp } = require('./storeReviews');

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
  autoReplyOn = false, notes = [], C = STORE_REVIEW_DIGEST }) {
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
  const headline = quiet ? `Coquina morning brief, ${label}: all quiet` : `Coquina morning brief, ${label}: ${[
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

  return {
    headline: fitLabel(headline, 250),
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
  return { severity: 'NOTICE', message: C.brief.alertMarker, headline: brief.headline, day: brief.day, quiet: brief.quiet,
    ...brief.fields };
}

module.exports = { fitLabel, excerpt, pack, buildBrief, briefEntry };
