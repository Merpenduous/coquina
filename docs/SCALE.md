# Scale playbook: from launch to 500,000 users

Written 2026-12-02 ("prepare us for that level of scale ... before anyone has installed it"). What to watch, the number
at which to act, and what to do. Dollar figures are planning estimates, scaled from the database review's cost model
(about $15-45 a month of GCP at 10,000 registered users, 50% active, 30% with cloud sync). Re-check them against the
real bill every month; actual usage will differ.

| Registered users | Firestore reads / month | GCP bill / month (counts toward the hard stop) | AI (Anthropic, outside the stop) |
|---|---|---|---|
| 1,000 | ~1.6 M (about the free tier) | ~$3-12 | bounded by the app's caps |
| 10,000 | ~16 M | ~$15-45 | caps start to bind |
| 50,000 | ~80 M | ~$75-225 | caps; raise with pack revenue |
| 100,000 | ~160 M | ~$150-450 | caps; raise with pack revenue |
| 500,000 | ~800 M (~27 M a day) | ~$750-2,250 | caps; raise with pack revenue |

**The $100 hard stop trips somewhere between about 25,000 and 65,000 users from normal growth alone** (sooner with abuse).
When it trips, billing is detached and everything paid stops at once. At that size the Firestore free tier (50,000 reads
a day) is gone within minutes, so a trip is a full outage until billing is re-linked. See "The $100 hard stop" below.

## Where to look

