// Every AI cost limit in one place. Change a number here and the callables, the quota line in the app and the
// tests all follow (tests read these constants instead of repeating them).
'use strict';

const AI_LIMITS = Object.freeze({
  /** AI helps per person per calendar month (UTC) without Coquina Plus. 30 until 2026-11-25 (Todd: "protect me from
   *  free people costing me money now"). A leftover: since Phase 8 only the family allowlist uses the monthly counters;
   *  everyone else spends actions (bought packs, and since 2026-12-02 the one-time STARTER below). */
  freePerMonth: 15,
  /** All free (not Plus) helps together per calendar month (UTC), app-wide: what free people can cost in total
   *  (~1.4-3.5c each on Opus 5.5, so about $5-10 a month at most). Plus / family never count against it. */
  freeGlobalPerMonth: 300,
  /** Todd's change (2026-11-30, "remove the monthly limit for family"): family allowlist accounts have NO per-person
   *  monthly cap (null = none). Their daily cap (plusPerDay), the app-wide count (globalPerMonth) and the
   *  monthlySpendDollars ceiling still apply, so the bill stays bounded. */
  familyPerMonth: null,
  /** Soft daily cap without Plus (UTC day): stops one person burning the month in an afternoon. */
  freePerDay: 15,
  /** Soft daily cap with Plus (UTC day); null = none. Todd's change (2026-12-01): "Lift limits on daily and monthly
   *  advanced features" (60, then 75 earlier that day). */
  plusPerDay: null,
  /** App-wide count of Plus/family helps per calendar month (UTC), raised by pack actions sold; null = none (2000, then
   *  2325 earlier that day; same change). Without it, monthlySpendDollars below is what stops runaway cost. */
  globalPerMonth: null,
  /** With no count cap, "uses left" is the spend ceiling's room / this (the app's measured average, ~2.9c a use). */
  useEstimateDollars: 0.03,
  /** Todd's change (2026-12-01): kinds a family Tidy everything request marked `bulk: 'everything'` may be. With no
   *  daily or count cap left, the mark only files those uses under bulkCount; the spend ceiling still stops them. */
  bulkKinds: Object.freeze(['tidy', 'tidybatch', 'organize', 'simplify', 'filecollections']),
  /** Real-dollar ceiling for ALL AI (free + Plus/family) per calendar month (UTC), from each call's token usage x
   *  MODEL_PRICES (Todd, 2026-11-25: "make it so they add up to $50 a month"). Calls already running when it is
   *  reached can pass it by a few cents. Todd's change (2026-11-30): "cap coquina at 175 spend limit across the app",
   *  raised from 50 the same day the family monthly cap went. Pack sales added packSpendPerActionDollars each until
   *  2026-12-02 (now 0, below). */
  monthlySpendDollars: 175,
  /** Todd 2026-12-01 ("do your recommendations"): what ONE family or Plus account's AI may cost per calendar month
   *  (UTC), from the cost ledger (aiCosts/{YYYY-MM}/people/{uid}), so one huge Tidy everything cannot use up the whole
   *  app's month. Paid pack use is not counted against it (it has its own $5/day backstop). null = no per-account cap. */
  accountMonthlyDollars: 10,
  /** Todd 2026-12-01: "add a $5 limit to testers". Apple does not charge for purchases made in TestFlight (RevenueCat
   *  environment SANDBOX), and the public TestFlight link is open to anyone. An account whose packs are ALL test packs
   *  (ledger.isTesterOnly) may spend at most this many dollars of AI per calendar month (UTC), read from the same cost
   *  ledger as accountMonthlyDollars (aiCosts/{YYYY-MM}/people/{uid}). Family accounts keep accountMonthlyDollars; anyone
   *  with a real (PRODUCTION) pack has no tester cap. null = no tester cap. */
  testerMonthlyDollars: 5,
  /** Longest payload (characters of JSON) accepted from the app. A recipe is a few KB. */
  maxPayloadChars: 20000,
  /** Todd's change (app 1.0.10): a "scan" payload carries up to [scanMaxImages] downscaled JPEG photos (base64). */
  scanMaxPayloadChars: 2500000,
  scanMaxImages: 3,
  /** Todd 2026-12-01 ("add that in place of the OCR we had"): a "label" payload is the scan shape with exactly ONE
   *  downscaled (~1024 px) JPEG of a package label. One such photo is ~150-400k chars of base64. */
  labelMaxPayloadChars: 600000,
  labelMaxImages: 1,
  /** Todd 2026-12-01 ("do something like 50 scans per action or something that keeps it reasonable"): a pack buyer
   *  pays 1 action on the read that starts each block of this many label reads (#1, #51, #101, ...); the rest are 0.
   *  Block starts come from the lifetime `labelReads` counter and this constant only; no block size is stored.
   *  (Sonnet at 10 per action was tried and dropped the same day: "stay on haiku".) */
  labelReadsPerAction: 50,
  /** At most this many label reads per account per UTC day, whoever pays (pack, family). */
  labelPerDay: 100,
  /** Todd's change (app 1.0.11): "learnformat" gets the start of an unknown file. */
  learnFormatMaxPayloadChars: 40000,
  /** Uses one request counts as: a photo scan is about two (Phase 8 notes); everything else one. */
  usesPerKind: { scan: 2 },
  /** AI economics review (Todd 2026-12-02, "your recommendations"): learning an import file's layout is free to the
   *  person (ACTION_COSTS.learnformat 0) but still runs on Opus, so it stays rare: at most this many asks per account
   *  per UTC day (counted with the day's format saves, usage/formats_<uid>_<YYYY-MM-DD> learnCount)... */
  learnFormatPerDay: 2,
  /** ...and at most this many for the whole app per UTC day (usage/_learnformat_<YYYY-MM-DD> count). Packs-only
   *  economics (Todd 2026-12-02): about 12c each on Opus, so at most ~$2.40 a day. */
  learnFormatGlobalPerDay: 20,
  /** saveImportFormat: at most this many learned formats saved per person per day. */
  formatSavesPerDay: 10,
  /** Phase 8 (app 1.0.13): every pack action sold this month raises the month's spend cap by this much (Opus 5.5
   *  measured ~1.4c per tidied recipe; x1.5 so a busy month of paid use never hits the free cap). Packs-only economics
   *  (Todd 2026-12-02): 0.021 -> 0. Paid use has its own backstop (PAID_LIMITS), so pack sales no longer grow the
   *  free/family ceiling; monthlySpendDollars stays 175. A month doc that already holds bonusMicros keeps it. */
  packSpendPerActionDollars: 0,
  /** Packs-only economics review (Todd 2026-12-02): what ALL one-time starter actions together (lib/starter.js) may cost
   *  per calendar month (UTC): min(ceilingDollars, baseDollars + revenueShare x this month's net REAL pack revenue
   *  (usage/_global_YYYY-MM packNetMicros)), counted in usage/_starter_YYYY-MM spentMicros (ledger.starterCapMicros).
   *  When it is reached, starter actions rest until the next month (nothing is lost; packs work as usual). */
  starterPool: Object.freeze({ baseDollars: 50, revenueShare: 0.05, ceilingDollars: 5000 }),
  /** Todd's change (2026-12-01, "start tracking all the costs in detail"): the cost ledger (lib/costLog.js) logs a
   *  warning once when one account's month passes this many dollars... */
  costWarnPersonDollars: 10,
  /** ...and once when the whole app's day passes this many. Warnings only: nothing is stopped by them. */
  costWarnDayDollars: 20,
});

