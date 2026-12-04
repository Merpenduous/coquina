// The daily store-review digest (Todd 2026-12-04): every number and name it uses, in its own file so it never collides
// with config.js or the feedback digest's. The design is in lib/storeReviews.js (pure) and storeReviewDigest.js (the
// scheduled job).
//
// It reads the public Google Play and App Store reviews, keeps a copy in storeReviews/* (server only: no rule matches
// it), drafts a reply for each new one on the cheapest model, books that cost on the same month counters and cost ledger
// as every other model call, stores one digest under ops/storeReviewDigest (server only) and logs one line that the
// alert policy from `node firebase/tools/ops-setup.js alerts --apply` emails to the same channel as the feedback digest.
// A reply is posted only as autoReply below allows (off until Todd turns the Firestore switch on); everything else
// waits for Todd on the morning brief page (reviewAdmin.js, /admin/brief). The daily email is the Coquina morning brief (lib/morningBrief.js).
'use strict';

const { HAIKU_MODEL } = require('./feedbackDigestConfig');

const STORE_REVIEW_DIGEST = Object.freeze({
  /** Once a day, 07:13 Central (Cloud Scheduler). A manual run: Cloud Scheduler > Force run
   *  (firebase/README.md). */
  schedule: '13 7 * * *',
  timeZone: 'America/Chicago',

  /**
   * The identity the job runs as (Cloud Functions v2 `serviceAccount`). '' = the functions' default runtime account, as
   * every other function (the behavior before this setting existed, so a deploy never depends on it). Recommended:
   * 'store-reviews@recipe-14bb2.iam.gserviceaccount.com', a dedicated account that ONLY this job runs as, so only this
   * job can use its Play Console access (firebase/README.md, "Store review digest - one-time setup", step 2). Set it
   * only after that account exists and the deployer may act as it, or the deploy fails.
   */
  serviceAccount: '',

  /**
   * The first run for a store (no `seeded` mark for it in ops/storeReviewDigest) records every review it reads as seen
   * but drafts and emails only those written or edited in the last firstRunDays days, so the first digest is not every
   * old App Store review at once.
   */
  firstRunDays: 7,

  /** Google Play: Android Publisher API reviews.list with the function's own credentials (no key file). Play only
   *  returns reviews written or edited in about the last week. */
  play: Object.freeze({
    packageName: 'digital.bluegrass.coquina',
    scope: 'https://www.googleapis.com/auth/androidpublisher',
    apiBase: 'https://androidpublisher.googleapis.com/androidpublisher/v3',
    pageSize: 100,
    maxPages: 3,
    /** Where Todd opens one review (the public listing, scrolled to it). */
    link: (id) => `https://play.google.com/store/apps/details?id=digital.bluegrass.coquina&reviewId=${encodeURIComponent(id)}`,
  }),

  /** App Store Connect API customerReviews, newest first, with any developer response. */
  appStore: Object.freeze({
    appId: '6839231428',
    apiBase: 'https://api.appstoreconnect.apple.com/v1',
    pageSize: 100,
    maxPages: 2,
    /** The ES256 token's lifetime (Apple allows at most 20 minutes). */
    tokenSeconds: 15 * 60,
    link: () => 'https://appstoreconnect.apple.com/apps/6839231428/distribution/activity/ios/ratingsResponses',
  }),

  /**
   * The three Secret Manager secrets the App Store side reads (firebase/README.md "Store review digest - one-time
   * setup"). false until Todd has set all three: a function that binds a secret which does not exist yet fails EVERY
   * deploy of this codebase (the same reason as config.js REVENUECAT_WEBHOOK_ENABLED), so until then the secrets are not
   * bound and the App Store is skipped with a log line saying what to do. Flip to true (a one-line PR) once
   * `firebase functions:secrets:set` has stored all three.
   */
  appStoreSecretsSet: true, // 2026-12-04: all three set in recipe-14bb2 (Secret Manager v1, enabled)
  secretNames: Object.freeze({ keyId: 'ASC_KEY_ID', issuerId: 'ASC_ISSUER_ID', privateKey: 'ASC_PRIVATE_KEY' }),

  /** The model that drafts the replies (the cheapest one the functions use) and its answer size. */
  model: HAIKU_MODEL,
  maxTokens: 600,
  /** HARD caps per run. Reviews past them are still listed, marked "no draft", and never drafted later. */
  maxDraftsPerRun: 25,
  /** Worst-case estimate (every request at max_tokens, full price): about $0.001 a draft on Haiku (the style guide rides along as examples). */
  maxDollarsPerRun: 0.25,
  /** Longest review text sent to the model (Apple's longest review is about 6,000 characters). */
  maxReviewChars: 6000,

  /** Every draft fits Google Play's reply limit (350 characters; Apple allows about 5,970), signature included. */
  draftMaxChars: 350,
  signature: '— Todd, Coquina',
  /** The one address a draft may name (the support address on the website and in the privacy policy). */
  supportEmail: 'app.support@coquina.cooking',

  /**
   * Automatic replies (Todd 2026-12-04, the morning brief). A draft is posted to the store ONLY when ALL hold: the
   * Firestore switch config/reviewAutoReply has enabled == true (missing or anything else = off; server only, Todd flips
   * it in the Firebase console), the review is not escalated (lib/storeReviews.js escalationReasons), the draft passes
   * validateReply, and fewer than maxPerDay replies were posted today (timeZone above, America/Chicago). Everything else waits for
   * Todd on the morning brief page (reviewAdmin.js).
   */
  autoReply: Object.freeze({
    switchDoc: 'config/reviewAutoReply',
    maxPerDay: 25,
    allowedDomains: Object.freeze(['coquina.cooking']),
    allowedEmails: Object.freeze(['app.support@coquina.cooking']),
    /** Exact phrases a reply may use that look like a price, date or version but are the app's own words (a button
     *  label): removed before the checks. "Add this week to the list" is the Plan tab's button (style guide R09). */
    allowedTerms: Object.freeze(['Add this week to the list']),
    maxCopiedWords: 5,
    /** Vendors behind the app, never named in a public reply. */
    vendorRx: /\b(?:anthropic|claude|openai|open ai|chat ?gpt|gpt-?\d*|gemini|llms?|large language model|firebase|google cloud|gcp|cloudflare|revenue ?cat|haiku|sonnet|opus|codemagic|azure|aws|amazon web services|sentry)\b/i,
  }),

  /** Firestore, server only (no rule matches either path, so no client can read or write them). */
  collection: 'storeReviews',
  stateDoc: 'ops/storeReviewDigest',
  digests: 'ops/storeReviewDigest/digests',
  keepDays: 60,

  /**
   * The Coquina morning brief (Todd 2026-12-04): ONE log line a day, even on a quiet day, that the alert policy from
   * tools/ops-setup.js emails (subject = the headline). Each field is a log-metric label: at most labelBytes bytes
   * (Cloud Logging allows 1,024), and it must start with a letter or digit or Monitoring leaves it out.
   */
  brief: Object.freeze({
    alertMarker: 'coquina.morning.brief',
    labelBytes: 1000,
    excerptChars: 90,
    /** A NEEDS YOU line once the month's AI spend passes this share of the AI spend ceiling. */
    spendWarnShare: 0.8,
    /** Where Todd reads and acts on the brief (web/public/admin/brief.html; owner only, through the callables in
     *  reviewAdmin.js). The email's subject ends with it. */
    pageUrl: 'https://coquina.cooking/admin/brief',
  }),

  /**
   * The morning brief page (reviewAdmin.js: adminMorningBrief, adminReviewAction, adminSetAutoReply; owner only, the
   * same verified address as every owner-only feature, FEEDBACK_DIGEST.adminEmails). Every number it uses.
   */
  admin: Object.freeze({
    /** A review stays on the page until it is answered or skipped, for this many days after the digest that found it. */
    openDays: 30,
    /** Most digests read for one page load (one a day, plus manual runs). */
    maxDigests: 60,
    /** Most review cards one page load returns (the rest are counted, worst first kept). */
    maxCards: 100,
    /** Redrafts a day (America/Chicago), on top of the month's AI spend ceiling every model call already obeys. */
    maxRedraftsPerDay: 30,
    /** A post in progress holds the review this long (longer than the callable's timeout), so a second tap or a second
     *  device cannot post it twice. */
    claimSeconds: 120,
    /** Longest reply text accepted from the page (the validator still holds it to draftMaxChars). */
    maxTextChars: 2000,
  }),
  /** The cost ledger's kind and source for these calls (lib/costLog.js). */
  ledgerKind: 'storereviews',
  ledgerSource: 'ops',
});

module.exports = { STORE_REVIEW_DIGEST };
