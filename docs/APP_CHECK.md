# App Check: monitor now, enforce later

Prepared 2026-12-02 for scale ("do all your recommendations now ... before anyone has installed it"). App Check proves
a request comes from the real Coquina app on a real device (or the real website), so a script holding the public API
key cannot call the callables or read and write Firestore and Storage directly. **Nothing is enforced by this change.**

| Part | Where | State after the PRs merge |
|---|---|---|
| Callables (all 29) | `firebase/functions/lib/appCheck.js`, switch `APP_CHECK` in `firebase/functions/config.js` | **Monitor**: a request without a valid token is logged (`coquina.appcheck`) and allowed |
| Website | `web/src/firebase.js`, key `appCheckSiteKey` in `web/config/firebase-web.json` | Off until Todd adds the reCAPTCHA site key (step 1d), then sends tokens |
| Phone app | `coquina-app` NATIVE PR (`@react-native-firebase/app-check`) | Sends tokens from the next **store build** on (App Attest + DeviceCheck fallback on iPhone, Play Integrity on Android) |
| Firestore, Storage | Firebase console | Unenforced (console default). Todd turns them on in step 3 |
| Minimum-version gate | Firestore doc `config/app`; app `src/ui/UpdateGate.tsx`, website `web/src/update_gate.js`, server `firebase/functions/lib/appVersion.js` | Nothing asked until Todd writes `config/app` (section 4) |
| Readiness report | `firebase/tools/appcheck-report.js` (read-only) | Todd runs it before each switch step (section 5) |

The old Flutter builds already sent App Check tokens. React Native store build 1012 and every OTA on it send **none**,
so until the App Check store build has replaced 1012 on nearly every phone, enforcing anything would lock those phones out.

## 1. Register the apps (Firebase console, project recipe-14bb2)

Firebase console > **Build > App Check** (or Security > App Check) > **Apps** tab. The Flutter app used the same package and
bundle id, so some of this may already be done: check each item rather than redo it.

**a. Android `digital.bluegrass.coquina` (Play Integrity)**
1. Play Console > Coquina > **Test and release > App integrity** > Play Integrity API: the linked Cloud project must be
   **recipe-14bb2**. Link it if it is not (needs Owner on the project).
2. Play Console > App integrity > **App signing**: copy the **App signing key certificate SHA-256** (the key Google signs
   Play installs with). Also copy the upload key's SHA-256 if you install builds signed with it.
3. Firebase console > Project settings > Your apps > the Android app > **Add fingerprint**: paste each SHA-256.
4. App Check > Apps > the Android app > **Play Integrity** > register. Settings:
   - **Token time to live: 12 hours** (allowed 30 minutes to 7 days; the default 1 hour uses quota 12 times faster).
   - **Device integrity: leave at no requirement.** Todd's GrapheneOS phone does not meet "device integrity", so any
     device-integrity requirement locks it out. The Play-recognized-app check is what matters here.
   - **Allow unrecognized versions: OFF** before enforcing. It was turned ON on 2026-11-24 for testing
     (`firebase/tools/appcheck-allow-unrecognized.js`; run it with `false` to turn it off, or use the console). While it
     is on, a re-signed or modified APK passes.
5. **Play Integrity quota.** The default is 10,000 requests a day per Cloud project. With a 12-hour TTL each active
   Android device uses about 1 to 2 a day, so ask for more before about 5,000 daily Android users: Play Console > App
   integrity > Play Integrity API > quota (or the Play developer support form for Play Integrity quota). Do this
   before the public launch, not when it runs out: over quota, Android phones get no token.

**b. iPhone `digital.bluegrass.coquina` (App Attest, DeviceCheck fallback)**
1. App Check > Apps > the iOS app > **App Attest** > register (Team ID `M8QF559MUV`). Token TTL **12 hours**.
2. Same app > **DeviceCheck** > register: Apple Developer > Certificates, Identifiers & Profiles > **Keys** > + > tick
   **DeviceCheck** > download the `.p8` (once only) > upload it in Firebase with its Key ID and the Team ID. Keep the
   `.p8` out of every repo.
3. After the first EAS build of the NATIVE PR: Apple Developer > Identifiers > `digital.bluegrass.coquina` must show
   **App Attest** ticked (EAS turns it on from the new entitlement; tick it by hand if not, then rebuild).

**c. Debug tokens (simulators, emulators, the dev client)**
- Debug builds (`__DEV__`) use the debug provider. Either set `EXPO_PUBLIC_APPCHECK_DEBUG_TOKEN` (a UUID you make, e.g.
  `uuidgen`) in the **EAS "development" environment only** (visibility: sensitive), or let the SDK print one in the log
  on first launch. Then App Check > Apps > the app > menu > **Manage debug tokens** > add it.
- Never put a debug token in the "preview" or "production" EAS environments: anyone who reads it passes App Check.
- The `.dev` app (`digital.bluegrass.coquina.dev`) is a release build talking to production: it uses the real
  providers. Register it the same way (its own SHA-256 and App Attest) before enforcing, or accept that it stops working
  under enforcement.