/**
 * Todd's change (2026-11-27, "50 dollar cap is for paid?" -> "Yes"): requests paid with bought pack actions do NOT
 * stop at the $50 month cap above (that cap is for free, demo and family use). They have their own backstops:
 *  - the month cap: all paid AI together per calendar month (UTC), counted in usage/_paid_YYYY-MM spentMicros.
 *    DB review CP-1 (2026-12-02): it grows with the month's real pack revenue instead of staying at a fixed $200,
 *    so paying customers are not "paused" in a month that sells well (ledger.paidCapMicros):
 *
 *      month cap = min(monthlyCeilingDollars, monthlyCapDollars + revenueShare x net PRODUCTION pack revenue)
 *               = min($1,000, $200 + 0.75 x net revenue this UTC month)
 *
 *    net revenue = what the stores pay out for this month's real packs (RevenueCat price x (1 - tax - commission)),
 *    minus refunds, kept in usage/_global_YYYY-MM packNetMicros. Test (SANDBOX / TestFlight) packs never count.
 *    With no sales it is the old $200; it reaches the ceiling at about $1,067 net (~$1,250 of packs) in a month.
 *  - perUserDailyDollars: one account per UTC day (usage/_paiduser_<uid>_<YYYY-MM-DD> spentMicros), so a bug loop or
 *    a misused account cannot burn money (about 350 tidied recipes a day at ~1.4c, far above any real use);
 *  - warnAt: a warning is logged once a counter passes this share of its cap.
 * When a backstop is reached the request is refused with reason 'paused' and nothing is charged.
 * None of this is the $100 Cloud Billing hard stop (lib/billingStop.js), which is unchanged.
 */
