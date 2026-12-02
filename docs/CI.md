# Coquina CI and deploys

The server (Firebase functions and rules, hosting, the coquina.classical.coffee web app) deploys from GitHub (repo
`Merpenduous/coquina`), with Todd's PC as the fallback runner when the free GitHub Actions minutes run out.

> **The Flutter app was retired on 2026-11-30.** The React Native app (`Merpenduous/coquina-app`) replaced it on the
> same store listings. The app code, `android.yml` and `codemagic.yaml` were removed from `main`; the last version is
> the tag `flutter-final-1.0.47`. Nothing in this repo builds or uploads an app any more.

> **Standing rule (Todd, 2026-11-29, replaces the 2026-11-28 Run-workflow gate):** every app builds, submits and
> deploys **fully automatically** on merge to `main`, with no manual press. A merge that changes `firebase/`, `hosting/`
> or `web/` deploys after CI passes. Claude still never
> triggers a deploy run itself (no `gh workflow run`, no API dispatch, no re-run of a deploy): merging is the trigger.

## What runs when

| Trigger | Workflow | What it does | Gate |
|---|---|---|---|
| Every push, every pull request | `ci.yml` | Functions unit tests; Firestore rules + callables against the emulators; web tests + build | none, deploys nothing |
| Push to `main` that changes `firebase/`, `hosting/` or `web/` | `deploy.yml` | CI, then **backup** (live Firestore rules, functions list, Firestore indexes and Storage rules, kept 90 days as a run artifact), then deploys what changed since the last successful deploy: **functions + Firestore rules**, **Storage rules**, **Firestore indexes** (never deletes, see below), **hosting**, the **Cloudflare web app** (then checks the site answers 200) | none; jobs run in Environment **production** (main only). Run workflow by hand still deploys everything |
| By hand only (Actions > drift > Run workflow) | `drift.yml` | Read-only: live Firestore indexes vs `firestore.indexes.json`, live Storage and Firestore rules vs the files. Red = they differ (listed in the run summary) | none; deploys and writes nothing |

Nothing here ever releases to Play closed/open testing or production, or submits to the App Store. Those stay manual
(release practice 4: beta tracks first, staged rollout).

### Release practices (unchanged, from HANDOVER.md)
1. App releases now live in the React Native repo (`Merpenduous/coquina-app`).
2. **Backward-compatible server**: add fields, never rename or remove what an older app still reads or writes.
3. **Backup and test before every deploy**: `deploy.yml` needs CI green and saves the live rules/functions first.
5. **Server and web fixes ship the same day**, automatically. Because nobody looks before it goes live, a server change
   must pass the emulator tests and stay backward compatible; ship unfinished features switched off (Remote Config or a
   Firestore config doc) rather than half-built.

## Firestore indexes and Storage rules (db review RO-2, 2026-12-02)

Until 2026-12-02 CI deployed only `functions,firestore:rules`, so `firestore.indexes.json` and `storage.rules` reached
production only when someone deployed them by hand. Now `deploy.yml` deploys both whenever `firebase/` changes, as the
LAST steps of the Firebase job (after functions, rules and hosting, with their own backup artifact
`live-backup-indexes-storage-<sha>`), so a missing permission or a guard stop there never holds back a server fix; the
job still goes red and the next push tries again:

- **Storage rules**: `firebase deploy --only storage`. CI's emulator job runs `storage.rules.test.js` with
  `COQUINA_REQUIRE_STORAGE_EMULATOR=1`, so a missing Storage emulator fails instead of skipping, and
  `test/storageRulesGuard.test.js` checks the rules compile and every top-level path has an emulator test.
- **Firestore indexes**: `firebase deploy --only firestore:indexes --non-interactive`, in its own step and **never with
  `--force`** (the functions step keeps its `--force`; that flag on an index deploy deletes every live index and field
  override missing from the file). Without it, firebase-tools 14 creates what the file adds and only *logs* live-only
  indexes ("there are N indexes defined in your project that are not present in your firestore indexes file"); they
  stay. One catch: a field override that exists live and in the file is replaced whole by the file's version, so
  `tools/index-drift.js --guard` runs first and stops the step if that would drop a live entry.
- `functions/test/indexes.test.js` fails if a `collectionGroup(...).where(...)` in the functions has no
  COLLECTION_GROUP entry in the file (the emulator does not enforce indexes), or if an exempted field is queried.

