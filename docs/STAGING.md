# Staging: a second Firebase project to try things before production

Added 2026-12-02. Production (`recipe-14bb2`) is still deployed by `deploy.yml` on every merge to `main`, exactly as
before. Staging is a separate project with its own workflow, Worker and app build, so a change can be tried there
first. **Nothing here touches production**, and nothing works until Todd does the one-time setup below.

> **Adds GCP cost.** Cloud Functions needs the staging project on the Blaze (pay-as-you-go) plan. With test traffic
> only it should stay inside the free tiers (a few cents to a few dollars a month for builds and Artifact Registry),
> but it is a second bill: give it its own small budget (step 2).

## What is in the repos

| Piece | Where | How it picks staging |
|---|---|---|
| Firebase alias | `firebase/.firebaserc`, `hosting/.firebaserc`: `"staging": "REPLACE-WITH-STAGING-PROJECT-ID"` | `--project staging` |
| Deploy | `.github/workflows/deploy-staging.yml` | push to the `staging` branch, or Run workflow; Environment `staging` |
| Website | `node build.mjs --env staging` reads `web/config/firebase-web.staging.json`; `wrangler deploy --env staging` makes the Worker `coquina-web-staging` on workers.dev | refuses a recipe-14bb2 config |
| Callables' CORS | `COQUINA_EXTRA_WEB_ORIGINS` (written by the workflow into `functions/.env.staging`, read by the CLI only for `--project staging`) | from `STAGING_WEB_URL` |
| Phone app | `coquina-app`: `APP_ENV=staging` in `apps/mobile/app.config.ts`, EAS build profile `staging` | id `digital.bluegrass.coquina.staging`, update channel `staging` |

To deploy what is on `main` to staging: `git push origin main:staging` (or Actions > deploy-staging > Run workflow).

## One-time setup (Todd)

Replace `STAGING` below with the id you choose (lowercase, 6 to 30 characters, e.g. `coquina-staging-<something>`).
Every command names the staging project; none touches recipe-14bb2 except step 4's read-only listing.

### 1. Create the project
1. Firebase console > **Add project** > the id above. Google Analytics: off.
2. Upgrade it to **Blaze** (Functions needs it) on the same billing account.
3. Put the id in `firebase/.firebaserc` and `hosting/.firebaserc` (replace `REPLACE-WITH-STAGING-PROJECT-ID`) in a PR.
   The workflow refuses to run until both say the same real id.

### 2. A small budget for staging
Cloud console > Billing > **Budgets & alerts** > Create budget scoped to the staging project only, e.g. $10/month,
email at 50 / 90 / 100%. Do NOT wire it to the `billing-kill` topic: the deployed `stopBilling` function names
recipe-14bb2 in its code (`lib/billingStop.js`), and staging's service account has (and must never get) no rights there.

### 3. Turn on the products (Firebase console, staging project)
1. **Firestore**: Create database, Native mode, **the same location as production** (Firestore settings in recipe-14bb2
   show it), production rules (the workflow deploys the real ones).
2. **Storage**: Get started (creates the default bucket), same location.
3. **Authentication**: Get started > enable **Google** (and **Apple** if you will test it). Settings > Authorized
   domains: add `coquina-web-staging.<your account subdomain>.workers.dev`.
4. **Functions**: nothing to click; the first deploy enables the APIs. If it fails on an API, enable it once:
   `gcloud services enable cloudfunctions.googleapis.com cloudbuild.googleapis.com artifactregistry.googleapis.com run.googleapis.com eventarc.googleapis.com pubsub.googleapis.com cloudscheduler.googleapis.com secretmanager.googleapis.com --project STAGING`
5. **Secrets** the functions declare (deploy fails without them). Test values are fine; never production's:
   ```
   firebase functions:secrets:set REVENUECAT_WEBHOOK_AUTH --project STAGING
   firebase functions:secrets:set KROGER_CLIENT_ID --project STAGING
   firebase functions:secrets:set KROGER_CLIENT_SECRET --project STAGING
   ```
6. **AI**: the model is reached through Anthropic Workload Identity Federation bound to production's compute service
   account, so staging cannot call it. After the first deploy, create the Firestore document `config/ai` with
   `{off: true}` in the STAGING project (lib/aiConfig.js): AI requests then get the stub answer instead of an error.