const PAID_LIMITS = Object.freeze({
  /** The month cap with no pack sales (the fixed cap until 2026-12-02). */
  monthlyCapDollars: 200,
  /** Share of each net revenue dollar from real packs sold this month that is added to the month cap. Below 1, so
   *  paid AI never costs more than the packs bring in on top of the base; ~0.75 x ~4.3-5.7c net per action is
   *  ~3.2-4.2c of room per action sold, above the ~2.9c an action costs on average (useEstimateDollars). */
  revenueShare: 0.75,
  /** The month cap never goes above this, however many packs sell (raise it by hand after a review). */
  monthlyCeilingDollars: 1000,
  perUserDailyDollars: 5,
  warnAt: 0.8,
});
const PAID_MONTHLY_CAP_USD = PAID_LIMITS.monthlyCapDollars;

/**
 * DB review CP-1: what a pack brings in, when RevenueCat's event does not say. US list price per product (the same
 * products as ACTION_PACKS below), and the store commission assumed when the event has none (30%, the highest Apple
 * and Google charge, so an unknown sale never raises the paid cap by more than it should).
 */
const PACK_REVENUE = Object.freeze({
  listPriceUsd: Object.freeze({ coquina_pack_75: 4.99, coquina_pack_175: 9.99, coquina_pack_400: 19.99 }),
  fallbackCommission: 0.3,
});

/**
 * Phase 8 billing (Todd 2026-11-25, final; 2026-11-26: "No free actions. Do a demo of a recipe"). Consumable packs,
 * the same product ids on Google Play and the App Store; actions never expire (App Store 3.1.1). Nobody gets free
 * actions; the family allowlist is unlimited (its own monthly caps above).
 */
const ACTION_PACKS = Object.freeze({
  coquina_pack_75: 75, // $4.99
  coquina_pack_175: 175, // $9.99
  coquina_pack_400: 400, // $19.99, "best value"
});

/**
 * AI economics review (Todd 2026-12-02, "your recommendations"): a one-time starter of [actions] free actions per
 * PERSON (the identity hash, quota.identityKey), granted on the server after a verified sign-in (lib/starter.js). It
 * covers only requests that run on a model of one of [tiers] (worked out from the model each request actually uses, so
 * moving a kind to Opus takes it out, and moving one to Sonnet puts it in). Never expires. Never "unlimited". It does
 * not turn on cloud sync, backup, family sync, starting a family, learn-format or label reads: those need a bought pack.
 * Its AI cost goes on its own month pool (AI_LIMITS.starterPool), not on the paid backstops.
 */
const STARTER = Object.freeze({ actions: 10, tiers: Object.freeze(['haiku', 'sonnet']) });

/**
 * AI economics review (Todd 2026-12-02, "your recommendations"): family sync stays on for [months] after the family's
 * LAST pack purchase (any member's purchase renews it), instead of for ever from one pack. Each knob is one value here
 * so a later review can retune it (the app's core family.ts FAMILY_SYNC mirrors months / remindDays / maxMembers):
 *   months            the window after the last purchase
 *   remindDays        new app builds and the website show a gentle reminder this many days before it pauses
 *   maxMembers        people in one family (MAX_FAMILY in families.js)
 *   grandfatherUntil  families that already synced before this change keep sync at least until this date (UTC), at
 *                     least 12 months from any December 2026 deploy, whatever their last purchase date (lib/familySync.js)
 * When the window passes, nothing is deleted: the family's plan and list stay saved under families/{fid}, everyone's
 * own plan and list come back on their phones, and the next pack anyone in the family buys turns sharing back on.
 * The family allowlist has no end date. Advanced-feature actions stay per person, as before.
 */
