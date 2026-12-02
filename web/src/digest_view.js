// The nightly feedback digest's page (views/digest.js), the words and the order: pure, so node can test it. The
// digest itself is made on the server (firebase/functions/feedbackDigest.js) and read through the feedbackDigest
// callable, which answers only the owner's verified account. Everything in it is shown as TEXT (never HTML, never a
// link): summaries and reply drafts were written by a model from feedback strangers typed.

/** The sections, in the order the page shows them: urgent bugs first. */
export const SECTIONS = Object.freeze([
  ['urgent', 'Urgent bugs'],
  ['bugs', 'Other bugs'],
  ['requests', 'Top requests'],
  ['questions', 'Questions'],
  ['praise', 'Praise'],
]);

export const DIGEST_INTRO = 'Made each night from the feedback that came in since the last one. A model sorted and summarised it '
  + 'and drafted replies; nothing was sent to anyone and nothing was changed. Read each draft before you use it.';
export const DIGEST_NONE = 'No digest yet. One is made the night after new feedback comes in.';
export const DIGEST_RUNNING = "Tonight's digest is being made. It is usually ready within an hour.";
export const DIGEST_NOT_OWNER = 'This page is for the owner of Coquina.';
export const DIGEST_FAILED = "Couldn't load the digest. Check your connection and try again.";

const SEVERITY = { crash: 'Crash', broken_feature: 'Broken feature', annoyance: 'Annoyance' };
const FLAG = {
  instructions: 'Talks to an AI or gives instructions: treated as data, nothing was done.',
  money: 'Asks for money back or free access: not acted on.',
};

/** Text from the digest, capped: never anything but a string. */
export function plain(value, max = 2000) {
  return String(value ?? '').slice(0, max);
}

export const severityWord = (s) => SEVERITY[s] || '';
export const flagWords = (flags) => (Array.isArray(flags) ? flags : []).map((f) => FLAG[f]).filter(Boolean);

/** One item's line: "Feedback <id> · Android · 2.0.0 (1013)" ("web" once for the website). */
export function itemMeta(it) {
  const version = plain(it?.appVersion, 40);
  const platform = plain(it?.platform, 20);
  return [`Feedback ${plain(it?.ref, 40)}`, platform === 'web' && version.startsWith('web') ? '' : platform, version]
    .filter(Boolean).join(' · ');
}

/** "7 people asked for this", "2 reports", "3 people asked", "1 person". */
export function countWord(group) {
  const n = Number(group?.count) || 0;
  const people = n === 1 ? '1 person' : `${n} people`;
  if (group?.category === 'idea') return `${people} asked for this`;
  if (group?.category === 'bug') return n === 1 ? '1 report' : `${n} reports`;
  if (group?.category === 'question') return `${people} asked`;
  return people;
}

/** The tiles at the top: [label, number]. */
export function statTiles(counts) {
  const c = counts || {};
  const n = (k) => Number(c[k]) || 0;
  return [['Items', n('items')], ['Urgent bugs', n('urgent')], ['Bugs', n('bug')], ['Requests', n('idea')],
    ['Questions', n('question')], ['Praise', n('praise')], ['Spam or abuse', n('spam')], ['Not sorted', n('unclassified')]];
}

/** "Android, web · 2.0.0 (1013) · update 12.02.26.9a; web · build 121". */
export function platformLine(group) {
  const versions = (group?.versions || []).map((v) => plain(v, 40)).filter(Boolean);
  // "web" is already in a website version ("web · build 121"): not said twice.
  const platforms = (group?.platforms || []).map((p) => plain(p, 20))
    .filter((p) => p && !(p === 'web' && versions.some((v) => v.startsWith('web'))));
  return [platforms.join(', '), versions.join('; ')].filter(Boolean).join(' · ');
}

/** "Cost $0.0123 (batching saved $0.0123)". */
export function costLine(digest) {
  const c = digest?.cost || {};
  const d = (x) => `$${(Number(x) || 0).toFixed(4)}`;
  return `Cost ${d(c.dollars)}${Number(c.savedDollars) > 0 ? ` (batching saved ${d(c.savedDollars)})` : ''}`;
}

/** The sections that have anything, with their groups (biggest first, as the server sorted them). */
export function sectionsOf(digest) {
  return SECTIONS.map(([key, title]) => ({ key, title, groups: Array.isArray(digest?.[key]) ? digest[key] : [] }))
    .filter((s) => s.groups.length > 0);
}

export const isDay = (s) => typeof s === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(s);
