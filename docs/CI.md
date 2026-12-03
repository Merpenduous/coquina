# Coquina CI and deploys

The server (Firebase functions and rules, hosting, the coquina.cooking web app) deploys from GitHub (repo
`Merpenduous/coquina`). **The repo is public** (see "Public repo" below): every job runs on GitHub-hosted
`ubuntu-latest`, never on a self-hosted runner.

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
| Every push, every pull request | `workflow-guard.yml` | Runners, action pins and triggers are safe for a public repo (`tools/check-workflows.mjs`) | none, deploys nothing |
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

Standard GitHub-hosted runners are free and unmetered for public repos, so there is no minutes budget to watch.

## Public repo

The repo is public, so anyone can fork it and open a pull request, and `ci.yml` runs on pull requests. What keeps
that safe:

- **Fork PRs never get secrets or the production environment.** GitHub gives a `pull_request` run from a fork a
  read-only token and no repository or environment secrets. `ci.yml` uses none, and only `deploy.yml` (push to `main`
  or a hand run, never `pull_request` or `pull_request_target`) touches the `production` environment, whose
  deployment branch rule is `main` only. Google access goes through Workload Identity Federation bound to the subject
  `repo:Merpenduous/coquina:environment:production`, so a fork's token cannot impersonate the deployer.
- **GitHub-hosted runners only.** Every job is `runs-on: ubuntu-latest`. A self-hosted runner on a public repo would
  run code from any fork PR on that machine, so there is no runner switch and there must be no self-hosted runner.
- **Third-party actions are pinned to full commit SHAs** (with the version in a comment), so a moved tag cannot
  change what runs with the deploy credentials. To update one, look up the new tag's commit
  (`git ls-remote https://github.com/<owner>/<repo>.git 'refs/tags/<tag>*'`, use the `^{}` line for an annotated tag)
  and replace both the SHA and the comment.
- **No `pull_request_target`, no `workflow_run` deploys, no secrets in `ci.yml`.** Keep it that way.
- **`workflow-guard.yml`** (`node tools/check-workflows.mjs`) fails any push or PR whose workflows break the three
  rules above (a non-hosted or variable runner, an unpinned action, `pull_request_target`). It is separate from
  `ci.yml`, so it never blocks a deploy; it is a required check on `main` instead.

Settings Todd keeps on (GitHub > repo > Settings), none of which live in the repo:

| Where | Setting |
|---|---|
| Advanced Security (Code security) | **Secret scanning** and **Push protection** on; **Dependabot alerts** and **Dependabot security updates** on |
| Actions > General | Fork pull request workflows from outside collaborators: **Require approval for all external contributors** (or at least first-time contributors). Workflow permissions: **Read repository contents** (the default token is read-only; jobs ask for more themselves) |
| Rules > Rulesets | A branch ruleset on `main` (the default branch): **block force pushes**, **restrict deletions**, **require a pull request** before merging, and **require status checks**: `Functions unit tests`, `Rules + callables (emulators)`, `Web build + tests`, `Workflow guard`. Bypass list: Todd only |
| Environments > `production` | Deployment branches and tags: **Selected branches: `main`** only. `CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ACCOUNT_ID` are **environment secrets** here, not repository secrets |
| Actions > Runners | **No self-hosted runners**. No `RUNNER` variable |
| Secrets and variables > Actions | Only what is listed below. No leftover Flutter-era secrets |

## Secrets and variables (exact names)

Repository **variables** (Settings > Secrets and variables > Actions > Variables):

| Name | Value |
|---|---|
| `GCP_WIF_PROVIDER` | `projects/235618445593/locations/global/workloadIdentityPools/github/providers/coquina` |

**Environment secrets** (Settings > Environments > `production`; not repository secrets, so only the deploy jobs,
which run in that environment on `main`, can read them):

| Name | What |
|---|---|
| `CLOUDFLARE_API_TOKEN_BLUEGRASS` | (2026-12-03) the website's Worker, coquina.cooking: a token on the Bluegrass Digital Cloudflare account (`8a039bb64ec10fe88cc4060f0251c548`, in web/wrangler.toml), "Edit Cloudflare Workers" template plus Zone: Read and Workers Routes: Edit (and DNS: Edit) on the coquina.cooking zone. Used by deploy.yml's web job |
| `CLOUDFLARE_API_TOKEN` | the classical.coffee Cloudflare account (`9666e7803710600332e9d5631c88b84e`): Workers Scripts:Edit, Zone read for classical.coffee. Since 2026-12-03 used only by old-host-redirect.yml (web/legacy/, coquina.classical.coffee) and the staging deploy |
| `CLOUDFLARE_ACCOUNT_ID` | `9666e7803710600332e9d5631c88b84e` (the classical.coffee account; staging). The production web deploy takes its account from web/wrangler.toml instead |