const FAMILY_SYNC = Object.freeze({ months: 12, remindDays: 30, maxMembers: 20, grandfatherUntil: '2028-01-01T00:00:00Z' });

/**
 * Actions per request: 1 = one tidied recipe or one small help; organize = 3 for every 20 recipes; scan = 2.
 * AI economics review (Todd 2026-12-02, "your recommendations"):
 *  - learnformat = 0: learning an import file's layout is free to the person (once per new layout, for everyone). It
 *    still needs a bought pack (or family) and is capped per day (AI_LIMITS.learnFormatPerDay).
 *  - onOpus: what a kind costs while the model it ACTUALLY runs on (config/ai models, else AI_MODELS) is an Opus model.
 *    Adapt sold at or below cost on Opus 5.5, so it is 2 actions there and 1 (ACTION_COSTS.default) on Sonnet or Haiku.
 *    Switching Adapt to Sonnet in config/ai therefore makes it 1 action with no deploy; getQuota tells the app and the
 *    website the price (kindCosts in lib/ledger.js), so the cost shown before the tap follows too.
 */
const ACTION_COSTS = Object.freeze({ default: 1, scan: 2, learnformat: 0, organizeBatch: 20, organizePerBatch: 3,
  /** Packs-only economics (Todd 2026-12-02): Snap on Opus is priced by photo count, [n photos] -> actions (0-2 photos
   *  2 actions, 3 photos 3). On any other model it is `scan` (2) whatever the count. The app and the website show
   *  "2 actions (3 for three photos)" from getQuota costs.scan / costs.scan3. */
  scanOnOpusByPhotos: Object.freeze([2, 2, 2, 3]),
  /** Cook mode's natural voice (speak): the first natural read of a recipe. WaveNet since 2026-12-02 (lib/speak.js). */
  voice: 1,
  onOpus: Object.freeze({ adapt: 2 }) });

/**
 * US$ per million tokens, for the monthly spend cap (Anthropic list prices, 2026-11). A model not listed here (e.g.
 * a refusal fallback) is priced at the dearest row, so the cap errs towards stopping early.
 */
const MODEL_PRICES = Object.freeze({
  'claude-opus-5-5': { input: 4, output: 20, cacheRead: 0.2, cacheWrite: 5 },
  'claude-opus-5': { input: 5, output: 25, cacheRead: 0.5, cacheWrite: 6.25 },
  'claude-opus-4-8': { input: 5, output: 25, cacheRead: 0.5, cacheWrite: 6.25 },
  // Todd 2026-12-01 ("do your recommendations"): the cheaper models some kinds now use (AI_MODELS below), and nightly
  // ideas moderation (Haiku), which until now was priced at the dearest row above.
  'claude-sonnet-5-5': { input: 2, output: 10, cacheRead: 0.1, cacheWrite: 2.5 },
  'claude-haiku-5-5': { input: 0.1, output: 0.5, cacheRead: 0.01, cacheWrite: 0.125 },
});

/**
 * Todd 2026-12-01 ("do your recommendations", after the side-by-side test on 12 of his recipes): the model each kind
 * uses. Clean up and Organize gave the same answers on Haiku 5.5 at about a twentieth of the cost; Simplify and
 * Standardize matched Opus on Sonnet 5.5 at about half (Haiku lost numbers and added words there). config/ai
 * {models: {kind: id}} overrides this without a deploy (lib/aiConfig.js); only ids with a MODEL_PRICES row are accepted.
 * AI economics review (Todd 2026-12-02, "your recommendations"): a kind NOT listed here uses ANTHROPIC.model, which is
 * now Sonnet 5.5, so a new kind can never silently cost Opus prices. The kinds that stay on Opus are listed by name.
 * Adapt and Snap move to Sonnet only after their side-by-side test (tools/model-side-by-side.js) passes: set
 * config/ai {models: {adapt: 'claude-sonnet-5-5'}} (no deploy; Adapt then costs 1 action, ACTION_COSTS.onOpus).
 */
