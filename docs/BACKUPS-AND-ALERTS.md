# Firestore backups, restore drill and ops alerts

DB review findings RO-1 (no backups), RO-6 (cost and failure signals nobody is told about) and CP-2 (AI spend is
outside the $100 GCP hard stop). Everything here is set up by **one script Todd runs**,
`firebase/tools/ops-setup.js`. CI never runs it, and nothing in it changes the $100 hard stop (`stopBilling`).

> **Needs Todd's OK first: it adds GCP cost** (small, see [Cost](#cost)). No IAM change is needed if Todd runs it as
> the project Owner.

The script is **a dry run by default**: it reads the live settings and prints what it would change. Add `--apply` to
make the change. It is safe to run again: it only creates what is missing and updates what differs.

## Where to run it

The easiest place is **Google Cloud Shell**, signed in as Todd: console.cloud.google.com > project recipe-14bb2 >
*Activate Cloud Shell*. gcloud is already signed in there and node is installed. Get the repo into Cloud Shell
(`gh repo clone Merpenduous/coquina`, or upload a zip), then run the commands from the repo root. Any other shell with
gcloud signed in as an Owner of recipe-14bb2 also works. On Windows, PowerShell with the Cloud SDK should work, but
Cloud Shell has been the tested path.

Every gcloud call adds `--project=recipe-14bb2`. The script cannot touch another project.

```
node firebase/tools/ops-setup.js status          # read-only: PITR, schedules, latest backup, metric, alert policies
```

## 1. Backups (RO-1)

```
node firebase/tools/ops-setup.js backups         # dry run: prints the gcloud commands
node firebase/tools/ops-setup.js backups --apply
```

It runs only what is missing:

- `gcloud firestore databases update --database=(default) --enable-pitr`: **point-in-time recovery**. You can read or
  clone the database as it was at any minute in the last 7 days.
- `gcloud firestore backups schedules create --database=(default) --recurrence=daily --retention=30d`: a **daily
  backup, kept 30 days**. The privacy policy says "Deleted data is removed within 30 days, including from backups". A
  backup is taken *before* a deletion and expires 30 days after it was taken, so deleted data is gone from every backup
  within 30 days. **Do not raise the retention above 30 days** without changing the privacy policy first. `status`
  warns about any schedule that keeps backups longer.

The first daily backup appears within 24 hours. Check with `status`.

## 2. Restore drill (do it once, then about once a quarter)

A drill restores a real backup into a **new, separate database** and checks it. It **never** touches `(default)`. The
script refuses any target that is not a new `restore-drill-*` id.

1. Wait for at least one daily backup (`status` shows the latest one).
2. Dry run, then the real thing (restores the newest READY backup of `(default)`):
   ```
   node firebase/tools/ops-setup.js restore-drill
   node firebase/tools/ops-setup.js restore-drill --apply                    # into restore-drill-YYYYMMDD
   # or a chosen backup / name:
   node firebase/tools/ops-setup.js restore-drill --backup projects/recipe-14bb2/locations/<loc>/backups/<id> --to restore-drill-20261215 --apply
   ```
   This runs `gcloud firestore databases restore --source-backup=... --destination-database=restore-drill-...`. A
   restore can take from minutes to about an hour. `gcloud firestore operations list --database=restore-drill-...`
   shows progress.
3. Check it in the console: Firestore > database picker > `restore-drill-...`. Open `users/<Todd's own uid>/recipes`
   and compare a few recipes with the app. Check that `aiCosts/<this month>` and `usage/_global_<month>` exist. Write
   the date, the backup's snapshot time and how long the restore took in the table below.
4. **Delete the drill database the same day.** It is a full copy of everyone's data, and the 30-day promise applies
   to it too:
   ```
   node firebase/tools/ops-setup.js drill-cleanup --db restore-drill-YYYYMMDD --apply
   ```

**A real restore** (bad rules, a bad script, a sync bug) uses the same steps: restore or clone into a NEW database,
check it, then copy back only the documents that need fixing with a reviewed admin script (dry run first). Never
restore over `(default)`. To get the state at a time in the last 7 days rather than last night's backup, use PITR:
```
gcloud firestore databases clone --source-database=projects/recipe-14bb2/databases/(default) \
  --snapshot-time=2026-12-02T10:00:00Z --destination-database=restore-pitr-20261202 --project=recipe-14bb2
```

| Drill date | Backup snapshot | Restore took | Checked by | Deleted |
|---|---|---|---|---|
| | | | | |

## 3. Alerts (RO-6)

The server writes one structured log line (`firebase/functions/lib/opsLog.js`) for each event that someone must hear
about the same day. Each line has `jsonPayload.coquinaOps` set to a stable event name:

