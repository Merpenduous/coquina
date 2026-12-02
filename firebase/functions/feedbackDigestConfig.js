// The nightly feedback digest (Todd 2026-12-02, approved): every number and name it uses, in its own file so it never
// collides with config.js. The design is in lib/feedbackDigest.js (pure) and feedbackDigest.js (the job and the
// callable).
//
// Nothing here changes what anyone else pays or can do: the digest only reads feedback/*, writes ops/feedbackDigest*
// (server only: no rule matches ops/*), books its own model cost on the same month counters and cost ledger as every
// other model call, and logs one line a day for Todd's email.
'use strict';

/** The models, by name (AI economics review: Haiku for sorting, Sonnet only where reading many items together needs it). */
const HAIKU_MODEL = 'claude-haiku-5-5';
const SONNET_MODEL = 'claude-sonnet-5-5';

const FEEDBACK_DIGEST = Object.freeze({
  /**
   * classify: one request per feedback item (category, summary, bug severity, a reply draft). group: ONE request per
   * run that groups the per-item summaries ("7 people asked for X"); skipped when fewer than groupMinItems items can
   * be grouped (simple exact-match grouping is used then). Both go through the Message Batches API (half price).
   */
  models: Object.freeze({ classify: HAIKU_MODEL, group: SONNET_MODEL }),
  maxTokens: Object.freeze({ classify: 1000, group: 12000 }),
  /** The group request is sent only when at least this many items (not spam, classified) could be grouped. */
  groupMinItems: 3,
  /** HARD caps. Feedback past either waits for the next run (the digest says how many), never sent over the cap. */
  maxItemsPerRun: 500,
  /** Estimated worst case (every request at its max_tokens) at batch price, classify + group together. A normal run of
   *  500 items estimates about $0.30; the real bill is lower (answers are far shorter than max_tokens). */
  maxDollarsPerRun: 1,
  /** The first run ever reads this far back (later runs read from where the last one stopped). */
  firstRunLookbackHours: 24,
  /** The one scheduled job: every hour at :15 (Chicago). It starts the day's run at or after startHour, and on the
   *  hours after that only checks the batch it sent (one document read when nothing is waiting). */
  schedule: '15 * * * *',
  timeZone: 'America/Chicago',
  startHour: 2,
  /** A batch not ended this long after it was sent is canceled and the digest is written with what came back. */
  giveUpHours: 26,
  /** Server-only Firestore (no rule matches ops/*): the job's state, the run's items while it runs, the digests. */
  stateDoc: 'ops/feedbackDigest',
  runItems: 'ops/feedbackDigest/runItems',
  digests: 'ops/feedbackDigest/digests',
  /** Digests older than this are deleted by the job (they hold summaries of feedback, never a uid or an email). */
  keepDays: 30,
  /** What the website's digest list shows. */
  listLimit: 30,
  /**
   * Who may read a digest through the feedbackDigest callable: the same verified address firestore.rules isTodd()
   * and the app's isIdeaAdmin use for every other owner-only feature (Review ideas, reports, feedback screenshots).
   */
  adminEmails: Object.freeze(['todd@bluegrass.digital']),
  /** The log line the alert policy (tools/ops-setup.js alerts) emails. Only counts and the date: never feedback text. */
  alertMarker: 'coquina.feedback.digest',
  /** Where Todd reads it (the website's owner-only page). */
  pageUrl: 'https://coquina.classical.coffee/#/digest',
  /** Longest text kept from the model, per field (longer = the answer is refused). */
  limits: Object.freeze({ summary: 240, replyDraft: 800, label: 120, message: 2000 }),
  /** The cost ledger's kind and source for these calls (lib/costLog.js). */
  ledgerKind: 'feedbackdigest',
  ledgerSource: 'ops',
});

module.exports = { FEEDBACK_DIGEST, HAIKU_MODEL, SONNET_MODEL };