const AI_MODELS = Object.freeze({
  tidy: 'claude-haiku-5-5',
  tidybatch: 'claude-haiku-5-5',
  organize: 'claude-haiku-5-5',
  simplify: 'claude-sonnet-5-5',
  standardize: 'claude-sonnet-5-5',
  // Todd 2026-12-01 (collector build plan): filing is organize-like (Haiku); comparing needs Sonnet's reading.
  filecollections: 'claude-haiku-5-5',
  compare: 'claude-sonnet-5-5',
  // Todd 2026-12-01: the barcode scanner's label read (~0.014c a read): brand and product from one photo. Todd
  // 2026-12-02 ("stay on haiku"): it stays on Haiku (1 action per 50 reads).
  label: 'claude-haiku-5-5',
  // AI economics review (Todd 2026-12-02): on Opus by name until a side-by-side on Sonnet passes (Adapt, Snap); learning
  // an import layout stays on Opus (rare, and free to the person: ACTION_COSTS.learnformat).
  adapt: 'claude-opus-5-5',
  scan: 'claude-opus-5-5',
  learnformat: 'claude-opus-5-5',
});

/**
 * AI economics review, "Cache and precompute" (Todd 2026-12-02, "build caches"): answers kept so the same work is not
 * paid for twice (lib/answerCache.js). Server-only Firestore collections; no rule matches them, so no client can read
 * or write them. config/ai {cache: {off, kinds: {kind: false}, products}} switches any of it off without a deploy
 * (lib/aiConfig.js).
 *
 *   answers   aiAnswerCache/{sha256(kind, model, prompt version, payload)}: the checked answer to that exact input.
 *             Only kinds whose answer depends on nothing but the payload, the model and the prompt (KINDS below; why
 *             each other kind is left out: lib/answerCache.js). Stored only once STORE_AFTER_SEEN identical requests
 *             were seen, so a recipe one person sends once is never kept (only a one-way hash marker of it).
 *   products  products/{GTIN-14}: brand, product and category from label reads, so the next scan of that barcode
 *             with a photo answers without a model call. Served once CONFIRM_READS reads of it agreed.
 *
 * chargeOnHit: a cached answer costs the person what a fresh one would (Todd: the saving is ours). false = free hit.
 * version: bump to drop every cached answer at once (for a change to the server's answer checks; a prompt, schema or
 * model change already gives new keys by itself). expiresAt + a Firestore TTL policy delete old docs (one-time setup:
 * docs/AI_CACHE.md).
 */
const CACHE = Object.freeze({
  enabled: true,
  chargeOnHit: true,
  version: 1,
  collection: 'aiAnswerCache',
  kinds: Object.freeze(['simplify', 'tidy', 'standardize', 'compare']),
  ttlDays: 90,
  storeAfterSeen: 2,
  maxAnswerChars: 200000,
  products: Object.freeze({ enabled: true, collection: 'products', ttlDays: 365, confirmReads: 2 }),
});

/** Models the server-side refusal fallback (ANTHROPIC.fallbackBeta) is not offered on: requests to them go without it. */
const MODELS_WITHOUT_FALLBACK = Object.freeze(['claude-haiku-5-5']);

/** Server-side kinds. The app's AiKind enum maps onto these in FunctionsAiGateway. */
// Todd 2026-12-01 ("finish building your rec's", audit item 14): ask, substitute, tags, remix, mealplan, cleanup and
// mealtrain were removed: no app or website called them. An old install that sends one gets 'Unknown AI request.'
const AI_KINDS = Object.freeze(['simplify',
  // Todd 2026-12-01 ("add that in place of the OCR we had"): the barcode scanner's read of a package label photo; the
  // answer is the pantry item's name. An advanced feature (packs or family only); 1 action per 50 reads (lib/label.js).
  'label',
  'organize', 'tidy', 'scan', 'learnformat',
  // Todd's change (1.0.38): batch Clean up, up to 6 recipes per call (1 action per recipe, unchanged ones given back).
  'tidybatch',
  // Todd's change (1.0.21): "Adapt to my preferences" (swaps per the cook's wishes, saved as a copy; 1 use).
  'adapt',
  // Todd 2026-12-01 (item 8): "Standardize ingredients" on one recipe: house style, names, order of use (1 use).
  'standardize',
  // Todd 2026-12-01 (collector build plan): "File these for me" (nested collections; 3 actions per 20 recipes, like
  // organize) and the comparison lab's "What makes each one different?" (1 action).
  'filecollections', 'compare']);