**Environment** `production` (Settings > Environments): deployment branches: `main` only. Required reviewers is
deliberately NOT used: deploys are full auto (2026-11-29).
There are no repository secrets. The deploy jobs read the repository variable `GCP_WIF_PROVIDER` and the environment
secrets above.

Google side (Workload Identity Federation, no JSON keys):
- Pool `github`, provider `coquina` in project number 235618445593 (recipe-14bb2), issuer
  `https://token.actions.githubusercontent.com`. Attribute condition: the repo's and owner's numeric IDs (repository
  `1471840821`, owner `267494332`), not the names, so a deleted and re-created repo or account with the same name
  cannot mint tokens. The condition lives in GCP, not in this repo; to set it (Todd runs this, from a gcloud login
  with IAM admin on recipe-14bb2):

  ```sh
  # 1. See what is there now (keep a copy of the output).
  gcloud iam workload-identity-pools providers describe coquina \
    --project=recipe-14bb2 --location=global --workload-identity-pool=github \
    --format="yaml(attributeCondition,attributeMapping)"

  # 2. Restrict the provider to this repo and owner by ID. Only the condition changes; the mapping is left as is.
  gcloud iam workload-identity-pools providers update-oidc coquina \
    --project=recipe-14bb2 --location=global --workload-identity-pool=github \
    --attribute-condition="assertion.repository_id == '1471840821' && assertion.repository_owner_id == '267494332'"
  ```

  Then merge any server change (or run `deploy` by hand) and check the Firebase job gets past "auth". To undo, run
  step 2 again with the old condition from step 1. IDs from `gh api repos/Merpenduous/coquina --jq '.id, .owner.id'`.
- `coquina-deployer`: Workload Identity User for principal subject
  `repo:Merpenduous/coquina:environment:production` (so only production-environment jobs can deploy).
- `coquina-play-upload`: was the Flutter app's Play upload (subject `repo:Merpenduous/coquina:ref:refs/heads/main`).
  Unused here since 2026-11-30. Remove this repo's binding once the React Native app's Play uploads are confirmed to use
  their own key (Todd runs it; check the exact member first with `get-iam-policy`):

  ```sh
  gcloud iam service-accounts get-iam-policy coquina-play-upload@recipe-14bb2.iam.gserviceaccount.com --project=recipe-14bb2
  gcloud iam service-accounts remove-iam-policy-binding coquina-play-upload@recipe-14bb2.iam.gserviceaccount.com \
    --project=recipe-14bb2 --role=roles/iam.workloadIdentityUser \
    --member="principal://iam.googleapis.com/projects/235618445593/locations/global/workloadIdentityPools/github/subject/repo:Merpenduous/coquina:ref:refs/heads/main"
  ```

## Rollback
- Functions or rules: revert the commit on `main` (the deploy runs again by itself), or restore the rules from the
  run's `live-backup-<sha>` artifact (`firestore-ruleset.json`; Storage: `storage-ruleset.json`).
- Indexes: revert the commit; a deploy never deletes, so an index added by mistake is removed by hand (console, or
  `firebase firestore:indexes` + `gcloud firestore indexes ... delete`). The artifact's `firestore-indexes.json` is the
  live set before the deploy.
- Web: `npx wrangler rollback` in `web/`, or revert and redeploy.
- Data (Firestore documents): point-in-time recovery (7 days) and daily backups (kept 30 days), once Todd has run
  `firebase/tools/ops-setup.js backups --apply`. Always restore into a NEW database, never over `(default)`: see
  [BACKUPS-AND-ALERTS.md](BACKUPS-AND-ALERTS.md).

## Local fallback (no GitHub at all)
The PC commands still work: `firebase\tools\with-deployer.ps1 firebase deploy ...`, and `npm run deploy` in `web\`.

## Staging (2026-12-02)
`deploy-staging.yml` runs on a push to the `staging` branch (`git push origin main:staging`) or Run workflow: CI, then
everything (functions, Firestore rules + indexes, Storage rules, hosting, the `coquina-web-staging` Worker) to the
**staging** project named by the alias `staging` in `.firebaserc`, never production. Its jobs run in Environment
**staging** with their own WIF provider and deployer; it refuses to run until the one-time setup in
[STAGING.md](STAGING.md) is done.
