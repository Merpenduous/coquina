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
   `coquina.classical.coffee` and `recipe-14bb2.web.app`, score-based (no checkbox challenge).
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
3. Logs Explorer, to see single requests: `jsonPayload.message="coquina.appcheck"`.
4. Firestore and Storage: Firebase console > App Check > **APIs** > Cloud Firestore / Cloud Storage show verified,
   unverified-outdated-client and unverified-invalid requests. This is the go / no-go for step 3.

Ready to enforce when, for 7 days in a row: at least ~98% of Firestore and Storage requests are verified, the callable
metric shows no `missing` from current builds, and Todd's own phone (GrapheneOS) is verified.

## 3. Enforce (only when step 2 says so; each step can be undone)

1. Callables, one at a time: in `firebase/functions/config.js` set `APP_CHECK = { mode: 'monitor', enforce: ['aiRequest'] }`
   (the costly one first), merge (deploys by itself), watch `action="rejected"` in the metric for a day. Then
   `mode: 'enforce'` for every callable. Undo: revert the commit.
   Before enforcing `deleteAccount` and the family callables, the website must be sending tokens (step 1d), or web users
   cannot use them.
2. Firestore: App Check > APIs > Cloud Firestore > **Enforce**. Takes effect within about 15 minutes. Undo: **Unenforce**.
3. Storage: App Check > APIs > Cloud Storage > **Enforce**. Same undo.
4. Authentication (optional, later): the same page can enforce on Firebase Auth sign-ups.

Leave `AI_ENFORCE_APP_CHECK` in config.js at `false`: it is firebase-functions' own flag, which refuses before anything
is logged. `APP_CHECK` is the switch.