/** Firestore paths, so rules, functions and tests agree. */
const PATHS = Object.freeze({
  usageCollection: 'usage',
  familyAllowlist: 'config/familyAllowlist',
  /** Phase 8: the person's action ledger (server writes only; the owner reads it). */
  actions: (uid) => `users/${uid}/entitlements/actions`,
  /** Phase 8: one doc per store transaction (webhook idempotency). No client access. */
  purchases: 'purchases',
  /** Learned import formats: written only by saveImportFormat (Admin SDK), read by every signed-in user. */
  importFormats: 'importFormats',
  /** Todd's change (1.0.22): the person's acceptance records (create-only by the owner; firestore.rules). */
  consent: (uid, id) => `users/${uid}/consents/${id}`,
  /** Todd's change (1.0.22): the latest "partly" Adapt answer waiting for Save (server writes only; owner may read). */
  adaptPending: (uid) => `users/${uid}/entitlements/adaptPending`,
});

/**
 * Todd's change (1.0.22): the Adapt disclaimer. The app shows exactly [text] once per [version] and writes
 * users/{uid}/consents/adapt_v{version} (textHash = sha256 of [text], hex) before the first Adapt; aiRequest refuses
 * kind 'adapt' while that record is missing. Change the text = bump the version (the app's AdaptLogic must match).
 */
const ADAPT_DISCLAIMER_TEXT = 'Adapted recipes are created automatically as a convenience. They may miss ingredients, '
  + 'substitutions or cross-contact. Do not rely on them for food allergies, intolerances or medical diets. Always '
  + 'check every label and ingredient yourself.';
const ADAPT_DISCLAIMER = Object.freeze({
  version: 1,
  text: ADAPT_DISCLAIMER_TEXT,
  textHash: require('node:crypto').createHash('sha256').update(ADAPT_DISCLAIMER_TEXT, 'utf8').digest('hex'),
  docId: 'adapt_v1',
});

/** Todd's change (1.0.22): a "partly" Adapt answer can be saved (and paid for) for this long. */
const ADAPT_PENDING_HOURS = 24;

/** Callable region; must match FirebaseConfig.FUNCTIONS_REGION in the app. */
const REGION = 'us-central1';

/**
 * SY-2 (Todd 2026-12-02, "build all your recommendations"): the nightly clampFutureStamps job (lib/tsClamp.js).
 * apply: false = DRY RUN, it only logs what it would change. Turn it on (a one-line PR) after a few nights of logs
 * look right. aheadMs: a stamp further ahead of the server's clock than this is set back to now. lookbackMs: each run
 * reads the sync documents whose `_m` is newer than this (a little over a day, so a late run misses nothing).
 */
const TS_CLAMP = Object.freeze({ apply: false, aheadMs: 24 * 60 * 60 * 1000, lookbackMs: 26 * 60 * 60 * 1000, maxDocs: 20000 });

/** Todd, 2026-11-27 17:40Z: the web app's origins, allowed on the family callables and deleteAccount. Todd, 2026-12-02 ("AI
 * features should come to the website"): aiRequest too, so the website's recipe page runs the same advanced features.
 * Todd, 2026-12-03: the site moved to coquina.cooking; coquina.classical.coffee stays allowed (an old tab, the Worker
 * still serves its files and /api) until it is retired.
 * A staging deploy adds its own site from functions/.env.staging (COQUINA_EXTRA_WEB_ORIGINS, comma-separated; the
 * Firebase CLI loads that file only for `--project staging`, docs/STAGING.md). Production never sets it. */
const WEB_ORIGINS = ['https://coquina.cooking', 'https://coquina.classical.coffee', 'https://recipe-14bb2.web.app',
  ...String(process.env.COQUINA_EXTRA_WEB_ORIGINS || '').split(',').map((o) => o.trim()).filter((o) => /^https:\/\/[^/\s]+$/.test(o))];

/**
 * Kill switch for the real model. false = every aiRequest gets the canned stub answer ("stub": true) and the app
 * keeps its offline rules. Flip to false and redeploy aiRequest to roll back without touching any other code.
 * For a pause WITHOUT a deploy, set config/ai {off: true} in the Firebase console instead (lib/aiConfig.js).
 */
