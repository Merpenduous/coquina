# Coquina server side (Local Emulator Suite only)

Project id **`demo-coquina`**: the `demo-` prefix keeps every emulator offline, with no login and no real project.
Nothing in this folder has been deployed. Deploying rules or functions needs Todd's OK first.

| Path | What |
|---|---|
| `firebase.json`, `.firebaserc` | Emulator ports: auth 9099, Firestore 8080, Functions 5001, Storage 9199, UI 4000 |
| `firestore.rules` | Security rules (own data, entitlements, usage, family allowlist, groups, meal trains, public summaries) |
| `storage.rules` | Photo backup (0.2.12): `users/{uid}/{recipes\|cooks}/{id}/{32 hex}.jpg`, owner get/create/delete only, image/jpeg up to 512 KB, never overwritten, no listing at all, everything else denied. Thumbnails beside them (`{32 hex}_384.webp`, `_768.webp`, 2026-12-02; written only by the `photoThumbnails` function): owner get only. Tests: `test/storage.rules.test.js` |
| `functions/` | Cloud Functions v2, plain JavaScript, Node 22: `aiRequest`, `getQuota`, `deleteAccount` |
| `functions/config.js` | **All AI limits in one place**: free 30, Plus 300, app-wide 2000 a month (UTC months); soft daily caps free 15, Plus 60 (UTC days) |
| `test/` | `unit.test.js` (no emulator), `rules.test.js`, `functions.test.js`, `deleteAccount.test.js` (emulator; they skip without it) |
| `tools/seed-allowlist.js` | Writes `config/familyAllowlist` from the git-ignored `tools/family-allowlist.local.json` |
| `tools/store-reviews.js` | READ-ONLY (2026-12-04): the newest store-review digest (`ops/storeReviewDigest/digests/*`, written by the daily `storeReviewDigest` job) -> `Recipe/Outputs/store-reviews/store-reviews.md`: needs attention first, then each new or edited Google Play / App Store review with stars, version, link and draft reply. Real: `with-deployer.ps1 node tools/store-reviews.js --project recipe-14bb2 [--digest YYYY-MM-DDTHHMM]`. Emulator: `--project demo-coquina --emulator [host:port]`. Tests: `functions/test/storeReviewDigest.test.js`, `test/storeReviewDigest.test.js` |
| `tools/feedback-digest.js` | READ-ONLY: `feedback/*` -> `Recipe/Outputs/feedback/feedback.md` (by status, then type, newest first, with ids). Real: `with-deployer.ps1 node tools/feedback-digest.js --project recipe-14bb2` (only that id). Emulator: `--project demo-coquina --emulator [host:port]`. Tests: `test/feedbackDigest.test.js` |
| `tools/migrate-brand-field.js` | ONE-TIME (Todd 2026-12-01, after coquina-app#150): moves brands and package sizes out of `users/*/pantry` notes into `brand` / `quantity` (the phone's rule, `tools/lib/pantry-note-split.js`). Dry run by default (counts only): `with-deployer.ps1 node tools/migrate-brand-field.js --project recipe-14bb2`; write with `--apply --confirm recipe-14bb2`. Idempotent. Emulator: `--project demo-coquina --emulator [host:port]`. Tests: `test/migrateBrandField.test.js` |
| `tools/ai-costs.js` | READ-ONLY (2026-12-01): the AI cost ledger `aiCosts/{YYYY-MM}` (+ `/people/{uid}`, written by `functions/lib/costLog.js` on every model call and Cook mode voice read) and the spend limit's counter -> `Recipe/Outputs/costs/ai-costs-<month>.md`: limit used, month-end pace, by feature with cost per recipe, by payer, by day, top accounts with email. Real: `with-deployer.ps1 node tools/ai-costs.js --project recipe-14bb2 [--month YYYY-MM] [--top N]`. Emulator: `--project demo-coquina --emulator [host:port]`. Tests: `test/aiCosts.test.js` |
| `tools/backfill-photo-thumbs.js` | ONE-TIME, safe to re-run (2026-12-02, photos ready for scale): the 384 / 768 px WebP thumbnails (`functions/lib/photoThumbs.js`, made by the `photoThumbnails` Storage trigger for new photos) for photos uploaded before the trigger. Dry run by default (COUNTS ONLY: originals, missing a thumbnail): `with-deployer.ps1 node tools/backfill-photo-thumbs.js --project recipe-14bb2`; write with `--write --confirm recipe-14bb2`; `--prefix users/` or `families/` for one half. Emulator: `--project demo-coquina --emulator [host:port]`. Tests: `test/photoThumbs.test.js` |
| `tools/clean-idea-names.js` | ONE-TIME, safe to re-run (Todd 2026-12-04, after coquina-app#228): `ideas/{id}.firstName` stored as an email-derived label (the retired "ab...yz" mask, "Anon", or anything with @), on ideas and on feedback posted as an idea, is set to "A Coquina cook". Only that field: no other field, no other collection, no timestamps. Dry run by default (COUNTS and the SHAPE of up to three examples per kind, never a stored name): `with-deployer.ps1 node tools/clean-idea-names.js --project recipe-14bb2`; write with `--apply --confirm recipe-14bb2` (then prints how many remain: 0). Emulator: `--project demo-coquina --emulator [host:port]`. Tests: `test/cleanIdeaNames.test.js` |
| `test/feedback.rules.test.js` | `feedback/{id}`: anyone creates with the exact schema (type bug/idea/other, message 1..2000, uid = signer or null, email null or token email, createdAt = request.time, status "new"); no client read/update/delete |

## Run
```powershell
cd <path-to-repo>\firebase
npm install; npm --prefix functions install          # once
npm run test:unit                                    # pure tests, no emulator
firebase emulators:exec --only firestore,functions,auth,storage --project demo-coquina "npm test"   # everything
firebase emulators:start                             # leave running for the app (debug build points at 10.0.2.2)
```
Use the global `firebase` command, never `npx firebase-tools`. Only one emulator suite can hold the ports at a time.

## Callables
- App Check, every callable: MONITOR mode since 2026-12-02. Requests without a valid token are logged
  (`coquina.appcheck`) and allowed; one switch in `functions/config.js` (`APP_CHECK`) enforces later, globally or per
  callable. Steps: `../docs/APP_CHECK.md`.
- `aiRequest({kind, payload})`: sign-in required. `kind` is one of
  `simplify, ask, substitute, tags, remix, mealplan, cleanup, mealtrain, organize, tidy` (`organize` and `tidy`
  answers are also checked against the payload in `functions/lib/aiGuards.js`); `payload` is a JSON string up to 20,000
  characters. A Firestore transaction reads `usage/{uid}_{YYYY-MM}`, the person's identity counter
  `usage/id_<sha256>_{YYYY-MM}` (sha256 of the verified email, lowercased; else the Google account id) and
  `usage/_global_{YYYY-MM}`. The larger of the uid and identity counts is what counts (monthly `count` and today's
  `{day, dayCount}`), so deleting the account and signing in again does not reset the allowance. Refuses over the
  monthly limit, then the daily soft cap, then the global cap; otherwise increments all three and calls the model.
  - over a limit: `{ok:false, reason:'limit'|'daily'|'global', message, remaining, resetsOn:'YYYY-MM-DD'}`, e.g.
    "You've used all 30 AI helps for November. They reset on December 1." Refusals are not counted.
  - success: `{ok:true, text, remaining, resetsOn}`. If the model call throws, the help is given back.
- `getQuota()`: `{used, limit, remaining, plus, source, resetsOn, usedToday, dailyLimit}`; `source` is `"family"` (the family allowlist) or `null`; there is no subscription
  (the app maps it to `AiQuota.plusSource`).
- `deleteAccount()` (Play requirement): sign-in required. Deletes `users/{uid}/**`, `usage/{uid}_*`, the
  person's claim index docs, releases the meal-train days they hold (the day stays open for others), deletes trains
  they organized (with `private/details`, slots, claims) and their `publicSummaries`, deletes recipes they shared
  to groups (`groups/*/recipes` where `ownerUid == uid`), removes them from every group's `members`/`memberUids`
  (a group left empty is deleted with its invites; a group they owned passes to the earliest `joinedAt` and its
  invite is rotated to a new code created by the heir), deletes every other invite they created, deletes every Storage object
  under `users/{uid}/` (a missing bucket is fine, any other Storage error fails the call), and finally deletes
  the Auth user. It deliberately KEEPS `usage/id_<sha256>_*` (a hash and counts only, no personal data). Idempotent: a retry just finds less. Code:
  `functions/lib/deleteAccount.js`; test: `test/deleteAccount.test.js`.
- `transferGroupOwner({groupId, newOwnerUid, kind?})` (Designate owner, 2026-12-02; `functions/owners.js`): the CURRENT
  owner of a Family or Friend Group (`families/{fid}`, owner = `familyOwner()`) or a Cooking Class (`groups/{g}`) hands
  it to another current member, in one transaction. Families: `ownerUid` (and the new owner leaves `advancedOffUids`);
  classes: `ownerUid` plus `members.<new>.role = 'owner'` and `members.<old>.role = 'member'`. Both get
  `lastOwnerTransfer {from, to, at}`. A retry after it worked answers `{already: true}`. `kind` (`family`, `friends`,
  `class`) is optional. Approvals, removing people, in-app invites and the advanced-feature switches follow at once
  (they all read the owner); the family's pack (`entitled`, any member's) is untouched. No rules change.
  Returns `{groupId, kind, ownerUid, previousOwnerUid, already}`. Tests: `functions/test/owners.test.js`,
  `test/owners.test.js`.
- **The model is Claude** (`claude-opus-5-5`), called from `functions/lib/model.js`; per-kind prompts, JSON schemas
  (structured outputs), effort (`low`) and `max_tokens` are in `functions/lib/aiKinds.js`. Each answer is the same
  JSON shape the stub returns, without `"stub"`. Refusal, `max_tokens`, bad JSON or any API/network error throws, and
  `aiRequest` gives the help back. Refusals use server-side fallback (`fallbacks: "default"`, beta
  `server-side-fallback-2026-07-01`). Logs carry kind, model, stop_reason, token counts and latency only.
  - **Auth: Anthropic Workload Identity Federation, no API key anywhere.** The deployed function fetches a fresh
    Google identity token from the metadata server (audience `https://api.anthropic.com`) as the default compute SA
    `235618445593-compute@developer.gserviceaccount.com`; the SDK exchanges it under federation rule
    `fdrl_015tCcbpXoGkuqA5b4zFKCoU` (org `dc30f998-df6a-4c62-aba0-c19c9b959577`, service account
    `svac_01PLpGePnaqMCd7fa9aQtuJ6`, workspace Default). IDs live in `functions/config.js` `ANTHROPIC`. Passing
    `credentials` explicitly means `ANTHROPIC_API_KEY` / `ANTHROPIC_AUTH_TOKEN` are never read.
  - **Stub still answers** (`"stub": true`, the app keeps its offline rules) when `AI_ENABLED` is false, in the
    emulator (`FUNCTIONS_EMULATOR=true`), and in any process that is not Cloud Functions (no `K_SERVICE`), so tests
    never call the API. **Roll back** = set `AI_ENABLED = false` in `functions/config.js` and redeploy `aiRequest`.
  - Timeouts: client 50 s per attempt, `maxRetries` 2, `aiRequest` `timeoutSeconds` 180. The app itself waits only
    20 s (`FunctionsAiGateway.ASK_TIMEOUT_SECONDS`).
  - Tests: `functions/test/model.test.js` (`npm test` in `functions/`, fake client, no network).
  - Deploy (needs Todd's OK): from `Claude\firebase\`,
    `powershell -NoProfile -File <path-to-repo>\firebase\tools\with-deployer.ps1 firebase deploy --only functions:aiRequest --project recipe-14bb2`

## Plus on the server
Plus = the family allowlist, and nothing else. There is no subscription: Coquina sells consumable action packs only
(RevenueCat webhook -> `users/{uid}/entitlements/actions`). The dormant Play-subscription path
(`users/{uid}/entitlements/play`, which nothing ever wrote) was removed on 2026-12-02.
- `config/familyAllowlist {emails: [...], uids: [...]}`: only `todd@bluegrass.digital` with a verified email can read
  or write it from a client. An email on the list only counts when the person's token says `email_verified`.

## Seeding the family allowlist
`tools/seed-allowlist.js` writes `config/familyAllowlist` from `tools/family-allowlist.local.json` (a JSON array
of emails; **git-ignored**, the real family emails live only there). It prints counts, never the emails.
```powershell
firebase emulators:exec --only firestore --project demo-coquina "node tools/seed-allowlist.js"   # emulator
node tools/seed-allowlist.js --dry-run                                                          # count only
node tools/seed-allowlist.js --project recipe-14bb2 --confirm     # REAL project: only with Todd's OK
```
Any other project id is refused, the real one is refused without `--confirm`, and a real run is refused while
`FIRESTORE_EMULATOR_HOST` is set. Tests seed only placeholder emails (`@example.com`).

## Meal train privacy (rules)
- `groups/{g}` `{ownerUid, members: {uid: {name, role}}, memberUids, removedUids?}`: members read; the owner
  renames/removes; removing someone also adds them to `removedUids` and rotates the invite in the same batch
  (`FirestoreGroupsRemote.removeMember`), and `joinGroup` refuses anyone in `removedUids` (`permission-denied`).
  A member who leaves on their own is not barred. No "allow back" in the app yet: take the uid out of `removedUids`
  (owner client or console). `invites/{code}` may be deleted by its creator or by the group's current owner. A
  member only leaves; nobody joins except through the `joinGroup` callable (`functions/groups.js`, tests in
  `test/groups.test.js` and `test/groups.unit.test.js`). Outsiders see nothing.
- `groups/{g}/mealTrains/{t}`: members read; only the organizer (`organizerUid`) writes. The doc may never hold
  `address`, `dropoffWindow`, `recipientPhone` or `phone`.
- `.../private/details`: address, dropoff window, recipient phone. Readable only by the organizer and by members who
  currently hold a slot: `claims/{uid} {slotId}` must exist **and** `slots/{slotId}.volunteerUid` must still be them.
- Claiming = one batch: update `slots/{slotId}` to `volunteerUid: me` (only if it was open) and set
  `claims/{me} {slotId}`. The claim write is checked with `getAfter`, so a claim without a real slot is refused.
  Only the organizer creates slots, and only with an int `epochDay` inside the train's `startEpochDay..endEpochDay`.
  Members claim an existing OPEN slot, edit their own, or give it back (`volunteerUid -> null`), and may change only
  `volunteerUid, volunteerName, dishTitle, recipeId, takeout, note, updatedAt, _ts`. Only the organizer deletes a slot.
- `publicSummaries/{token}`: anyone can `get` by token, nobody can list. Only the train's organizer writes it (still
  a member of the group, still the train's organizer on every update; `groupId`/`trainId` never change), and
  only these keys: `organizerUid, groupId, trainId, title, recipientName, startEpochDay, endEpochDay, days, updatedAt`.

## Store review digest - one-time setup
`storeReviewDigest` (functions/storeReviewDigest.js, settings in functions/storeReviewDigestConfig.js) runs every day at
07:13 America/Chicago. It reads new and edited Google Play and App Store reviews, keeps each in `storeReviews/*`
(server only: no rule matches it) and drafts a reply for each one without a developer reply (Haiku, at most 25 a run,
at most 350 characters, signed "— Todd, Coquina", in the voice of the style guide `functions/reviewTemplates.json`).
Then it emails the **Coquina morning brief** (functions/lib/morningBrief.js) to the same alert channel as the feedback
digest, every day ("all quiet" on a quiet day): NEEDS YOU (escalated reviews, drafts waiting for an OK, failed posts,
urgent feedback, AI spend past 80%), replies posted automatically in the last 24 hours, new reviews by stars, the
feedback digest's headline, and the month's AI spend against its ceiling. **First run for a store** (no `seeded` mark
for it in `ops/storeReviewDigest`): every review read is recorded as seen, but only those written or edited in the last
7 days (`firstRunDays`) are drafted, listed or replied to; the older ones are kept with `backlog: true` and never
drafted or posted, so the first brief is not every old App Store review at once. It deploys and runs safely before this
setup: a store that is not set up is skipped with a log warning that says what is missing (Logs Explorer:
`jsonPayload.message:"store review digest"`).

Every Google Cloud, IAM, Play Console and Firestore-console step below is done by hand by a project owner; nothing here
does them.

**Automatic replies are OFF** until Todd turns them on (step 6). Even then a draft is posted only when the review is
not escalated (1 star; billing, refunds or a pack not received; privacy, data deletion or personal details; health or
safety; legal or press; abuse, AI instructions or anything odd; a classification that is not sure) AND the draft passes
every check (350 characters, the signature, no link but coquina.cooking, no address but the support address, no
price, date or version number, no refund, credit or free offer, no promise to ship, fix or add, no more than 5 words
copied from the review, no vendor names), at most 25 a day. Everything else waits for Todd on the morning brief page
(below).

1. **Google Play API.** Google Cloud console, project `recipe-14bb2` > APIs & Services > Library > "Google Play Android
   Developer API" > Enable.
2. **A dedicated identity for the job (recommended).** Without it the job runs as the default compute service account
   `235618445593-compute@developer.gserviceaccount.com`, which EVERY function runs as, so inviting that account in Play
   Console would hand the Play access to all of them. Instead (Cloud Shell, or gcloud signed in as a project owner):
   ```powershell
   gcloud iam service-accounts create store-reviews --display-name "Coquina store-review digest" --project recipe-14bb2
   $SA = "store-reviews@recipe-14bb2.iam.gserviceaccount.com"
   # What the job itself uses: Firestore (storeReviews/*, ops/*, usage/*, aiCosts/*) and its log lines.
   gcloud projects add-iam-policy-binding recipe-14bb2 --member "serviceAccount:$SA" --role roles/datastore.user
   gcloud projects add-iam-policy-binding recipe-14bb2 --member "serviceAccount:$SA" --role roles/logging.logWriter
   # The deploy (deploy.yml) must be allowed to run a function as it, or every deploy of this codebase fails.
   gcloud iam service-accounts add-iam-policy-binding $SA --project recipe-14bb2 `
     --member "serviceAccount:coquina-deployer@recipe-14bb2.iam.gserviceaccount.com" --role roles/iam.serviceAccountUser
   ```
   - **Drafts (Anthropic).** The model calls use Workload Identity Federation for the runtime identity
     (`functions/config.js` `ANTHROPIC`, rule `fdrl_015tCcbpXoGkuqA5b4zFKCoU`), which today names the default compute
     account. In the Anthropic Console, let that rule (or a second rule for the same Anthropic service account) accept
     `store-reviews@recipe-14bb2.iam.gserviceaccount.com` too. Until then the reviews are read and emailed, but every
     draft says "the model call failed".
   - **App Store secrets** (step 4), once they exist: let the account read them:
     `gcloud secrets add-iam-policy-binding <name> --project recipe-14bb2 --member "serviceAccount:$SA" --role roles/secretmanager.secretAccessor`
     for `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_PRIVATE_KEY`.
   - Then set `serviceAccount: 'store-reviews@recipe-14bb2.iam.gserviceaccount.com'` in
     `functions/storeReviewDigestConfig.js` (a one-line PR; merging it deploys). Left `''` (the default), the job runs
     as the default compute account, as before; nothing else changes.
   - After that deploy, Force run it once (step 5). Cloud Scheduler calls the function as this account; if the run
     never starts and Cloud Run logs a 403, grant it `roles/run.invoker` on the `storereviewdigest` service
     (Cloud Run > storereviewdigest > Security, or `gcloud run services add-iam-policy-binding storereviewdigest
     --region us-central1 --project recipe-14bb2 --member "serviceAccount:$SA" --role roles/run.invoker`).
3. **Invite THAT account in Play Console.** Play Console > Users and permissions > Invite new users:
   `store-reviews@recipe-14bb2.iam.gserviceaccount.com`; App permissions: add Coquina, with **View app information
   (read-only)** and **Reply to reviews**; Invite. (Until then the log says "Google Play skipped: ... answered 403", and
   names the address it ran as.) Then **remove the default compute account**
   (`235618445593-compute@developer.gserviceaccount.com`) from Play Console > Users and permissions if it was ever
   invited: every function runs as it. Not recommended, but possible: skip step 2 and invite the compute account
   instead; then every function in this codebase can read (and reply to) the app's reviews.

   *Which permission does reading need?* Google's documentation does not settle it. The Reply to Reviews API guide,
   which covers both `reviews.list` and `reviews.reply`, says under "Gaining Access": "If you're using a service
   account, enable the "Reply to reviews" permission within this account"
   (https://developers.google.com/android-publisher/reply-to-reviews). The Play Console permission list says of "Reply
   to reviews": "Users without this permission can view ratings and reviews but cannot reply to them"
   (https://support.google.com/googleplay/android-developer/answer/9844686), and "View app information (read-only)"
   gives "Read-only access to all app information". So the API guide asks for "Reply to reviews" and nothing promises
   that `reviews.list` works with View app information alone. Grant both, as above: the automatic replies (step 6) call
   `reviews.reply`, which needs "Reply to reviews" in any case. While automatic replies stay off, View app information
   alone can be tried first; add Reply to reviews if the next run logs the Play 403.
4. **App Store Connect key.** App Store Connect > Users and Access > Integrations > App Store Connect API > Team Keys >
   Generate API Key, role **Customer Support**. Download the `AuthKey_XXXX.p8` (it can be downloaded only once) and
   note the Key ID and the Issuer ID shown above the keys. Then, from this folder, with the Firebase CLI signed in:
   ```powershell
   firebase functions:secrets:set ASC_KEY_ID --project recipe-14bb2        # paste the Key ID
   firebase functions:secrets:set ASC_ISSUER_ID --project recipe-14bb2     # paste the Issuer ID
   firebase functions:secrets:set ASC_PRIVATE_KEY --project recipe-14bb2 --data-file path\to\AuthKey_XXXX.p8
   ```
   Then set `appStoreSecretsSet: true` in `functions/storeReviewDigestConfig.js` (a one-line PR; done 2026-12-04). It is false until the
   secrets exist because a function that binds a missing secret fails every deploy of this codebase. Keep the .p8 out of
   the repo; delete the downloaded copy once it is stored. With the dedicated account (step 2), grant it access to the
   three secrets as shown there.
5. **Deploy and check.** Merging those PRs deploys (deploy.yml); a Play-only setup with the default account needs no
   deploy at all (the next run picks it up). Email: re-run `node firebase/tools/ops-setup.js alerts --apply` (with
   `OPS_ALERT_EMAIL` or `--channel`, as for the feedback digest) once, to add the "Coquina: morning brief" metric and
   policy. Manual run (project owners only): Google Cloud console > Cloud Scheduler >
   `firebase-schedule-storeReviewDigest-us-central1` > Force run, or
   `gcloud scheduler jobs run firebase-schedule-storeReviewDigest-us-central1 --location us-central1 --project recipe-14bb2`.
   Read every review and draft: `with-deployer.ps1 node tools/store-reviews.js --project recipe-14bb2`.
6. **Automatic replies (optional, any time).** Firebase console > Firestore Database > Data > collection `config` >
   Add document, ID `reviewAutoReply`, field `enabled` (type boolean) = `true`; Save. The next morning's run posts the
   replies that qualify. To stop: set `enabled` to `false` or delete the document (missing = off; it is read on every
   run, no deploy). No client can read or write it (no rule matches it). Posting needs the Play "Reply to reviews"
   permission (step 3) and, for the App Store, the Customer Support key (step 4). The morning brief page's
   **Auto-reply: On/Off** switch (below) writes this same document.

### The morning brief page (https://coquina.cooking/admin/brief)
Todd signs in on coquina.cooking with his usual account, then opens **coquina.cooking/admin** (it goes to
`/admin/brief`; the email's subject ends with the link: "Coquina morning brief: N need you, M auto-replied — ..."). Top
to bottom: Needs you (escalated reviews with the reason, drafts waiting for an OK, failed posts, urgent feedback bugs,
the AI spend warning), replies posted in the last 24 hours, new reviews by stars, the feedback digest's headline, AI
spend against its ceiling, and the Auto-reply switch (asks first). Each review shows its full text, stars, store,
version, date, link, category and why it is there, with the draft in an editable box (live 350 counter) and **Post**,
**Redraft**, **Skip**.

- Server: three owner-only callables in `functions/reviewAdmin.js` (`adminMorningBrief`, `adminReviewAction`,
  `adminSetAutoReply`). The owner check is the shared one (`lib/feedbackDigest.js isAdmin`,
  `FEEDBACK_DIGEST.adminEmails`, a verified address). All reads and writes go through the Admin SDK: no rules change,
  and no client can read `storeReviews/*`, `ops/storeReviewDigest*` or `config/reviewAutoReply`.
- Post goes through the same posting code as the automatic replies and must pass the same validator, edited or not.
  It is claimed in a transaction first, so it never posts twice; who posted and when is kept on the review
  (`admin`, `repliedBy`, `repliedAt`). Skip marks it handled with no reply. Redraft asks the model again through the
  daily run's drafting, counted on the same month AI spend ceiling, at most 30 a day. A review edited since is open
  again. While the morning run is working, Post waits ("try again in a minute").
- Website: `web/public/admin/brief.html` + `web/src/admin_brief.js` (its own small bundle) + `admin_brief_view.js`.
  Anyone signed out or not the owner sees a plain "Not available" page. `noindex` (meta and `X-Robots-Tag`), not in the
  site nav, the sitemap or robots.txt.
- The email's body gains the link and a `summary` label once `node firebase/tools/ops-setup.js alerts --apply` is re-run;
  the subject (the `headline` label) changes with the deploy alone.

Costs and caps: about $0.001 a draft (the style guide rides along as examples), booked on the month's AI spend counter and the cost ledger (`aiCosts`, kind
`storereviews`), so the monthly ceiling covers it; nothing is drafted while `config/ai` is off or the ceiling is reached
(the reviews are still listed). The $100 Cloud Billing stop is unchanged.