| Event (`coquinaOps`) | When | Alert policy |
|---|---|---|
| `stop_billing` | the $100 budget was reached and billing is detaching / detached | **Coquina: billing kill switch fired** (critical) |
| `paid_backstop_reached` | a paying customer was refused with "paused" (paid month cap or $5/day) | **Coquina: paid AI requests are paused** |
| `paid_backstop_80` | the paid month, or one account's paid day, passed 80% | **Coquina: AI cost warning** |
| `cost_day_warning` | the app's AI cost today passed `AI_LIMITS.costWarnDayDollars` ($20) | same |
| `cost_account_warning` | one account's AI month passed `AI_LIMITS.costWarnPersonDollars` ($10) | same |
| `delete_account_failed` | `deleteAccount` threw (e.g. a missing index) | **Coquina: account deletion failed** |

`ops-setup.js alerts` creates (or updates) one logs-based counter metric, `coquina_ops_events`, labelled by event.
It also creates one alert policy per row group above. Each policy fires when its event is logged at least once in 5
minutes and emails **Todd's existing notification channel**. The address is never in the repo: either give it in an
environment variable, and the script finds the email channel that already has that address, or pass the channel id:

```
OPS_ALERT_EMAIL='<the address the budget alerts go to>' node firebase/tools/ops-setup.js alerts           # dry run
OPS_ALERT_EMAIL='<the address the budget alerts go to>' node firebase/tools/ops-setup.js alerts --apply
node firebase/tools/ops-setup.js alerts --channel <channel id> --apply
```

The same command also creates the **scale reminder**: the log metric `coquina_scale_alerts` and the policy
**Coquina: scale reminder**, which emails the next step when the daily `scaleWatch` job sees a metric pass 70% or 90%
of its limit for the first time in a month (docs/SCALE.md, "Automatic reminders").

If no email channel with that address exists, it stops and says so. Add the channel once in Monitoring > Alerting >
*Edit notification channels*, then re-run. A new event added to `OPS_EVENTS`/`ALERTS` in opsLog.js gets its alert the
next time `alerts --apply` runs (the unit test fails if an event has no alert).

To test the alerts once, look in Logs Explorer for `jsonPayload.coquinaOps:*`. A real `cost_account_warning` appears
when a heavy account passes $10.

## 4. Anthropic spend limit (CP-2): an independent hard stop for AI

The $100 GCP kill switch detaches **Google** billing. It cannot stop model calls, which Anthropic bills and which are
the largest cost. The only things limiting them are the app's own counters in Firestore. **Todd: set a monthly spend
limit on the Anthropic side as well** (Claude Console, platform.claude.com):

1. Settings > **Workspaces** > the workspace Coquina's API access (Workload Identity Federation) uses > **Spend
   limits** > Monthly limit > *Change limit*. The Default workspace cannot have its own limit. If Coquina runs in the
   Default workspace, either move it to its own workspace or set the **organization** monthly limit instead.
2. Set it a little above the sum of the app's own monthly caps, so it only bites if those caps fail: free/family
   `AI_LIMITS.monthlySpendDollars` ($175) + pack bonus + the paid month cap (`PAID_LIMITS`, $200 base, more in a month
   with pack sales) + nightly moderation. A starting value of about **$450** fits a month with few pack sales. Raise it
   when pack revenue grows, because the paid cap grows with it.
3. On the same panel, *Email notification* > *+ Add notification* at about 50% and 80% of that limit.

When the limit is reached, AI features fail until the month resets or the limit is raised. The app already shows
these failures as "try again later", but it is still an outage for every AI feature, so keep the limit above the
app's caps.

## Cost

Rough figures. Rates are from the Firestore and Google Cloud Observability price lists, 2026-12. The database is
well under 1 GiB today.

| Item | Rate | At 1 GiB database |
|---|---|---|
| PITR (7 days of versions) | ~$0.15 per GiB-month of database | ~$0.15/month |
| Daily backups kept 30 days | ~$0.03 per GiB-month per backup kept (~30 kept) | ~$0.90/month |
| Restore drill | $0.20 per GiB restored, once, plus the drill DB's storage until it is deleted | ~$0.20 per drill |
| Log metrics `coquina_ops_events`, `coquina_scale_alerts` | inside the 150 MiB/month free allotment | $0 |
| 5 alert policies | free until alerting pricing starts (not before 2027-09-01), then $0.35/condition-month | $0 now, ~$1.75/month later |
| `scaleWatch` job | ~60 Firestore reads and a Cloud Scheduler job a day (3 jobs free per billing account, then $0.10/month) | ~$0.10/month at most |

These costs count toward the $100 budget, but they are small against it.