const AI_ENABLED = true;

// App Check on every callable (all of them read this flag). Monitor mode during rollout; see docs/SCALE.md.
// Enforce after App Check metrics are clean. Until then, sign-in and AI_LIMITS are the protection:
// raising those limits or opening the app to the public is the time to revisit this.
// Keep this false: refusing is now done by APP_CHECK below (lib/appCheck.js), which logs every request it would refuse
// first. Turning this on would make firebase-functions refuse before anything is logged.
const AI_ENFORCE_APP_CHECK = false;

/**
 * App Check on every callable (2026-12-02, "prepare for 500,000 users"; lib/appCheck.js). THE switch for callables.
 *   mode: 'monitor'  log requests with a missing or invalid App Check token (marker `coquina.appcheck`), refuse nothing
 *   mode: 'enforce'  refuse them on every callable ('unauthenticated')
 *   enforce: [...]   callable names to refuse on while mode is still 'monitor', e.g. ['aiRequest'] first
 * Flip only after the metric shows the current app and website send valid tokens (docs/SCALE.md, App Check). Todd's
 * GrapheneOS phone can pass Play Integrity only while the console's device-integrity requirement stays off (and only
 * with sandboxed Google Play and a Play-installed app): confirm his own calls stop showing in the metric first.
 */
const APP_CHECK = Object.freeze({ mode: 'monitor', enforce: Object.freeze([]) });

/**
 * The minimum-version gate (2026-12-02, lib/appVersion.js, docs/APP_CHECK.md). The minimums themselves live in the
 * Firestore doc config/app (minBuild {android, ios}, minWeb), which the app and the website read to show their update
 * screens; changing them needs no deploy.
 *   refuseBelowMin: false  callables only LOG the caller's build (with the App Check marker)
 *   refuseBelowMin: true   callables also refuse a build below config/app's minimum with failed-precondition
 *                          {reason: 'updateRequired'} (the app and the website then show their update screen)
 * Requests that carry no build (store build 1012 before its over-the-air update, scripts) are never refused by this.
 */
const VERSION_GATE = Object.freeze({ refuseBelowMin: false });

/**
 * Claude via Anthropic Workload Identity Federation: NO API key anywhere. The deployed function asks the Google
 * metadata server for an identity token (audience https://api.anthropic.com) for the default compute service account
 * 235618445593-compute@developer.gserviceaccount.com, and the SDK exchanges it for a short-lived Anthropic token
 * under the federation rule below. These are identifiers, not secrets.
 */
const ANTHROPIC = Object.freeze({
  /** The model for a kind AI_MODELS does not list (AI economics review, 2026-12-02: Sonnet 5.5, not Opus). */
  model: 'claude-sonnet-5-5',
  organizationId: 'dc30f998-df6a-4c62-aba0-c19c9b959577',
  federationRuleId: 'fdrl_015tCcbpXoGkuqA5b4zFKCoU',
  serviceAccountId: 'svac_01PLpGePnaqMCd7fa9aQtuJ6',
  // Single workspace (Default) on the rule, so workspaceId is omitted and the server picks it.
  baseURL: 'https://api.anthropic.com',
  audience: 'https://api.anthropic.com',
  /** Per-attempt HTTP timeout. With maxRetries 2 the worst case (3 x 50 s + backoff) stays under aiRequest's 180 s. */
  timeoutMs: 50000,
  maxRetries: 2,
  /** Metadata-server identity token fetch timeout. */
  identityTimeoutMs: 5000,
  /** Token exchange (identity token -> Anthropic token) timeout; the SDK sets none of its own. */
  exchangeTimeoutMs: 15000,
  /** Server-side refusal fallback (beta). Set false to send plain requests without the beta header. */
  serverSideFallback: true,
  fallbackBeta: 'server-side-fallback-2026-07-01',
});

/** aiRequest's function timeout (seconds). Must stay above ANTHROPIC.timeoutMs x (maxRetries + 1). */
const AI_FUNCTION_TIMEOUT_SECONDS = 180;