**d. Website (reCAPTCHA Enterprise)** — **ADDS COST past the free tier, see below**
1. Google Cloud console (recipe-14bb2) > Security > **reCAPTCHA** > Create key: platform **Website**, domains
   `coquina.cooking`, `coquina.classical.coffee` and `recipe-14bb2.web.app`, score-based (no checkbox challenge).
2. Firebase console > App Check > Apps > the web app > **reCAPTCHA Enterprise** > paste the site key. Token TTL
   **1 day** (fewer assessments; see cost).
3. In `web/config/firebase-web.json` add `"appCheckSiteKey": "<the site key>"` (public by design: every browser sees
   it). Merging deploys the site, which then sends tokens. `"appCheckProvider": "v3"` switches to a classic reCAPTCHA v3
   key instead. The Worker's CSP already allows reCAPTCHA.
4. Cost: reCAPTCHA gives 10,000 free assessments a month per organization. Above that, without billing on the
   reCAPTCHA side it returns errors (the site keeps working while App Check is not enforced, but gets no token); with
   billing it is $8 a month for 10,001 to 100,000, then $1 per 1,000. App Check makes one assessment each time a browser
   needs a new token (about once per TTL per active browser): 10,000 daily web users at a 1-day TTL is about 300,000 a
   month, about $208. Check the current price on the reCAPTCHA page before turning it on.

## 2. Watch (after the server PR deploys)

1. Create the log-based metric once:
   `gcloud logging metrics create coquina_appcheck_unverified --project recipe-14bb2 --config-from-file firebase/tools/appcheck-metric.yaml`
2. Monitoring > Metrics Explorer > `logging/user/coquina_appcheck_unverified`, grouped by `fn` and `client`, beside
   `run.googleapis.com/request_count` (the total per function). Today nearly every call shows as `missing`. After the
   App Check store build rolls out, the app's share should fall towards zero; what is left is old builds, the website
   until step 1d, and anything calling the endpoints by hand.
3. Logs Explorer, to see single requests: `jsonPayload.message="coquina.appcheck"`. Counts by build for the last
   hours, without the metric: `node firebase/tools/appcheck-report.js` (section 5).
4. Firestore and Storage: Firebase console > App Check > **APIs** > Cloud Firestore / Cloud Storage show verified,
   unverified-outdated-client and unverified-invalid requests. This is the go / no-go for step 3.

Ready to enforce when, for 7 days in a row: at least ~98% of Firestore and Storage requests are verified, the callable
metric shows no `missing` from current builds, and Todd's own phone (GrapheneOS) is verified.

## 3. Enforce (only when step 2 says so; each step can be undone)

1. Callables: follow the switch sequence in section 6 (`enforce: ['aiRequest', 'getQuota']` first, then
   `mode: 'enforce'`). Undo: set `mode` back to `'monitor'` with `enforce: []`.
2. Firestore: App Check > APIs > Cloud Firestore > **Enforce**. Takes effect within about 15 minutes. Undo: **Unenforce**.
3. Storage: App Check > APIs > Cloud Storage > **Enforce**. Same undo.
4. Authentication (optional, later): the same page can enforce on Firebase Auth sign-ups.

Leave `AI_ENFORCE_APP_CHECK` in config.js at `false`: it is firebase-functions' own flag, which refuses before anything
is logged. `APP_CHECK` is the switch.

## 4. Minimum-version gate (config/app, no deploy)

Built 2026-12-02 ("only the real app can call the AI"): the way to move phones off builds that send no App Check token
(store build 1012) before anything is enforced, and to tell a refused old build to update instead of failing quietly.

**The doc.** Firebase console > Firestore > `config` > `app` (create it the first time; every field is optional, and a
missing or malformed field asks nothing). Anyone can read it (the app and the website read it before sign-in:
`firestore.rules`, PR "NEEDS TODD'S OK (rules): config/app"), nobody writes it from a client. Only numbers and a short
public message go in it.

| Field | Type | Effect |
|---|---|---|
| `minBuild` | map `{android: number, ios: number}` | A phone on a lower build gets a screen that stays until it updates: "Time to update Coquina", one **Update** button to Google Play / the App Store. Nothing on the phone is deleted or changed. |
| `recommendBuild` | map `{android: number, ios: number}` | A lower build gets "A new version of Coquina is ready", **Update** or **Not now** (asked again next launch). |
| `minWeb` | number | The website's build stamp (yyyymmddHHMM, UTC) below which an open page is blocked until reloaded. |
| `recommendWeb` | number | Below it, an open page is asked to reload (**Reload** or **Not now**). |
| `message` | string, up to 300 characters | Optional words shown above the usual ones on all four prompts ("This one fixes sign-in."). |

- Numbers must be whole numbers (Firestore type **number**, not string). Android and iPhone are separate on purpose:
  a store review can hold one platform back.
- The website's build stamp is on its Account page ("Coquina website, build 202612021530") and in `/build.txt`. Every
  deploy gets a new stamp; set `minWeb` to the current one to make every open tab reload.
- When it is looked at: on launch and when the app / tab comes back to the front (at most once an hour; every time
  while blocked). One Firestore read each time: about 2 to 4 reads per active person per day, so 100,000 daily users
  is roughly 300,000 reads a day, a few dollars a month at Firestore's read price.