| Signal | Where |
|---|---|
| Users | Firebase console > Authentication (total), Analytics or Crashlytics (daily / monthly active) |
| Firestore reads, writes, deletes | Firebase console > Firestore > Usage; Cloud Monitoring `firestore.googleapis.com/document/read_count` (and write_count, delete_count) |
| Egress | Cloud console > Billing > Reports, grouped by SKU ("Network ... Egress" for Firestore, Cloud Storage and Cloud Run) |
| AI spend | Firestore `aiCosts/{YYYY-MM}` (the app's cost ledger); logs `aiCosts:` warnings (over $10 an account, over $20 a day); Anthropic console usage |
| Function errors | Cloud console > Cloud Run > each function > Metrics (5xx, latency, instances); Logs Explorer `severity>=ERROR` |
| App Check | metric `logging/user/coquina_appcheck_unverified` and Firebase console > App Check > APIs (docs/APP_CHECK.md) |
| Bill | Cloud console > Billing > Reports (by service), and the budget's emails |

Turn every "act at" line below into an alert (Monitoring > Alerting, email and push to Todd's phone) once, before
launch: the database review's RO-6 lists the log alerts (`stopBilling`, `aiCosts:`, `paid backstop`, `deleteAccount
failed`, function error rate).

## Thresholds and actions

### Users
| At | Do |
|---|---|
| Before launch | Alerts above. Budget email thresholds at 50 / 75 / 90%. Point-in-time recovery + daily backups (review RO-1). App Check registration (docs/APP_CHECK.md step 1). Ask for more Play Integrity quota. |
| 1,000 monthly active | Look at reads per active user per day (below). Confirm the App Check store build is the one most people run. |
| 5,000 daily Android users | Play Integrity quota (10,000 requests a day by default) must already be raised. |
| 10,000 registered, or any month's GCP bill over $50 | **Raise the hard stop** (below). Check Authentication: if the project was upgraded to Identity Platform, monthly active users above 50,000 are billed per user. |
| 25,000 | Re-run this table against the real bill. Firestore and Functions spend steady for 3 months? Consider committed use discounts (below). |
| 100,000 | Firebase / Google Cloud support plan worth having (an outage now costs more than the plan). Load-test aiRequest, getQuota and the family callables in staging. |
| 500,000 | Committed use discounts on the steady part of Firestore and Functions. Revisit maxInstances, minInstances and region choice with real traffic. |

### Firestore reads per day
Price is about $0.03-0.06 per 100,000 reads (by database location); free tier 50,000 a day.

| At | Do |
|---|---|
| Over ~200 reads per active user per day (reads / daily active users) | Something re-reads whole collections. Check the family recipe listeners and group ratings listeners (review CP-3, CP-4) and that delta sync (`_m`) is being used. |
| 1 M a day (~$9-18 a month) | Normal around 20,000-30,000 users. No action beyond the per-user check. |
| 10 M a day (~$90-180 a month) | Read-cost review: which collection, which screen. Consider a Firestore committed use discount once steady. |
| 30 M a day (~$270-540 a month) | Expected near 500,000 users. If reached much earlier, a listener is looping: find it before it finds the hard stop. |

Writes cost about 3x reads but there are far fewer; watch the hot counters instead: when AI calls pass about one a
second, the single `usage/_global_YYYY-MM` and `aiCosts/{month}` documents start to contend (review DM-4: shard them).

### Egress (downloads)
| At | Do |
|---|---|
| Cloud Storage downloads over ~100 GB a month | The free allowance for a US bucket is about used up; after that roughly $0.12 a GB. Photos are already cached as immutable; check they are downscaled (photoBackup target ~150 KB). |
| Over 500 GB a month (~$60) | Put photos behind a CDN (Cloudflare in front of the bucket, or Firebase Hosting rewrites) and stop sending family box photos as base64 inside callable responses (review CP-5). |
| Firestore egress over 10 GB a month | The same per-user read review as above: egress follows reads. |

### AI spend (Anthropic; NOT covered by the GCP hard stop)
The app's own caps (`firebase/functions/config.js`): `monthlySpendDollars` $175 a month for free and family use (plus
pack sales), the paid backstop $200, $10 per account a month, $5 per tester account a month.

| At | Do |
|---|---|
| 50% of a cap by mid-month | Normal growth: decide whether to raise it with pack revenue (each pack action sold already raises the free/family cap by `packSpendPerActionDollars`). |
| 80% of the paid backstop | Raise the paid backstop with pack sales (review CP-1), or paying users get "paused" holding actions they bought. |
| Any `aiCosts:` warning for one account | Look at that account (one huge Tidy everything, or abuse). |
| Before launch | Set a monthly spend limit on the Anthropic workspace a little above the sum of the caps, as an outer limit the app's own counters cannot bypass (review CP-2). |

### Function errors
| At | Do |
|---|---|
| Error rate over 1% for 15 minutes on any callable | Look at the logs; usually a deploy. Revert the commit on `main` (deploys by itself). |
| Over 5%, or aiRequest timeouts rising | Revert first, investigate after. Check Anthropic status and the `ANTHROPIC` timeouts in config.js. |
| Instances at maxInstances, or p95 latency over 5 s on getQuota / family callables | Raise maxInstances for that function (cost goes up with instances); consider minInstances 1 on getQuota and aiRequest (about the cost of one idle instance each, a few dollars to ~$15 a month) once traffic is steady. |
| `coquina.appcheck` with `action="rejected"` from current builds | An enforcement step was too early: revert the `APP_CHECK` change (docs/APP_CHECK.md). |

## The $100 hard stop

**Not changed by this work: Todd decides the number.** What it is: a Cloud Billing budget of $100 a month scoped to
recipe-14bb2 publishes to the Pub/Sub topic `billing-kill`; at or over budget the `stopBilling` function detaches billing
from the project (`firebase/functions/lib/billingStop.js`). It does not cover Anthropic (AI) spend.

**It must be raised before real growth.** From the table above it trips from normal use somewhere around 25,000-65,000
users, and at that size a trip is a full outage (everything paid stops; Firestore falls back to the free daily quota,
which is used up in minutes). Billing data also lags by hours, so the real spend when it trips is already past it.

**When:** at 10,000 registered users, or the first month the GCP bill passes $50 (half the stop), whichever comes first.

**What number to consider:** about **3 x the last full month's GCP bill, and never under $300**, re-checked monthly.
Why: a launch month can double the previous one, and a viral week on top of that should not turn into an outage; 3x
still stops a runaway loop or abuse within days rather than letting it run all month. Growth is what the alerts at
50 / 75 / 90% are for; the stop is only for runaway. Rough guide from the estimates above: ~$300 at 10,000 users,
~$300-700 at 50,000, ~$500-1,400 at 100,000, ~$2,500-7,000 at 500,000 (use the real bill, not these). If you buy committed use discounts, add the monthly commitment fee
on top: it is billed whatever happens, and detaching billing does not cancel it.

**How (console only, no code or deploy):** Cloud console > **Billing** > **Budgets & alerts** > the budget scoped to
recipe-14bb2 that publishes to `billing-kill` > **Edit** > Amount > new number > Save. Keep its Pub/Sub connection.
`stopBilling` compares each notification's own `costAmount` with its `budgetAmount`, so it follows the new amount with no
change. Optionally update the "$100" comments in `lib/billingStop.js` and `index.js` afterwards (comments only).

## Committed use discounts (CUDs)

| Service | Discount | Covers | Consider when |
|---|---|---|---|
| Firestore | 20% for 1 year, 40% for 3 years | read, write and delete operations (not storage), every project on the billing account | Firestore operations steady at ~$300 a month or more for 3 months |
| Cloud Run functions (these Cloud Functions, 2nd gen) | 17% for 1 or 3 years (compute flexible CUD) | CPU and memory of the functions | functions compute steady at ~$300 a month or more |
| Cloud Storage | none | | manage with downscaling, caching and a CDN instead |
| Anthropic (AI) | volume terms through Anthropic sales | | AI spend is the largest line and steady |

How: Cloud console > Billing > **Committed use discounts** > Purchase, choose the term and an hourly commitment. A
commitment cannot be cancelled and is billed monthly for the whole term, used or not. Commit only to the **floor**: about
70% of the lowest of the last three months, never the peak. Below a few hundred dollars a month the saving is not worth
the lock-in.

## Pre-launch checklist
- [ ] App Check registered and the App Check store build rolled out (docs/APP_CHECK.md); enforce only when the metric says so
- [ ] Play Integrity quota raised
- [ ] Staging project set up (docs/STAGING.md); risky server changes tried there first
- [ ] Backups / point-in-time recovery on, one restore drill done
- [ ] Alerts: function errors, `stopBilling`, `aiCosts:`, paid backstop, budget 50 / 75 / 90%
- [ ] Hard stop raised to the number above (Todd)
- [ ] Anthropic workspace spend limit set
- [ ] Hot counters sharded before AI calls reach about one a second