/**
 * "Tidy in the background" (Todd 2026-12-02): a Tidy everything, Clean up or Organize run over TIDY_BATCH_MIN_RECIPES or
 * more recipes goes through Anthropic's Message Batches API (half the token price; most batches end within an hour,
 * at most 24 h) instead of one aiRequest at a time. lib/tidyJobs.js has the whole design.
 *   minRecipes     THE threshold. The app's core (packages/core TIDY_BATCH_MIN_RECIPES, also the website's) uses the
 *                  same number to choose the way before it starts; `start` checks it again here.
 *   kinds          the only kinds a job may hold (Clean up batches of 6, Organize 20 at a time, Simplify one each).
 *   priceFactor    what batch tokens cost against MODEL_PRICES (50% off). The saving is Coquina's: the person pays the
 *                  same actions as for an instant run (Todd: "same action price as today").
 *   cacheTtl       the system prompt is cached for 1 hour in a batch (the batch docs recommend it: a batch can run past
 *                  5 minutes); a 1-hour cache write costs 2x the input price, cacheWrite1hFactor below.
 *   resultDays     a finished job's answers wait this long for the person to collect them, then the poller deletes it.
 *   maxRequests    requests (one Clean up batch, one Organize group or one Simplify) one job may hold. Anthropic takes
 *                  100,000 / 256 MB a batch; 3000 here covers a box of about 2,000 recipes with every tool.
 *   maxPerAdd      requests one `add` call may carry (the app sends them in chunks).
 *   resultsPage    answers one `results` call returns.
 *   pollSchedule   the one scheduled poller (lib/tidyJobs.js: about $0.10 a month of Cloud Scheduler + invocations).
 *   statusPollMs   a person asking `status` makes their own job be checked at most this often (else the poller does).
 *   leaseMs        one poll of a job at a time (the poller and a status call never both process the same job).
 *   buildingMinutes a job still being built (begin/add without start) this long is abandoned and deleted.
 */
const TIDY_BATCH = Object.freeze({
  minRecipes: 50,
  kinds: Object.freeze(['tidybatch', 'organize', 'simplify']),
  priceFactor: 0.5,
  cacheTtl: '1h',
  cacheWrite1hFactor: 2,
  resultDays: 7,
  maxRequests: 3000,
  maxPerAdd: 40,
  resultsPage: 40,
  pollSchedule: 'every 5 minutes',
  statusPollMs: 60 * 1000,
  leaseMs: 8 * 60 * 1000,
  buildingMinutes: 60,
  collection: 'tidyJobs',
  orphans: 'tidyJobOrphans',
});

/**
 * Phase 8: export (and so deploy) revenueCatWebhook. false until Todd has turned on Secret Manager and set
 * REVENUECAT_WEBHOOK_AUTH (billing-setup.md step 4): while the function is exported, every deploy of this codebase
 * checks its secret, and with the Secret Manager API off that check fails the whole deploy (2026-11-27). The emulator
 * always exports it (tests).
 */
const REVENUECAT_WEBHOOK_ENABLED = true; // 2026-11-27 02:35Z: secret set (Secret Manager v1), webhook deployed

module.exports = { TIDY_BATCH, TS_CLAMP, AI_MODELS, MODELS_WITHOUT_FALLBACK, WEB_ORIGINS, PAID_LIMITS, PAID_MONTHLY_CAP_USD, PACK_REVENUE, ADAPT_DISCLAIMER, ADAPT_PENDING_HOURS, REVENUECAT_WEBHOOK_ENABLED, AI_LIMITS, ACTION_PACKS, ACTION_COSTS, MODEL_PRICES, AI_KINDS, PATHS, REGION, AI_ENABLED, AI_ENFORCE_APP_CHECK, ANTHROPIC, AI_FUNCTION_TIMEOUT_SECONDS };
module.exports.APP_CHECK = APP_CHECK; // App Check switch (lib/appCheck.js), on its own line
module.exports.STARTER = STARTER; // one-time starter actions (lib/starter.js), on its own line
module.exports.FAMILY_SYNC = FAMILY_SYNC; // family sync window (lib/familySync.js), on its own line
module.exports.CACHE = CACHE; // answer + barcode caches (lib/answerCache.js), on its own line
module.exports.VERSION_GATE = VERSION_GATE; // minimum-version switch (lib/appVersion.js), on its own line too