### 4. Deployer service account + Workload Identity Federation (no JSON keys)
```
PROJECT=STAGING
NUMBER=$(gcloud projects describe $PROJECT --format='value(projectNumber)')
gcloud services enable iamcredentials.googleapis.com sts.googleapis.com --project $PROJECT
gcloud iam service-accounts create coquina-deployer --display-name "GitHub deploys (staging)" --project $PROJECT
gcloud iam workload-identity-pools create github --location global --display-name GitHub --project $PROJECT
gcloud iam workload-identity-pools providers create-oidc coquina --location global --workload-identity-pool github \
  --issuer-uri https://token.actions.githubusercontent.com \
  --attribute-mapping "google.subject=assertion.sub,attribute.repository=assertion.repository" \
  --attribute-condition "assertion.repository == 'Merpenduous/coquina'" --project $PROJECT
gcloud iam service-accounts add-iam-policy-binding coquina-deployer@$PROJECT.iam.gserviceaccount.com --project $PROJECT \
  --role roles/iam.workloadIdentityUser \
  --member "principal://iam.googleapis.com/projects/$NUMBER/locations/global/workloadIdentityPools/github/subject/repo:Merpenduous/coquina:environment:staging"
```
Roles: give the staging deployer **the same roles production's deployer has**. List them (read-only) with
`gcloud projects get-iam-policy recipe-14bb2 --flatten bindings --filter "bindings.members:coquina-deployer@recipe-14bb2.iam.gserviceaccount.com" --format "value(bindings.role)"`
and grant each in staging:
`gcloud projects add-iam-policy-binding $PROJECT --member serviceAccount:coquina-deployer@$PROJECT.iam.gserviceaccount.com --role <role>`.
If the first deploy still reports a missing permission, add that one role (typical set for Firebase deploys:
`roles/firebase.admin`, `roles/cloudfunctions.admin`, `roles/run.admin`, `roles/iam.serviceAccountUser`,
`roles/artifactregistry.admin`, `roles/secretmanager.admin`, `roles/cloudscheduler.admin`, `roles/eventarc.admin`,
`roles/pubsub.admin`, `roles/serviceusage.serviceUsageConsumer`). **IAM change: staging project only.**

### 5. GitHub (repo Merpenduous/coquina)
Settings > **Environments** > New environment `staging`. Deployment branches: `staging` and `main`. Variables:

| Name | Value |
|---|---|
| `STAGING_WIF_PROVIDER` | `projects/<NUMBER>/locations/global/workloadIdentityPools/github/providers/coquina` |
| `STAGING_DEPLOYER` | `coquina-deployer@STAGING.iam.gserviceaccount.com` |
| `STAGING_WEB_URL` | `https://coquina-web-staging.<your account subdomain>.workers.dev` (after the first web deploy; the smoke check and the callables' CORS use it) |

No new secrets: the web job uses the repository's `CLOUDFLARE_API_TOKEN` / `CLOUDFLARE_ACCOUNT_ID` (the token must be
able to create a Worker; it already has Workers Scripts:Edit). The account's workers.dev subdomain must be on
(Cloudflare dashboard > Workers & Pages > your subdomain).

### 6. Website config
Firebase console (staging) > Project settings > Your apps > **Add app > Web** ("Coquina web staging"). Copy its config
into `web/config/firebase-web.staging.json` in a PR (public values, like production's file):
```json
{ "apiKey": "...", "authDomain": "STAGING.firebaseapp.com", "projectId": "STAGING",
  "storageBucket": "STAGING.firebasestorage.app", "messagingSenderId": "...", "appId": "...",
  "appleEnabled": false, "familyEnabled": true }
```
Optional: `"appCheckSiteKey"` with a reCAPTCHA key made in the STAGING project (docs/APP_CHECK.md step 1d).

### 7. Phone app (EAS, repo Merpenduous/coquina-app)
1. Firebase console (staging) > Add app > **Android** `digital.bluegrass.coquina.staging` (SHA-1 and SHA-256 of the EAS
   internal-distribution keystore: `eas credentials -p android`, profile staging) and **iOS**
   `digital.bluegrass.coquina.staging`. Download `google-services.json` and `GoogleService-Info.plist`.
2. expo.dev > the coquina project > **Environment variables**, environment **preview** (the staging profile uses it):

   | Name | Type | Value |
   |---|---|---|
   | `GOOGLE_SERVICES_JSON_STAGING` | file | the staging `google-services.json` |
   | `GOOGLE_SERVICES_PLIST_STAGING` | file | the staging `GoogleService-Info.plist` |
   | `IOS_URL_SCHEME_STAGING` | plain text | the plist's `REVERSED_CLIENT_ID` (optional: read from the plist otherwise) |
   | `REVENUECAT_ANDROID_KEY_STAGING`, `REVENUECAT_IOS_KEY_STAGING` | plain text | optional; without them a staging build sells nothing |
3. Build: `npx eas-cli build --profile staging -p android` (and `-p ios`). It installs beside the store and .dev apps.
4. Updates to it: `APP_ENV=staging npx eas-cli update --channel staging --environment preview` from `apps/mobile`
   (release.yml does not publish to staging).
5. App Check in staging: register the staging apps the same way as production (docs/APP_CHECK.md step 1). Its
   internal-distribution Android build is not installed from Play, so turn **Allow unrecognized versions** ON for the
   staging Android app only.

## Known differences from production
- AI answers are stubs (step 3.6). Kroger and RevenueCat use test secrets or none.
- Invite links and the Packs / Terms links in a staging app point at the production website (fixed URLs in the app).
- `stopBilling` deploys to staging but can never act (step 2).
