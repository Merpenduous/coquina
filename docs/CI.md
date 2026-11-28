# Coquina CI and deploys

Everything builds and ships from GitHub (repo `Merpenduous/coquina`), with Todd's PC as the fallback runner when the
free GitHub Actions minutes run out. Codemagic still builds the iPhone app.

> **Standing rule (Todd, 2026-11-28):** server and web deploys run ONLY when Todd presses **Run workflow** on the
> `deploy` workflow (Actions > deploy > Run workflow, branch main). **Claude never triggers the deploy workflow itself**:
> no `gh workflow run`, no API dispatch, no re-run of a deploy run, even with gh signed in as Merpenduous.

## What runs when

| Trigger | Workflow | What it does | Gate |
|---|---|---|---|
| Every push, every pull request | `ci.yml` | Flutter analyze + tests; functions unit tests; Firestore rules + callables against the emulators; web tests + build | none, deploys nothing |
| **By hand**: Actions > deploy > Run workflow (main) | `deploy.yml` | CI, then **backup** (live Firestore rules + live functions list, kept 90 days as a run artifact), then deploys **functions + Firestore rules + hosting**, and the **Cloudflare web app** | Todd presses Run workflow (his approval); jobs run in Environment **production**, main only. With GitHub Pro: switch to on-push + Required reviewers (below) |
| Push to `main` that changes `pubspec.yaml`'s version | `android.yml` | CI, then builds the signed release bundle and uploads it to **Play internal** only | none (internal is pre-approved); a push without a version bump uploads nothing |
| Push to `main` | Codemagic `ios-testflight` | Builds the iPhone app and sends it to **TestFlight** only (Externals after Apple's beta review) | Codemagic, outside GitHub |

Nothing here ever releases to Play closed/open testing or production, or submits to the App Store. Those stay manual
(release practice 4: beta tracks first, staged rollout).

### Release practices (unchanged, from HANDOVER.md)
1. **Bundle releases**: bump `pubspec.yaml` (`version: 1.0.N+1NN`) and `lib/app_version.dart` only when a release is
   ready; pushes in between run CI and stop there for Android (no upload without a bump).
2. **Backward-compatible server**: add fields, never rename or remove what an older app still reads or writes.
3. **Backup and test before every deploy**: `deploy.yml` needs CI green and saves the live rules/functions first.
4. **Beta tracks first**: Play internal, TestFlight; promote by hand.
5. **Server and web fixes may ship the same day**: they still wait for Todd's approval on the production environment.

## Minutes per run (GitHub-hosted ubuntu-latest, rough)

| Job | Minutes |
|---|---|
| Flutter analyze + tests (goldens left out off Windows) | ~12-18 |
| Functions unit tests | ~1 |
| Emulator rules + callables | ~4-6 |
| Web build + tests | ~1 |
| **ci.yml total** | **~20-25** (jobs run in parallel; minutes are billed per job) |
| deploy.yml (CI again + Firebase + web), when run | ~30-35 |
| android.yml (CI again + signed bundle + upload) | ~35-40, only on a version bump |

So a push to `main` costs about 45 minutes (CI twice: ci.yml and android.yml's own run), plus ~35 for the Android build on
a version bump and ~35 for each deploy you run, out of 2,000 free minutes a month (private repo, Free plan). When that runs low, flip RUNNER (below).

## Switching to the PC: the RUNNER variable

Every job uses `runs-on: ${{ vars.RUNNER || 'ubuntu-latest' }}`.

- GitHub > repo > Settings > Secrets and variables > Actions > **Variables** > `RUNNER`:
  - unset or `ubuntu-latest`: GitHub's machines (uses minutes)
  - `self-hosted`: Todd's PC (free; the PC must be on and the runner running)
- The PC runs the golden image tests too (it is Windows), which GitHub's Linux machines skip.

### Register the PC as a self-hosted runner (once)
1. GitHub > repo > Settings > Actions > Runners > **New self-hosted runner** > Windows x64. Follow the shown commands
   in PowerShell in a folder outside the repo, e.g. `D:\actions-runner` (the token on that page is one-time; do not
   paste it anywhere else).
2. When asked, keep the default labels (`self-hosted, Windows, X64`); install it as a service so it starts with Windows.
3. The PC already has Flutter 3.47.7, Node 22, Java and the Firebase CLI. Workflows still run `setup-*` steps, which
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
| `ANDROID_KEYSTORE_BASE64` | the upload keystore (.jks), base64 |
| `ANDROID_KEYSTORE_PASSWORD` | its password (the build uses the same password for the store and the key) |
| `ANDROID_KEY_ALIAS` | the key alias in that keystore |
| `ANDROID_KEY_PASSWORD` | not read by the build today (store and key share one password); keep it only if they differ, and say so |
| `GOOGLE_SERVICES_JSON_BASE64` | `android/app/google-services.json`, base64 (gitignored in the repo) |
| `ANDROID_DART_DEFINES_BASE64` | `android-dart-defines.json`, base64 (gitignored; the build's `--dart-define-from-file`) |
| `CLOUDFLARE_API_TOKEN` | a token with Workers Scripts:Edit on the classical.coffee account (and Zone read for the custom domain) |
| `CLOUDFLARE_ACCOUNT_ID` | `9666e7803710600332e9d5631c88b84e` (also in web/wrangler.toml) |

**Environment** `production` (Settings > Environments): deployment branches: `main` only. Required reviewers needs
GitHub Pro for a private repo; with Pro, tick it (Merpenduous) and add `push: branches: [main]` to deploy.yml's `on:`.
The deploy jobs read the same repository variables and secrets.

Google side (Workload Identity Federation, no JSON keys):
- Pool `github`, provider `coquina` in project number 235618445593 (recipe-14bb2), issuer
  `https://token.actions.githubusercontent.com`, attribute condition limiting to `repository == 'Merpenduous/coquina'`.
- `coquina-deployer`: Workload Identity User for principal subject
  `repo:Merpenduous/coquina:environment:production` (so only production-environment jobs can deploy).
- `coquina-play-upload`: Workload Identity User for subject `repo:Merpenduous/coquina:ref:refs/heads/main`, and access
  to the app in Play Console (Release to testing tracks) for that service account's email.

## Rollback
- Functions or rules: revert the commit on `main` (the deploy runs again after approval), or restore the rules from the
  run's `live-backup-<sha>` artifact (`firestore-ruleset.json`).
- Web: `npx wrangler rollback` in `web/`, or revert and redeploy.
- Android: Play Console > internal track > previous release.

## Local fallback (no GitHub at all)
The PC commands still work exactly as before: `tools\release.ps1`, `tools\publish-internal.ps1`,
`firebase\tools\with-deployer.ps1 firebase deploy ...`, and `npm run deploy` in `web\`.
