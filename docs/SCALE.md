# Scale playbook: migrate up as users grow

Todd, 2026-12-02: "make notes and remind me on how to migrate up as we gain users". This is the list, ordered by
monthly active users (MAU), of what to check, what to change, who must OK it and how to undo it. Numbers come from the
packs-only AI economics review (2 Dec 2026, expected case) and the database review. They are estimates: the real bill,
Expo's usage page and the reminders below decide when to act, not the user count alone.

**Todd OKs** anything that adds cost, changes store prices, raises a spend ceiling or limit, or touches the $100
Google Cloud stop. Lowering a limit or a cost needs no OK, but tell Todd.

A code change below is a one-line PR to `main`; the server deploys itself on merge, so **undo = revert that commit**.
A console change is undone by putting the old value back.

## Automatic reminders (`scaleWatch`)

Every day at 04:20 Chicago time the `scaleWatch` job (`firebase/functions/lib/scaleWatch.js`) reads the month's
app-wide counters (about 60 document reads a day, never anyone's own documents) and logs one line per metric:

```
{"message":"coquina.scale","metric":"paid_ai_ceiling","value":610,"limit":1000,"pct":61,"unit":"usd","tier":"25k",
 "monthCap":875,"nextStep":"Paid AI has cost $610 this month against the $1,000 ceiling (...). Todd's OK: once a month
 passes $600, raise it to 2500, after raising the Anthropic limit by the same amount. ...","month":"2026-12"}
```

The first time in a month a metric passes **70%** or **90%** of its limit it also logs a `coquina.scale.alert` line,
which is **emailed to Todd** ("Coquina: scale reminder", with the metric, the next step and the section of this page).
Each metric and level is emailed at most once a month. Nothing is stopped by a reminder.

| Metric | What it is | Limit | Section |
|---|---|---|---|
| `free_family_ai` | Free, family and starter AI this month (usage/_global spentMicros) | `AI_LIMITS.monthlySpendDollars` ($175) + pack bonus | [Before launch](#before-launch-now) |
| `starter_pool` | Starter actions' AI this month (once the starter pool is merged) | `AI_LIMITS.starterPool` ($50 + 5% of net pack revenue) | [Before launch](#before-launch-now) |
| `voice_chars` | Natural voice characters synthesized this month | `speak.js LIMITS.globalMonthlyChars` | [3.5k](#35k-monthly-users), [10k](#10k-monthly-users) |
| `anthropic_month` | All AI this month, our estimate of the Anthropic bill (aiCosts) | `scaleConfig.js anthropicOrgLimitDollars` ($450, Todd keeps it equal to the Console) | [10k](#10k-monthly-users) |
| `revenuecat_free` | Pack revenue before store fees (net / 0.85, an estimate) | $2,500 a month (RevenueCat's free allowance) | [10k](#10k-monthly-users) |
| `paid_ai_ceiling` | AI paid with bought actions this month | `PAID_LIMITS.monthlyCeilingDollars` ($1,000) | [25k](#25k-monthly-users) |
| `mau_floor` | Accounts that used an advanced feature or natural voice this month | the next tier below (1,000, 3,500, 10,000, ...) | the tier it names |

**MAU is not counted on the server.** `mau_floor` is the honest stand-in: a count (not a read) of this month's
`aiCosts/{month}/people`. Everyone in it used the app this month, but most people who open Coquina never use AI, so
real MAU is higher, maybe several times higher. Use it as "at least this many", and read the real numbers below.

**One-time setup (Todd, Google Cloud Shell, repo root).** The same command as the other ops alerts; it now also creates
the `coquina_scale_alerts` log metric and the "Coquina: scale reminder" policy. Dry run first, then apply:

```
OPS_ALERT_EMAIL='<the address the budget alerts go to>' node firebase/tools/ops-setup.js alerts
OPS_ALERT_EMAIL='<the address the budget alerts go to>' node firebase/tools/ops-setup.js alerts --apply
```

(or `node firebase/tools/ops-setup.js alerts --channel <channel id> --apply`; details in docs/BACKUPS-AND-ALERTS.md.)
To read the daily numbers: Logs Explorer, `jsonPayload.message="coquina.scale"`. When you change the Anthropic limit in
the Console, change `anthropicOrgLimitDollars` in `firebase/functions/scaleConfig.js` too (a one-line PR).

### What the server cannot see (check once a month)

| Number | Where | Free signal from Google? |
|---|---|---|
| Real MAU | Firebase console > Analytics (if on); Expo update users are about 85% of MAU; website visitors in Cloudflare | No |
| Expo update users (free plan: 1,000 a month) | expo.dev > the organization > Usage / Billing | No (Expo's own page and emails) |
| Google Cloud bill (the $100 stop) | Cloud console > Billing > Reports; the budget's emails | **Yes**: budget emails at 50 / 90 / 100% (Billing > Budgets & alerts) |
| Anthropic's real bill | Claude Console > Usage and Cost | No, but the Console emails at the % you set (docs/BACKUPS-AND-ALERTS.md section 4); `anthropic_month` estimates it daily |
| Play Integrity calls a day (10,000 until raised) | Play Console > App integrity > Play Integrity API | **Partly**: once the Cloud project is linked, Cloud console > APIs & Services > Play Integrity API shows requests a day and its quota (a quota alert can be added in Monitoring). Firebase console > App Check > APIs shows verified requests |
| Cloudflare Worker requests a day (free: 100,000) | Cloudflare dashboard > Workers & Pages > the Coquina worker > Metrics | No |
| Paying share of MAU | RevenueCat > Overview (customers who bought this month) / real MAU | No |

## Before launch (now)

- **Check:** `node firebase/tools/ops-setup.js status` shows every alert "on" (scale reminder included); the Google
  budget emails at 50 / 90 / 100%; the Anthropic limit (~$450) with Console emails at 50% and 80%.
- **Change:**
  - Run the one-time setup above (Todd).
  - Confirm pack prices in App Store Connect and Play Console: coquina_pack_75 $4.99, coquina_pack_175 $9.99,
    coquina_pack_400 $19.99 (must match `config.js PACK_REVENUE.listPriceUsd` and the app's `packs.ts`). Enrol in
    Apple's Small Business Program (15%) (Todd).
  - In flight from the economics review: voice cap 4,000,000 on WaveNet; `AI_LIMITS.packSpendPerActionDollars` 0.021
    -> 0; starter actions in their own fields with their own pool; learn-format daily caps.
  - Link the Cloud project in Play Console for Play Integrity now (no cost; see [10k](#10k-monthly-users)).
- **Who OKs:** Todd (store consoles, Apple program).
- **Undo:** each item is a revert or the old console value.
- **If `free_family_ai` or `starter_pool` warns:** look for one heavy account first (`node firebase/tools/ai-costs.js`).
  Real growth: move Sonnet kinds to Haiku in `config/ai` (no deploy), or Todd raises `monthlySpendDollars` /
  `starterPool.baseDollars`.

## 1k monthly users

Expected near 1,200 MAU: **Expo's free plan covers 1,000 app update users a month.**

- **Check:** expo.dev > Usage: update users this cycle. The `mau_floor` reminder for tier 1k means "look now".
- **Change (pick one):**
  - Expo **Starter**: $19 a month, 3,000 update users included, then $0.005 each (expo.dev > Billing > change plan).
  - Or stop automatic store-app updates: in coquina-app, Settings > Secrets and variables > Actions > Variables, set
    `OTA_PRODUCTION` = `off`, and publish production updates by hand (`eas update --channel production`) only when
    needed. Fewer updates, fewer update users.
- Also: reads per active user per day (below, "Firestore reads"); most people are on the App Check store build.
- **Who OKs:** Todd (adds cost).
- **Undo:** downgrade the Expo plan (takes effect next cycle), or set `OTA_PRODUCTION` back to `on`.

## 3.5k monthly users

Expected near 3,400 to 3,700 MAU: the voice cap at 900,000 characters, then **the $100 Google Cloud stop, which stops
the whole app** (Firestore, Functions, Storage, voice) until billing is re-linked.

- **Check:** the budget emails and Billing > Reports; `voice_chars`.
- **Change:**
  - **Voice:** `firebase/functions/lib/speak.js` `LIMITS.globalMonthlyChars` to 4,000,000, only with the WaveNet voices
    (free to 4M a month). On Neural2 every million over 1M costs $16 (Todd's OK).
  - **The $100 stop: Todd's call; nothing is built for it.** Decide before 3,000 MAU or the first month the bill passes
    $50. Suggested: 3x the last full month's Google bill, never under $300, with budget emails at 50 / 90 / 100%.
    How: see "The $100 hard stop" below (console only). The database review's lower cost estimate puts the trip at
    25,000+ users; plan for the earlier one until the bill says otherwise.
- **Who OKs:** Todd (both).
- **Undo:** revert the speak.js commit; put the budget amount back.

## 10k monthly users

Expected near 10,000 to 15,000 MAU: the Anthropic limit (~$450, near 12,000), RevenueCat's fee, Play Integrity before
App Check is enforced, and the 4M voice cap (near 15,000).

- **Check:** `anthropic_month` (and its `suggestedLimit`), Claude Console > Usage, `revenuecat_free`, Play Console's
  Play Integrity usage, `voice_chars`.
- **Change:**
  - **Anthropic limit** ~$450 -> about **$1,350** (paid ceiling $1,000 + free/family $175 + starter ~$100 + $75), before
    10,000 MAU, so the app's own "paused" message comes before Anthropic refuses everything. Claude Console > Settings
    > Limits (workspace or organization, as docs/BACKUPS-AND-ALERTS.md section 4). Then set `anthropicOrgLimitDollars`
    in `firebase/functions/scaleConfig.js` to the same number. Rule: the limit always stays above the sum of the app's
    ceilings; raise it whenever one of them goes up.
  - **Play Integrity:** Play Console > App integrity > Play Integrity API > link Cloud project recipe-14bb2, then ask
    for more than 10,000 requests a day (free). Must be done before App Check is enforced or about 5,000 daily Android
    users (~25,000 to 32,000 MAU).
  - **App Check enforce:** follow docs/APP_CHECK.md step 3, in order: callables one at a time (`config.js APP_CHECK`
    `enforce: ['aiRequest']`, then `getQuota`, then `mode: 'enforce'`), then Firestore, then Storage, each only when
    step 2's numbers say so. Min-version gate: no doc on main yet; when it lands, use it to move people off app builds
    without App Check before enforcing, and link it here.
  - **Voice:** `speak.js LIMITS.globalMonthlyChars` 4,000,000 -> 12,000,000 (at most about $32 a month).
  - **RevenueCat:** in a month past $2,500 of revenue it charges 1% of all of it. Nothing to change; count it.
  - Replace the estimates with measured numbers (tokens, mix, paying share, spend per payer, Google cost per MAU). Test
    the starter size (5, 10, 20) against first-pack conversion. Optional: US web checkout for packs.
  - Authentication: if the project was ever upgraded to Identity Platform, MAU above 50,000 are billed per user.
- **Who OKs:** Todd (Anthropic limit, voice 12M, enforcement order).
- **Undo:** lower the limit; revert the APP_CHECK commit or press Unenforce (docs/APP_CHECK.md); revert speak.js.

## 25k monthly users

Expected near 20,000 to 36,000 MAU: **the paid AI ceiling** ($1,000 a month; paying customers see "paused" above it)
and Play Integrity's default quota (near 32,000).

- **Check:** `paid_ai_ceiling` (its 70% email, $700, is the latest point to act; the rule is $600), the real bill
  against the table below, Play Integrity quota granted.
- **Change:** raise the Anthropic limit by $1,500 **first**, then `firebase/functions/config.js`
  `PAID_LIMITS.monthlyCeilingDollars` 1000 -> 2500. Later, about 2.5x last month's paid AI. Re-run the cost table
  against the real bill; steady for 3 months? consider committed use discounts (below).
- **Who OKs:** Todd (raises a spend ceiling).
- **Undo:** revert the config.js commit.

## 50k monthly users

Expected near 39,000 to 67,000 MAU: Expo Starter stops being the cheap plan, and the website's Cloudflare free plan.

- **Check:** Expo > Usage; Cloudflare > Workers > Metrics (requests a day).
- **Change:**
  - **Cloudflare Workers Paid**, $5 a month with 10 million requests, then $0.30 a million: once the Worker passes
    50,000 requests a day (the free plan errors for the rest of the day at 100,000). Cloudflare dashboard > Workers &
    Pages > Plans. `web/wrangler.toml` does not change.
  - **Expo Production**, $199 a month with 50,000 update users, near 39,000 app users (Starter's $0.005 each costs more
    from there). Or keep `OTA_PRODUCTION=off`.
  - Voice above 12,000,000 if `voice_chars` warns (about $4 per extra million).
- **Who OKs:** Todd (adds cost).
- **Undo:** downgrade the plans (next cycle).

## 100k monthly users

- **Check:** cost per MAU in the bill; Anthropic 429 (rate limit) errors in the aiRequest logs; function latency.
- **Change:** answer cache for popular imported recipes and a barcode cache for label reads; Batch API (50% off) for
  overnight Tidy everything; a higher Anthropic usage tier; a Firebase / Google Cloud support plan; load-test aiRequest,
  getQuota and the family callables in staging; committed use discounts on the steady floor (below).
- **Who OKs:** Todd (support plan, commitments).
- **Undo:** caches and batching are code (revert); a commitment cannot be undone, so commit only to the floor.

## 500k monthly users

- **Check:** yearly proceeds per store against $1M (Apple's 15% becomes 30% on later sales that year; Play's fee rises).
- **Change:** re-run the economics at the higher fee and decide on US web checkout (a lawyer first); revisit maxInstances,
  minInstances, region and commitments with real traffic.
- **Who OKs:** Todd.

## Monthly check (any size)

| Metric | Act when | Do |
|---|---|---|
| Paying share of MAU | under 1.2% for two months | Revisit the starter size; add a $1.99 / 25-action entry pack: both store consoles, `config.js ACTION_PACKS` and `PACK_REVENUE.listPriceUsd`, the app's `packages/core/src/billing/packs.ts` (Todd: store prices) |
| All running costs / net pack revenue | above 40% | Find the largest line (an AI kind, Google, Expo) and cut it |
| AI / net pack revenue | above 25% | Reroute (`config/ai` models) or reprice the costliest kind |
| Cost per paid action, any kind | above $0.025 | Reprice that kind in actions (Todd: user-facing price) |
| Actions given back / calls | above 10% | Fix prompts or guards |
| Google Cloud cost per MAU | above $0.05 | Profile Firestore reads and photo egress (below) |
| Any budget or cap | above 80% | This page, or degrade: Sonnet -> Haiku in `config/ai`, then pause new paid AI |

## Reference

### Where to look

| Signal | Where |
|---|---|
| Users | Firebase console > Authentication (total), Analytics or Crashlytics (daily / monthly active), `mau_floor` |
| Firestore reads, writes, deletes | Firebase console > Firestore > Usage; Cloud Monitoring `firestore.googleapis.com/document/read_count` (and write_count, delete_count) |
| Egress | Cloud console > Billing > Reports, grouped by SKU ("Network ... Egress" for Firestore, Cloud Storage and Cloud Run) |
| AI spend | `coquina.scale` lines; Firestore `aiCosts/{YYYY-MM}` (`node firebase/tools/ai-costs.js`); Claude Console usage |
| Function errors | Cloud console > Cloud Run > each function > Metrics; Logs Explorer `severity>=ERROR` |
| App Check | metric `logging/user/coquina_appcheck_unverified` and Firebase console > App Check > APIs (docs/APP_CHECK.md) |
| Bill | Cloud console > Billing > Reports (by service), and the budget's emails |

### Firestore reads per day
About $0.03 per 100,000 reads (us-central1); free tier 50,000 a day.

| At | Do |
|---|---|
| Over ~200 reads per active user per day | Something re-reads whole collections: check the family recipe and group ratings listeners, and that delta sync (`_m`) is used. |
| 1 M a day (~$9 a month) | Normal around 20,000-30,000 users. |
| 10 M a day (~$90 a month) | Read-cost review: which collection, which screen. Consider a Firestore committed use discount once steady. |
| 30 M a day (~$270 a month) | Expected near 500,000 users. Much earlier means a listener is looping: find it before it finds the hard stop. |

The app-wide month counters are sharded (`lib/shardedCounter.js`), so AI and voice calls no longer queue on one doc.

### Egress (downloads)
| At | Do |
|---|---|
| Cloud Storage downloads over ~100 GB a month | The free allowance is about used up; then roughly $0.12 a GB. Check photos are downscaled. |
| Over 500 GB a month (~$60) | Put photos behind a CDN and stop sending family box photos as base64 inside callable responses. |
| Firestore egress over 10 GB a month | The per-user read review above: egress follows reads. |

### Function errors
| At | Do |
|---|---|
| Error rate over 1% for 15 minutes on any callable | Look at the logs; usually a deploy. Revert the commit on `main` (deploys by itself). |
| Over 5%, or aiRequest timeouts rising | Revert first, investigate after. Check Anthropic status and the `ANTHROPIC` timeouts in config.js. |
| Instances at maxInstances, or p95 latency over 5 s | Raise maxInstances for that function; consider minInstances 1 on getQuota and aiRequest once traffic is steady (a few dollars to ~$15 a month each). |
| `coquina.appcheck` with `action="rejected"` from current builds | An enforcement step was too early: revert the `APP_CHECK` change (docs/APP_CHECK.md). |

### The $100 hard stop

**Not changed by this work: Todd decides the number.** A Cloud Billing budget of $100 a month on recipe-14bb2 publishes
to the Pub/Sub topic `billing-kill`; at or over budget the `stopBilling` function detaches billing from the project
(`firebase/functions/lib/billingStop.js`). It does not cover Anthropic (AI) spend. When it trips, everything paid stops
at once, and billing data lags by hours, so the real spend is already past it.

**How to change it (console only, no code or deploy):** Cloud console > **Billing** > **Budgets & alerts** > the budget
on recipe-14bb2 that publishes to `billing-kill` > **Edit** > Amount > Save. Keep its Pub/Sub connection.
`stopBilling` compares each notification's `costAmount` with its `budgetAmount`, so it follows the new amount. If you
buy committed use discounts, add the monthly commitment on top: it is billed whatever happens.

### Committed use discounts (CUDs)

| Service | Discount | Consider when |
|---|---|---|
| Firestore | 20% for 1 year, 40% for 3 years (operations, not storage) | operations steady at ~$300 a month or more for 3 months |
| Cloud Run functions | 17% for 1 or 3 years (compute flexible CUD) | functions compute steady at ~$300 a month or more |
| Cloud Storage | none | manage with downscaling, caching and a CDN instead |
| Anthropic | volume terms through Anthropic sales | AI spend is the largest line and steady |

Cloud console > Billing > **Committed use discounts** > Purchase. A commitment cannot be cancelled and is billed for the
whole term. Commit only to the floor: about 70% of the lowest of the last three months, never the peak.