- **Fails open**: offline, no doc, the rules PR not merged yet, any read error = nothing is asked.
- Lowering a number lifts the block on the next look (the phone comes back to the front, the tab is shown again).
- The app part is JavaScript only and ships over the air to store build 1012 (its runtime fingerprint is unchanged), so
  1012 itself can be shown the update screen. A 1012 phone that never took that update has no gate and sends no build.

**Callables carry the build.** Every callable request from the app and the website carries
`_client: {build, platform}` in its data. The server takes it off before the function runs (no function sees it) and
logs it in the App Check marker line (`platform`, `build`; `unknown` for requests without it). Two server switches use
`config/app` (read only when something might be refused, cached 5 minutes per instance):
- When App Check refuses a request (section 6) whose build is below `minBuild` / `minWeb`, the answer is
  `failed-precondition` with details `{reason: 'updateRequired'}` instead of "could not be verified", and the app / the
  website show their update screen.
- `VERSION_GATE = { refuseBelowMin: true }` in `firebase/functions/config.js` (off) refuses builds below the minimum on
  every callable even with a valid token (marker `coquina.appversion`). Requests that carry no build are never refused
  by this switch; App Check is what stops those.

## 5. Readiness report (read-only)

    node firebase/tools/appcheck-report.js                  # last 24 hours
    node firebase/tools/appcheck-report.js --hours 72 --totals

Needs Node 22 and gcloud signed in as someone who can read logs on recipe-14bb2 (Owner can; or `roles/logging.viewer`).
It only reads (Logging API entries.list with gcloud's access token) and prints requests WITHOUT a valid token by
callable x client x platform x build x status x action, the same grouped by build, and with `--totals` each callable's
total POSTs and the share without a token. Valid requests are not logged (Cloud Logging cost), so an empty table means
"every request had a token", unless nothing called the callables: `--totals` tells them apart. `--json` for a
spreadsheet. Reading many lines is slow (about 60,000 a minute); `--limit` caps it.

The metric's two new labels (`platform`, `build`): if `coquina_appcheck_unverified` already exists, run
`gcloud logging metrics update coquina_appcheck_unverified --project recipe-14bb2 --config-from-file firebase/tools/appcheck-metric.yaml`.

## 6. Switch sequence for the callables

Each step is a one-line change in `firebase/functions/config.js` (`APP_CHECK`), merged as its own PR (merging deploys).
Run the report (section 5) before each step and again a day after.

**Before step 1, all of these must be true:**
1. **Website tokens valid.** The reCAPTCHA site key is in `web/config/firebase-web.json` (`"appCheckSiteKey"`, the
   empty entry is its place) and deployed; the report shows no `client web` rows with status `missing` or `invalid`
   (open the site, sign in, use an advanced feature, then run `--hours 1`).
2. **New store build tokens valid.** The App Check store build (coquina-app PR #169, the first build after 1012) is
   live on Google Play AND the App Store, and the report shows no rows for that build number on either platform.
3. **GrapheneOS / sandboxed Google Play phones.** Todd's own phone, on the new build installed from Play, uses an
   advanced feature; the report run right after shows no new `android <new build>` row at that time (or Logs
   Explorer: `jsonPayload.message="coquina.appcheck"` at that minute). If it does show: check the Play Integrity
   settings in step 1a (device integrity "no requirement", Play-recognized app) before going on. A phone without
   Google Play services at all can never get a token; enforcing locks it out of the enforced callables.
4. **Old builds sent to the update screen first.** In `config/app`: `recommendBuild` = the new build for about a week,
   then `minBuild` = the new build on both platforms once most phones have it (Play Console / App Store Connect show
   the share). From then on old builds that took the over-the-air update see "Time to update Coquina" on launch, and
   their callables are told "update required" once enforced. Check the report: what is left without tokens should be
   only `build unknown` (1012 that never updated, or scripts) and old builds you are content to block.

**Steps:**
1. `APP_CHECK = { mode: 'monitor', enforce: ['aiRequest', 'getQuota'] }`: the two that cost or gate cost first. Watch
   `action rejected` rows for a day: they should be only old builds and unknowns.
2. `APP_CHECK = { mode: 'enforce', enforce: [] }`: every callable. Watch a day. (Before this the website must send
   tokens, item 1, or web users cannot delete their account or use the family callables.)
3. Firestore and Storage in the console (section 3, items 2 and 3), when their own verified share is high enough.
   Enforcing Firestore also stops builds without tokens from reading `config/app`, so from then on they no longer get
   the update screen (they fail open): do it only after `minBuild` has moved most of them.

**Rollback** (any step, any time): set `APP_CHECK = { mode: 'monitor', enforce: [] }` and merge; the deploy takes a few
minutes and nothing is refused after it. Firestore / Storage: **Unenforce** in the console (about 15 minutes). The
version prompts roll back without a deploy: lower or delete `minBuild` / `minWeb` in `config/app`.

Leave `AI_ENFORCE_APP_CHECK` at `false` throughout (see the end of section 3).