**Before the first such deploy**, run **drift** once (Actions > drift > Run workflow) and read its summary. It needs
the deployer to read indexes and rules (`datastore.indexes.list`, `firebaserules.releases.get`/`rulesets.get`). The
deploy itself also needs `datastore.indexes.create`/`update` and `firebasestorage.defaultBucket.get`: if the first
deploy fails with 403 on those, grant coquina-deployer `roles/datastore.indexAdmin` and `roles/firebasestorage.viewer`
(Todd's call; nothing here changes IAM). Locally, the same check:

```
npx firebase-tools@14 firestore:indexes --project recipe-14bb2 --json > live-indexes.json
node firebase/tools/index-drift.js live-indexes.json firebase/firestore.indexes.json
```

## Minutes per run (GitHub-hosted ubuntu-latest, rough)

| Job | Minutes |
|---|---|
| Functions unit tests | ~1 |
| Emulator rules + callables | ~4-6 |
| Web build + tests | ~1 |
| **ci.yml total** | **~6-8** (jobs run in parallel; minutes are billed per job) |
| deploy.yml (CI again + Firebase + web), on a server/web push | ~12-15 |

So a push to `main` costs about 8 minutes (ci.yml), plus ~15 when it changes the server or web, out of 2,000 free minutes a month (private repo, Free plan). When that runs low, flip RUNNER (below).

## Switching to the PC: the RUNNER variable

Every job uses `runs-on: ${{ vars.RUNNER || 'ubuntu-latest' }}`.

- GitHub > repo > Settings > Secrets and variables > Actions > **Variables** > `RUNNER`:
  - unset or `ubuntu-latest`: GitHub's machines (uses minutes)
  - `self-hosted`: Todd's PC (free; the PC must be on and the runner running)

### Register the PC as a self-hosted runner (once)
1. GitHub > repo > Settings > Actions > Runners > **New self-hosted runner** > Windows x64. Follow the shown commands
   in PowerShell in a folder outside the repo, e.g. `D:\actions-runner` (the token on that page is one-time; do not
   paste it anywhere else).
2. When asked, keep the default labels (`self-hosted, Windows, X64`); install it as a service so it starts with Windows.
3. The PC already has Node 22, Java and the Firebase CLI. Workflows still run `setup-*` steps, which
   reuse what is installed.
4. Set the `RUNNER` variable to `self-hosted`. Set it back to `ubuntu-latest` when minutes reset.
5. Note: a self-hosted runner on a private repo runs only this repo's workflows; never enable it for public forks.

## Secrets and variables (exact names)

Repository **variables** (Settings > Secrets and variables > Actions > Variables):

| Name | Value |
|---|---|
| `RUNNER` | `ubuntu-latest` (or `self-hosted`) |
| `GCP_WIF_PROVIDER` | `projects/235618445593/locations/global/workloadIdentityPools/github/providers/coquina` |

Repository **secrets**:

| Name | What |
|---|---|
| `CLOUDFLARE_API_TOKEN` | a token with Workers Scripts:Edit on the classical.coffee account (and Zone read for the custom domain) |
| `CLOUDFLARE_ACCOUNT_ID` | `9666e7803710600332e9d5631c88b84e` (also in web/wrangler.toml) |

**Environment** `production` (Settings > Environments): deployment branches: `main` only. Required reviewers needs
GitHub Pro for a private repo and is deliberately NOT used: deploys are full auto (2026-11-29).
The deploy jobs read the same repository variables and secrets.

Google side (Workload Identity Federation, no JSON keys):
- Pool `github`, provider `coquina` in project number 235618445593 (recipe-14bb2), issuer
  `https://token.actions.githubusercontent.com`, attribute condition limiting to `repository == 'Merpenduous/coquina'`.
- `coquina-deployer`: Workload Identity User for principal subject
  `repo:Merpenduous/coquina:environment:production` (so only production-environment jobs can deploy).
- `coquina-play-upload`: was the Flutter app's Play upload (subject `repo:Merpenduous/coquina:ref:refs/heads/main`).
  Unused here since 2026-11-30; to be removed once the React Native app's Play uploads are confirmed to use their own key.

## Rollback
- Functions or rules: revert the commit on `main` (the deploy runs again by itself), or restore the rules from the
  run's `live-backup-<sha>` artifact (`firestore-ruleset.json`; Storage: `storage-ruleset.json`).
- Indexes: revert the commit; a deploy never deletes, so an index added by mistake is removed by hand (console, or
  `firebase firestore:indexes` + `gcloud firestore indexes ... delete`). The artifact's `firestore-indexes.json` is the
  live set before the deploy.
- Web: `npx wrangler rollback` in `web/`, or revert and redeploy.

## Local fallback (no GitHub at all)
The PC commands still work: `firebase\tools\with-deployer.ps1 firebase deploy ...`, and `npm run deploy` in `web\`.
