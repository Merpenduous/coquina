> **2026-11-30: the Flutter app is RETIRED.** Todd approved removing it; the React Native app (Merpenduous/coquina-app)
> replaced it. The app folders (lib, ios, android, test, assets, tools), pubspec, codemagic.yaml and android.yml are gone
> from `main`; the last app version is the tag `flutter-final-1.0.47`. Everything below about building or shipping the
> app is history. This repo now holds only the server, hosting and web app, which deploy as before (docs/CI.md).

# Coquina (Flutter): handover

Flutter rebuild of Coquina, so one codebase ships to Android and iPhone. It replaces the Kotlin app
(`Recipe\Claude\android\`) on the same Play listing and becomes the iPhone app. Same id `digital.bluegrass.coquina`
(debug and profile builds `.dev`), same Firebase backend `recipe-14bb2`.

Update this file at every milestone. Newest status first.

## GitHub deploys (Todd, 2026-11-28; standing rule)

Server (Firebase functions, rules, hosting) and web (Cloudflare) deploys run ONLY when Todd presses **Run workflow** on
the `deploy` workflow in GitHub Actions (main only). **Claude never triggers it**: no `gh workflow run`, no API dispatch,
no re-run of a deploy run, even with gh signed in as Merpenduous. CI and Android to Play internal (on a pubspec version
bump) run automatically on main; Codemagic builds the iPhone app for TestFlight. Details: `docs/CI.md`.

## Release practices after launch (Todd, 2026-11-27; carry into every future handover)

Coquina has real users now, so every session follows these:

1. **Bundle app changes.** Ship store releases every few days, not after each fix. Small changes wait for the next bundle.
2. **Backward-compatible server and database.** Every Firestore rules, functions or data-shape change must keep working
   for older app versions still on people's phones. Add fields, never rename or remove what an old build reads or writes.
   Deprecate first, remove only once no live build uses it.
3. **Back up and test before every deploy.** Save the live rules/functions (`*.bak-<date><letter>`, plus
   `Recipe\Outputs\firebase-backups\`), run functions unit + emulator tests, and keep the rollback steps written down.
4. **Staged rollout, beta tracks first.** Android goes internal, then open/closed testing, then production with a
   Play staged rollout (start small, watch crashes/ANRs, then widen). iPhone goes TestFlight first.
5. **Web and server fixes can ship the same day** (with Todd's typed deploy OK, per the usual rule), as long as rule 2 holds.
6. **Remote feature flags.** Finished work goes in behind a flag that can be switched on from the server (Firebase Remote
   Config or a Firestore config doc) without a new store review. Turn compile-time flags like `kFamilyEnabled` into
   remote ones going forward.

## 1.0.47 (2026-11-30): back to the chef hat on red

Todd 04:11Z "go back to the older icon with the red" and picked "Original chef hat on red": the icon from before
1.0.45. Android `res/` (main and debug) is restored byte-for-byte from c715158, so the release is the chef hat on
#EC4A3E and the .dev build the same on charcoal, with the foreground doubling as the themed icon again. The iPhone
AppIcon set never had the chef hat (it was Flutter's default logo until 1.0.45), so it is now made from that same
432 px foreground on red, cropped to the central 312 px: flat art, so the 1024 upscale stays clean. The terracotta and
marble scripts (`tools/app_icon/`) are removed; they remain in git history at be696de.

## 1.0.46 (2026-11-30): marble icon replaces the terracotta one

Todd 2026-11-30 01:22Z "use this icon for the app": a marble tile in a bronze frame with the same pot, ladle, wheat,
grapes and laurel in relief. 1.0.45 (which also carried Kroger) went out with the terracotta icon, so this is its own
beta release: Play internal + TestFlight on merge.
- Source and scripts: `tools/app_icon/marble/` (source-mockup.jpg, make.py, install.py). The bronze frame is left out
  on purpose: each platform cuts the icon to its own shape, so a drawn frame would be clipped unevenly. The flat marble
  face (about 430 px) is the icon; the marble past its edges is mirrored and softened, the 1024 is an upscale.
- Same layering as the terracotta icon: opaque foreground, background colour #E8E1D5, white monochrome (the steam is
  marble-white relief, so it is not in the themed layer), Dev on dark grey marble.

## 1.0.45 (2026-11-29): new app icon (terracotta tile, Greek pot)

Todd 21:53Z "make this the app icon. keep the red theme when you are in the app though". Only the launcher icon
changed; the in-app theme, colours and the splash screen are untouched.
- Source: Todd's 1408x768 mockup (tile about 550 px). `tools/app_icon/` holds it, `make.py` (crop inside the tile bevel, fill the
  rounded corners, grow the stone texture past the edges) and `install.py` (writes every size here); the tile is
  small, so the 1024 App Store image is an upscale. Ask Todd for a larger square original if it ever looks soft.
- Android: `ic_launcher_foreground` is now the whole opaque tile with the emblem inside the 72dp safe circle, so the
  background colour (#9C5F42) is only ever seen for a frame. NEW `ic_launcher_monochrome` (white emblem) for Android 13
  themed icons; it used to reuse the foreground. Legacy `ic_launcher` / `_round` regenerated (minSdk 26, so they only
  matter to a few launchers).
- Debug (.dev): same icon on a charcoal tile (debug/res mipmaps, foreground included), replacing the charcoal circle.
- iOS: every AppIcon.appiconset image regenerated, opaque RGB.
- The Play Console and App Store Connect listing icons are NOT changed: that is Todd's call.

## 1.0.44 (2026-11-28): open feedback round 2: 5 bars after a scan, bought = full in the pantry

Todd 22:19Z "build and ship all open feedback". Two new items, both Todd's (app 1.0.41):
- **vAIRXAvOdDjO73spu2f5 "After scanning a barcode, ask how much you have with 5 bars"**: the pantry scan screen
  shows "How much <item> is there?" with 5 tappable bars for the item just scanned (default 5 = full; n bars =
  fraction n/5; the camera keeps going). `scanIntoPantry` (returns line, id, name; `addScannedToPantry` wraps it),
  `setScannedAmount`, `_AmountBars` (keys scan-amount-1..5) in barcode_scan_screen.dart.
- **50G7uMGbGmzB2tTJq9QA "When you mark something as bought from the store, add it to the pantry as full"**:
  `lib/features/grocery/restock.dart`: a check-off fills the pantry item that is the same thing (pantryDuplicateOf,
  else PantryMatcher.bestFor) or adds it full; GroceryController remembers what each check-off did this session and
  the check-back undoes it (`undoRestock`). The only check-off path is GroceryController.setChecked.
- Tests: barcode_scan_test.dart (+2). Full suite 2461, analyzer clean. No server change.

## 1.0.43 (2026-11-28): open feedback: in-app group invites, Share recipes on the group page, advanced hidden until read

Todd 17:50Z "Build and ship all open feedback". Three new items, all from one tester (Galaxy S21, app 1.0.40):
- **rn6tEHKwllnbVmHG5yrd "Friend invite should come through the app"**: NEW callable `inviteToGroup({groupId,
  toUid})` (functions/groups.js, `decideInvite` pure + `sharesWith`): a member invites someone they already share a
  group or family with (no email lookup, no directory). Writes `groupInvites/{toUid}_{groupId}` {toUid, groupId,
  groupName, fromUid, fromName, code, createdAt}. **Rules**: invitee reads/deletes only; no client create/update.
  deleteAccount clears invites to/from the person. Backups `*.bak-2026-11-28g` (groups.js, index.js,
  firestore.rules, lib/deleteAccount.js). Tests: functions unit 124/124, groups.unit +2, emulator 215/215 (run on
  Firestore port 8086 via a temp config: a Firestore emulator started 11-27 holds 8080, not killed). Mirrored to
  ci/auto-deploy firebase/ (87479c4). App: GroupsRemote listenInvites/invite/dismissInvite; GroupsRepository
  invites(), invitable(groupId, family:), inviteFriend, acceptInvite (joinGroup with the code, then delete), 
  dismissInvite. UI: group page "Invite someone you know" (picker: members of your other groups + your current
  family, minus this group and you); Groups tab shows "X invited you to Y" cards (Join / No thanks). Until Todd
  deploys: invite answers "In-app invites aren't ready yet. Use Share invite..." and the card list stays empty.
- **syz3YiYaQNFzoDTlE0xQ "recipes did not automatically synchronize, nor was there a button for sharing"**: group
  page "Share recipes" (ShareRecipesDialog: Select all, Share N; recipes already in the group left out); the join
  message now says where the group's recipes are ("Its recipes are under Recipes > X. Share yours with Share
  recipes."). Recipes are never shared automatically (a person's whole box is theirs to pick from).
- **cr5is5EEjjb8iBdOudaW "When advanced features are turned off, don't show them"**: every entry point was already
  gated; the gap was `advancedFeaturesOn` answering ON while the setting loads (so a cold start flashed Simplify,
  Adapt, handwritten cards, the use count). Now hidden until read (`?? false`; featureOn also waits for the
  per-feature list). Cook mode's seed-then-correct for simplified steps is unchanged (it must start from what was
  asked).
- **Me | Family toggle** (Todd 17:52Z: "a toggle to go between family and me, basically moving in and out of a
  profile"): FamilySwitcher on Plan and List is now a full-width two-way pill (keys family-toggle-me /
  family-toggle-family) instead of the dropdown. The family side names the current family, or from Me the one last
  shown on this phone (`FamilyService.lastFamilyId`, else the first); with several families it has a ▾ menu. Same
  switchTo calls as 1.0.41 (no server change). Test: family_plan_test.dart "Me | family toggle".
- Already shipped, to mark: VRhr5Ju5cnmWcazMCuHy (1.0.29), cpzXBnaijocgiqzPRWTC (1.0.37), ocoxDtU095Yq52vsdGI0 and
  gwbbr4MyZfvJ1C9PIdz1 (1.0.42); qfS6pZNAfPUpZVoE0pfn has no content.

## 1.0.42 (2026-11-28): families list, barcode pantry (exact amounts, running low, store memory, folded sections)

- **Tidy run file race fixed** (was the "flaky" tidy_background_test, skipped on Codemagic Mac and GitHub Linux):
  Start over queued `runFile.clear()` and reloaded at once; `_restore`'s `read()` did not wait for the queue, so where
  the read won the thrown-away review came back (a real, rare app bug). `TidyRunFile.read()` now awaits the queue. The
  test waits on events (state, ask count, save queue, new `AiTidyController.loading`), no wall clock; a new case fails
  without the fix even on Windows. Exclusions removed from codemagic.yaml (and ci.yml on ci/auto-deploy, ac5bb91,
  GitHub CI green). First Mac check = the 1.0.42 Codemagic build.
- **Family screen lists every family** (`_families` in family_screen.dart): "Your families", Showing now on the
  current one, tap = switch, its own Leave (sends familyId; confirm text says what happens), "Just me" row. Shown only
  with 2+ families or a family while Just me shows, so the one-family screen (and its goldens) is unchanged.
  Test: family_screen_test.dart "several families".
- **Barcode pantry**: `lib/domain/pantry/pantry_package.dart`. Open Food Facts `product_quantity` +
  `product_quantity_unit` (g/kg/ml/cl/l/oz/lb/fl oz only, never a guess) -> **first in the item's note as
  "500 g pack"** (no recipe.db column: a schema bump past Room version 6 would lock older builds out with
  DatabaseTooNewException; the note syncs everywhere and older apps just show it). A rescan sets full, uses 0, and
  replaces only the size in the note. **Running low**: PantryDraw takes exactly what a recipe used from an item with a
  pack (same unit kind, scaled by servings, uncapped, any category); items without one draw exactly as before (Kotlin
  parity tests unchanged). **Package size** field in the pantry Add/Edit dialog (Todd's inventory idea, feedback
  gwbbr4MyZfvJ1C9PIdz1) writes the same note. **Store memory**: a List scan goes to the store the item was last pushed
  to (StoreBook.suggest); the scan screen has "Put scans on the master list" (`scansToMaster` in grocery-stores.json,
  per phone). `BarcodeLookup.lookup` returns `BarcodeProduct(name, package)` (was `nameOf`).
- **Pantry sections fold by default**; a heading (`pantry-section-<category>`, "SPICES · 3") opens it; an item added,
  restored by Undo or moved to another category opens its section; a search shows every match open. Tests seeding
  items first call `openPantrySections(tester)` (harness). Goldens: 09-pantry (folded), new 09b-pantry-open.
- **Scan screen Done above the system bar** (feedback ocoxDtU095Yq52vsdGI0, SafeArea).
- Feedback: VRhr5Ju5cnmWcazMCuHy (average cook time) shipped in 1.0.29 and cpzXBnaijocgiqzPRWTC (family notify) in
  1.0.37 (dry runs clean, Todd runs the real marks); qfS6pZNAfPUpZVoE0pfn ("I am", signed out) has no content.

## 1.0.40 (2026-11-28): Scan button on List and Pantry, Protein you can pick

- **Scan button** (Todd, last night + David's request; Todd couldn't find the 1.0.35 scanner, a small QR icon in the
  List top bar): a red "Scan" floating button bottom right on List and Pantry (`lib/features/grocery/scan_fab.dart`;
  the top-bar icon is gone, key `grocery-scan` kept on the new button). Pantry scans go to `/scan-pantry`
  (`BarcodeScanScreen(target: ScanTarget.pantry)`, `addScannedToPantry`): the product goes in full; the same thing
  already there (pantryDuplicateOf) is marked full again. Lists end with `Spacing.fabClearance` so the button never
  covers the last row. Test: test/features/grocery/barcode_scan_test.dart.
- **Protein you can pick**: `Recipe.protein` (optional, written only when set; older apps/web ignore it); the recipe
  screen's "Protein" row shows the guess as "Chicken (guessed)" until picked (no clear: field-level sync and a removed
  field don't mix). ProteinGuess.of = pick, else `guess`. Not done: Organize filling it (server).
- Still to do in the barcode pantry item: exact package amounts (Open Food Facts product_quantity), running-low math,
  store memory, sections collapsed by default.

## 1.0.39 (2026-11-28): Tidy everything, natural voices, Settings switches, Library filters

- **Tidy everything** (Todd's queue item 1): Tidy up > Tidy everything (`lib/features/tidy/tidy_everything.dart` +
  `_screen.dart`, route `/tidy-up/EVERYTHING`, run owned by TidyRuns, strip line above the tab bar). Pick the Simplify
  level (Off / Simplify / Go further = passes 1-3, the recipe screen's own passes), see the estimate ("at most N uses";
  unchanged answers are given back by the server), then Clean up -> Organize -> Simplify in the background, one review
  with everything ticked in three collapsible parts, Apply, Undo all. Simplify reads the cleaned-up steps; writes go
  Organize -> Clean up -> Simplify (Organize's stale check reads the title). Simplify writes only `simplifiedSteps`
  (`TidyRepository.applySimplify`, filed under the CLEAN_UP undo tool so no new wire value reaches the undo file);
  done-lists shared with the single tools (+ `tidy_done_simplify` / `_simplify_further`); single tools refuse to start
  while it sends (`blockedBy`). `TidyAi.simplify(pass:)`. Tests: test/features/tidy/tidy_everything_test.dart (7).
- **Natural voices** (queue item 2): Settings > Cooking and voice > Reading voice (5 Neural2 voices or the phone's).
  Server callable `speak` (functions/lib/speak.js + index.js): first natural read of a recipe = 1 use (kind `voice`,
  paid mark `voiceReads/{uid}_{recipeKey}`, top-level, no client access, deleted with the account); MP3 cached in
  Storage `tts/v1/{voice}/{sha256}.mp3` (storage.rules already deny tts/); caps per account 40k chars/day and 900k/month
  app-wide (cache misses only); switch `config/speak {off:true}`; emulator answers a fake MP3. App:
  `lib/services/voice/natural_voice.dart` (phone copy of every line, 12 s timeout, falls back to the phone voice on
  ANY refusal/error, says why once), `just_audio` (new dependency), `features/cooking/natural_voice_io.dart` wraps the
  phone VoiceIO in Cook mode. recipeKey = sha256 of the id (the id never leaves the phone). **Needs Todd**: enable
  texttospeech.googleapis.com on recipe-14bb2 (it is DISABLED, checked read-only 2026-11-28) and deploy functions.
  Privacy page should say voice text goes to Google TTS.
- **Settings** (queue item 3): regrouped (Account and sync, Advanced features, Cooking and voice, Recipes, Family,
  Ideas and feedback, Account and data, About); per-feature switches under the main one (`lib/domain/advanced_feature.dart`:
  Clean up, Organize, Simplify, Adapt, Snap, Natural voice; setting `advanced_off`; `featureOn(ref, f)`; the gate refuses
  a switched-off feature's kinds); **For the whole family**: Family screen switch writes `families/{fid}.advancedOff`
  (bool); every member's app then treats Advanced features as off and the gate refuses every kind. **Rules change**
  (firestore.rules, backup `.bak-2026-11-28e`): a member may update `advancedOff` alone as a bool; older apps' rename
  unchanged. Until deployed the switch shows the save error. Tests: advanced_feature_switches_test.dart (5),
  families.test.js (+1).
- **Library filters** (queue item 4, as Todd OK'd): row = Filters, Favorites, Ease, Time, Protein (dropdown chips
  showing the choice with an x; one choice each; session only, never saved, not counted on the Filters button).
  `lib/domain/search/library_filters.dart`: EaseLevel folds the stored 1..5 (4-5 Easy, 3 Medium, 1-2 Takes effort; a pick
  writes 5/3/1), TimeBucket (<30 / 30-60 / >60), ProteinGuess (keywords from title + ingredients; eggs only outside
  baking). Ease picker is three levels in Cook mode's "You made it!" and on the recipe screen ("How easy" chips).
  Cards: clock before the minutes, liked rating as stars. Not done yet: a stored, editable protein (review/edit
  screens) and Organize filling it; today it is always the guess.
- Server tests: functions unit 120/120; emulator 226/226 (speak 7, families advancedOff 1).
- **Privacy page** (Recipe\Claude\hosting\public\privacy\index.html, backup `hosting\privacy-index.html.bak-2026-11-28`,
  kept OUT of public\ because hosting publishes every non-dot file): effective date Nov 28; natural reading voice
  (step text -> Google Cloud Text-to-Speech, only when picked); Services list adds Google Cloud TTS, Firebase Cloud
  Messaging (family notify push address) and Open Food Facts (barcode only). **NOT deployed**: Todd runs, from
  Recipe\Claude\hosting: `powershell -NoProfile -File ..\firebase\tools\with-deployer.ps1 firebase deploy --only hosting --project recipe-14bb2`.

### Family switcher: Todd OK'd 12:58Z ("your recs"): (a) current family per ACCOUNT, follows only his own phones, never
other members' (b) a "Just me" choice (c) one pack covers a family. SERVER BUILT (NOT DEPLOYED); APP BUILT IN 1.0.41.

- **App (1.0.41)**: FamilyChoice; FamilyRemote.listenChoices (familyMembers/{uid}.familyIds + each family's name) and
  switchTo (switchFamily); create/join send keep:true; leave({familyId}); FamilyService.choices + switchTo; FamilySwitcher
  (family_screen.dart) on Plan (above the wishes strip) and List (top), shown once in any family: each family + "Just
  me". The route needed no change: _enterTables reuses the personal stash, so A -> B never stashes A's rows. Tests:
  family_service_test.dart (+2). Until the functions deploy, a second join/switch answers the old server's errors.
  Not done: Family screen listing every family with its own Leave (Leave = the current family).

- Server (Recipe\Claude\firebase\functions\families.js, backup `families.js.bak-2026-11-28f`; lib/deleteAccount.js):
  `familyMembers/{uid}` = `{familyId: CURRENT (absent = just me), familyIds: [all], joinedAt}`; helpers familiesOf,
  afterLeaving, pickFamily, decideSwitch; MAX_FAMILIES_PER_PERSON 5. createFamily/joinFamily take `{keep: true}`
  (without it: today's "already in a family" refusal, so older apps are unchanged). leaveFamily `{uid?, familyId?}`
  (target keeps their other families; current moves on). familyInvite/familyStatus `{familyId?}`. NEW callable
  `switchFamily({familyId | null})` (exported in index.js). deleteAccount leaves EVERY family. Tests: functions unit
  124/124 (families.test.js +4), emulator 228/228 (families.test.js +2). No rules change (membership is
  families/{fid}.memberUids).
- App TODO (next session): FamilyRemote reads `familyIds` (+ each family's name; families/{fid} read is allowed for
  members); FamilyService exposes `families` + `switchTo(fid|null)` (calls switchFamily); join/create send keep:true;
  picker "Our family ▾" on Plan and List when familyIds has 2+ OR any family + Just me; Family screen lists each
  family (Leave sends familyId). CAREFUL with FamilyRoute (lib/data/family_route.dart): it models personal <-> ONE
  family with a stash of the personal plan/list; a switch A -> B must go A -> personal (restore stash) -> B (stash
  again), never stash A's rows as "personal". Just me = route to personal while staying a member. Re-check sync
  cursors are forgotten on the route change (they are on _routeChanged). Tests for A->B, A->just me->A, removed
  from current family while another exists.

### (superseded) family switcher plan as first proposed

Today a person is in at most one family: `familyMembers/{uid}.familyId` (written only by functions/families.js) and
the app's FamilyRoute routes the plan/grocery tables to that one family. The rules already decide membership by
`families/{fid}.memberUids`, so being in several families needs no rules change.
1. Server (backward compatible): `familyMembers/{uid}` gains `familyIds: [..]` (every family) and keeps `familyId` =
   the CURRENT one, which is all older apps read. joinFamily/createFamily take `{keep: true}` from new apps: add the
   family instead of refusing "already in a family"; older apps send no `keep` and get today's behaviour. leaveFamily
   `{familyId}` leaves that one (current moves to the next, or the doc goes). New callable `switchFamily({familyId})`
   (must be in familyIds and in memberUids). familyStatus `{familyId}`. Emulator tests for old + new callers.
2. App: FamilyRemote reads familyIds; FamilyService exposes the list; a "Our family ▾" picker at the top of Plan and
   List (only when there are 2+); a switch calls switchFamily, then FamilyRoute re-routes (tables cleared and read
   fresh for the new family: the route-change path already forgets the sync cursors). The personal plan/list stash is
   untouched. Family screen lists each family with Leave.
3. Questions: (a) the current family is per ACCOUNT, so switching on one phone switches your others too (simplest and
   what older apps follow) — recommended; (b) also offer "Just me" (your own plan/list) in the picker? (c) pack
   coverage stays per family (any member's pack).

### Next (not started): barcode pantry, feedback ideas
- Barcode pantry (Todd 05:18Z/05:19Z): scanner buttons bottom-right on Pantry and List; Open Food Facts
  `product_quantity` + `product_quantity_unit` (exact package amount, never a guess) into the pantry item's amount;
  running-low math (cooking a recipe subtracts its amounts from matching pantry items; flag what is low); remember the
  store each scanned item was last moved to (switch to use the master list); pantry sections collapsed by default.
  `services/grocery/barcode_lookup.dart` + `features/grocery/barcode_scan_screen.dart` (1.0.35) are the start.
- "Build feedback ideas": feedback-mark.js dry run first (Recipe\Claude\firebase\tools).

## 1.0.38 (2026-11-28): batch Clean up, steady Settings, security review fixes

- **Batch Clean up** (Todd's queue: "batch Clean up like Organize"): `TidyAi(batchCleanUp: true)` in the app (off under
  tests) sends up to 6 recipes per aiRequest, kind `tidybatch`, payload `{"recipes":[{"id":"r0",...}]}` (ids are the
  places in the batch, no recipe id leaves the phone; `TidyAi.cleanUpBatches` also caps the payload at 18,000 chars).
  Each answer entry is checked on its own exactly like a single `tidy` (CleanUpLogic.parse + TidyFilters.dropTrivial);
  `refused: true` entries or ones failing the phone's check are skipped and the rest land. Uses counted = recipes
  changed (server `givenBack`, `AiResultOk.givenBack`). A server without the kind answers invalid-argument ->
  notOnYetMessage with nothing counted: the run falls back to one recipe at a time and remembers (`_batchUnsupported`).
  Progress line follows `TidyAi.cleanUpPerCall`. Tests: test/services/tidy/tidy_batch_test.dart.
  Server (`Recipe\Claude\firebase\functions`): kind `tidybatch` in config.js AI_KINDS + lib/aiKinds.js (the model
  returns only changed lines: `ingredientEdits` / `stepEdits` [{index, text}], 12,000 max tokens) + lib/aiGuards.js
  (`tidyBatchPayloadProblem`, `repairTidyBatch` rebuilds each recipe and runs repairTidy + tidyProblem, a failing
  recipe comes back as its original with `refused: true`; `TIDY_BATCH_MAX` 6) + lib/ledger.js (`batchSize`: 1 action
  per recipe) + index.js (family branch counts one use per recipe; `giveBack(n)` partial refunds; a batch that changed
  nothing is free, otherwise `givenBack` = unchanged + refused). Backups `*.bak-2026-11-28c`.
- **Steady Settings** (Todd 05:49Z "shaky Settings scrolling"): `lib/design/no_shrink.dart` (`NoShrink` keeps the
  tallest height a row has had while on screen) around the last-synced row, the sync badge, the needs-a-pack row and
  Photo backup in account_screen.dart. Test: test/design/no_shrink_test.dart.
- **Security + stability review** (Todd 05:51Z). Findings, worst first; all fixed unless marked:
  1. Medium: a shared import format (importFormats/*, read by every phone) could be OVERWRITTEN by any account saving
     a mapping with the same file signature, and could carry a regex that backtracks forever (every phone importing a
     matching file would hang). Fixed: saveImportFormat keeps the first sharer's format (index.js); lib/importFormats.js
     `regexOk` refuses nested repeats and backreferences (test/importFormats.test.js); the app reads learned formats in
     a killable isolate with a 20 s limit (`readLearnedBounded`, test/features/importfile/learned_bounded_test.dart).
  2. Medium: group invite codes and group ids came from Dart's plain `Random()`. Fixed: `KotlinRandom.secureRandom`
     (Random.secure) by default in InviteCodes.generate and GroupsRepository.
  3. Low/Medium: a recipe's source link (from a web page, a file or another member's shared/family recipe) was handed
     to the OS whatever its scheme (`intent:`, market:, file: ...). Fixed: `openableLink` (http/https with a host,
     mailto, tel) in PlatformActions.openUrl/openLink; the detail screen makes only web links tappable.
  4. Low (web): the same source link on coquina.classical.coffee became an `<a href>` unchecked (CSP already blocks
     javascript:) and a malformed URL threw and blanked the recipe page. Fixed: `webLink` in web/src/model.js
     (tests); **web deploy waits for Todd**.
  5. Low, noted only: family notify trusted `authType === 'app_user'`, a value the SDK's type list leaves out; now any
     non-system writer with an id counts, and membership is still checked (index.js).
  Accepted / not changed: App Check stays off for the AI/family callables (GrapheneOS); unauthenticated feedback
  create (spam) is bounded only by its shape; a new idea is visible for the seconds before onIdeaCreated hides it;
  /api/import in the Worker follows redirects (Workers have no private network to reach); importFormats fetch is
  `limit(200)`. Reviewed and fine: storage rules, users/* tree, families/groups/meal-train/cook-session rules,
  invites, feedback/ideas/reports rules, deleteAccount, RevenueCat webhook (timing-safe secret), the Worker's ID token
  check, the in-app browser's navigation policy, deep links (join opens a prefilled form, never joins by itself), no
  secrets in git, no tokens or emails in logs.
- Server tests: functions unit 114/114 (`node --test test/*.test.js` in functions/), emulator suite 218/218 (alt ports:
  `$env:FUNCTIONS_EMULATOR_HOST='127.0.0.1:5301'; firebase emulators:exec --config firebase.emu-alt.local.json
  --only firestore,functions,auth,storage --project demo-coquina "npm test"`; port 8080 is taken on this PC).
- **Deploy (Todd runs it; the classifier refuses it from a session)**, from `Recipe\Claude\firebase`:
  `powershell -NoProfile -File tools\with-deployer.ps1 firebase deploy --only functions --project recipe-14bb2`
  (aiRequest tidybatch, saveImportFormat, onFamilyGroceryAdded). Web: `cd Recipe\Claude\web; npm run deploy` with the
  wrangler OAuth login and CLOUDFLARE_API_TOKEN unset.

## 1.0.37 (2026-11-28): Print a cookbook (PDF), family shopping notify

- **Cookbook PDF** (ideas board + Todd 04:18Z): Settings > Print a cookbook (`lib/features/export/cookbook_flow.dart`):
  title, All / Favorites / one tag, photos on/off -> `lib/services/export/cookbook_pdf.dart` (package:pdf, pure Dart,
  in an isolate; inPlace under tests): title page, contents page (page numbers from a first layout pass: a pw.Builder
  at the top of each recipe records the page it lands on), then a MultiPage per recipe (photo shrunk to 1000 px JPEG,
  ingredients with sections, numbered method as Paragraphs so a long step can break, notes, source). Fonts: the app's
  Anton + Nunito Sans (rootBundle). Shared as application/pdf. Tests: test/services/export/cookbook_pdf_test.dart,
  test/features/export/cookbook_flow_test.dart.
- **Family shopping notify** (Todd 04:26Z, server deploy OK'd for this feature): server
  `firebase/functions/familyNotify.js` + `onFamilyGroceryAdded` in index.js (onDocumentCreatedWithAuthContext on
  families/{fid}/grocery/{id}; writer = event.authId; first add of a burst waits 60 s and sends one FCM multicast
  "Ann added milk, eggs and 2 more to the list" to the other members' users/{uid}/devices/* (familyNotify != false);
  burst list in families/{fid}/notify/{uid}, admin-only by the existing rules; gone tokens deleted). Unit tests
  functions/test/familyNotify.test.js (functions 108/108). Backup index.js.bak-2026-11-28b. **NOT deployed**: the
  auto-mode classifier refused `with-deployer.ps1 firebase deploy --only functions:onFamilyGroceryAdded` (05:50Z);
  Todd runs it (rollback: `firebase functions:delete onFamilyGroceryAdded`). App: firebase_messaging,
  `lib/services/notify/family_notify.dart` (FamilyNotifyDevices: only while in a routed family; writes
  users/{uid}/devices/{sha256(token)[0:24]} only when uid/token/switch changed; forget() before sign-out in
  account_screen), `firebase_family_notify.dart` (FCM + Firestore), Family screen switch "Tell me when someone adds to
  the list", foreground messages as PushToast (app.dart). Settings keys family_notify_on / family_notify_registered.
  iPhone needs Todd's APNs key (Firebase console > Cloud Messaging) + Push capability on the app id; until then no
  token (caught). Privacy page should mention device push tokens (hosting change, not done).

## 1.0.36 (2026-11-28): delta sync ("Change sync to reread changes")

Todd, 05:07Z: opening the app re-read every synced document (Firestore bills a listener that was away more than 30
minutes as a new query). Now it reads only what changed.

- **Write side** (`lib/services/sync/firestore_field_sync.dart`): every push to `users/{uid}/recipes|pantry|plan|grocery`
  and `families/{fid}/plan|grocery` also sets top-level `_m = serverTimestamp()` in the same transaction write
  (`stampsModified`). Group, meal-train and mealWishes paths are NOT stamped (their rules list allowed keys). `_m` is
  never a StampedDoc field (`fromFirestore` drops it); older apps decode it as an unknown field and drop it, and never
  write it back. **No rules, index or functions change** (single-field indexes are automatic; the users/families rules
  have no key lists). The web app stamps `_m` too since its 06201a70 (coordinator, 05:13Z).
- **Read side** (`firestore_sync_service.dart` `_attachListeners`, `lib/services/sync/sync_cursors.dart`): per collection
  path a cursor `{m, full}` in settings key `sync_cursors` (JSON). Listener plan: no cursor / last full read 24 h old /
  clock moved back -> full listener (as before); else `where('_m', '>', m - 1)` (= `>= m`, one doc re-read to cover an
  equal microsecond; a wider overlap would re-read a whole bulk upload every open). The cursor moves only after a
  server snapshot's documents were ALL applied (one failed apply freezes it for that listener), using the max `_m` of
  the snapshot's whole result set; a full listener's first applied server snapshot records `full`.
- **Forgotten** (next open reads everything): different account takes the phone (`_switchLocalDataTo`, owner change),
  family / pack route change (`_routeChanged`), wipe (`haltForWipe` + settings.clearAll). Same account signing in again
  keeps them.
- **Docs without `_m`** (iPhone 1.0.11, Android < 1.0.36, functions) never match a delta query: they arrive at the
  daily full read or Settings > Sync now (`pullAll` is still a full read). So during the switch-over an edit made on an
  old build can take up to a day to show on a 1.0.36 phone, unless Sync now is tapped.
- **Measured**: `test/services/sync/delta_sync_test.dart` (fake billed like Firestore): 200 recipes, 3 edited elsewhere,
  reopen an hour later = **203 reads before, 7 after (96.6% fewer)**. `delta_sync_emulator_test.dart` on the real
  Firestore emulator (admin token, `COQUINA_EMULATORS=1`): 100 docs full read 100, delta after 3 edits **3**; an old-app
  write (no `_m`) is not matched; a no-op push does not move `_m`.
- No remote kill switch (release practice 6): a `config/app` doc readable by signed-in users would need a rules deploy.
  Safety net instead: the daily full read and Sync now.

### 1.0.36 also: Clean up on Todd's iPhone "Stopped early" after 28 recipes, all "nothing to change" (05:16-05:18Z)

- **Logs** (aiRequest, gcloud via with-deployer): 54 calls 05:16-05:22Z, **all HTTP 200, stop_reason end_turn**, no
  limit/timeout/cap error; the last Clean up (tidy) call was 05:18:35Z and nothing came after it. So the phone could
  not reach the server (locked / in the background / lost network) and the quota read failed too -> offline stop.
- **Nothing to change**: the whole recipe is sent (input 1.1k-1.9k tokens, not truncated); the tidy prompt is
  deliberately conservative since 1.0.25-1.0.29 ("fix real problems only", no format-only edits) and the server's
  repairTidy undoes trivial edits, so clean recipes come back unchanged.
- **Charge**: the server already gives back a Clean up whose answer is unchanged (`counted: false`, index.js
  unchangedAnswer). usage/9Jc24..._2026-11 dayCount 39 vs 69 calls in today's log (31 tidy) = ~30 given back
  automatically; the app ignored `counted` and showed "Used 28". Fixed in the app: `AiResultOk.counted`
  (functions_ai_gateway reads `counted != false`), TidyAi counts only counted answers.
- **Resume**: `TidyAi.offlineWaits` (app: ~2.5 min of waits, `appOfflineWaits`): really offline (no answer AND no
  quota) waits and asks again for the same recipe; on an iPhone the wait pauses while suspended and finishes on return.
  Stop still works during a wait. Tests in test/services/tidy/tidy_core_test.dart (cleanUpRun_offline_*,
  *_isNotCountedAsUsed, theServersCountedFalse_*).
- Not done: sending Clean up in batches like Organize needs a new server kind (deploy).
- **Remembering done recipes** (Todd: "they don't remember recipes they've already done"): 1.0.34 marked a recipe
  done only when the review was reached (nothing to change) or applied, so a killed run, or a review left without
  Apply, forgot them. Now `AiTidyController.run`'s onStep marks every answered recipe done at once (changed or not;
  Apply re-marks it as it is after the change); an edit still makes it new (content fingerprint).
  `TidyDoneStore.markDone` writes are queued. Offline waits are off under tests (`FirebaseProvider.isUnderTests`).
  Test: tidy_one_tap_test "a run that stops early still remembers...".

## Status

| Date | Phase | State |
|---|---|---|
| 2026-11-26 | **1.0.13: store readiness, billing (packs only, with a made-ahead example), grocery checkboxes** | See "1.0.13" below: AI consent gate, reports/blocks/word filter/Terms, account deletion of the new data + Sign in with Apple revoke, the action ledger + RevenueCat webhook, new privacy/terms/delete-account pages, Settings > About. **Server and pages NOT deployed** (needs Todd's typed OK). Todd's setup: `Recipe\Outputs\store\billing-setup.md`. |
| 2026-11-26 | **1.0.12: the 1.0.11 freeze (ANR) fixed, Tidy up in the background, Fill my week course chips, honest AI errors** | See "1.0.12" below: the cause (the "You might also like" row, not Tidy), how a Play ANR is read, the aiRequest error details, `tools\release.ps1` (keeps Dart symbols per release). |
| 2026-11-26 | **Overnight build-out, 1.0.3 to 1.0.11 (Todd: "build everything in backlog")** | **All on the Play internal track.** See "Build-out 2026-11-26" below: what shipped in which version, the Firebase deploys, the Kroger steps for Todd. |
| 2026-11-25 | **7 (iPhone code): Sign in with Apple, App Attest, native channels, Share Extension, resume sync, codemagic.yaml** | **Written, not built (Windows); not yet reviewed.** Info.plist / entitlements / privacy manifest, Apple + Google sign-in on iOS (no new package), CoquinaNative.swift (diagnostics, screen, battery, notifications as scheduled local notifications within the 64 limit, intake), ShareExtension target in project.pbxproj + App Group inbox, sync / photo backup on resume, `ios-testflight` workflow (TestFlight only), Team M8QF559MUV. Whole project **1872 pass, 11 skipped** (emulator only), `flutter analyze` clean (69 new tests). Also: the 1.0.1+101 pubspec bump (commit 9b7b957) left `fallbackAppVersion` at '1.0.0 (100)', so `android_build_test` theFallback_isPubspecsVersion failed at HEAD: `lib\app_version.dart` now says '1.0.1 (101)', and the two goldens that print the version (24-account-photo-backup, 25-account-delete-confirm) were regenerated; their only difference is the two version digits (diff image checked). See "Phase 7 (iPhone code)" for Todd's steps and the first-build checklist |
| 2026-11-25 | **6 (build): Firebase, notifications, Share/Open with intake, package_info_plus, release signing, first Gradle builds** | **Done, not yet reviewed; nothing installed anywhere.** Real recipe-14bb2 via the google-services plugin + a copy of the Kotlin `google-services.json`; native timer alarms / notifications / reminders (Kotlin's code, class names and WorkManager names); intake with the Kotlin manifest's filters exactly; `appVersion` from package_info_plus; `android\keystore.properties`. Debug (216 s), profile (136 s) and release AAB (198 s) built through the lock on the first try; badging and upload-key signature (SHA-1 2B:DE:C3:AC..., same as the Kotlin release) checked. **1802** pass, 11 skipped (emulator only; the 2 intent twins un-skipped), analyze clean. See "Phase 6 (build)" |
| 2026-11-25 | **6 prep: battery wait, backup rules, backup-copy deletion, shared-phone sync, Welcome random, queries, emulator checks** | **Done, not yet reviewed.** Photo backup waits on a low battery (own battery channel; battery_plus does not resolve); Auto Backup rules exclude `databases/kotlin-backup`; that copy is deleted after the first successful sync; Fable-pass P2: another account's unsent writes are parked for it, never deleted or sent into the account signed in; Welcome cards use KotlinRandom.ofLong; `<queries>` for https/http + Play services; emulator checks of 5d unshare and 5e Edit details passed (claims leftover harmless, no clean-up write added). **1759** pass, 13 skipped (11 emulator + 2 Android intent checks), analyze clean; emulator run 15/15. See "Phase 6 prep" |
| 2026-11-24 | **5e: meal trains, Tidy up, Settings, Feedback, Welcome, Plus** | **Ported, not yet reviewed.** `lib\features\mealtrain\`, `tidy\`, `account\`, `feedback\`, `firstrun\`, `plus\`; every route builds its real screen (placeholders deleted); Feedback button on every top bar. Fable-pass fixes: meal-train Edit details with a slot-reconcile rule that never drops a claimed day without asking (no rules change), Welcome text on a 5.4:1 band, off days at AA contrast; must-dos 6 and 7. All in-scope Kotlin `@Test`s have running twins and every earlier skipped twin is un-skipped; 19 new goldens, 31 regenerated (Feedback button). **1732** pass, 11 skipped (9 emulator + 2 Android intent checks), analyze clean. See "Phase 5e" |
| 2026-11-24 | **5d: Pantry, grocery list + Shop the list, Groups, Cook Together** | **Ported, not yet reviewed.** `lib\features\pantry\`, `grocery\`, `groups\`, `cooktogether\`; tab + sub routes wired; `GroupsRepository.unshareRecipe`. Fable-pass fixes: share confirmed + unshare (no rules change), your vote apart from the average with 48dp stars, pantry rename / re-categorise + duplicate warning, US spelling, missing group recipe says so; must-do 6 on every snackbar. 48 in-scope Kotlin `@Test`s have running same-name twins (7 more skipped: Plus, Account, Settings, meal trains); 6 goldens compared. **1614** pass, 27 skipped, analyze clean. See "Phase 5d" |
| 2026-11-24 | **5c: import from a file, Recipe Keeper, Plan** | **Ported, not yet reviewed.** `lib\features\importfile\`, `plan\`; routes + ImportRunStrip wired; zip picker wired (file_picker). Fable-pass fix: Plan "today" rolls over at midnight; must-do 6 on the course-offer bar. 50 in-scope Kotlin `@Test`s have running same-name twins, 7 more are skipped twins (later chunks / Android intents); 9 goldens compared. **1552** pass, 21 skipped, analyze clean. See "Phase 5c" |
| 2026-11-24 | **5b: recipe page, Cook mode, add a recipe** | **Ported, not yet reviewed.** `lib\features\detail\`, `cooking\`, `add\` + `common\` platform seams; routes wired. Todd's cook-timer changes (-1 min, stops at 0:00; timers only at the bottom) and 3 Fable-pass fixes (edit can change the photo, shared text opens Write my own, no clipboard read on open). 50 in-scope Kotlin `@Test`s have same-name twins; 11 goldens compared. **1496** pass, 14 skipped, analyze clean. See "Phase 5b" |
| 2026-11-24 | **5a: design system, app shell, Library + search** | **Ported, not yet reviewed.** `lib\design\components.dart` + `sync_badge.dart`, must-dos 1/2/4/5 applied; go_router + Riverpod shell (`lib\features\shell\`, `lib\app.dart`, `main.dart` opens CloudServices); Library + search panel; placeholders behind every other route. 28 in-scope Kotlin `@Test`s have same-name twins (5 skipped until their screens exist); 5 goldens in `test\goldens\` compared with the Roborazzi shots; 3 Fable-pass fixes. **1434** pass, 14 skipped, analyze clean. See "Phase 5a" (conventions for chunks 5b+) |
| 2026-11-24 | **4 (part 2): groups, Cook Together, photos, AI, Plus, Tidy, file imports** | **Ported, not yet reviewed.** `lib\services\{groups,cooktogether,photos,ai,billing,tidy,importfile}\`, wired in `cloud_services.dart` (+ two LocalWipeHooks, Storage client in FirebaseProvider). All **171** Kotlin `@Test`s of the 15 classes have same-name twins (`tools\parity\port-harnesses\twin_check_phase4b.py`); wire fixture from the real compiled Kotlin (`WireProbe2.kt`, 5 tests / ~70 cases); 4 new emulator tests passed with part 1's 9 (13/13). **1397** project tests pass (9 emulator tests skip without `COQUINA_EMULATORS=1`), analyze clean. See "Phase 4 (part 2)" |
| 2026-11-24 | **4 (part 1): Firebase foundation** | **Ported, not yet reviewed.** `lib\services\`: FirebaseProvider (emulator app demo-coquina only; real options NOT wired), auth (FirebaseAuthService, GoogleCredentialFlow, AuthMessages, SignInDiagnostics, AppCheckDiagnostics), sync (FirestoreFieldSync, FirestoreSyncService, scheduler), FunctionsAccountDeletion + AiCallable, FirestoreFeedbackSender, CrashLog, `cloud_services.dart` (the AppContainer.create wiring + wipe hooks); `lib\data\`: SyncMappers decode half, LocalSyncStore, LocalPhotoMemory. All **116** Kotlin `@Test`s of the 14 classes have same-name twins; emulator tests passed against demo-coquina; wire-format fixture from the real compiled Kotlin (87 checks). **1221** project tests pass (5 emulator tests skip without `COQUINA_EMULATORS=1`), analyze clean. See "Phase 4 (part 1)" |
| 2026-11-24 | **3: Local data + Kotlin takeover** | **Ported, not yet reviewed.** `lib\data\`: drift over Room's own `databases\recipe.db` (opened in place with its WAL; Room's v6 createSql and Migrations.kt verbatim in `database\room_schema.dart`, run on the raw connection before drift; user_version stays 6), every DAO query (`database\recipe_database.drift`), the four repositories + MealTrainRepository, the outbox writer, settings over the SAME `settings.preferences_pb` (hand-written DataStore codec, checked both ways against the real androidx.datastore 1.3.0), entitlement cache, TidyStore, samples, LocalDataWipe, and `kotlin_takeover.dart` (first launch). All **26** Kotlin `@Test`s of MigrationTest/RepositoryTest/SettingsTest/MealTrainRepositoryTest have same-name twins; 66 data tests; **1021** project tests pass, analyze clean. See "Phase 3" below for Todd's decisions |
| 2026-11-24 | **2: Importer in pure Dart** | **Ported.** `lib\importer\` (root web importer, `recipekeeper\`, `file\`) by two agents (~1.4M tokens). All **169** Kotlin importer `@Test`s have same-name Dart twins (checked by me); 955 project tests pass, 923 domain+importer also on plain Dart; analyze clean. Parity vs the real compiled Kotlin: `importer_web_parity.json` (17 fixtures, 530 snippets, 90 pages, 25 Recipe Keeper exports; 3 whitespace-only snippets excluded, pinned in `jsoup_adapter_test.dart`) and `importer_file_parity.json` (385 cases incl. 120 seeded mangled files, all exact). Adapters: `jsoup\jsoup.dart` (jsoup 1.24.1 on package:html), `http_url.dart` (OkHttp HttpUrl), `charsets.dart` + `file\java_single_byte.dart` (JDK charsets), `file\java_io.dart` (Java streams, pure-Dart inflater). Deviations listed in the two agents' reports (summarised in Log); not yet independently reviewed |
| 2026-11-24 | **1: Domain in pure Dart** | **Done.** Review (10 units, each finding reproduced + challenged, then a critic; 33 agents, ~7.2M tokens) confirmed 46 findings, mostly rare Unicode edges. Fixed: PantryItem -0.0 encoding, quoted booleans in any case, AI-JSON 400-level nesting limit, Meijer search no-break spaces (deliberate fix of a Kotlin slip), KotlinRandom verified (340k values, 0 mismatches) and labelled, two photo-URI test gaps, freeze test can no longer skip or pass silently. The rest are written up in `lib\domain\PORTING.md` "Accepted deviations". Now **755** tests pass (723 domain, also on plain Dart), analyze clean. Earlier state: **Ported, under review.** 41 files / 12.7k lines in `lib\domain\` (rules: `lib\domain\PORTING.md`). All **321** Kotlin `@Test`s have same-name Dart twins (re-checked independently with `tools\parity\port-harnesses\twin_check.py`); **720** domain tests pass under `flutter test` and plain-VM `dart test`; whole-project analyze clean; 752 tests in all. Parity fixtures recorded from the real compiled Kotlin are in `test\domain\**\*.json`; their generators are saved in `tools\parity\`. Review workflow `coquina-phase1-review` (10 units, every finding reproduced + challenged, then a completeness critic) running |
| 2026-11-24 | Decisions | Todd: versionCode **100** agreed; **Kotlin frozen now**; the two pending cook-timer changes come into Flutter; inverse colour slots done to my recommendation (below) |
| 2026-11-24 | **0: Set up** | **Done.** Project, Android config, design tokens with parity tests (colours, type, spacing), shared build lock, lints. Debug and profile APKs built through the lock and checked. Independent review: 18 confirmed findings, the Phase 0 ones fixed, the rest listed under "Phase 5 must-dos". **Not shippable**: one placeholder screen |

Parity baseline: Kotlin **0.2.13 (versionCode 15)**, **frozen by Todd 2026-11-24** ("freeze kotlin now"). The
frozen tree is fingerprinted in `test\architecture\kotlin_freeze.manifest` (407 files; build output, `local.properties`,
`keystore.properties` and `google-services.json` left out), and `kotlin_freeze_test.dart` fails on any change under
`Claude\android\`. The only change after the 0.2.13 build is `tools\gradle-locked.ps1` (06:53), which is in the
manifest. `Recipe\CLAUDE.md` carries the freeze notice for any Kotlin session. **Parity delta** (Kotlin changes after
the freeze still to port): none.

## 1.0.13 (2026-11-26): store readiness, billing, grocery checkboxes

Todd: "Do it all" to the store-readiness audit (https://claude.ai/artifact/YWgxjZLrGsfnXuxnJwvwiE), then "Free with
feature packs. Billing from day 1" and "No free actions. Do a demo of a recipe"; the grocery change ships in the same
version (Todd chose "together", 13:36Z). **Android to Play internal only; no iPhone build. Nothing deployed to
recipe-14bb2 yet** (functions, rules and hosting all need Todd's typed OK; list in "Deploy" below).

**Released:** commit 9d1b5d0, Play INTERNAL 1.0.13 (113) (AAB `Recipe\Outputs\releases\coquina-1.0.13-113.aab`,
symbols `symbols\1.0.13\`). Tests: analyze clean, flutter test 2073 pass / 12 skipped, dart test test/domain 784,
functions unit 64, emulator 159/159. Merged release manifest adds `com.android.vending.BILLING` (RevenueCat); the rest
as before (INTERNET, ACCESS_NETWORK_STATE, POST_NOTIFICATIONS, SCHEDULE_EXACT_ALARM, RECORD_AUDIO, VIBRATE, WAKE_LOCK,
RECEIVE_BOOT_COMPLETED, FOREGROUND_SERVICE(+SHORT_SERVICE), USE_BIOMETRIC/USE_FINGERPRINT (Credential Manager),
c2dm RECEIVE + READ_GSERVICES (Play services), the app's own DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION).

**Billing (Phase 8, as built).** The app is free; advanced features run on actions sold as consumable packs
(`coquina_pack_75` $4.99, `coquina_pack_175` $9.99, `coquina_pack_400` $19.99, same ids on both stores; actions never
expire). **No free actions** (the monthly free 15 is gone); the family allowlist keeps the monthly counters (300/month,
60/day). Server: `functions/lib/ledger.js` (costs: 1 a help, scan 2, organize 3 per started 20 recipes; caps raised by
packs sold: `usage/_global_YYYY-MM.packActions/bonusMicros`), `aiRequest` debits `users/{uid}/entitlements/actions`
(client-readable, never client-writable: the existing entitlements rule) and refuses with `reason: 'balance'`; failures
and refusals are given back. `revenueCatWebhook` (onRequest, header checked against Secret Manager
`REVENUECAT_WEBHOOK_AUTH`) credits per store transaction (`purchases/{store}_{tx}`; repeat = no-op, CANCELLATION =
refund, REFUND_REVERSED = credit again, anonymous buyer = kept unassigned). getQuota adds `ledger: true, balance`
(apps up to 1.0.12 read used=0/limit=balance). App: `services/billing/packs.dart` (PackStore seam;
UnavailablePackStore until the RevenueCat keys exist), `revenuecat_pack_store.dart` (purchases_flutter 11.0.5, app user
id = Firebase uid, keys from dart-defines `REVENUECAT_ANDROID_KEY` / `REVENUECAT_IOS_KEY`), Settings > Advanced
features (`features/plus/plus_screen.dart`, route `/plus` kept) and the example (`/advanced-example`,
`assets/demo/advanced_features_demo.json`: before/after for Clean up, Simplify, Organize on the sample tomato soup).
Packs are offered only when getQuota says `ledger: true`, so nothing is sold against the old server.
**The example's answers were written by me (this session, a Claude model) following the server's prompts, not
produced by a live aiRequest** (getting a model token from the PC needed service-account impersonation, which was
refused, rightly, without Todd); `test/features/plus/demo_content_test.dart` checks every number by value and that the
result is the shipped sample. Regenerate through the live aiRequest once deployed if Todd wants.

**AI disclosure + consent (5.1.2(i)).** `services/ai/ai_gate.dart` wraps FunctionsAiGateway as `CloudServices.aiGateway`,
so every advanced feature goes through it: 0 actions (and not family) -> opens Settings > Advanced features, nothing
sent; first use -> `features/common/ai_consent_sheet.dart` (Claude from Anthropic, what is sent, not used for training,
privacy link; Allow / Not now); Not now -> `notAllowedMessage`, nothing sent (Tidy stops; Simplify falls back to the
offline rules). Answers per account in `services/agreements/agreements.dart` (agreements.json + users/{uid}
`aiConsentVersion`/`termsVersion`). "Report this answer" under Simplify, every Tidy review card and a Snap-read draft.

**UGC (Play UGC, App Store 1.2).** `services/safety/safety.dart`: reports/{id} create-only (rules + `reportOk`), Todd
reads (rules `isTodd()` and `tools/feedback-digest.js` now lists reports); blocks in users/{uid}/blocked (their ideas and
shared group recipes hidden: `GroupsRepository.setBlocked`); Settings > Blocked people (unblock). Word filter
`domain/safety/content_filter.dart` (idea title/detail via `IdeaLimits.problem`, group create/rename; kitchen words
allowed). Terms of Use once before the first idea post and the first group create/join (`ensureTermsAccepted`). Groups
have no comments or posts, so the filter covers names and ideas.

**Account deletion.** `deleteAccount.js` also deletes their ideas (with votes), their votes on others' ideas (count
adjusted), ideaPosts, feedback (by uid and verified email), reports they filed; strips their uid from reports about
them, learned formats and purchase records; the ledger, blocks and consent go with users/{uid}. iPhone: an Apple account
confirms with Apple and `revokeTokenWithAuthorizationCode` runs first (`services/auth/apple_revoke.dart`); closing the
Apple sheet stops with nothing deleted; a failed revoke does not stop the deletion. **Revocation needs Todd's Apple
setup** (below).

**Also:** iPhone-wording (`features/common/platform_words.dart`; test `ios_wording_test.dart` renders the main screens as
iOS and fails on Google Play / Play Store / Android); Settings > About (Privacy, Terms, delete-account page, Contact);
Share Extension no longer opens the app (it shows "Saved. Open Coquina to finish."); iPhone-only was already set
everywhere (now tested); exact alarms already checked `canScheduleExactAlarms`, explained and fell back to inexact (no
USE_EXACT_ALARM). Pages: `Claude/hosting/public/privacy` (rewritten), `/terms` (new), `/delete-account` (updated).
Docs for Todd: `Recipe\Outputs\store\billing-setup.md`, `store-listing.md`.

**Grocery (other session, shipped here):** All list checkbox selects -> "Add N to store"; a store's checkbox = bought;
Shop the list became a list of stores (`shop_stores_screen.dart`; shop_mode_* deleted). See `.claude\handover.md`
"Grocery checkboxes".

**Server status (update 2026-11-27 ~02:20Z).**
- **Deployed 2026-11-27 00:47Z** (Todd typed "deploy" in the thread): firestore rules, functions aiRequest + getQuota
  (ledger, packs only, + the 1.0.12 refused/down details), deleteAccount (App Check OFF: Todd's GrapheneOS delete was
  refused by App Check at 17:51Z on 11-26 and nothing was deleted), joinGroup (App Check OFF), hosting (privacy, terms,
  delete-account). Live rules before the deploy were saved to `Recipe\Outputs\firebase-backups\2026-11-27-deploy\`.
- **revenueCatWebhook DEPLOYED 2026-11-27 ~02:40Z** (Todd: "set the webhook secret and deploy the webhook"): Secret
  Manager API enabled, `REVENUECAT_WEBHOOK_AUTH` v1 (generated on the PC, never printed; DPAPI copy
  `coquina-revenuecat-webhook`; `Claude\firebase\tools\copy-revenuecat-secret.ps1` puts it on the clipboard),
  `REVENUECAT_WEBHOOK_ENABLED = true`. URL https://us-central1-recipe-14bb2.cloudfunctions.net/revenueCatWebhook;
  RevenueCat must send the bare secret as Authorization. Smoke: 401 / 401 / TEST event 200. Earlier note:
  its export was gated by `functions/config.js` `REVENUECAT_WEBHOOK_ENABLED = false`,
  because while it is exported every deploy checks its secret and the Secret Manager API is off in recipe-14bb2. After
  the secret is set (billing-setup.md step 4): flip to true, deploy `--only functions:revenueCatWebhook` (Todd's OK).
  RevenueCat Android key is in `android-dart-defines.json` (gitignored): **don't sell or test-buy packs before the
  webhook is live** (a purchase would not be credited).
- **Ready, rides along with the next functions deploy:** deleteAccount undoes up/down idea votes exactly
  (`lib/deleteAccount.js voteUndo`: value +1 -> up-1, score-1, votes-1; value -1 -> down-1, score+1, votes-1; an old
  {at}-only vote counts as +1; FieldValue.increment so missing fields are fine). deleteAccount emulator tests 16/16.
  Backup of the file before the change: `Recipe\Outputs\firebase-backups\2026-11-27-votes-pre\`.

**Deploy (needs Todd's typed OK; backups of the pre-change source in
`Recipe\Outputs\firebase-backups\2026-11-26-1.0.13-pre\`):** from `Recipe\Claude\firebase\`:
`firebase deploy --only firestore:rules,functions:aiRequest,functions:getQuota,functions:deleteAccount,functions:revenueCatWebhook --project recipe-14bb2`
(the webhook needs the secret set first: billing-setup.md step 4), and from `Recipe\Claude\hosting\`:
`firebase deploy --only hosting --project recipe-14bb2`. Order: rules + hosting any time; **aiRequest/getQuota switch
everyone to packs-only the moment they deploy** (non-family people lose their free monthly uses), so deploy them when
Todd wants that.

**Sign in with Apple revocation (Todd):** Firebase console > Authentication > Sign-in method > Apple > fill in the
Services ID, Apple Team ID (M8QF559MUV), Key ID and private key (a Sign in with Apple key from developer.apple.com >
Keys, "Sign in with Apple" enabled, primary App ID digital.bluegrass.coquina). Paste the .p8 contents only into the
Firebase console field, never into chat or a file here.

## Synced doc schema changes

Standing rule (2026-11-26): a Coquina web app reads and writes `users/{uid}/recipes`, `plan` and `grocery` in this
app's exact sync format (per-field `_ts`, `isDeleted` tombstones, full fields on create, merge transactions; photos
via `photoRef`). Never rename or reshape fields in those docs; additive optional fields only, listed here.

| Since | Collection | Field | Type / meaning |
|---|---|---|---|
| 1.0.5 | recipes | `easeRating` | int 1..5 (1 hard .. 5 easy); written only when set, absent = not asked |
| 1.0.8 | grocery | `store` | string, a name from the person's stores; absent/null = master list only. Since 1.0.14 an item in a known store shows only in that store's list (display rule) |

Unchanged Kotlin fields often asked about: recipe `courses` (course wires), plan `course` (MealSlot wire
`BREAKFAST`/`LUNCH`/`DINNER`/`SNACK`), grocery `checked` (= bought). Removing a grocery item deletes its doc (tombstone).
Phone-only, never synced: stores list, store order and learned aisle paths (`grocery-stores.json`), settings
(`fill_slots`, `fill_mixed` (1.0.20), `advanced_features_enabled`, `add_to_day_also_list`, `library_filters`, ...). 1.0.19: a diet is
only ever read from / written to the recipe's existing `tags` (no new field). 1.0.22: an adapted copy's `notes` start
with the fixed line `Auto-adapted. Not for allergies or medical diets. Check every ingredient.` (`AdaptLogic.bannerText`);
the recipe page shows that line as a banner at the top and leaves it out of Notes. No new field; a web app just shows it
as the first line of the notes.

## 1.0.12 (2026-11-26): the freeze, Tidy up in the background, course chips

**The 1.0.11 ANR (Pixel 9, during Tidy up > Clean up) was the "You might also like" row**, not Tidy itself. Symbolized
stack: `Suggestions.rank -> similarity -> ingredientWords` from `_SuggestionsRowState._work`, on the main isolate.
`similarity` re-read both recipes' ingredients with regexes for every candidate x liked pair (box size squared), and
the row redid the whole pass on every `observeAll()` emission; Tidy up (and sync) change recipes one at a time, so a run
queued dozens of full passes back to back. Fix: `SuggestFeatures` worked out once per pass (784 ms -> 51 ms for 400
recipes on this PC; guard test in `test\domain\suggest\suggestions_test.dart`), the row waits out a burst (400 ms) and
scores in another isolate (`lib\features\common\off_main.dart`; inline under `FLUTTER_TEST`). Find duplicates (every
pair) also moved off the main thread.

**Why Clean up said "check your connection" on working Wi-Fi.** aiRequest's own guard refused an answer ("tidy
changed a number in the title", the "1 Dough=" recipe) and, as before, threw `unavailable`. The app tells a refusal
from being offline by reading getQuota; that read never reached the server (the app was frozen), timed out, and the
run stopped as offline. Now aiRequest sends `details: {reason: 'refused' | 'model', counted: false}`
(`functions\lib\aiErrors.js`; emulator 149/149; **NOT deployed yet**: needs Todd's direct OK, then
`firebase deploy --only functions:aiRequest --project recipe-14bb2` from `Recipe\Claude\firebase\`; source copy in
`Recipe\Outputs\firebase-backups\2026-11-26-1.0.12\`); the code stays `unavailable` so 1.0.11 and TestFlight 116 behave as before. The app maps
them to `AiCallError.refused` / `modelDown` (`ai_callable.dart withDetails`), skips a refused recipe without a quota
read, says "it's on our side, not your connection" when the model is down, and retries a blip (network or model) after
2 s and 6 s (`FunctionsAiGateway.retryDelays`; never a refusal or a timeout). The server already gave the use back on
every failure.

**Tidy up in the background** (Todd: "Can clean up work in background?"). Clean up and Organize controllers belong to
the app (`lib\features\tidy\tidy_runs.dart`, `tidyRunsProvider`), not to their screens: leaving the screen does not
stop a run; `TidyRunStrip` above the tab bar shows "Cleaning up 3 of 12" with Cancel, then "N changes ready to
review". Every answer is saved to `<files>\tidy-run-cleanup.json` / `tidy-run-organize.json` (`tidy_run_file.dart`,
tmp + rename), so a killed app reopens on the review of what was answered ("Coquina was closed before this
finished..."); Apply or "Throw these suggestions away" deletes the file. Apply already records its undo list before
writing. The AI wait is network time; the per-answer checks are small and stay on the main isolate.

**Fill my week course chips**: Breakfast / Lunch / Dinner / Snack FilterChips with each slot's open count, multi-select,
remembered (setting `fill_slots`, default dinner), the slider counts follow. `WeekFill.fitsSlot / openDays /
draftMixSlots`; `WeekPick.slot` and `key` (the day for dinner, as Kotlin's swap/remove expect; negative otherwise).
Dinner only keeps the old wording ("Pick dinners for 6 empty nights", "Show dinners").

**Reading a Play ANR or crash from now on.** `tools\release.ps1` builds with `--split-debug-info` into
`Recipe\Outputs\releases\symbols\<ver>\` (they fit that build only, so they are made at release time). Play shows
`abs` PCs: `llvm-symbolizer --obj=<symbols>\app.android-arm64.symbols 0x<abs> ...` (NDK
`toolchains\llvm\prebuilt\windows-x86_64\bin\`), or `flutter symbolize`. **1.0.11 had none**: they were recovered by
rebuilding 220501d exactly as shipped (no split-debug-info, which changes the code) with
`--extra-gen-snapshot-options=--save-debugging-info=<file>`; the build id's first half matched (04f31a67689d8392) and
`.text` sat at the same 0x550000. That file is `symbols\1.0.11\app.android-arm64.matching.dbg`.

## Build-out 2026-11-26 (1.0.3 to 1.0.11, all on Play internal)

Todd's instruction (2026-11-26 04:47Z): build the whole backlog, push each to Android as built, then one iPhone build.
Each version: analyze clean, full `flutter test`, `dart test test/domain`, version golden, commit + push, AAB copied to
`Recipe\Outputs\releases\coquina-<ver>-<code>.aab`, `tools\publish-internal.ps1`.

| Version | What |
|---|---|
| 1.0.3 (103) | Start cooking opens the view the recipe page shows (simplified or original); clearing your own group vote (d0a16f0) |
| 1.0.4 (104) | Pantry "You can make" opens a list: ready to cook, and one or two things short (with Add to list); the Share pop-up can create a group on the spot |
| 1.0.5 (105) | "How easy was it to make" faces on the made-it page (Recipe.easeRating, JSON only when set); the meal's stars asked ~30 min later (local reminder + an in-app prompt, `features/cooking/rate_later*.dart`); one file import (Recipe Keeper rows removed, RK zips and photo restore go through the general import); Tidy up "Recent changes" can be dismissed (X, swipe, Dismiss all) |
| 1.0.6 (106) | Hands-free Cook mode: "next step", "step 3", "read step 2" (`VoiceChannel.kt`, `CoquinaVoice` in `CoquinaNative.swift`, `domain/cooking/voice_commands.dart`; RECORD_AUDIO, iOS mic + speech strings); long-press a recipe card: Add to shopping list (pantry items unticked, Undo) or Add to a day; every user-facing "AI" label now says "Advanced features" (server messages too, since the 2026-11-26 deploy). Sign-in details keeps "Last AI call" (diagnostics) |
| 1.0.7 (107) | "You might also like" on the recipe box (under the cards) and the recipe page, scored on the phone (`domain/suggest/suggestions.dart`; hold = Not interested); Fill my week slider from all new to all favorites, remembered (`fill_favorite_percent`) |
| 1.0.8 (108) | Grocery list = All (master list) + your own stores; push one / selected / all; each store's checklist learns your aisle order from check-offs (`domain/grocery/store_book.dart`, `aisle_path.dart`; stores + paths in `grocery-stores.json`, items carry `store`); new list layout (store chips, one add box reading amounts with earlier items offered, swipe right = check, swipe left = push, fold aisles, checked at the bottom). Before/after shots + notes: `Recipe\Outputs\screenshots\grocery\` |
| 1.0.9 (109) | Ideas board (Settings > Ideas, and from Feedback): post, one vote each (tap again = take back), Top / Newest, first names only; Todd (verified todd@bluegrass.digital) sets status / hides (hold an idea). Kroger store type, hidden behind `kKrogerEnabled = false` |
| 1.0.10 (110) | Snap a recipe: cookbook page read on the phone (ML Kit bundled Latin model / Apple Vision) and laid out locally when clean; handwritten card (or messy text) read by advanced features with the photos (counts as 2 uses); up to 3 photos, turn + crop; first photo kept as the recipe's photo; unclear lines marked [?] and named in the notes; always ends on the check screen |
| 1.0.11 (111) | Learned import formats: a file no reader knows offers "Learn this layout" (1 use, once); the answer is a declarative mapping (`importer/learned/learned_format.dart`) checked against the recipes it found, kept on the phone (`learned-formats.json`) and shared (`importFormats/*`, written only by `saveImportFormat`); files of that format are then read on any phone with no advanced feature ("Recognized as <format> (learned)") |

Firebase deploys to recipe-14bb2 (backups of the live rules and functions first: `Recipe\Outputs\firebase-backups\2026-11-26\`;
the live rules were diffed against the local file before each deploy and matched it):
- Firestore rules, twice: ideas board (`ideas`, `ideas/*/votes`, `ideaPosts` rate limit), then `importFormats` (read when
  signed in, no client writes, Todd deletes). Emulator: 149/149 rules + functions tests.
- Functions: `aiRequest` updated (new kinds `scan` (images, 2 uses) and `learnformat`; "advanced features" wording in
  every limit message), `saveImportFormat` created (shape-checked mapping, 10 saves per person per day).

iPhone: ONE Codemagic ios-testflight build from the final commit 220501d (build #5, green, every step including Publishing): TestFlight **1.0.11 (116)**. It was the first compile of CoquinaVoice / CoquinaOcr.

Later on 2026-11-26: `saveImportFormat` redeployed with App Check off (aiCallableOptions, like aiRequest): GrapheneOS phones never pass Play Integrity, so sharing a learned format failed there. Emulator 149/149 first.

### Kroger: LIVE for Todd only since 1.0.45 (2026-11-29)
- developer.kroger.com app "Coquina", Production, products Cart, Products, Profile, Locations. Registered redirect URIs
  (exact match): `https://coquina.classical.coffee/kroger/callback` (the one the app uses),
  `https://recipe-14bb2.web.app/kroger/callback`, `coquina://kroger/callback`.
- Keys: PC DPAPI store `kroger-client` (client id) and `kroger-client-secret`; Firebase Functions secrets
  `KROGER_CLIENT_ID` / `KROGER_CLIENT_SECRET` on recipe-14bb2 (Todd piped them in from DPAPI; Claude never sees the
  secret). Re-set: `[Net.NetworkCredential]::new('', (Get-Content -Raw "$env:USERPROFILE\.claude\secrets\kroger-client-secret.dpapi" | ConvertTo-SecureString)).Password | firebase functions:secrets:set KROGER_CLIENT_SECRET --project recipe-14bb2 --data-file -`
- Server: `firebase/functions/lib/kroger.js` = callable `krogerToken` (actions status, app, exchange, customer,
  setStore, disconnect). Refresh tokens + chosen store in `krogerTokens/{uid}` (no rules match, so no app can read it;
  deleteAccount removes it). **Who sees Kroger = `KROGER` in that file** (`everyone: true` since
  2026-11-30, Todd: "turn on for everyone"; every signed-in account). Back to Todd only: `everyone: false` + a functions deploy.
- Pages: `web/public/kroger/callback.html` (+ `.js`, no inline script for the CSP) and the same in `hosting/public/kroger/`;
  they bounce `?code&state` to `coquina://kroger/callback`. App: `lib/services/kroger/` (HttpKrogerApi,
  FunctionsKrogerServer, KrogerCallbacks fed by main.dart's link intake first), review screen
  `features/grocery/kroger_cart_screen.dart` (Connect Kroger, store by ZIP, prices, aisles, send).
- Kroger's cart API can only add, never remove or check out: the review screen is where things come out.
- React Native: not ported yet (do it after Todd has tried the Flutter one); it reads the same `status` flag.

### Not done / limits
- The ideas board's admin is Todd's verified Google email (rules `isTodd()`, app `isIdeaAdmin`).
- Stores sync through the items' `store` names; a store's order and learned path stay on the phone.
- Hands-free needs the phone's speech recognizer: GrapheneOS without Google's may say it isn't available.
- Snap / learned formats need sign-in for the advanced-feature step; clean cookbook pages need nothing.

## Read first

| File | Why |
|---|---|
| `Recipe\FLUTTER-HANDOVER.md` | The plan: rules, feature inventory, backend contract, phases, gotchas |
| `Recipe\.claude\notes\flutter-port-orientation-2026-11-24.md` | Verified deep read of the Kotlin app, backend and Life Ring, with file:line corrections to the plan. Start here for any phase (it is large: grep it) |
| `Recipe\HANDOVER.md` | The Kotlin app's handover. Its release table is the feature spec (some other rows are stale; the notes say which) |
| `lib\README.md` | What goes in each `lib\` folder |

## Rules (short form; full list in `Recipe\FLUTTER-HANDOVER.md` section 2)

- **Never edit the Kotlin app** (`Recipe\Claude\android\`). Read it, copy from it, test against it read-only.
- **Typed OK from Todd** in this thread before any Play upload, Firebase deploy or app registration, or paid signup.
  That includes `flutterfire configure` (it can register apps in recipe-14bb2). Internal track only.
- **No git commits** unless Todd asks. Never touch Life Ring's Firebase or signing.
- Secrets: name where they live, never print them. No family emails in any file.
- **One Gradle build at a time**: Android builds only through `tools\flutter-locked.ps1` (below).
- **Never run `flutter install` (any mode), or `flutter run` / `flutter drive` with `--release`, on a phone that has
  Coquina from Play.** Play App Signing holds the real signing key, so no local build of `digital.bluegrass.coquina`
  can update the Play copy, and on a failed install the Flutter tool *uninstalls* the app, deleting recipe.db,
  settings and photos. `flutter install` also uninstalls first by design, even before an APK exists. For device work
  use the `.dev` builds and `adb install -r` (it fails safely). Test release builds only through the internal track.

## Layout

```
Recipe\Claude\coquina_flutter\
  lib\        main.dart, app.dart; design\ (tokens, theme); domain\ importer\ data\ services\ features\ (empty until
              their phase; see lib\README.md)
  test\       design\ (parity tests read the Kotlin design files; inverse_slots_test), architecture\ (pure-Dart guard,
              Kotlin freeze check + manifest), domain\ (Phase 1), widget_test.dart
  assets\     fonts\ (Anton, Nunito Sans x4, from the Kotlin app), licenses\ (their OFL texts)
  android\    app id, .dev on debug + profile, signing, icons (copied from the Kotlin app)
  ios\        bundle digital.bluegrass.coquina, display name Coquina (cannot build on Windows; Phase 7, Codemagic)
  tools\      flutter-locked.ps1 (builds), test-locked.ps1 (tests and analyze), parity\ (Kotlin reference generators)
  .claude\    session handover (git-ignored by the machine-wide rule)
```

It sits under `Recipe\Claude\` (not `Recipe\coquina_flutter\` as the plan said) because the workspace structure rule
keeps a client's work in `Claude\`. Todd agreed 2026-11-24.

## Build and test

```powershell
cd D:\VS_Claude\BluegrassDigital\Recipe\Claude\coquina_flutter
powershell -File tools\test-locked.ps1 flutter analyze     # must be clean
powershell -File tools\test-locked.ps1 flutter test        # no Gradle; one test run at a time
powershell -File tools\test-locked.ps1 dart test test/domain   # plain-VM backstop: fails if dart:ui is reachable
powershell -File tools\flutter-locked.ps1 build apk --debug
```

- `tools\test-locked.ps1` takes its own mutex `Global\CoquinaFlutterTest` (not the Gradle one), so parallel agents
  never run two test suites at once on this 16 GB PC. Log: `build\test-<id>.log`; failures are printed first.
- After a Todd-approved Kotlin hotfix: port it, list it under Parity delta, then rewrite the freeze manifest with
  `$env:COQUINA_REFREEZE = '1'` set for one run of `test\architecture\kotlin_freeze_test.dart` (exact command in that
  file's header). That run fails on purpose after writing; the next run, without the variable, must pass.
- Working mode from 2026-11-24 (Todd turned ultracode off): do the work directly with the normal tests; propose a
  small multi-agent check only for risky steps (importer parity, Kotlin data migration, Play cutover), with his OK.

- `tools\flutter-locked.ps1` takes the Kotlin app's machine-wide mutex `Global\RecipeAndroidGradle`, so it waits
  while a Kotlin Gradle build runs (and the other way round). It accepts only `flutter build ...`; it refuses
  `install`, `run`, `drive` and `attach` (see Rules; `run` would also hold the lock for hours). It fails closed if the
  lock cannot be taken, stops the hidden build on Ctrl+C, and after an abandoned lock waits for any orphaned Gradle
  build of either Recipe project before building. Output goes to `build\flutter-<id>.log`. Never pipe a build into
  `Select-Object -First N`. Never start one locked script from the other.
- Device loop (when Todd says the phone is connected): build through the lock, then
  `adb install -r build\app\outputs\flutter-apk\app-debug.apk`, then `flutter attach` directly for hot reload. The
  `.dev` app replaces the Kotlin "Coquina Dev" build on that phone (same id), not the Play app.
- APKs: `build\app\outputs\flutter-apk\app-debug.apk` and `app-profile.apk`, both `digital.bluegrass.coquina.dev`,
  debug key (SHA-1 `5A:3B:FD:C0:...:EF:DA`, registered in Firebase for `.dev`).
- Release: `build appbundle` through the lock needs `android\keystore.properties` (git-ignored; created in Phase 6,
  names the key and the DPAPI secret, no password) and `android\app\google-services.json`. Without either the build
  **fails on purpose** (never the debug key, never a Play build without Firebase).
- Every Android build passes `--dart-define-from-file=android-dart-defines.json` (git-ignored; holds WEB_CLIENT_ID,
  copied from the Kotlin `local.properties`). Without it Google sign-in says "being set up".
- `flutter test` runs headless on Windows. Golden tests (Phase 5) must load the real fonts (FontLoader; otherwise
  tests draw Ahem), be generated on one OS only, and never write to `Recipe\Outputs\screenshots` (Kotlin Roborazzi).

## Decisions taken in Phase 0 (all reversible)

| Decision | Why |
|---|---|
| No product flavors; `.dev` is the debug build type's `applicationIdSuffix` (+ `versionNameSuffix -dev`) | Exactly what the Kotlin app does (the plan's "dev flavor" was wrong). No iOS schemes needed |
| `profile` build type also gets `.dev` (+ `-profile`) | Flutter creates `profile` from `debug` before our block runs, so it had the debug key but the Play id; any install attempt would make the Flutter tool uninstall the Play copy |
| minSdk 26, targetSdk 36 (explicit); compileSdk = Flutter's default 36 | min/target match Kotlin. Kotlin compiles against 37 with a newer AGP; compileSdk only decides which APIs compile |
| Release: `isMinifyEnabled = false`, `isShrinkResources = false` | Kotlin release is not minified; Flutter turns R8 on by default. Decide in Phase 6 (keep rules + phone test) |
| Release signing ported from Kotlin: `android\keystore.properties` names storeFile, keyAlias, passwordSecret; password from `COQUINA_KEYSTORE_PASSWORD` or DPAPI, read only when a release artifact is requested; hard fail, plus a task-graph safety net | Never fall back to the debug key (the Flutter template does) |
| `launchMode="singleTask"`, no `taskAffinity` override, `allowBackup="true"`, label "Coquina" for both builds, Kotlin's adaptive icons (charcoal background on debug) | Same as the Kotlin manifest. allowBackup must be decided in Phase 3: Auto Backup can restore Kotlin-era files into a fresh install |
| Window background = paper (`#FFFFFF`, `#1B1A1A` at night) | Kotlin does this to avoid a white flash in dark mode |
| Gradle: `-Xmx3g`, `org.gradle.daemon=false`, Kotlin in-process, `kotlin.incremental=false` | Low-RAM PC; nothing stays resident next to the Kotlin daemon. D: project + C: pub cache breaks Kotlin incremental |
| `version: 1.0.0+100` | **Agreed by Todd 2026-11-24.** Kotlin is frozen at 15; a Kotlin hotfix must stay below 100 (noted in `Recipe\CLAUDE.md`) |
| Kotlin app frozen 2026-11-24 (Todd) | The port has a fixed target. Enforced by `kotlin_freeze_test.dart`, not by goodwill. The pending Kotlin items (cook timer) are built in Flutter only |
| Inverse colour slots = the opposite theme's surface / onSurface / primary; surfaceDim / surfaceBright from Coquina's neutrals (Todd: "do it with your recommendation") | Kotlin never set them, so its snackbars show Compose's baseline lavender/purple actions. The new values are all existing Coquina colours, meet 4.5:1 (light actions 7.6:1, dark 4.7:1), and are pinned by `inverse_slots_test.dart`, including a real SnackBar. A deliberate visual difference from Kotlin: expect it in Phase 5 screenshot comparisons |
| Colours: Compose tokens kept as maps keyed by Compose slot name; Flutter `ColorScheme` built from them; `surfaceVariant` (dropped by Flutter) kept on the `CoquinaColors` ThemeExtension | Lets the parity test compare every value with `Color.kt` and prove every token reaches the scheme |
| Type: sizes = mockup x 1.12 rounded to 0.5 (Kotlin formula); Flutter `height` = scaled line / scaled size; letterSpacing em converted to px; Nunito letterSpacing 0 | Matches `Type.kt`; without 0, Flutter would keep Material 3's default tracking |
| No runtime packages yet (only `flutter`) | Each phase adds what it needs. Plan: Riverpod + go_router for state/nav (Life Ring uses neither, so it is not a pattern to copy there) |
| Firebase not wired yet (no google-services plugin, no `google-services.json` copy) | Phase 4. Use the existing `Claude\android\app\google-services.json` with the Gradle plugin; do not run `flutterfire configure` |

## Phase 0 result

- `flutter analyze`: no issues. `flutter test`: **22 pass**: type scale (port of TypeScaleTest); colour, type and
  spacing parity re-reading `Color.kt`, `Type.kt`, `Theme.kt` (strict parsers, helpers and `.copy()` pinned, every
  token checked against the ColorScheme; they fail, not skip, if the Kotlin tree is here but a file moved); pure-Dart
  allowlist guard with a self-test; app starts in light and dark.
- Debug APK (`assembleDebug`, 47.6 s) and profile APK (`assembleProfile`, 90 s) built through the lock. `aapt2 dump
  badging`: `digital.bluegrass.coquina.dev`, versionCode 100, versionName `1.0.0-dev` / `1.0.0-profile`, minSdk 26,
  targetSdk 36, label Coquina, adaptive icon. `apksigner`: Android Debug key, SHA-1 `5a3bfdc0...0001efda`.
- Release without `keystore.properties` fails with the intended message.

## Phase 5 must-dos (from the Phase 0 review; need real fonts and the Kotlin screenshots to settle)

1. **Text vertical metrics.** Compose draws `MaterialTheme` typography with Proportional alignment + `Trim.Both`;
   Flutter merges M3's `leadingDistribution: even` and applies the line height to the first ascent and last descent,
   so Anton headings sit a few px lower. Likely fix: `TextHeightBehavior(applyHeightToFirstAscent: false,
   applyHeightToLastDescent: false)` via `DefaultTextHeightBehavior` in `MaterialApp.builder`, but restore the default
   for text drawn inside M3 components (Compose uses Center + Trim.None there). Confirm against a Roborazzi screenshot.
2. **Default text style.** Compose's default is `bodyLarge` everywhere; every Flutter `Material` (Scaffold, Card,
   sheet) resets it to `bodyMedium`. Port each Kotlin `Text` without a style as `style: textTheme.bodyLarge`; a
   partial override is `bodyLarge.merge(...)` with the line height set explicitly.
3. ~~**Inverse colour slots.**~~ **Done 2026-11-24** (see Decisions): on-brand values in Flutter only, since Kotlin is
   frozen. Snackbars (Detail "Add again", Pantry, Plan "Undo", the Plan course-offer bar) will look deliberately
   different from the Kotlin screenshots: night bar + coral action in light, white bar + tomato action in dark.
4. **Strike-through colour.** Material 2021 typography sets `decorationColor` to onSurface, so struck-through rows
   would not use their muted text colour as in Compose. Pass a typography without decorationColor, or set it at each
   lineThrough call site.
5. Flutter widgets read `surfaceContainerHighest` (`#E4DFDA`) where Compose read `surfaceVariant` (`#EEEAE6`): check
   each component's fill against `Outputs\screenshots`.

6. **Done in 5c** (CourseOfferBar). From the Phase 1 review: the Plan "Add Lunch to this recipe's courses?" bar is a Snackbar whose actions are plain
   TextButtons, which draw in `primary` (3.7:1 on the inverse surface in light) instead of `inversePrimary`; give them
   `foregroundColor: colorScheme.inversePrimary`. Inverse slots are also read by `IconButton.outlined(isSelected:)`
   and the 2024 Slider value indicator: check those where used.
7. **Done in 5e.** The AI tidy screen must catch `Object` around ask/parse (the İ/ı RecipeNumbers throw, PORTING.md "Accepted
   deviations") and keep results already gathered.

## Phase 5: changes Todd wants that Kotlin 0.2.13 does not have

Agreed 2026-11-24 ("yes" to bringing the pending Kotlin items into Flutter). Source: `Recipe\FLUTTER-HANDOVER.md`
line 54 (cook mode). Port the cooking domain as is in Phase 1; these are cook-mode screen changes.

1. **Cook timer: a -1 min button** beside the existing +1 / +5 (never below 0:00; decide then whether it stops at 0 or
   cancels).
2. **Timer only at the bottom, above the next-step control**, not also inline at the step.

Not covered by that yes: the Fable-pass P2/P3 leftovers (3 P2, 14 P3, `Recipe\HANDOVER.md` "Fable-pass leftovers";
the table dates from 0.2.3 and is partly stale). Put them to Todd one at a time as each screen is ported.

## Phase 7 (iPhone code): everything before the first Codemagic build (2026-11-25)

Written on Windows: **nothing iOS was built, signed or run.** No Firebase change (no iOS app registered, no console /
CLI call), no Apple or Codemagic account action, no commit, Kotlin untouched (freeze test passes). No new package: Sign
in with Apple is firebase_auth's own native Apple flow (`signInWithProvider(AppleAuthProvider())`), Google on iOS is
the google_sign_in already in pubspec. No secret, key or plist is in the repo. Team ID **M8QF559MUV** (Bluegrass
Digital Strategies LLC, supplied by Todd) is `DEVELOPMENT_TEAM` for Runner and ShareExtension and `APPLE_TEAM_ID` in
codemagic.yaml (not a secret).

### Codemagic names (Todd sets these up; codemagic.yaml uses exactly these)

| What | Name |
|---|---|
| Workflow | `ios-testflight` (iOS to TestFlight); `android-tests` (analyze + tests only, no build, no Play) |
| App Store Connect API key integration (Team settings > Integrations > Developer Portal) | `coquina_asc` |
| Environment variable group | `coquina_ios` |
| Secure variable in it | `GOOGLE_SERVICE_INFO_PLIST` = base64 of `GoogleService-Info.plist` (`base64 -i GoogleService-Info.plist` on a Mac, `[Convert]::ToBase64String([IO.File]::ReadAllBytes('GoogleService-Info.plist'))` in PowerShell) |
| Signing | `ios_signing: distribution_type: app_store, bundle_identifier: digital.bluegrass.coquina` (automatic, through the integration) |
| Bundle ids | `digital.bluegrass.coquina` (Sign in with Apple, App Groups, App Attest), `digital.bluegrass.coquina.ShareExtension` (App Groups) |
| App Group | `group.digital.bluegrass.coquina` (both ids) |
| Publishing | `app_store_connect: auth: integration, submit_to_testflight: true, submit_to_app_store: false` |

Both workflows start by hand only (no triggering block). No WEB_CLIENT_ID is needed on iOS (below).

### 1. Runner configuration (`ios\Runner\`)

- `Info.plist`: display name Coquina; `CFBundleURLTypes` = `coquina` (invites `coquina://join/<code>` and the Share
  Extension's `coquina://share/<entry>`). Google's `REVERSED_CLIENT_ID` scheme is **added at build time** by
  codemagic.yaml from the decoded plist (GIDSignIn throws an Objective-C exception without it, so the build stops if
  the plist has none). `CFBundleDocumentTypes` (rank Alternate) mirror the Android VIEW filters: zip, gzip, json, csv
  by type, and `.paprikarecipes .paprikarecipe .mxp .mx2 .mz2 .mmf .fdx .fdxz` through `UTImportedTypeDeclarations`
  under Coquina's own prefix (`digital.bluegrass.coquina.<format>`; the owners publish no identifiers to rely on).
  `LSSupportsOpeningDocumentsInPlace = NO` (iOS copies an opened document into `Documents/Inbox`; no security-scoped
  URLs). `NSPhotoLibraryUsageDescription`, `NSCameraUsageDescription` (image_picker links the camera API even though
  the app only picks from the library). `ITSAppUsesNonExemptEncryption = NO` (HTTPS only), so TestFlight asks no export
  question. **No `LSApplicationQueriesSchemes`**: url_launcher's `launchUrl` of https links needs none (the app never
  calls `canLaunchUrl` with a custom scheme). No `UIBackgroundModes` (background work deferred).
- `Runner.entitlements` (all three configs, `CODE_SIGN_ENTITLEMENTS`): `com.apple.developer.applesignin = [Default]`,
  `com.apple.security.application-groups = [group.digital.bluegrass.coquina]`,
  `com.apple.developer.devicecheck.appattest-environment = production`.
- `PrivacyInfo.xcprivacy` (Runner resources): no tracking; collected, all linked to the account, all App Functionality,
  none for tracking: email address, name, user ID (Firebase uid), photos (photo backup), other user content (recipes,
  groups, meal trains, text sent for AI help), customer support (Feedback), other diagnostic data (Feedback's device /
  OS / app version). The crash log never leaves the phone (Sign-in details shows it; Copy is the person's choice), so no
  crash data. Required-reason APIs: file timestamp `C617.1` (photo / import files in the app container), system boot
  time `35F9.1` (Stopwatch elapsed time). The Firebase, Flutter and plugin SDKs ship their own manifests. The extension
  has an empty one.
- Deployment target **15.0** everywhere (Runner, extension, tests): firebase_core 5.2.0's Package.swift and podspec say
  iOS 15.0, the highest of the plugins. **No Podfile**: Flutter 3.47 builds this project with Swift Package Manager
  (`FlutterGeneratedPluginSwiftPackage` is already in the project) and every iOS plugin here ships a Package.swift
  (checked in the pub cache: all 15). If a later package has only a podspec, Flutter writes a Podfile itself; set its
  `platform :ios, '15.0'` then.

### 2. Sign in with Apple (`lib\services\auth\`, `lib\features\common\apple_sign_in_button.dart`)

- `AuthService` gained `appleSignInAvailable` (default false) and `signInWithApple` (default "being set up"), so
  Android, fakes and every existing screen are unchanged. `FirebaseAuthService` takes an `AppleSignInBackend`
  (`FirebaseAuthBackend` implements it: `signInWithProvider(AppleAuthProvider()..addScope('email')..addScope('name'))`,
  firebase_auth's native ASAuthorizationController flow with a SHA-256 nonce and the full name on first sign-in). Passed
  on iOS only (`cloud_services.dart`).
- Same pattern as Google: every attempt is recorded for Sign-in details (step `apple signInWithProvider`), a closed
  sheet says nothing, failures leave `Apple: <code>` under the button and a plain message: `canceled` -> silent,
  `operation-not-allowed` (provider not enabled in Firebase) -> "Sign in with Apple is being set up", sheet failures ->
  "Apple couldn't finish signing you in", invalid credential -> "Apple didn't accept that sign-in", network /
  collision / too many -> Google's messages. `signedInBefore` (Google's quiet request) is left alone.
- "Continue with Apple" (black, white in dark mode, Apple logo, 48dp pill) sits **above** "Continue with Google" on
  first run, Account and the signed-out Groups tab (App Review 4.8: at least as prominent). Shown only when
  `appleSignInAvailable`.
- **Family / Plus by uid**: nothing to build. The server already matches `config/familyAllowlist.uids` before emails
  (`Claude\firebase\functions\lib\plus.js`). An Apple sign-in with "Hide My Email" has a privaterelay address, so Todd
  adds those family members' **uids** (Firebase console > Authentication shows them) to `uids`.
- Google on iOS: `credential_requester_ios.dart` answers GoogleCredentialFlow through package:google_sign_in
  (quiet request = `attemptLightweightAuthentication`, the sheet = `authenticate()`; GoogleSignInException codes ->
  the androidx kinds, so the flow's messages and diagnostics are Android's). **No web client id on iOS**: GIDSignIn uses
  the iOS client `CLIENT_ID` from GoogleService-Info.plist and Firebase accepts that token
  (`googleNeedsWebClientId: false` on iOS only). Sign-in details then reads "Server client id: (not set in this build)".

### 3. App Check

`firebase_provider.dart` already activated `AppleAppAttestProvider` in release and `AppleDebugProvider` in debug; the
missing parts were native: the App Attest entitlement (above) and the label (Sign-in details now says "App Attest" on
an iPhone release build, `AppCheckInstaller.providerFor`). TestFlight builds are release builds, so they use App Attest:
**the iOS app must be registered for App Attest in Firebase App Check** or `joinGroup` / `deleteAccount` (enforced) are
refused. Profile builds count as release too.

### 4. Native channels (`ios\Runner\CoquinaNative.swift`, registered in `AppDelegate.swift`)

One in-app plugin (`registrar(forPlugin: "CoquinaNative")`, added as a scene delegate so it gets URLs through Flutter's
UIScene plumbing, and the `UNUserNotificationCenter` delegate). Same channel names and methods as Android:

| Channel | iOS |
|---|---|
| diagnostics | `phoneFacts`: bundle id, version, build, installer (TestFlight = sandbox receipt / App Store / "Xcode (debug build)"), "iOS 18.x", "Apple iPhone16,1". No signing SHA-1 or Play services: Sign-in details leaves those two lines out when the OS starts "iOS ". `lastExits`: none (iOS keeps no app-readable exit records) |
| screen | `keepOn` = `isIdleTimerDisabled` |
| battery | `isLow`: unplugged and at or under 15 %, or unplugged in Low Power Mode; unknown = not low |
| notifications | Cook timers = scheduled local notifications (`timer.<id>`, Kotlin's texts "<label> timer is done" / "Tap to go back to your recipe.") that fire with the app closed. While the app is in front, a due timer is handed to Dart first (`timerAlarm`, as TimerAlarmReceiver does; Dart then notifies or rings) and only shown if Dart does not take it. `notifyTimer` shows at once; `ring` = alert sound 1005 + vibration three times. Meal-train reminders = `reminder.<id>` at the 6 pm / 8 am instants Dart computes. **64 pending limit**: reminders may use 56 slots, timers always get one; when full, the reminder due last gives way (only to one due sooner), otherwise the new reminder is refused (`scheduleReminder` -> false). `state`: before the person is asked, canNotify false / needsPermission true (the Android 13 behaviour, so the same prompt points work); `canScheduleExact` always true (no "Alarms & reminders" on iOS); `openNotificationSettings` = the app's notification settings (iOS 16+) |
| intake | `initial` (the launch URL, once), `intent` pushes (later URLs), `paths` (App Group share inbox, `Documents/Inbox`, own dirs = `Library`, all `realpath`ed to match Dart's `/private/var/...`) |

`main.dart` now installs the notifications bridge on Android **and** iOS (same Dart classes), and on iOS the iOS intake
and a resume hook. Kotlin's WorkManager cancel and `canScheduleExact` paths are Android only.

### 5. Share Extension (`ios\ShareExtension\`) and the iOS intake (`lib\features\common\ios_intake.dart`)

- Target `ShareExtension` (`digital.bluegrass.coquina.ShareExtension`, app-extension, iOS 15, same version / build as
  the app through the Flutter xcconfigs, `APPLICATION_EXTENSION_API_ONLY = YES`: Xcode refused to archive with NO on the first Codemagic build, 2026-11-25,
  so the app is opened by calling `openURL:options:completionHandler:` by selector on the responder chain).
  `Info.plist` activation rule: a web link, plain text, or a file of the same types (+ xml and html, as Android's SEND
  filter). `ShareViewController.swift`: copies the first file (250 MB cap) / the link / the text into
  `<App Group>/ShareInbox/<millis>-<uuid>/` (`share.json` + the file; written as `.tmp-*` then renamed), then tries
  to open `coquina://share/<entry>` through the responder chain and closes. If iOS refuses to open the app, nothing is
  lost: the app reads the inbox at start, on **every resume** and when that link arrives.
- Dart: `IosShareInbox` turns each entry into the SEND intent Android would have sent (link/text as EXTRA_TEXT, first
  file as EXTRA_STREAM) and feeds the same `AppIntake` (so a link beside a file is a link, as on Android), oldest first,
  then deletes it. `IosIntakePlatform` copies files in Dart (`FileIntake.copy`, the Import screen's own copy, same cap)
  and deletes the original when it was a copy made for us (share inbox or `Documents/Inbox`). URLs (invites, opened
  documents) arrive as VIEW intents, so `offerJoinLink` sees what it sees on Android. The own-file check refuses
  anything under `Library` (databases, settings, photos).
- `project.pbxproj` (27 new objects, ids `C0C0A7000000000000000001`..`27`, checked unique; parsed and every reference
  resolved by a script): Runner gained `CoquinaNative.swift`, `PrivacyInfo.xcprivacy`, `Runner.entitlements`,
  `GoogleService-Info.plist` (Resources; the file is git-ignored and written by Codemagic, so a local build without it
  **fails on purpose**), an **Embed Foundation Extensions** phase placed **before Thin Binary** (after it, Xcode 15+
  reports a build cycle for Flutter apps with an extension) and a dependency on the extension; the ShareExtension
  target has its own group, Sources / Frameworks / Resources phases and three configurations.

### 6. Sync and photo backup on open / resume (background deferred by Todd)

At start both run as on Android. On iOS `main.dart` adds an `AppLifecycleListener(onResume:)` that calls
`CloudServices.onAppResumed()`: a sync drain waiting out its backoff runs now (`InProcessSyncScheduler.resume()`, which
keeps the failure count) and a due photo backup is asked for again (`PhotoBackup.kickOnResume()`, KEEP). Nothing is
registered with BGTaskScheduler.

### 7. codemagic.yaml (repo root)

`ios-testflight`: decode `GOOGLE_SERVICE_INFO_PLIST` into `ios/Runner/GoogleService-Info.plist` (fails if missing or
for another bundle id), add its `REVERSED_CLIENT_ID` URL scheme, `flutter pub get`, `flutter analyze`, `flutter test`
**minus the 12 golden-comparing files** (goldens are generated on Windows only; fonts rasterise differently on macOS;
the Kotlin parity / freeze tests skip by themselves without the Kotlin tree, emulator tests without
`COQUINA_EMULATORS`), `xcode-project use-profiles`, `flutter build ipa --release --build-number=N`, a check of the IPA
(bundle ids, build number, plist + privacy manifest + extension present, entitlements printed), TestFlight upload.
**Build number N = pubspec's versionCode (now 101) + Codemagic's `BUILD_NUMBER`**, so every upload is higher than the
last whether or not pubspec moved; the version name is pubspec's (1.0.1). `android-tests` (Linux): analyze + the same
tests, no build, no Play. Flutter pinned to 3.47.7 (this PC's).

**`tools\codemagic.ps1`** (2026-11-25) drives it over the Codemagic API (app id `6b06e819f858137d0b73625c`; token in
DPAPI `codemagic-api-token`): no switch lists the last builds; `-Show latest|<id>` prints every step's status and the
failing step's log tail; `-Start -Confirm ios-testflight [-Branch main]` starts a build of what GitHub has on that branch.
**Todd: ask him first which iPhone build to start, every time** (each costs ~45-60 of 500 free Mac minutes/month).
Order of work: fix, test on Windows, commit + push, ask, start, then `-Show <id>` when it is done (no polling loops).
List and Show were verified 2026-11-25; Start has not been run yet.

### 8. Ignore rules

`.gitignore` already had `GoogleService-Info.plist` (non-anchored, so `ios/Runner/` is covered); added `*.p8 *.p12
*.mobileprovision *.provisionprofile *.cer *.certSigningRequest`. Checked with `git -c core.excludesFile= check-ignore`
both ways (the plist and key files ignored; the entitlements, privacy manifests, Swift files, extension Info.plist and
codemagic.yaml tracked).

### Tests (all run on Windows)

New: `test\architecture\ios_project_test.dart` (Info.plist, document types against the Android manifest's patterns,
activation rule, entitlements, privacy manifest, pbxproj targets / phases / ids / team / deployment target, every
Android channel and notification method has a Swift half, codemagic names, ignore rules), `test\services\auth\
apple_sign_in_test.dart`, `credential_requester_ios_test.dart`, `test\features\common\ios_intake_test.dart`,
`apple_sign_in_button_test.dart`, `test\services\sync\sync_scheduler_resume_test.dart`. Whole project **1872 pass, 11 skipped** (emulator only), `flutter analyze` clean (69 new tests). Also: the 1.0.1+101 pubspec bump (commit 9b7b957) left `fallbackAppVersion` at '1.0.0 (100)', so `android_build_test` theFallback_isPubspecsVersion failed at HEAD: `lib\app_version.dart` now says '1.0.1 (101)', and the two goldens that print the version (24-account-photo-backup, 25-account-delete-confirm) were regenerated; their only difference is the two version digits (diff image checked).

### What Todd must do (in this order)

1. **Apple portal**: App IDs `digital.bluegrass.coquina` (Sign in with Apple, App Groups, App Attest) and
   `digital.bluegrass.coquina.ShareExtension` (App Groups), both assigned `group.digital.bluegrass.coquina`. App Store
   Connect: create the app record for `digital.bluegrass.coquina` (TestFlight needs it; no submission).
2. **App Store Connect API key** (Users and Access > Integrations, App Manager role) -> Codemagic integration
   `coquina_asc`. The .p8 stays in Codemagic, never in the repo or on this PC.
3. **Firebase (typed OK, recipe-14bb2)**: register the iOS app `digital.bluegrass.coquina` (Team ID M8QF559MUV; App
   Store id once it exists), download `GoogleService-Info.plist` (check it has `REVERSED_CLIENT_ID`; if not, the iOS
   OAuth client is missing). Authentication > Sign-in method > **Apple**: enable (for native iOS sign-in only the
   bundle id is needed; the Services ID / key fields are for web and Android flows). App Check > the iOS app > **App
   Attest**: register. Add the family's Apple uids to `config/familyAllowlist.uids` after they first sign in.
4. **Codemagic**: connect the private repo, group `coquina_ios` with Secure `GOOGLE_SERVICE_INFO_PLIST` (base64), then
   start `ios-testflight` by hand. Delete the local plist copy after encoding it if it was put anywhere in the repo.

### First Codemagic build: what to check

1. **Packages resolve with Swift Package Manager** (log of `flutter build ipa`: no CocoaPods step). If a plugin falls
   back to CocoaPods, Flutter writes `ios/Podfile`: set `platform :ios, '15.0'` and commit it.
2. **Signing**: in "Set up code signing settings", a profile is assigned to **both** Runner and ShareExtension. If
   only Runner gets one, add a step before it:
   `app-store-connect fetch-signing-files "digital.bluegrass.coquina.ShareExtension" --type IOS_APP_STORE --create`
   (or ask Codemagic support how `bundle_identifier` covers extensions on this account). A profile missing an
   entitlement fails with "Provisioning profile ... doesn't include the ... entitlement": the App ID lacks that
   capability (most likely App Attest or App Groups).
3. **Compile**: `CoquinaNative.swift`, `ShareViewController.swift` and `AppDelegate.swift` have never been compiled.
   Likely trouble spots: the `FlutterSceneLifeCycleDelegate` method signatures (copied from app_links 7.2.2, which
   compiles), `registrar(forPlugin:)` optionality, `appStoreReceiptURL` deprecation (a warning only).
4. **Project**: Xcode opens the project (pbxproj syntax), no "Cycle inside Runner" (embed phase is before Thin
   Binary), the extension appears under `Runner.app/PlugIns/` (the IPA check step prints it).
5. **Tests on macOS**: the non-golden tests have only run on Windows. A failure there that is a path or line-ending
   assumption is a test to fix, not an iOS problem; the sqlite3 build hook downloads its macOS prebuilt for the host
   tests (the same sha-pinned download Todd approved for device builds).
6. **TestFlight upload** accepted (build number unique, export compliance answered by the plist, privacy manifest
   accepted; ITMS warnings about usage strings would name a missing key).
7. **On the iPhone (TestFlight)**: Sign in with Apple (name filled on first sign-in), Google sign-in (the reversed
   client id scheme), App Check (Sign-in details shows "App Attest" and a token expiry; `joinGroup` works), a cook
   timer with the app closed and one in front, the notification prompt on the first timer, a meal-train reminder,
   Share from Safari (a recipe page opens the importer), Share a `.paprikarecipes` from Files, "Open in Coquina" from
   Files, a `coquina://join/<code>` link from the invite page **with the app closed** (cold start relies on Flutter
   replaying `scene:willConnectToSession:` to late-registered plugins, as app_links relies on), keep-screen-on in cook
   mode, Feedback's device line, sync after coming back from the background.

### Known risks and limits

- pbxproj edited by hand (checked by a parser script and `ios_project_test`, but Xcode has never opened it).
- Automatic signing of the extension (item 2 above).
- Opening the app from the Share Extension uses the responder chain to `UIApplication`; iOS may refuse or App Review
  may object. The share is never lost (read at the next open/resume); the fallback is to drop `openApp` and show
  "Saved, open Coquina" in the sheet.
- Imported type ids are Coquina's own: if another app (Paprika) is installed and claims `.paprikarecipes` with its own
  identifier, iOS may not offer Coquina in "Open in" for that file (Share still works through the file-type rule).
- More than 56 future meal-train reminders: the latest ones are not scheduled (refused or displaced); they come back
  only when that slot is scheduled again.
- iPad: the project keeps Flutter's `TARGETED_DEVICE_FAMILY = "1,2"`. App Store submission (not TestFlight) would then
  need iPad screenshots; set `1` for iPhone only if Todd prefers (not decided).
- The share extension takes one file, like Android's SEND; extra files in one share are ignored.

### Files

New: `codemagic.yaml`, `ios\Runner\CoquinaNative.swift`, `Runner.entitlements`, `PrivacyInfo.xcprivacy`,
`ios\ShareExtension\ShareViewController.swift`, `Info.plist`, `ShareExtension.entitlements`, `PrivacyInfo.xcprivacy`,
`lib\features\common\apple_sign_in_button.dart`, `ios_intake.dart`, `lib\services\auth\credential_requester_ios.dart`,
the six tests above. Changed: `ios\Runner.xcodeproj\project.pbxproj`, `ios\Runner\AppDelegate.swift`, `Info.plist`,
`.gitignore`, `lib\main.dart`, `lib\domain\cloud_contracts.dart`, `domain\fakes\cloud_fakes.dart`,
`features\account\account_screen.dart`, `firstrun\welcome_screen.dart`, `groups\groups_screen.dart`,
`services\cloud_services.dart`, `services\auth\{auth_messages,credential_types,firebase_auth_backend,
firebase_auth_service,sign_in_diagnostics,credential_manager_android}.dart`, `services\firebase\firebase_provider.dart`,
`services\photos\photo_backup.dart`, `photo_backup_scheduler.dart`, `services\sync\sync_scheduler.dart`, comments in
`features\common\{intake,notifications,platform_actions}.dart`.

## Phase 6 (build): everything before the phone (2026-11-25)

Nothing was installed, uploaded, deployed or registered; no Firebase console / CLI call; Kotlin untouched (freeze test
passes). No commits. Secrets: none printed or written to a tracked file (the three build logs were checked: the web
client id is in none of them).

### 1. Real Firebase (recipe-14bb2)

- `android\app\google-services.json`: a byte-for-byte **copy** of `Claude\android\app\google-services.json` (it holds
  `digital.bluegrass.coquina` and `digital.bluegrass.coquina.dev`, so no registration was needed). Ignored by
  `.gitignore` and `android\.gitignore` (no repo here: confirmed with `git check-ignore` in a scratch repo carrying both
  files; `intake.dart`, `IntakeChannel.kt` and the icons stay tracked).
- Gradle: `com.google.gms.google-services` 4.6.0 (the Kotlin version) in `settings.gradle.kts`; `app\build.gradle.kts`
  applies it only when the json is there (as Kotlin), and a **release** without it fails.
- `firebase_provider.dart`: the TODO is gone; phone builds call `Firebase.initializeApp()` with no options (the plugin's
  resources), so nothing project-specific is compiled into Dart. Emulators still only with `USE_EMULATORS=true` in
  debug. Checked in the built APKs (values compared, not printed): debug's `google_app_id` is the `.dev` app's, release's
  the Play app's, project recipe-14bb2, `default_web_client_id` present.
- `android-dart-defines.json` (git-ignored, new `.gitignore` rule): `WEB_CLIENT_ID` from the Kotlin `local.properties`;
  checked equal to the one type-3 (web) OAuth client in `google-services.json`.

### 2. Notifications (cook timers + meal-train reminders): Kotlin's own code, not a plugin

- Why native and not flutter_local_notifications: the Kotlin code ports one to one, with the same channel ids, texts,
  icons, alarm intents (`recipe-timer://<id>`, request code `id.hashCode()`), receiver class
  `digital.bluegrass.coquina.ui.cooking.TimerAlarmReceiver` and worker class `...ui.mealtrain.MealTrainReminderWorker`
  with the same input keys and unique work names, so **alarms and reminders the Kotlin app queued before the Play
  update still land**. No timezone package (WorkManager takes a delay; Dart already computes 6 pm / 8 am), no
  desugaring, no new package.
- Native: `NotificationsChannel.kt` (`digital.bluegrass.coquina/notifications`), `ui\cooking\TimerAlarmReceiver.kt`
  (TimerAlarms + receiver + TimerRinger), `ui\mealtrain\MealTrainReminders.kt` (WorkManager; a plain `Worker` instead
  of Kotlin's CoroutineWorker, same work). `app\build.gradle.kts` adds `androidx.work:work-runtime:2.11.2` (the
  workmanager plugin's version) and `androidx.core:core:1.17.0`. Icons `ic_stat_timer` / `ic_stat_meal` and the four
  strings copied from Kotlin.
- Alarm path: while the engine runs the receiver hands the alarm to Dart (`timerAlarm`), so TimerManager.onAlarm still
  ignores a stale "+5 min" alarm, then notifies or rings; with no engine (app closed) it notifies (or rings without
  notification permission), which is Kotlin's "unknown id" path.
- Dart: `lib\features\common\notifications.dart` (NotificationsBridge, ChannelTimerAlarms, ChannelTimerRinger,
  ChannelMealTrainReminders, NotificationPermission). `canNotify` / `canScheduleExact` are cached (refreshed at start,
  on resume, after the prompt, at each schedule; true until the phone answers). `TimerAlarmEvents` in `timers.dart`
  replaces the InProcess-only hook. main.dart installs all of it on Android only; tests keep the in-process defaults.
- The POST_NOTIFICATIONS prompt: on the first timer in cook mode and the first claim on a meal-train page (Kotlin's two
  launchers; native side asks only on Android 13+ while not granted). The "Timers can't ring" card and the two
  settings links (Kotlin's intents and fallbacks) now work. 5b deviations 1/4 and 5e deviation 2 are closed.
- Manifest: POST_NOTIFICATIONS, SCHEDULE_EXACT_ALARM, VIBRATE (exactly Kotlin's; **no USE_EXACT_ALARM**, Kotlin never
  had it and Play restricts it), the receiver (not exported).

### 3. Share / Open with / invite link

- Manifest: Kotlin's four MainActivity filters copied **exactly** (SEND text/plain; SEND files; VIEW content/file by MIME;
  VIEW by export file name) plus `coquina://join`. **No https `/join` filter**: Kotlin has none (its comment says an App
  Link waits for Hosting + assetlinks.json).
- Native `IntakeChannel.kt` only reads facts (action, type, EXTRA_TEXT, EXTRA_STREAM, data, own storage roots) and does
  Kotlin's FileIntake copy into `cache\file-import\` (250 MB cap, off the main thread). Decisions are Dart:
  `lib\features\common\intake.dart` (IntakePolicy = FileIntake.fileUriOf + isAllowed + sharedLink; AppIntake wires
  PendingShare.zip / receiveText and `groups.offerJoinLink`). The launch intent is read once and not when reopened from
  Recents (Kotlin's rule); `onNewIntent` goes through the channel.
- Persistable grants: **not needed**. Kotlin took one only for the Recipe Keeper picker's uri; here file_picker copies
  the document out at once and only that path is kept. Shared files are copied immediately, as Kotlin did.
- Deviations: (a) a file too big / unreadable reaches the screen as the content:// uri, which says "could not read"
  rather than "too big"; (b) a share pending under first run is not kept across process death (Kotlin saved it in
  instance state; Flutter's activity has configChanges, so rotation is fine).
- Un-skipped twins (`import_file_screen_test.dart`): fileIntentsAreRecognised_linksStayLinks_ownFilesAreRefused (on
  IntakePolicy, real temp files for the own-storage check) and manifestOffersFilesButNeverWebAddressesOrEveryTextFile
  (Flutter manifest resolved by `test\features\support\android_intents.dart`, a port of IntentFilter.match and
  PatternMatcher's simple glob). Every Kotlin assertion kept, two extras added.

### 4. package_info_plus 10.2.2

`lib\app_version.dart`: `appVersion` is now a getter set once by `loadAppVersion()` in main ("1.0.0-dev (100)" on
debug, as Kotlin's VERSION_NAME + code); `fallbackAppVersion` ('1.0.0 (100)') under tests. `testDeviceInfo` in the
harness became `final` (no assertion changed).

### 5. Release signing

`android\keystore.properties` (git-ignored): storeFile `C:/Users/todd/keys/coquina-upload.jks`, keyAlias
`coquina-upload`, passwordSecret `coquina-upload-keystore` (the DPAPI name; no password). R8 / resource shrinking stay
**off** (Kotlin release is not minified).

### 6. Builds (all through `tools\flutter-locked.ps1 ... --dart-define-from-file=android-dart-defines.json`)

| Build | Time | Output | Checks |
|---|---|---|---|
| `build apk --debug` | 216 s (Gradle 208 s, first build: deps downloaded) | `build\app\outputs\flutter-apk\app-debug.apk` | `digital.bluegrass.coquina.dev`, versionCode 100, `1.0.0-dev`, min 26 / target 36, label Coquina; debug key SHA-1 5a3bfdc0...0001efda |
| `build apk --profile` | 136 s | `...\flutter-apk\app-profile.apk` (111 MB) | `.dev`, 100, `1.0.0-profile`; debug key |
| `build appbundle --release` | 198 s | `build\app\outputs\bundle\release\app-release.aab` (83 MB) | `digital.bluegrass.coquina`, 100, `1.0.0`, min 26 / target 36 (bundle manifest); signer CN=Bluegrass Digital, SHA-1 **2B:DE:C3:AC:86:EE:F0:4C:80:F5:9E:4E:AD:15:C5:C5:7A:D9:EB:D9**, SHA-256 2B:7E:C3:06...79:9D: **identical to the Kotlin release AAB and to the recorded upload key** |

- All native code written without a build (DiagnosticsChannel, ScreenChannel, BatteryChannel, MainActivity, the new
  channels, manifest, backup XML) compiled first time: no errors, no Kotlin warnings.
- The sqlite3 prebuilt download (Todd-approved) happened in the first build; the `default: sqlite3` branch built.
- Merged permissions vs the Kotlin debug APK: Flutter adds FOREGROUND_SERVICE_SHORT_SERVICE (workmanager plugin);
  Kotlin had `com.android.vending.BILLING` (Play Billing is Phase 8). Everything else the same.
- Warnings only: workmanager_android applies KGP (a future Flutter will refuse it: watch for a plugin update); SDK XML
  v4 notice.

### 7. Tests

Whole project **1802 pass, 11 skipped** (the emulator tests only), `flutter analyze` clean. New:
`test\features\common\notifications_test.dart` (16), `test\features\common\intake_test.dart` (12),
`test\architecture\android_build_test.dart` (13: filters / permissions / receiver / worker equal Kotlin's, plugin
version, google-services ids, ignore rules, no R8, app version).

### Files

New: `lib\features\common\notifications.dart`, `intake.dart`; `android\...\NotificationsChannel.kt`, `IntakeChannel.kt`,
`ui\cooking\TimerAlarmReceiver.kt`, `ui\mealtrain\MealTrainReminders.kt`, `res\drawable\ic_stat_timer.xml`,
`ic_stat_meal.xml`; local only (git-ignored): `android\app\google-services.json`, `android\keystore.properties`,
`android-dart-defines.json`; tests above + `test\features\support\android_intents.dart`. Changed: `pubspec.yaml`
(+package_info_plus), `.gitignore`, `lib\main.dart`, `app.dart`, `app_version.dart`,
`services\firebase\firebase_provider.dart`, `features\cooking\timers.dart`, `cooking_screen.dart`,
`features\mealtrain\meal_train_detail_screen.dart`, `meal_train_reminders.dart`, `features\shell\providers.dart`,
`features\importfile\file_intake.dart`; `android\settings.gradle.kts`, `app\build.gradle.kts`, `AndroidManifest.xml`,
`MainActivity.kt`, `res\values\strings.xml`; `test\features\importfile\import_file_screen_test.dart`,
`test\features\support\harness.dart`.

### Needs Todd (phone or typed OK)

1. **Device loop** (phone connected, `.dev` only): `adb install -r build\app\outputs\flutter-apk\app-debug.apk` (never
   `flutter install`), then check: Google sign-in on `.dev` (debug SHA-1 is registered); App Check debug token (the
   Debug provider prints one in logcat; register it in the console, or sync is refused); cook timer with the app closed
   (notification, exact alarm, "Alarms & reminders" link, prompt); a meal-train reminder (WorkManager, 6 pm / 8 am);
   Share a link from Chrome, Share / Open with an export file, a `coquina://join/<code>` link; Feedback device info, Sign-in
   details, battery and screen channels; file_picker / image_picker / share_plus / url_launcher paths (work list 7).
2. **Play internal track** (typed OK): upload `app-release.aab` (versionCode 100 over Kotlin's 15), then on a phone with
   Kotlin data: the takeover, backup rules, backup-copy deletion, and Kotlin-era timers / reminders still firing.
3. Optional: R8 stays off unless you want it (needs keep rules + a phone test).

## Phase 6 prep: the small items before the first device build (2026-11-25)

Nothing here needed a phone, Gradle or a deploy. Kotlin and `Claude\firebase` untouched. No new packages.

### 1. Photo backup waits while the battery is low (Todd)

- `lib\services\photos\photo_backup_scheduler.dart`: `PhotoBattery` seam (`isLow()`), `ChannelPhotoBattery` adapter on
  `digital.bluegrass.coquina/battery`, `InProcessPhotoBackupScheduler(battery:, recheck:)`. A job whose network is right
  but whose battery is low waits; it looks again on every network change and every `recheck` (1 min; the battery has no
  change event here). Battery is asked only once the network is right. An unreadable battery, or no native half
  (iPhone), counts as not low: backup is never held forever by a phone that cannot say.
- Native: `android\app\src\main\kotlin\...\BatteryChannel.kt` (registered in `MainActivity.kt`): low = not plugged in
  and at or under 15 % (WorkManager's BatteryNotLowTracker threshold; never while charging, like ACTION_BATTERY_LOW),
  read from the sticky ACTION_BATTERY_CHANGED broadcast (no receiver kept, no permission). **Written without a Gradle
  build: check it compiles at the first device build.**
- Why not `battery_plus`: `flutter pub add battery_plus` fails to resolve. Every battery_plus version needs upower ->
  dbus ^0.7, and connectivity_plus 7.3.2 needs nm -> dbus ^0.8. No override was forced.
- Tests `test\services\photos\photo_backup_scheduler_test.dart`: constraintsStillAskForABatteryThatIsNotLow,
  lowBattery_waits_thenRunsOnceItRecovers, batteryIsOnlyAskedOnceTheNetworkIsRight,
  cancelWhileWaitingForTheBattery_neverRuns, aBatteryThatCannotBeRead_neverHoldsTheBackup,
  ChannelPhotoBattery readsTheAppsBatteryChannel, ChannelPhotoBattery noNativeHalf_countsAsNotLow. Also
  `test\architecture\android_manifest_test.dart` theBatteryChannelIsRegistered_underTheNameDartAsks.

### 2. Android Auto Backup stays on, without the Kotlin backup copy (Todd)

- What Kotlin had: `allowBackup="true"` with no rules = Android's default: every file in the app's data dir (files,
  databases, shared_prefs, app_flutter, ...) except `cache\`, `code_cache\` and `no_backup\`, which Android never
  backs up. A rule file holding only `<exclude>` keeps that default.
- `android\app\src\main\res\xml\backup_rules.xml` (`android:fullBackupContent`, Android 11 and below) and
  `data_extraction_rules.xml` (`android:dataExtractionRules`, 12+, both `<cloud-backup>` and `<device-transfer>`): only
  excludes, domain `database`: `kotlin-backup`, `kotlin-backup.tmp` (KotlinTakeover's staging), `kotlin-backup.deleting`
  (item 3's clean-up). The manifest's `<application>` gained only those two attributes.
- Tests (`test\architecture\android_manifest_test.dart`, Auto Backup group): staysOn_withRulesForEveryAndroidVersion,
  android11AndBelow_excludesOnlyTheKotlinBackupCopy, android12AndUp_excludesOnlyTheKotlinBackupCopy_inBackupAndTransfer
  (the excluded names are read from AppPaths, so a renamed folder fails the test), theKotlinAppHadAllowBackupWithNoRules
  (reads the frozen Kotlin manifest).

### 3. The one-time `databases\kotlin-backup\` copy goes after the first successful sync (Todd)

- `lib\data\kotlin_backup_cleanup.dart` (`KotlinBackupCleanup.afterSuccessfulSync`): renames `kotlin-backup` to
  `kotlin-backup.deleting` (one atomic step), then deletes it; any later call finishes a leftover `.deleting`; the
  takeover's `kotlin-backup.tmp` goes too, but only once the takeover marker exists. Idempotent (does nothing once
  nothing is left); a failure is swallowed and retried after the next success. `AppPaths.kotlinBackupDeletingDir`;
  LocalDataWipe also removes the `.deleting` folder.
- Hook: `FirestoreSyncService.setSyncSucceededHook`, wired in `CloudServices.open`. It runs only while an account is
  signed in, only after something reached the server (a push that left nothing to send, a `serverOnly` pull, or a
  listener snapshot that is not from the cache) and only when nothing is queued for that account. A plain pull (may
  answer from the cache) or a drain with nothing to push never counts. Signed-out phones keep the copy.
- Tests: `test\data\kotlin_backup_cleanup_test.dart` deletesTheBackup_once_andThenDoesNothing,
  aCrashAfterTheRename_isFinishedByTheNextCall, aLeftoverDeletingFolderAndABackup_bothGo,
  theTakeoversStagingCopy_goesOnlyOnceTheTakeoverFinished, wired to sync aSignedOutPhoneKeepsTheBackup, wired to sync
  neverBeforeASyncSucceeds_thenGoneAfterTheFirstSuccessfulSync; `test\services\sync\shared_phone_sync_test.dart`
  syncSucceededHook_runsOnlyAfterAServerSuccessWithNothingLeftForTheAccount,
  syncSucceededHook_aFailingHookDoesNotFailTheSync.

### 4. Fable-pass fix (Kotlin P2): switching accounts on a shared phone no longer drops A's unsent changes

**What Kotlin did.** At A's sign-out the outbox kept only A's `users/A/...` rows. When B signed in, `switchLocalDataTo`
marked A's never-sent rows `<table>!` (kept on the phone, not offered to B) and then **deleted every queued
`users/A/...` write** (`deleteUserPathsExcept(B)`), and B's drain deleted any it still met. A's synced rows leave the
phone (correct), but A's unsent edits to them, and the queued creation of A's never-sent rows, were gone. An edit B
made to one of A's never-sent rows was queued for, and uploaded into, **B's** account. The only guard was the
"they're lost" warning before sign-out.

**The rule (Flutter).**
1. **A's queued writes are parked for A, never deleted.** Nothing deletes another account's `users/{A}/...` outbox rows:
   not A's sign-out, not B's sign-in, not B's drain (it skips them; `countFor(B)` never counted them, so B's status
   and "Sync now" are unchanged). They are addressed to `users/A/...`, so they can only ever be pushed into A's account,
   and only while A is signed in. Group writes were already parked this way by `writerUid` (unchanged).
2. **A's never-sent rows stay on the phone, as in Kotlin** (the photo-backup twin
   `aRowAnnNeverGotToSend_isNotBobs_andComesBackToAnn` pins it), still marked `<table>!` and never offered to B.
3. **A change made while B is signed in to one of A's never-sent rows is queued for A** (`SyncOutboxWriter`: an edit or
   delete of a doc that `sync_owned` marks `<table>!` for another uid goes to that uid's path, `writerUid` = that uid).
   It waits with A's other writes and is never uploaded into B.
4. **When A signs in again** her parked writes are in the outbox for her: the drain pushes them (per-field
   last-write-wins as always, so a newer edit made on another phone still wins field by field), and her next pull
   brings her synced rows back with the edits merged in (pending outbox fields win where newer).
5. **Before sign-out** the existing question still counts the account's waiting changes; its text now says they wait
   on this phone for this account and are never sent to the other person's account (was "they're lost").
- Firestore wire format, documents and rules: unchanged (the same outbox rows, pushed by the same code, only later).
- Left, on purpose: parked writes of an account that never signs in on this phone again stay in the outbox until Delete
  data (small; a drain skips them cheaply). While B is signed in, A's synced rows are not on the phone (as Kotlin); B
  still sees A's never-sent rows (as Kotlin), but nothing B does to them reaches B's cloud.
- Code: `lib\services\sync\firestore_sync_service.dart` (`onUserChanged`, `_switchLocalDataTo`, `drainOnce`; header),
  `lib\data\sync_outbox_writer.dart` (`_neverSentOwner`), `lib\features\account\account_screen.dart` (question text).
- Tests (`test\services\sync\shared_phone_sync_test.dart`):
  sharedPhone_AtoBtoA_keepsAsUnsentChangesForA_andNeverUploadsThemIntoB (A syncs a recipe, then offline edits it,
  makes one and deletes one; signs out; B signs in, drains, edits A's never-sent recipe; B signs out; A signs in: all of
  A's changes, and B's edit of A's recipe, land in A's account, nothing in B's, and the pull brings A's edit back),
  aDirectSwitchWithoutSignOut_parksTheWritesToo, aThirdAccountNeitherSendsNorDropsTheOthersParkedWrites,
  aDeleteWhileBobIsSignedIn_ofARowAnnNeverSent_isQueuedForAnn; `test\features\account\account_screen_test.dart`
  "the Sign out question names the changes still waiting" now also pins the new text. Every Kotlin twin still passes
  unchanged (`differentAccountClearsThePreviousAccountsSyncedRows_andUploadsOnlyNeverSyncedOnes`,
  `groupWritesWaitForTheirWriter_acrossSignOutAndAnotherAccount`, the photo-backup and tidy account-switch twins).

### 5. Welcome photo cards pick what Kotlin picked

- `pickWelcomeCards` takes a `KotlinRandom` and uses `kotlinShuffled`; WelcomeScreen builds it with
  `KotlinRandom.ofLong(seed)` (Kotlin `Random(seed: Long)`), and the restorable seed is a full Long
  (`KotlinRandom.defaultRandom.nextLong()`, Kotlin `Random.nextLong()`). 5e deviation 6 (Dart Random) is closed.
- Test `test\features\firstrun\welcome_photos_test.dart` aSeedPicksTheCardsKotlinPicked: no Kotlin draw of
  pickWelcomeCards itself was recorded (the harness's random_kotlin.json was not kept), but Kotlin `Random(42L)` is the
  same generator as `Random(42)` (`XorWowRandom(42, 0)`), whose `shuffled` of 0..9 was recorded from kotlin-stdlib
  ([5, 0, 4, 9, 2, 8, 1, 7, 6, 3]; seed 1 [1, 4, 0, ...]): seed 42 picks x5, x0, x4 and seed 1 x1, x4, x0, as Kotlin. A
  Long seed's high half is pinned to matter. The seven Kotlin twins now use `KotlinRandom.ofLong`.

### 6. `<queries>` (Android 11+)

- Added to `android\app\src\main\AndroidManifest.xml`: VIEW + BROWSABLE for `https` and `http` (url_launcher's README:
  canLaunchUrl / supportsLaunchMode need them; the store links, source links and browser hand-off), and the package
  `com.google.android.gms` (DiagnosticsChannel reads the Play services version, as Kotlin did). PROCESS_TEXT kept.
- Not needed, checked in the plugins' own files in the pub cache: share_plus (ACTION_SEND through the chooser),
  image_picker 1.2.4 / image_picker_android (the system photo picker), file_picker 13.4.1 (its own manifest already
  merges GET_CONTENT / OPEN_DOCUMENT / OPEN_DOCUMENT_TREE / CREATE_DOCUMENT queries). Kotlin's Meijer package and Custom
  Tabs entries are left out: nothing in the Flutter app checks for them (5d deviation 2).
- Tests: android_manifest_test httpsAndHttpLinksCanBeHandedOff, playServicesVersionStaysReadable_andTheEnginesProcessTextIsKept.

### 7. Emulator checks (real firestore.rules, demo-coquina, 2026-11-25)

`test\services\emulator\phase6_prep_emulator_test.dart`; the writes are made by the real repositories / outbox and
pushed by the real FirestoreSyncService over RestFirestoreRemote; a second and third group member are added with the
emulator's admin bypass (`Bearer owner`), since only the joinGroup function adds members.
- (a) groupRecipeUnshare_allowedForTheSharerAndTheOwner_refusedForAnotherMember: **passed**. The `isDeleted` marker
  from another member: PERMISSION_DENIED (the copy stays shared); from the sharer: written; from the group owner:
  written, `ownerUid` unchanged. 5d fix 1 needs no rules change, confirmed.
- (b) + (c) mealTrainEditDetails_organiserWritesGoThroughInOrder_othersAreRefused_andAStaleClaimGrantsNothing:
  **passed**. The edit queues, in order: removed day 1 (open), removed day 2 (claimed, after the confirm), the train,
  its private doc, new day 8. Pushed by another member and by the volunteer: every one PERMISSION_DENIED, nothing
  landed. Pushed by the organiser's drain: all five accepted in that order; the train has the new range, both removed
  days are `isDeleted` (day 2 with `volunteerUid` null), day 8 exists. 5e fix 1 needs no rules change, confirmed.
- (c) The volunteer's `claims/{uid}` still points at the removed day 2. **Harmless, confirmed**: the volunteer's read of
  the private address, 200 while the claim was live, is now 403 (hasLiveClaim checks the slot), and re-pointing the
  claim at that day is refused. **No clean-up write added**: the only clean-up the rules allow is a document delete
  (by the organiser, 200 on the emulator; refused for another member, 403), and the outbox only merges fields, so the
  app has no offline-safe way to send a delete. Adding one is a new write path; left for Todd (Needs Todd 1).
- Same run: part 1 and part 2's 13 emulator tests passed again (15/15 in all). The emulators were stopped afterwards
  and ports 4000, 4400, 4500, 8080, 9099, 9150, 9199 were checked closed.

### Results

Whole project: **1759 pass, 13 skipped** (11 emulator, 2 Android intent checks), `flutter analyze` clean. Files
changed: `lib\services\photos\photo_backup_scheduler.dart`, `lib\services\cloud_services.dart`,
`lib\services\sync\firestore_sync_service.dart`, `lib\data\sync_outbox_writer.dart`, `lib\data\app_paths.dart`,
`lib\data\local_data_wipe.dart`, `lib\features\account\account_screen.dart`, `lib\features\firstrun\welcome_photos.dart`,
`lib\features\firstrun\welcome_screen.dart`, `android\app\src\main\AndroidManifest.xml`, `android\...\MainActivity.kt`;
new `lib\data\kotlin_backup_cleanup.dart`, `android\...\BatteryChannel.kt`, `android\app\src\main\res\xml\backup_rules.xml`,
`data_extraction_rules.xml`; tests: new `photo_backup_scheduler_test.dart`, `shared_phone_sync_test.dart`,
`kotlin_backup_cleanup_test.dart`, `android_manifest_test.dart`, `phase6_prep_emulator_test.dart`; changed
`welcome_photos_test.dart`, `account_screen_test.dart`.

### Needs Todd

1. Meal-train `claims/{uid}` left pointing at a removed day: harmless (above). Clean it up only if you want: it needs a
   delete path beside the merge-only outbox (online-only, or a new outbox "delete" kind). Recommendation: leave it.
2. Battery: the 15 % threshold is WorkManager's; JobScheduler uses the phone's own low-battery level (often 15-20 %).

### Device phase (Phase 6) work list, gathered from Phases 3-5 and this step

1. **Real Firebase wiring**: the google-services Gradle plugin with the existing `Claude\android\app\google-services.json`
   (no `flutterfire configure`); the TODO in `firebase_provider.dart`; `WEB_CLIENT_ID` as a `--dart-define`. Until
   then the app runs signed out on fakes (Phase 4 part 1).
2. **Native code written without a build**, check it compiles: `DiagnosticsChannel.kt` (+ MainActivity registration,
   Phase 4), `ScreenChannel.kt` (5b), `BatteryChannel.kt` (this step). The manifest edits (backup rules, queries) are
   also unbuilt: run the first debug build and `aapt2 dump xmltree` / lint.
3. **SQLite on Android/iOS**: the sqlite3 package's prebuilt (Todd's decision): the first device build downloads it
   (sha256-pinned); check the `hooks: user_defines` default branch builds.
4. **Notifications**: cook timers (`TimerAlarms` backend: exact alarms + notifications while closed, POST_NOTIFICATIONS
   and SCHEDULE_EXACT_ALARM permissions, the two settings links, the "Timers can't ring" card, 5b deviations 1 and 4)
   and meal-train reminders (`InProcessMealTrainReminders` records only; 5e deviation 2). Same plugin / channel work.
5. **Share / Open-with intake**: Android SEND (text, files) and VIEW (export files), the `coquina://join/<code>` invite
   link, and the iOS equivalents, calling `PendingShare.receiveText` / `.zip` (5a, 5b fix 2, 5c deviation 3); the two
   skipped ImportFileScreenTest intent / manifest checks; persistable read grants (`ZipIntake.keepReadAccess`, 5c / 5e
   deviation 4).
6. **Release signing**: `android\keystore.properties` (not created; the release build refuses without it), and the R8 /
   shrink decision (Phase 0: off, as Kotlin).
7. **Device checks of plugin paths written without a run**: file_picker's content:// copy (5c), image_picker,
   share_plus, url_launcher's Meijer app hand-off (5d deviation 2), Credential Manager through google_sign_in_android's
   host API (Phase 4 part 1 deviation 3), Feedback device info and Sign-in details through the diagnostics channel
   (5e deviations 1 and 5), the battery channel (this step).
8. **package_info_plus** for `appVersion` (kept by hand in `lib\app_version.dart`, 5a deviation 7).
9. **iPhone halves** (Phase 7): sign-in, keep-screen-on, diagnostics, battery (counts as "not low" until then).
10. **Deferred by Todd** (not release 1): background sync / photo backup while the app is closed (needs a safe second
    engine for recipe.db), HEIC decode for photo backup.
11. **Play cutover** (typed OK): the internal-track upload of versionCode 100 over Kotlin's 15, the `.dev` device loop
    first, and a check on a phone with Kotlin data that the takeover, the backup rules and the backup-copy deletion
    behave (Auto Backup restore of a Kotlin-era backup onto a fresh install included).

## Phase 5e: meal trains, Tidy up, Settings (account), Feedback, Welcome, Plus (2026-11-24)

What landed (Kotlin `ui\mealtrain\`, `ui\tidy\`, `ui\account\`, `ui\feedback\`, `ui\firstrun\`, `ui\plus\`). **Every route in
`app_router.dart` now builds its real screen**: `placeholders.dart` and `common\stub_scaffold.dart` are deleted (`popBack`
moved into `app_router.dart`); no placeholder screen is left anywhere.
- `lib\features\feedback\feedback_button.dart`: FeedbackButton (labelled pill, accessible name "Send feedback", its own
  semantics node with a tap action, 48dp touch target like Compose's Surface(onClick)), the sheet (FeedbackSheetContent),
  `FeedbackButtonFill`. `topBarTrailingProvider` now builds it by default, so every Chrome'd top bar has it.
- `lib\features\account\`: `account_screen.dart` (AccountScreen, titled "Settings"), `account_parts.dart` (sign-in
  benefits, initial badge, sync / Plus labels, English `relativeTimeSpan`), `delete_account.dart` (AccountDeleter,
  AccountDeletionRunner per CloudServices via Expando, DeleteSettingsSection, still-working line), `photo_backup_section.dart`
  (section + `PhotoBackupNotice`, now shown on the Recipes tab from `tab_scaffold.dart`), `sign_in_details.dart`
  (version line, long-press sheet: sign-in report + App Check + last crash, Copy).
- `lib\features\firstrun\`: `welcome_screen.dart` (four steps; step, seed and arrived-signed-out are restorable;
  per-step feedback name), `welcome_photos.dart`.
- `lib\features\plus\`: `plus_controller.dart`, `plus_screen.dart` (FakeBillingGateway until Phase 8).
- `lib\features\mealtrain\`: `meal_train_common.dart`, list / create / detail / summary screens, `claim_sheet.dart`,
  `meal_train_edit_sheet.dart` (fix 1), `meal_train_reminders.dart` (see deviation 2).
- `lib\features\tidy\`: `tidy_parts.dart`, `tidy_up_screen.dart` (+ `TidyTool`), `ai_tidy_controller.dart` +
  `ai_tidy_screen.dart` (Organize, Clean up), `local_tidy_controller.dart` + `local_tidy_screen.dart` (Duplicates, Tidy
  pantry).
- Shared changes: `lib\app_version.dart` (appVersion moved out of main.dart, + `settingsVersionLabel`, `webClientId`);
  providers `feedbackSenderProvider`, `deviceInfoProvider`, `accountDeletionProvider`, `diagnosticsFilesProvider`
  (main.dart passes AppPaths' sign-in and crash files), `mealTrainRemindersProvider`; `PlatformActions.copyText`;
  `StarterScreen(onBack:)` (first-run back on step 1; the standalone starter no longer opens "Discard your picks?" on a
  plain Back when nothing changed); `MealTrainRepository.updateDetails` + `EditTrainResult`; `TidyAi._run` wrapped in one
  `on Object` (must-do 7). Harness: `testCloud(sync:, entitlements:, billing:)`, `pumpScreen(overrides:,
  restorationScopeId:)`, `testDeviceInfo` override, `FakePlatformActions.copied`; helpers `support\feedback.dart`,
  `support\meal_trains.dart`, `support\contrast.dart`.
- No new packages.

### Fable-pass fixes (Todd: "fix all leftovers"; marked "Fable-pass fix"; deliberate differences from Kotlin)

1. **MealTrainDetailScreen (P2), Edit details.** The organiser has "Edit details" (sheet: recipient, household,
   allergies, address, window, notes, takeout, start and end day (up to 8 weeks), the meal days on the calendar).
   Slot rule (`MealTrainRepository.updateDetails`): a claimed day still wanted stays exactly as it was; unclaimed days no
   longer wanted are removed (tombstoned); new days get open slots. A claimed day that would go is **never removed
   silently**: nothing is written and the form asks ("Someone signed up for that day" / "N days have sign-ups", naming
   day, first name and dish): **Keep them** puts those days back in the dates (the range grows to hold them), **Remove
   it/them** frees and removes them and cancels their reminders. Organiser only (NotAllowed otherwise). Writes use the
   existing outbox shapes in this order: removed slots (update of an existing day: organiser may), the train (new
   range), new days (created inside the new range, as `epochDayInTrain` asks). **No rules change needed**, checked by
   reading `firestore.rules`, not on the emulator. One edge for the next emulator run: a removed claimed day leaves the
   volunteer's `claims/{uid}` doc pointing at it; harmless (hasLiveClaim checks the slot, whose volunteerUid is now null)
   but not deleted, because the outbox only merges.
2. **WelcomeScreen (P3), white on tomato 3.67:1.** Brand colour unchanged. "COQUINA" is large text (Anton 72), where AA
   asks 3:1, so it stays. The italic "Latin for kitchen" and the Feedback label are normal-size text, so each sits on a
   band of black 20% over tomato (the Library avatar's fix): white on it is 5.4:1. Pinned by a contrast test.
3. **MealTrainCommon (P3), off days at 60% alpha.** Off days are full-strength onSurfaceVariant on a grey fill
   (surfaceContainerHigh, no outline): AA contrast in light and dark, and unlike open (tomato outline) and passed (grey
   outline, "Passed") days. Pinned by a test in both themes.
- Must-do 7: TidyAi's whole run is inside one `on Object` (quota read, payloads, progress) that hands back the results
  already gathered with the generic message; the screen also catches `on Object` around ask and around each row's
  compare. Tested: a throw on the second recipe keeps the first's answer for review.
- Must-do 6: the only snackbar 5e builds (Plus messages) is `coquinaSnackBar`.

### Tests

Kotlin `@Test`s, each with a running same-name Dart twin: AccountScreenTest 6/6, AppCheckDetailsTest 3/3,
DeleteAccountTest 4/4, FeedbackSheetTest 7/7, FeedbackEverywhereTest 19/19 (16 new incl. tabTopBars_fitAt360dp),
FirstRunTest 9/9, WelcomePhotosTest 7/7, MealTrainScreensTest 2/2, PhotoBackupSettingsTest 10/10 (8 here + the two
recipeImage_* in `test\design\recipe_image_test.dart`), PlusQuotaOfferTest 3/3, TidyUpScreensTest 12/12,
Release026Test 3/3 (2 new), UiFixesTest 16/16 (12 new + sharedUrl_ un-skipped). Un-skipped earlier twins: M2NavTest
firstRun... / firstRunDone..., M2ScreenshotsTest settings / plus / meal train, ShopModeTest plus_* x3,
RecipeKeeperWiringTest x3, ImportFileScreenTest settingsOffersItToo, PlanCoursesTest feedbackButton_...,
PantryResponsiveTest lastCrashIsInSignInDetails. No assertion was weakened; no fix changed a Kotlin assertion.
Test-only mappings: LocalFeedbackSender / LocalAccountDeletion = provider overrides; Robolectric's Build = `testDeviceInfo`
("Android 15 (API 35)"); the activity back press = `binding.handlePopRoute()`; StateRestorationTester =
`restartAndRestore()` (WelcomeScreen is restorable); `mainClock.advanceTimeBy` = `tester.pump(duration)`; the JVM
throwables in AppCheck / crash / sign-in tests = `ThrowableInfo`; the picker activity result = `FakePlatformActions.file`;
Kotlin's unmerged-tree "Lost Photo, no photo" = the Semantics widget's label. Placeholder-based extras from 5a/5c were
rewritten to walk the real Welcome. Extras (17): feedback semantics, sign-out question, Fable-pass fix 1 x5 (repository
rule x4 incl. outbox order, form), fix 2 x2, fix 3 x2, must-do 7 x2, start decision. **Whole project: 1732 pass, 11
skipped** (9 emulator + ImportFileScreenTest's two Android intent / manifest checks), analyze clean.

### Goldens vs the Kotlin screenshots (20-firstrun-welcome, 21-firstrun-signin, 22-firstrun-samples, 23-account-signed-out, 24-account-photo-backup, 24-account-signed-in, 25-account-delete-confirm, 25-firstrun-signin-problem, 26-account-last-sign-in-problem, 26-settings, 27-plus, 28-meal-train-detail, 60-library-tidy-up, 61-tidy-up, 62-organize-pick, 63-organize-review, 64-cleanup-review, 65-duplicates, 66-tidy-pantry)

Same layout to within a pixel or two (Feedback chip, cards, calendar, review rows, Settings rows). **All 31 earlier
goldens were regenerated** (01-library-light/dark, 02, 03, 04-light/dark, 04b, 05, 06, 06b-e, 07, 08, 09, 10, 11, 12,
24a, 29, 40, 41, 80-87): the only change is the Feedback button in their top bars (and on the recipe page's paper chip,
now 48dp tall as in Kotlin), which removes "No Feedback button yet" from the 5a-5d difference lists. Left:
1. 20 / 21 / 25-firstrun: the darker band behind "Latin for kitchen" and the Feedback label (fix 2).
2. 28 / meal-train cells: off days would be grey-filled (fix 3; 28 has none).
3. 22 / 62: pills and the Segmented control sit in 48dp touch areas (5a fix): rows below move 4-12dp.
4. 63: Flutter's Switch sits ~4dp further from the right edge than Compose's.
5. 24-account-photo-backup: Kotlin took it at w360dp-h800dp-xhdpi; the golden is the usual 1080 x 2340.
6. Text a hair wider (5a item 3): a few lines wrap one word earlier.

### Deviations

1. Feedback device info comes from the diagnostics channel's phone facts (`deviceInfoProvider`); untested on a device.
2. Meal-train reminders: `InProcessMealTrainReminders` records schedule / cancel (same titles, text and work names as
   Kotlin) but posts nothing: Kotlin used WorkManager + a notification. No POST_NOTIFICATIONS prompt after a claim.
   Needs the same device-phase notification work as the cook timers.
3. Settings' "Last synced 5 minutes ago" is an English stand-in for DateUtils.getRelativeTimeSpanString.
4. The Recipe Keeper pickers (Settings, Tidy up "Restore missing photos") go through `zipPickerProvider`; Kotlin's
   persistable read grant (`ZipIntake.keepReadAccess`) is not ported (5c deviation 3).
5. Sign-in details reads phone facts through the diagnostics channel (no native half on iPhone yet); the sheet's text is
   a SelectableText (Compose SelectionContainer).
6. ~~Welcome photo cards are picked with Dart's Random.~~ Phase 6 prep: KotlinRandom.ofLong, the same cards as Kotlin. A Windows drive path counts as a local photo too (test host).
7. AccountDeletionRunner keeps one runner per CloudServices (Expando) instead of a WeakHashMap; it runs on the event
   loop, not a dedicated scope.
8. Account's import / tidy / meal-train sheets are modal bottom sheets; the edit form is a sheet, not a new route (no new
   FeedbackScreens name).

Needs Todd: nothing new. (The emulator check of fix 1's write order and the `claims/{uid}` leftover belongs with the
next emulator run, as 5d's unshare does.)

## Phase 5d: Pantry, grocery list + Shop the list, Groups, Cook Together (2026-11-24)

What landed (Kotlin `ui\pantry\`, `ui\grocery\`, `ui\groups\`, `ui\cooktogether\`; routes in `app_router.dart` replace the
Pantry / List / Groups tab placeholders and `/starter`, `/shop-mode`, `/group/:g`, `/group/:g/recipe/:r`,
`/cook-together/:g/:s/host|cook`; `TabPlaceholder` deleted):
- `lib\features\pantry\`: `pantry_controller.dart` (PantryViewModel: list and "You can make" apart, `CanMakeRun` = the
  mapLatest cancel, `canMakeCancellable`, read failure + Try again, `pantryDuplicateOf`), `pantry_screen.dart` (gauges,
  tap / hold menu, search above the list, welcome card, probably low, Undo on remove, `PantryItemDialog` for add and
  edit), `starter_controller.dart` + `starter_screen.dart` (three steps, More options per rack section, Discard dialog,
  PopScope = Kotlin BackHandler).
- `lib\features\grocery\`: `grocery_controller.dart` (GroceryViewModel + `KrogerSearch`), `grocery_screen.dart` (store
  card, add row, aisles, checked, skipped / At home, text the list, store buttons), `shop_mode_controller.dart` +
  `shop_mode_screen.dart`.
- `lib\features\groups\`: `group_parts.dart` (GroupRow, GroupTile, memberLine, TextFieldForm, shareInvite,
  ShareToGroupButton), `group_vote_row.dart` (reworked, see fixes), `groups_screen.dart`, `group_detail_screen.dart`,
  `group_recipe_screen.dart`.
- `lib\features\cooktogether\`: `cook_together_parts.dart` (CookTogetherText, `NowTicker` = rememberNow, `StreamValue` =
  collectAsStateWithLifecycle, CookingNowBadge, CookTogetherGroupSection, RecipePickerDialog, `showKeepRecipeDialog`),
  `cook_together_host_screen.dart` (+ CookProgressRow), `cook_together_cook_screen.dart` (CookingScreen with 5b's
  `CookTogetherHooks`).
- Shared: `features\common\google_sign_in_button.dart` (Kotlin GoogleSignInButton; the account chunk reuses it),
  `features\common\menus.dart` (`showMenuUnder` = a DropdownMenu under its row), `PlatformActions.openLink` (answers
  false when nothing can open the link; Kotlin KrogerSearch.open / MeijerLauncher.open), `SyncedTextField(suffixIcon:,
  autofocus:)`, `shareToGroupProvider` now builds ShareToGroupButton (the detail page no longer pads it: the button
  pads itself, so a signed-out page is unchanged), `GroupsRepository.unshareRecipe`, harness `testCloud(groupsRemote:,
  cookTogetherRemote:)`, `FakePlatformActions.canOpen`.
- No new packages.

### Fable-pass fixes (Todd: "fix all leftovers"; marked "Fable-pass fix"; deliberate differences from Kotlin)

1. **GroupParts, share:** every share is confirmed in a dialog naming the group ("Share with Family?", or "Share with
   which group?"), with Share / Take out per group. **Unshare** = `GroupsRepository.unshareRecipe`: an `isDeleted`
   tombstone on `groups/{g}/recipes/{id}` through the sync outbox (offline-safe, hidden at once; a stale server copy
   stays hidden until the server drops it; sharing again brings it back). Allowed for the member who shared it and the
   group's owner, which is what the current `firestore.rules` already allow (sharer: any update of their copy; owner:
   only `isDeleted` + `_ts`). **No rules change needed.** Checked by reading the rules and the per-field push, not on
   the emulator: worth adding to the next emulator run.
2. **GroupParts, ratings:** the stars are only ever your vote (outlined until you vote); the group average is its own
   line with a grey star ("Group 4.5 · 3 votes · you 5", labelled "Group average 4.5"); each star is a 48dp-high target
   as wide as the card allows (up to 48dp), set 4dp below the tappable card. Used on the Library group cards and the
   group recipe page.
3. **PantryScreen:** the hold menu adds Rename and Change category (one edit dialog: name + category; level, note and
   use count kept); add and edit warn "You already have Eggs in Fridge." and the button becomes "Add anyway" / "Save
   anyway", using PantryTidy.merges (plurals, case, accents, word order ignored; fresh / fridge / freezer apart).
4. **GroupsScreen, GroupParts:** US spelling like the rest of the app ("favorites", "Organize", "favorite").
5. **GroupRecipeScreen:** a missing group recipe says "This recipe isn't in the group's box any more." with Back, at
   once when the box has loaded without it, else after 3 s (an empty box may still be loading).
- Must-do 6: every snackbar here (Pantry, List, Shop the list) is `coquinaSnackBar`; pinned for the pantry's Undo bar.

### Tests

Kotlin `@Test`s in scope, each with a same-name Dart twin: GroupsScreenTest 5/5, CookTogetherScreenTest 11/11,
CookTogetherWordingTest 4/4, ShopModeTest 5/8 (plus_* x3 skipped: Plus screen), PantryResponsiveTest 6 more (8/9;
lastCrashIsInSignInDetails skipped: Account), FablePassTest 8 more (13/13, `inviteWhileSignedOut_...` un-skipped),
ScreensTest 5 more (16/16), UiFixesTest 3 more (krogerUrl, grocery_kroger..., googleButton_isNotStuckBusyAfterStateRestore),
M2ScreenshotsTest 1/4 (shopAtMeijer; Settings / Plus / meal train skipped). Twins whose assertions a fix changed:
GroupsScreenTest `shareFromDetailThenVoteInTheGroupBox` taps Share in the new confirm dialog (same outbox expectation);
`groupBoxCardsShowVotesAndTapToVote` waits for the same "2 · 1 vote · tap to vote" text, which now follows "Group ".
Test-only differences: CookTogetherScreenTest's system Back is `binding.handlePopRoute()`; the wording scan skips
comment lines (Dart doc comments quote freely) and reads the Flutter app's own `android\...\strings.xml`;
googleButton's state restore = a fresh State (Flutter restoration is not wired; busy was never saved, as in Kotlin);
FablePassTest now loads the real fonts (Ahem made the "Add to grocery list" snackbar row overflow). Extras (14): pantry
Undo + bar colour, rename / re-categorise, duplicate warning (screen + rule), groups take out / cancel / your-vote stars
/ missing recipe x2 / spelling, Shop the list with nothing to open it, repository unshare x3. No 5a-5c skipped twin is
still waiting on these screens (tabTopBars_fitAt360dp still needs the Feedback button). Whole project: **1614 pass, 27
skipped**, analyze clean.

### Goldens vs the Kotlin screenshots (08-starter, 09-pantry, 10-grocery, 11-grocery-empty, 12-groups, 29-shop-at-meijer)

Same layout to within a pixel or two (pantry rows and gauges, store card, aisles, rows, empty states, Groups intro,
Shop the list). Left:
1. No Feedback button yet (feedback chunk): the top-bar icons sit further right; 08's title no longer ellipsizes.
2. 08: pill rows are 4dp further apart (48dp touch targets around the 36dp pills, 5a Fable-pass fix).
3. 10 / 11: the store card is ~11dp taller (the Segmented control's 48dp touch area, 5a Fable-pass fix), so the list
   below sits lower.
4. 12: "favorites" / "Organize" (fix 4) re-wrap the intro by a word.
5. Text a hair wider (5a item 3).

### Deviations

1. "You can make" runs as its own event on the main isolate (`canMakeCancellable` checks `CanMakeRun.cancelled`
   between recipes; an out-of-date answer is dropped). The list is worked out inline (cheap). Kotlin used
   Dispatchers.Default for both.
2. Store links go through `url_launcher` (externalApplication): an https meijer.com link opens the Meijer app when it
   claims the link, else the browser. No Custom Tab and no explicit Meijer package check (Kotlin MeijerLauncher).
   Android 11+ may need `<queries>` for https in the manifest: check at the first device build.
3. Menus are popup menus under the row (Kotlin DropdownMenu); the pantry search field autofocuses when the search
   button creates it (Kotlin requested focus once).
4. Cook Together's "Open until 3:45 PM" is English 12-hour (`shortTime`; Kotlin DateFormat SHORT in the phone's locale).
5. GroupRecipeScreen's stars + summary use GroupVoteRow (labelSmall line) where Kotlin had StarRow + a bodySmall line.

## Phase 5c: import from a file, Recipe Keeper import, Plan (2026-11-24)

What landed (Kotlin `ui\importfile\`, `ui\plan\`; routes in `app_router.dart` replace the Plan tab, `/import-file` and
`/import-recipe-keeper` placeholders):
- `lib\features\importfile\`: `file_intake.dart` (FileIntake.copy / adopt / sweep + ImportFileCopy, `pickerTypes`
  `*/*`), `import_file_controller.dart` (ImportFileViewModel: states, `ImportSavedState` = SavedStateHandle, ticks
  kept across a re-read, Recipe Keeper photo restore, thumbnails LRU), `import_file_screen.dart` (Start with Recent
  imports + Undo dialog, Reading, Refused, Preview with Look / Hide details, RunView with Undo / Use AI to tidy,
  `ImportRunStrip`), `recipe_keeper_controller.dart` + `recipe_keeper_screen.dart` (ImportRecipeKeeperViewModel /
  Screen, "Try Import from another app").
- `lib\features\plan\`: `plan_controller.dart` (PlanViewModel, `startOfWeek`, `untilMidnight`), `plan_screen.dart`
  (week header, day rows with double tap + the "Add a meal" TalkBack action, slot headings, meal cards + Options menu
  with Move to, the add-meal sheet sharing `recipeSearchIndexProvider` (pick / which meal / leftovers / note),
  `CourseOfferBar`, repeat-last-week and leftovers dialogs, `pickerPanelRoom`, `weekLabel`), `fill_week_sheet.dart`.
- Shell: ImportRunStrip above the bottom bar on the Recipes tab (the marked spot in `tab_scaffold.dart`);
  `toRecipes(context)` in `app_router.dart` (Kotlin NavHostController.toRecipes = `context.go(Routes.library)`).
- Providers: `zipPickerProvider` now wired (PlatformActions.pickFile with Kotlin's ZipIntake types),
  `appCacheDirProvider` (main.dart: AppPaths.cacheDir), `clockProvider` (the Plan's wall clock; tests pin it).
- Shared changes: `PlatformActions.pickFile(mimeTypes)` (file_picker; a content:// document is copied out to a temp
  file; **written without a device run**); `coquinaSnackBar(duration:, persist:)` (Compose Long = 10 s and timed out
  even with an action); `CloudServices.courseOffers` (Kotlin AppContainer.courseOffers); harness
  `pumpApp/pumpScreen(cacheDir:)`, `FakePlatformActions.file / filePicks`.
- Package: `file_picker ^13.4.1` (plain plugin; nothing downloaded at build or test time).

### Fixes (deliberate differences from Kotlin)

1. **Fable-pass fix (Todd: fix all leftovers): the Plan's "today" rolls over at local midnight** while the app stays
   open (PlanController.checkToday, run by a timer set for a second past the next local midnight). The today highlight
   and the thaw reminder move; a Plan showing the current week moves to the new current week, any other week stays
   shown. Kotlin took `LocalDate.now()` once, when the view-model was made.
2. **Must-do 6:** the course-offer bar's Add / Not now draw in `inversePrimary` on `inverseSurface` (Kotlin's plain
   TextButtons drew `primary`, 3.7:1); both Plan snackbars ("Copied ...", "Filled 5 nights." + Undo, ...) are
   `coquinaSnackBar`. Pinned by plan_courses_test (light and dark).
3. PlanPickerTest `recipesPanelStaysPut_andTheGridKeepsItsPlace` waits for "Add a meal" again, as Kotlin does.

### Tests

Kotlin `@Test`s in scope, each with a same-name Dart twin: ImportFileScreenTest 25/28 (skipped: settingsOffersItToo,
Settings screen; fileIntentsAreRecognised_... and manifestOffersFiles..., Android intents / manifest, the platform
intake is not wired), OpenedFileIntentTest 1/1 and SharedZipIntentTest 1/1 (driven through PendingShare.zip, what the
intake will call), ImportRecipeKeeperScreenTest 5/5, RecipeKeeperDoneNavTest 1/1, RecipeKeeperWiringTest 0/3 new
(settingsImport..., cancellingThePicker... need Settings; aSharedZipWaitsForFirstRun... needs Welcome: skipped, their
wiring half covered by 2 extra tests), PlanCoursesTest 7/8 (feedbackButton_... skipped, feedback chunk), PlanPickerTest
9 more (all 14 now), ScreensTest plan_showsWeek. pickerOpensAnything checks the mime types asked for (Kotlin also
checked ACTION_OPEN_DOCUMENT + CATEGORY_OPENABLE, Android's). Extra: the midnight roll-over (3), must-do 6 bar colours
(2), the + sheet's zip picker, a shared zip held through first run. No 5a/5b skipped twin was waiting only on these
screens (UiFixesTest sharedUrl_... still needs Welcome). Whole project: **1552 pass, 21 skipped**, analyze clean.

### Goldens vs the Kotlin screenshots (07-plan, 80-import-start, 81-import-preview, 82-import-done, 83-import-untested, 84-import-not-sure, 85-import-refused, 86-import-recent, 87-import-big-text; Kotlin has no dark ones)

Same layout to within a pixel or two (thumbnails, Look buttons, note cards, dashed empty slots, meal cards). 07-plan
pins the clock to Tuesday 24 November 2026, the day of Kotlin's shot, so the golden does not move with the date. Left:
1. 07: no Feedback button yet (feedback chunk), so the repeat icon sits at the far right.
2. 81: "1 twice in this file" wraps one word earlier (text a hair wider, 5a item 3).
3. 87: Flutter scales text linearly (2x) where Android 14 uses its non-linear curve: the title, the headline card and
   "Treat it as plain text" are larger and wrap more (5a item 5).

### Deviations

1. The file is copied and read as its own event on the main isolate (RecipeFileImporter.open is synchronous and its
   session holds open files, so it cannot cross isolates): the "Reading... N so far" count does not repaint during
   one read, and Cancel takes effect between steps. The Recipe Keeper zip is read with async I/O, then parsed the same
   way. Kotlin used Dispatchers.IO.
2. SavedStateHandle is `ImportSavedState` (a map): re-reading with the same ticks and "a confirmed import is not done
   twice" work and are tested at controller level, but the screen does not persist the map across process death yet
   (Flutter state restoration is not wired anywhere in the app).
3. Not ported: FileIntake.fileUriOf and its own-storage check, letGo / keepReadAccess (persistable uri grants). The
   Android/iOS Share and Open-with intake is still not wired (5a); PendingShare.zip is the seam it must call.
4. Thumbnails are the photo's bytes drawn with Image.memory(cacheWidth) instead of BitmapFactory sampling.
5. Plan: snackbars live in the Plan's own ScaffoldMessenger; the course-offer bar is the Scaffold's bottom bar, so a
   snackbar floats above it (Kotlin's column put the offer above the snackbar). The meal card's Options menu is a
   popup menu under the card (Kotlin DropdownMenu). The add-meal picker is worked out only once it has been opened.
6. Week label and weekday names in English (LocalDate month / DayOfWeek names, as 5a); Kotlin used Locale.getDefault().
   "Imported Nov 14, 2023" dates likewise (Kotlin DateFormat MEDIUM).
7. The import screens' TextButtons use Compose's measures (`composeTextButton`: min 58 x 40, 12 / 8 padding);
   Flutter's M3 TextButton is at least 64 wide and wrapped a row's text a word earlier.
8. Labelled semantics wrappers (date cell with its custom action, slot headings, Look / Hide, Undo, check rows) are
   semantics containers, so they stay their own nodes inside a list item.

## Phase 5b: recipe page, Cook mode, add a recipe (2026-11-24)

What landed (Kotlin `ui\detail\`, `ui\cooking\`, `ui\add\`; routes in `app_router.dart` replace their placeholders):
- `lib\features\detail\`: `recipe_text.dart` (RecipeText.kt: baseCountOf, usesYield, factorFor, displayOf, timersIn,
  `stepRuns` = stepAnnotated as runs, shareTextOf), `detail_controller.dart` (DetailViewModel, isStaleSimplification),
  `detail_screen.dart` (servings stepper, US/Metric, pantry marks, Simplify card + "6 steps, down from 11"
  (`simplifiedStepsLine`), AI quota line, substitution note, share, source link, edit, delete, "Add again" snackbar).
- `lib\features\cooking\`: `timers.dart` (KitchenTimer, TimerBook, TimerManager, the alarm-receiver rule as
  `TimerManager.onAlarm`, `TimerAlarms` + `TimerRinger` interfaces, `InProcessTimerAlarms`), `cooking_controller.dart`
  (CookingViewModel, PantryUseReport, pantryGroceryItem), `cooking_screen.dart` (pager + made-it page, inline bold
  amounts, time phrases as links, chips with menu, step drawer, keep-screen-on, `CookTogetherHooks` for the Cook
  Together chunk), `made_it.dart` (MadeItContent, PantryUsedContent).
- `lib\features\add\`: `drafts.dart` (DraftStore, PendingRecipe, draftToRecipe), `add_controllers.dart` (Import a link,
  Write my own, Check), `form_fields.dart` (SyncedTextField = Compose value-driven OutlinedTextField, OneLineField,
  NumberField, MultilineField, CourseChips + `courseChipKey`), `import_link_screen.dart`, `write_own_screen.dart`,
  `check_screen.dart`.
- `lib\features\common\`: `platform_actions.dart` (share / open link / pick photo / keep screen on / clipboard behind
  `PlatformActions`; `copyPhotoInto`), `messages.dart` (`coquinaSnackBar`, `showToast`), `ai_quota_line.dart` (the
  AiQuotaLine composables).
- Providers added: `recipeImporterProvider` (WebRecipeImporter), `platformActionsProvider`, `appFilesDirProvider`
  (main.dart: AppPaths.filesDir), `timerManagerProvider` (`TimerManager.instance`), `shareToGroupProvider` (null until
  the groups chunk). `Routes.writeOwnText(text)`. `PendingShare.text` + `receiveText(shared)`.
- Native: `android\...\ScreenChannel.kt` (FLAG_KEEP_SCREEN_ON on `digital.bluegrass.coquina/screen`), registered in
  MainActivity. **Written without a Gradle build: check it compiles at the first device build.**
- Packages: `url_launcher ^6.3.3`, `share_plus ^13.3.1`, `image_picker ^1.2.4` (plain plugins, nothing downloaded at
  build or test time).
- Shared fixes outside 5b's folders: `components.dart` pill buttons no longer give their label an explicit labelLarge
  (it carried the theme's onSurface: a black "Save" on tomato, a black disabled "Back"; now the button's content
  colour); `CloudServices.inMemory(ai:)` (Kotlin tests build containers with their own RecipeAi); harness
  `testCloud(aiGateway:, ai:)`, `pumpApp/pumpScreen(platform:, timers:, filesDir:)` with test seams always on
  (FakeImporter, FakePlatformActions, timers on recording alarms), `waitUntilAsync`; `shot(goldens:)`;
  `test\features\support\fakes.dart`.

### Todd's changes (marked "Todd's change" in code; deliberate differences from Kotlin)

1. **-1 min** beside +1 / +5, on the not-started row and on running chips. **Running: it stops at 0:00** (with a
   minute or less left the timer becomes "done", stays listed with +1 / +5 / Dismiss, its alarm is cancelled and
   nothing rings, since the cook did it on purpose); it never cancels. **Not started:** it never makes a timer under
   one minute (a 0:00 timer could not run), and a step time of a minute or less cannot be shortened (button disabled).
   A finished timer shows no -1. `TimerBook.takeTime` / `takePending`; `addPending` now raises a negative extra.
2. **Timers only at the bottom**, above Back / Next step: the step's not-started timers ("Roast · 35 min [-1] [+1] [+5]
   [Start]") and every running chip; nothing timer-like under the step text (Kotlin drew a second, inline row with its
   own countdown). Time phrases in the text are still links that start a timer.

### Fable-pass fixes (marked "Fable-pass fix")

1. DetailScreen / Check: **editing a recipe can change or remove its photo** ("Add a photo" / "Change photo" / "Remove
   photo" under the photo while editing). The pick is copied into `filesDir\recipe-photos\` at once, reaches the recipe
   only on Save (a new photo drops the old backed-up copy via PhotoRefs.afterSave; a removed backup-only photo has its
   ref cleared too), and picks of a discarded edit are deleted.
2. MainActivity: **shared text with no link opens Write my own** with the text in "Paste it all"
   (`PendingShare.receiveText`, held during first run like a link). The Android/iOS share intent itself is still not
   wired (5a): the platform intake must call `receiveText`.
3. ImportLinkScreen: **no clipboard read on open**. A "Paste a copied link" chip (shown while the field is empty) reads
   it on a tap, fills in a link found there and imports it; none found says "There's no link on your clipboard."
- Must-do 6 applied: the only snackbar 5b builds ("Add again" / "Added N items" / "Couldn't simplify") uses
  `coquinaSnackBar` (action in inversePrimary, close icon in onInverseSurface).

### Tests

50 Kotlin `@Test`s in scope, each with a same-name Dart twin: CookingModeTest 8/8, PantryUsedSheetTest 3/3,
TimerBookTest 11/11, TimerManagerAlarmTest 4/4, SimplifiedStepsLineTest 4/4, AiQuotaLineTest 3/3, Release026Test 1
(simplifyShowsWorkingWhileTheAiThinks), RecipeKeeperWiringTest 2 (the source-link ones), ScreensTest 7 (detail_*,
cooking_showsStepOne, import*, writeOwn_*), FablePassTest 4 (timer ring, check/edit recipe), CoursesTest 2,
SamplePhotosTest 1 (detailShowsPhotoCredit). Plus 12 extra (Todd's changes 1 and 2 in the screen and the book, the
alarm on -1, keep-screen-on, the three Fable-pass fixes, the snackbar colour). Twins whose wording Todd's change 2 moved:
CookingModeTest `tapOnTimePhrase...` (+5 now on the chip only) and `plusOneBeforeStart...` (the row is at the bottom),
expectations unchanged. FablePassTest `editRecipe_savesUnderTheSameId...` waits for the tag chip instead of the text
(the typed text is on screen too in Flutter). Left for their chunks: UiFixesTest sharedUrl_... (still skipped: needs
the Welcome screen), FeedbackEverywhereTest recipePage / cookMode / importer / writeOwn (Feedback button),
GroupsScreenTest shareFromDetailThenVoteInTheGroupBox (`shareToGroupProvider`), CookTogetherScreenTest
(`CookTogetherHooks`), the rest of Release026Test / RecipeKeeperWiringTest. Whole project: **1496 pass, 14 skipped**,
analyze clean.

### Goldens vs the Kotlin screenshots (03-check-recipe, 04-detail-light/dark, 04b-detail-sample-photo,
05-detail-simplified, 06-cooking, 06b-cooking-drawer, 06c-cooking-made-it, 06d-cooking-inline-amounts,
06e-cooking-long-inline-step, 24a-pantry-used-sheet)

Same layout at 1080 x 2340 (cook mode within a pixel or two; check form, detail rows, stepper, made-it page). Left:
1. No Feedback button yet (feedback chunk): the cook-mode title keeps one line; the hero has no Feedback chip.
2. 04 / 04-dark: Flutter draws the bundled sample photo where Robolectric drew the letter tile.
3. 04 / 05: the stars row and the US/Metric control are 8dp taller each (5a's 48dp Fable-pass touch targets), so
   everything below sits ~16dp lower; 05's scroll lands further down (Flutter's scrollUntilVisible aligns the card to
   the top, Compose scrolled to the item).
4. The step drawer's "⌃ / ⌄" draw as a box in the goldens (Nunito has no such glyph and the tests have no system
   fallback font; a phone falls back as Android did).
5. 24a: Kotlin captured the sheet node only; the golden is the whole screen with the sheet at its top (a node golden
   comes out at 1x).
6. Text a hair wider (5a item 3): a few lines wrap one word earlier; "Serves" / "Total" field labels ellipsize where
   Compose clipped them.

### Deviations

1. Timer alarms: `InProcessTimerAlarms` (Dart timers; rings in-app while the app runs; `canNotify` answers true, so the
   "Timers can't ring" card does not show). **Before release** a platform backend is needed (exact alarms +
   notifications while the app is closed, POST_NOTIFICATIONS request, the two settings links): implement `TimerAlarms`
   in the device phase (flutter_local_notifications or a channel) and set `TimerManager.instance`.
2. Toasts ("Saved. Nice cooking!", "Your roast timer is already running") are a short line in the root overlay
   (`showToast`); Flutter has no system toast.
3. MadeItSheet (the bottom-sheet variant of the made-it page) is not ported: nothing called it.
4. The cook-mode notification permission prompt is not ported (no plugin yet): see 1.
5. Keep-screen-on goes through the new screen channel; iPhone has no native half yet (no-op).

## Phase 5a: design system, app shell, Library + search (2026-11-24)

What landed: `lib\design\components.dart` (Components.kt: BrandTopBar, SubTopBar, TopBarTrailing, LetterTile,
RecipeImage + CloudPhotosScope, NoteCard, SectionHeader, CategoryHeading, Primary/OutlinePillButton, LevelGauge,
StarRow, Segmented, TagChip, TogglePill, tileTintFor, CoquinaCheckbox, TouchTarget48), `lib\design\sync_badge.dart`,
`theme.dart` (must-dos 1 + 4, shapes), `type.dart` `sized()`; `lib\app.dart` (CoquinaApp, PendingShare, sync
start/stop on show/hide), `lib\main.dart` (AppPaths, CloudServices.open = CrashLog + Firebase-or-fakes + takeover +
data, seedIfNeeded, start route); `lib\features\shell\` (routes, providers, app_router, tab_scaffold, chrome,
placeholders), `lib\features\common\` (StubScaffold, DiscardGuard, StateFlowBuilder, SizeReporter, minutes),
`lib\features\library\` (LibraryController = LibraryViewModel, LibraryScreen), `lib\features\search\`
(RecipeSearchPanel, panelLayout, ScrollToTopOnChange), `lib\features\groups\group_vote_row.dart`. Sample photos: the
Kotlin WebP drawables copied byte for byte to `assets\samples\` (`SamplePhotos.assetFor` now answers `.webp`).
Packages: `flutter_riverpod 3.5.0`, `go_router 18.1.4`.

### Conventions for the later chunks

- **Folders**: one screen area per `lib\features\<area>\`; `<area>_screen.dart` (widgets) + `<area>_controller.dart`
  (the Kotlin ViewModel: a plain class taking `CloudServices` (+ test seams), exposing `ValueNotifier<XUiState>`,
  with `dispose()`; the screen's State creates and disposes it). Shared widgets go in `lib\design\`, shared
  non-visual helpers in `lib\features\common\`.
- **Providers** (`features\shell\providers.dart`): `cloudServicesProvider` (= Kotlin `container`; overridden by
  main.dart and tests), `dataProvider`, `recipeSearchIndexProvider` (= `container.recipeSearch`, shared with the
  Plan picker), `topBarTrailingProvider` (the feedback chunk overrides it with FeedbackButton(screen)),
  `zipPickerProvider` (the import chunk wires a file picker). Screens are `ConsumerStatefulWidget`s that
  `ref.read(cloudServicesProvider)` once. A `StateFlow` is watched with `StateFlowBuilder`.
- **Routes**: `features\shell\routes.dart` (`Routes.*` locations, `FeedbackScreens`); the graph is
  `features\shell\app_router.dart`, Nav.kt's twin: every route is wrapped in `Chrome(screen: FeedbackScreens.x)`,
  and **navigation is wired there, never inside a screen** (screens take callbacks as in Kotlin). The five tabs are a
  `StatefulShellRoute.indexedStack` (state per tab = Kotlin saveState/restoreState; Back on a tab returns to
  Recipes); every other route is top level and covers the bottom bar. `context.push` = navigate,
  `context.pushReplacement` = navigate { popUpTo(self) inclusive }, `context.go` = popUpTo(graph) inclusive,
  `pushSingleTop` = launchSingleTop, `popBack(context)` = popBackStack. To port a screen: replace its `_sub(...)` /
  `_tab(...)` placeholder in app_router.dart with a GoRoute building the real screen, and delete its placeholder.
- **Text**: every Text gets an explicit style (must-do 2); `sized(style, size)` = Compose `style.copy(fontSize)`
  (keeps the absolute line height). The app and tests wrap everything in `withCoquinaTextBehavior` (must-do 1).
- **Kotlin testTags** become `ValueKey<String>('<same tag>')` (see `SearchPanelKeys`, `LibraryKeys`); Kotlin
  contentDescription becomes a semantics label (Icon `semanticLabel`, or `Semantics(label:, excludeSemantics: true)`).
- **Tests** (`test\features\support\harness.dart`): `testScreen(name, body)` instead of `testWidgets` for anything
  reading the database (it unmounts and lets drift's zero timers run, then closes the test cloud); `testCloud(tester,
  seed:, firstRunDone:, auth:, photoStore:, cacheDir:)` = Kotlin `testContainer` (`seed: true` = TestRecipeApp's
  seedIfNeeded); `phone(tester, width:, height:, textScale:)` = the Robolectric qualifiers; `pumpApp(tester, cloud,
  start:, brightness:)` = RecipeNavHost(startDestination); `pumpScreen` = one screen in the theme; `waitUntil` /
  `waitForText` / `waitForDescription` = rule.waitUntil (real time via runAsync + pumps); `textOnScreen` / `shown`
  = onAllNodesWithText. One Dart file per Kotlin test class (its in-scope tests), names identical; a twin whose
  screen another chunk owns is `skip: true` with the reason, and that chunk fills it in.
- **Goldens** (`test\features\support\goldens.dart`): `setUpAll(loadAppFonts)`; `phone(tester)`; `await shot(tester,
  '<Kotlin shot name>')` (decodes images, turns shadows on, compares the MaterialApp) into `test\goldens\`. Create
  or refresh only on this Windows PC: `powershell -NoProfile -File tools\test-locked.ps1 flutter test
  --update-goldens <files>`. Never write to `Recipe\Outputs\screenshots`.
- **Gotchas met**: a `late` field initialised from `widget` is read lazily, so in a State it can pick up the *new*
  widget inside didUpdateWidget (initialise in initState); a MaterialApp re-pumped with a new `home` keeps the old
  page (drive changes through a notifier); flutter_test draws shadows as black outlines unless
  `debugDisableShadows` is off (shot() does it).

### Tests

28 Kotlin `@Test`s in scope, each with a same-name Dart twin: SyncBadgeTextTest 3/3; ScreensTest 3 (library_*);
M2NavTest 3/3; CoursesTest 1; FablePassTest 2; UiFixesTest 1; PlanPickerTest 5 (the recipe-box panel ones);
PantryResponsiveTest 2; FeedbackEverywhereTest 3 (screenNames, bottomNavLabels, tabTopBars); PhotoBackupSettingsTest
2 (recipeImage_*); SamplePhotosTest 3. **5 are skipped** until their screens exist: M2NavTest
firstRunShowsWelcomeThenLibrary (5e Welcome) and firstRunDoneStartsOnLibraryAndAvatarOpensAccount (Account);
UiFixesTest sharedUrl_isHeldUntilFirstRunIsDone_thenOpensTheImport (Welcome + Import); FablePassTest
inviteWhileSignedOut_... (Groups); FeedbackEverywhereTest tabTopBars_fitAt360dp (Feedback button + the other tabs).
Their shell half is covered now by extra tests through the placeholders. Plus 14 extra (components_test: must-dos
1/4, Fable-pass fixes, helpers; the badge timing; sample photo drawn). Whole project: **1434 pass, 14 skipped** (9
emulator + these 5), analyze clean. PlanPickerTest recipesPanelStaysPut waits for the Plan placeholder's title where
Kotlin waits for "Add a meal": the Plan chunk restores that wait.

### Goldens vs the Kotlin screenshots (test\goldens\: 01-library-light/dark, 02-add-sheet, 40-library-pinned,
41-library-short-large-font)

Same layout to within a pixel or two at 1080 x 2340 (top bar, panel rows, Tidy up row, cards, photos, rating
badges, FAB, bottom bar). Differences left:
1. No Feedback button yet (feedback chunk), so the gear and avatar sit further right.
2. Fable-pass fix: the avatar circle is darker (black 20% instead of white 22%).
3. Text rasterises a hair wider in Flutter (same fonts and sizes; Skia vs Android text shaping/hinting).
4. 40: the grid scroll lands ~8dp off Kotlin's `performScrollToIndex(30)` (same row at the top).
5. 41: the Flutter test scales text linearly (2.0x) while Robolectric used Android 14's non-linear font curve, so
   big text (top bar title, letter-tile initial, search hint) is larger in the golden; on a phone Flutter takes the
   system's own (non-linear) scaler.

### Deliberate differences from Kotlin

Fable-pass fixes (Todd, 2026-11-24; marked "Fable-pass fix" in code; visible against the Kotlin screenshots):
1. TagChip, TogglePill, StarRow (tappable), Segmented: 48dp-high touch targets around the same visuals
   (`TouchTarget48`; layout grows to 48 high where the visual is shorter, as minimumInteractiveComponentSize would).
   Stars stay size + 12 wide: five 48dp stars do not fit a 160dp card. The search field's touch area takes in the
   4dp above it (48dp, same look, same panel height).
2. Library avatar: white initial/icon on black-20%-over-tomato = 5.4:1 (was 2.8:1).
3. One `formatMinutes` (`features\common\minutes.dart`, `minuteUnit:` for the recipe page's "1 hr 15 min").

Other deviations:
4. Search/filter work runs as its own event on the main isolate (`LibraryWork`; Dart has no shared-memory threads),
   not on a background thread; the test seam (a held worker) is the same.
5. The bottom bar is drawn by hand to Compose's measures (Flutter's NavigationBar fixes a 64dp indicator and spreads
   items edge to edge); the Add sheet scrim is Compose's 32%.
6. Sample photo assets are `.webp` (the Kotlin files byte for byte; `data_misc_test` expectation updated from
   `.jpg`, which pointed at files that never existed).
7. Not wired yet: the Android/iOS share intake (PendingShare is ready for it), the zip picker, PhotoBackupNotice and
   ImportRunStrip on the Recipes tab (comment in tab_scaffold.dart), the Feedback button. `appVersion` in main.dart
   is kept by hand until package_info_plus comes with the first device build.

## Phase 4 (part 2): groups, Cook Together, photos, AI, Plus, Tidy, file imports (2026-11-24)

Layout: `lib\services\groups\` (GroupDocs, FirestoreGroupsRemote + GroupRemovalWrites, GroupsCache/FileGroupsCache over the
same `files\groups\<uid>.json`, GroupsRepository), `cooktogether\` (docs, Firestore remote with `awaitServer`, repository),
`photos\` (CloudPhotos, FirebasePhotoStore, PhotoEncoder/JpegPhotoEncoder, PhotoBackup, InProcessPhotoBackupScheduler),
`ai\` (FunctionsAiGateway + AiResponses, AiBackedRecipeAi, the pure half of AiQuotaLine), `billing\`
(PlusEntitlementService + EntitlementRules; PlayBillingGateway = only the pure response-code mapping), `tidy\` (TidyAi,
TidyRepository), `importfile\` (FileImports over the same `files\file-imports.json`). `CloudServices` now carries all of
them (`groups`, `boxes`, `cookTogether`, `photoBackup`, `cloudPhotos`, `aiGateway`, `ai`, `billing`, `entitlements`,
`tidy`, `tidyAi`, `fileImports`); `CloudServices.inMemory(...)` is Kotlin's `AppContainer.inMemory` (fake remotes in,
`close()` for tests). `open()` attaches/starts Plus, loads the import journal, starts photo backup and sets the sync
signed-in hook (MealTrainRepository.requeuePending). Wipe: photo backup paused around the sync halt, file imports
stopped, `clearCloudPhotos` and `clearPlusCache` hooks added to `LocalWipeHooks`.

- Tests: `test\services\{groups,cooktogether,photos,ai,billing,tidy,importfile}\`; wire parity
  `test\services\wire\part2_wire_parity_test.dart` + `fixtures\part2_wire_parity.json` (groups, invites, removal
  FieldValues, share/vote outbox text, Cook Together session/progress, PhotoRefs + hashOf, cook doc fields, simplify
  payload, parseSteps, aiRequest data, getQuota mapping; ordered keys, value types, Timestamps by millis), recorded by
  `tools\parity\port-harnesses\firebase\WireProbe2.kt` (compile/run lines in its header; same harness as part 1).
- Emulator: `test\services\emulator\part2_emulator_test.dart` writes the Dart-built docs over REST against the real rules
  (group create batch + invite rotation, forged owner refused; Cook Together start with REQUEST_TIME, extra key refused,
  progress, end; shared recipe + vote through the outbox shape; encoder JPEG upload create-once, owner-only). Same run
  steps as part 1, plus `test/services/emulator`. Passed 2026-11-24 with part 1's (13/13); emulators stopped afterwards.
- Packages added: `firebase_storage 14.1.0`, `image 4.13.1` (pure Dart JPEG, no binaries), `connectivity_plus 7.3.2`
  (Wi-Fi vs mobile for the photo runner). None downloads anything at build/test time.

Deviations (deliberate):
1. JPEG encoder is the pure-Dart `image` package (deterministic, 4:2:0, bilinear scaling, no inSampleSize): reads
   JPEG/PNG/WebP/GIF/BMP/TIFF but **not HEIC** (an app-owned HEIC photo counts as unreadable); pixels/quality step may
   differ slightly from Android's Skia. Runs on a background isolate in the app.
2. Photo runner is in-process (like sync): Wi-Fi/Ethernet = unmetered via connectivity_plus; **battery-not-low not
   checked**; no cold-background run. KEEP/REPLACE, 7-min stretches, 1-min exponential backoff, 6 tries as Kotlin.
3. No coroutine cancellation: CloudPhotos takes a `FetchTicket` per tile; PhotoBackup.runOnce takes `cancelled`;
   timeouts (`withTimeoutOrNull`) are `Future.timeout` with the pending write `ignore()`d; PlusEntitlementService's
   `collectLatest` is a generation counter.
4. firebase_storage gives no HTTP status: ERROR_UNKNOWN 402/403/404/412 and QUOTA 402 answer TryLater (retry/backoff)
   instead of NotAvailable (6 h hold).
5. Cook Together snapshots read pending server times as `now()` (cloud_firestore has no ESTIMATE in snapshots).
6. File imports: no usable-space pre-check (Dart has no API); a disk-full write error gives the same "no room" result.
7. TidyAi (PORTING.md "Accepted deviations"): a throw while checking one answer counts it as refused (used +1, skipped
   NOT_SAFE) and the run goes on; a throw from the gateway stops with GENERIC_MESSAGE keeping the results.
8. Play Billing is Phase 8: `billing` is FakeBillingGateway; Plus comes from getQuota (family) as on a Kotlin build with
   no product in Play Console. Test-only: `applyRunsToTheEndAndStaysUndoable_whenTheScreenIsLeft` stops waiting instead
   of cancelling; `aBigImportNeedsNothingFromTheMainThread` checks start() returns at once.

Needs Todd:
1. **HEIC photos**: accept "unreadable" for HEIC in backup, or add a native decode (platform channel) later.
2. **Battery-not-low** for photo backup: add `battery_plus`, or accept (uploads are ~150 KB each).
3. Background photo backup / sync when the app is closed: same decision as part 1's item 2.

## Phase 4 (part 1): Firebase foundation (2026-11-24)

Layout: `lib\services\{firebase,auth,sync,account,ai,feedback,diagnostics}\` + `cloud_services.dart`; decode half of
SyncMappers in `lib\data\sync_outbox_writer.dart`, `lib\data\local_sync_store.dart`, `lib\data\local_photo_memory.dart`.
Plugins sit behind small seams (SyncRemote, AuthBackend, CredentialRequester, AuthPrefsStore, AiCallable,
FeedbackWrite, ExitReader) so the logic is tested on the host; the adapters (`firestore_field_sync.dart`,
`firebase_auth_backend.dart`, `credential_manager_android.dart`, `FirebaseAiCallable`) are thin.

- **Wiring**: `CloudServices.open(paths, version:)` = CrashLog.install, FirebaseProvider.init, auth, takeover (cancels the
  Kotlin WorkManager jobs through the workmanager plugin: `LegacyWorkCanceller`), DataContainer (seeding pulls through
  sync first), FirestoreSyncService, account deletion, feedback. `wipeHooks` / `wipeLocalData()` wire LocalDataWipe's
  Phase-4 hooks (sync halted around the wipe, Firestore terminate + clearPersistence, provider reset). Not yet called
  from `main.dart` (Phase 5 builds the app shell).
- **Emulator tests** (`test\services\sync\firestore_emulator_sync_test.dart`, plus the Auth one in
  `firebase_auth_service_test.dart`) go through the emulators' REST APIs (`test\services\support\emulators.dart`), since
  the plugins cannot run in `flutter test`. Run: in `Claude\firebase`, `firebase emulators:start --only
  auth,firestore,storage --project demo-coquina`; then `$env:COQUINA_EMULATORS='1'` and
  `powershell -NoProfile -File tools\test-locked.ps1 flutter test test/services/sync/firestore_emulator_sync_test.dart
  test/services/auth/firebase_auth_service_test.dart`. Passed 2026-11-24 (9/9). Without the variable they skip.
- **Wire format**: `test\services\sync\sync_wire_parity_test.dart` against `fixtures\sync_wire_parity.json`, recorded from
  the real compiled `:domain` (`tools\parity\port-harnesses\firebase\`): normalize output, whole-row upload text and
  Firestore value types for 46 documents of the four collections, 20 literals; meal-train key lists read from
  `MealTrainRepository.kt`.
- **Native code written without a build**: `android\app\src\main\kotlin\...\DiagnosticsChannel.kt` (phone facts + exit
  records for Sign-in details) and its registration in `MainActivity.kt`. Check it compiles at the first device build.

Deviations from Kotlin (all deliberate):
1. FirebaseProvider initialises asynchronously (`init()` once at start); emulators via `--dart-define=USE_EMULATORS`,
   `EMULATOR_HOST`, `WEB_CLIENT_ID` instead of local.properties. Storage is part 2.
2. The App Check probe reads the expiry from the token's own JWT `exp` (the Flutter plugin returns only the token).
3. Credential Manager is called through google_sign_in_android's host API directly (an `implementation_imports`
   ignore), because google_sign_in 7's public API folds NoCredential and chains the sheets differently. Failure types
   come back as an enum + message, mapped to the androidx classes. iOS sign-in is a TODO (Phase 7).
4. No ConnectivityManager pre-check before sign-in / account deletion (`isOnline` seam defaults to true); Firebase's
   network error still gives the offline message.
5. Background drain: `InProcessSyncScheduler` (KEEP, 30 s exponential backoff) drains while the app runs; a WorkManager /
   BGTask drain from a cold background engine is NOT wired (needs a headless container; see Needs Todd).
6. The seed pull's 8 s timeout returns false but cannot cancel the pull (Dart futures), which then finishes normally.
7. CrashLog: FlutterError.onError + PlatformDispatcher.onError; Dart runtime errors and dart:/package:flutter frames count
   as "the runtime's own"; FormatException / Sqlite messages are dropped like Serialization / SQL ones.
8. Test-only: FirebaseProviderTest.resetAfterTerminate uses fake_cloud_firestore clients (its Functions half cannot run on
   the host); CrashLogTest builds the Throwables as ThrowableInfo values; the Storage emulator test checks reads and
   deletes by REST status codes (FirebasePhotoStore is part 2); phoneFacts reads a mocked channel.

For the second half (groups, Cook Together, photos, AI, Plus, tidy AI, file imports): `AiCallable` /
`FirebaseAiCallable`, `FirestoreFieldSync(() => firebase.firestore)` for any `_ts` collection, the same outbox
(`SyncOutboxWriter.enqueue`, writerUid), `FirestoreSyncService.setSignedInHook` (MealTrainRepository.requeuePending),
`fetchOwn` (cook docs), `pullFresh`, `currentUid`, `haltForWipe`; wrap `CloudServices.wipeHooks.whileSyncStopped` with
PhotoBackup.whilePaused and add `stopFileImports`; `CloudServices.entitlements` is a placeholder for Plus;
`AppCheckDiagnostics.recordAi*` is already fed by FirebaseAiCallable.

Needs Todd:
1. **Real Firebase options** (the TODO in `firebase_provider.dart`): wire the google-services Gradle plugin with the
   existing `Claude\android\app\google-services.json` at the first device build (no `flutterfire configure`). Until then
   the app runs signed out on its fakes.
2. **Background sync when the app is closed**: a workmanager task would open recipe.db from a second Flutter engine
   while the app may also have it open. Options: drain only while the app runs (now) or build a headless container with
   a cross-isolate lock. Recommendation: keep in-process for the first release; Kotlin users rarely depended on it.
3. `WEB_CLIENT_ID` must be passed as a `--dart-define` at build time (Kotlin kept it in local.properties).

## Phase 3: local data and the Kotlin takeover (2026-11-24)

How the first launch works (`lib\data\kotlin_takeover.dart`, called by `DataContainer.open`): inventory; put back a
complete `.tmp` whose target is missing (tidy-up.json, file-imports.json, by-account.json); copy recipe.db + -wal/-shm
untouched into `databases\kotlin-backup\` once (via `.tmp` + rename); open recipe.db in place exactly as Room would
(v6 checked, v1..5 upgraded in one transaction, newer or hash mismatch refused with nothing changed and no marker);
read the DataStore files in place; cancel the two WorkManager jobs if a canceller is passed (Phase 4); write
`files\flutter-takeover.json` last. Every later open still runs the same Room check. Tests: every schema version 1..6
built from its exported createSql with rows in an un-checkpointed WAL (`test\data\kotlin_databases_test.dart`).

Needs Todd:
1. **allowBackup** (do not change the manifest until decided). Recommendation: keep `android:allowBackup="true"` as
   Kotlin had it, and add `dataExtractionRules` (12+) / `fullBackupContent` (11-) that exclude
   `databases/kotlin-backup/`. Keeping it means a signed-out family still gets recipes, photos and settings back on a
   new phone, and a restore of a Kotlin-era backup is taken over like an in-place update (tested). Turning it off only
   stops future backups; it does not remove the Kotlin-era backups already in Google's cloud.
2. **SQLite for Android/iOS.** `package:sqlite3` 3.x (drift's engine) loads SQLite through a build hook. Host tests use
   Windows' own `winsqlite3.dll` (pubspec `hooks: user_defines`), so nothing is downloaded today. Android and iOS still
   have the package default: the first device build DOWNLOADS a prebuilt SQLite from the sqlite3.dart GitHub release
   (sha256-pinned in the package). The alternative is `source: source` with a vendored `sqlite3.c` amalgamation compiled
   by the NDK / Xcode. Decide before the first device build.
3. **How long to keep `databases\kotlin-backup\`.** Kept for now (LocalDataWipe deletes it). Suggest deleting it once
   the first sync after the update succeeds, or after a release or two.
4. The sample photos resolve to `assets/samples/<name>.jpg` (`SamplePhotos.assetFor`): Phase 5 must copy the three
   drawables from the Kotlin app into that folder and the pubspec.

## Phases

| # | Phase | State |
|---|---|---|
| 0 | Set up | Done 2026-11-24 |
| 1 | Domain in pure Dart (`lib\domain\`) | **Done 2026-11-24** (see Status). Original plan note: needs a parity harness: a small Gradle project in `tools\parity\` that compiles the Kotlin domain sources read-only (about 40 members are `internal`, 4 test classes use seeded Random) and dumps inputs/outputs to JSON. Build it through the Gradle lock. Add the plain-VM backstop (`dart test` on the domain tests) |
| 2 | Importer in pure Dart | **Ported 2026-11-24** (see Status). Original note: after 1 (it depends on domain types). 17 web fixtures copy byte-exact; file-format fixtures are generated in Kotlin and must be ported |
| 3 | Local data (drift = Room v6) + Kotlin data migration | **Ported 2026-11-24** (see Status and "Phase 3") |
| 4 | Firebase | Part 1 (foundation) and part 2 (groups, Cook Together, photos, AI, Plus, tidy AI, file imports) **ported 2026-11-24**, not yet reviewed. Emulator `demo-coquina` only; no deploys |
| 5 | Screens | 5a (design system, shell, Library, search), 5b (recipe page, Cook mode, add a recipe), 5c (import from a file, Recipe Keeper, Plan), 5d (Pantry, List + Shop the list, Groups, Cook Together) and 5e (meal trains, Tidy up, Settings, Feedback, Welcome, Plus) **ported 2026-11-24**: no placeholder screen left; see "Phase 5a" to "Phase 5e" and "Phase 5 must-dos" |
| 6 | Android cutover | Typed OK for the upload. Kotlin freeze: done 2026-11-24 |
| 7 | iPhone | **Code written 2026-11-25** (see "Phase 7 (iPhone code)"); Apple, Firebase iOS app, Codemagic: Todd's |
| 8 | Billing | **Pricing decided 2026-11-25** (see "Phase 8 pricing"): free app + AI action packs $4.99/75, $9.99/175, $19.99/400. Not built |
| 9 | Store launch | |

## Phase 8 pricing (Todd, 2026-11-25, final: "run with your numbers")

Replaces FLUTTER-HANDOVER section 5 and two earlier same-day drafts ($9.99 unlock; $2 of AI expiring in 2 weeks).
**The app is free; only AI is sold**, as packs of "AI actions" (never dollars of credit on screen).

| | Price | AI actions | Model cost (est.) | Kept after 15% |
|---|---|---|---|---|
| Free app, every non-AI feature | free | 15 once, on first sign-in (per person: identity-keyed) | ~$0.21 | - |
| Small pack | $4.99 | 75 | ~$1.05 | ~$3.20 |
| Medium pack | $9.99 | 175 | ~$2.45 | ~$6.05 |
| Large pack ("best value") | $19.99 | 400 | ~$5.60 | ~$11.40 |

- 1 action = one tidied recipe, one small help (simplify, ask, substitute, tags, remix, cleanup, meal ideas); filing
  (organize) = 3 actions per 20 recipes; scan a handwritten card (not built yet) = 2 (estimate ~3c with the image).
- Packs: consumable on Play and the App Store; actions **never expire** (App Store 3.1.1). Buying needs sign-in; the
  balance lives per Firebase account on our server (clients never write it), so it follows the person across Android,
  iPhone and new phones (no Restore button needed). Family allowlist keeps unlimited AI.
- **Measured cost on Opus 5.5** (Todd's own box, Cloud Logging `jsonPayload.event="aiModel"`, 2026-11-24/25, 46 calls,
  none failed, no cache hits): organize 3.5c per call of 20 recipes (~0.17c/recipe; ~640 recipes for $1.11), tidy
  1.4c per recipe (10-recipe sample), simplify 1.3c. A whole-box cleanup of ~640 recipes ~ 740 actions.
- **$50 a month for ALL AI, live 2026-11-25** (deployed with Todd's OK, aiRequest updated 20:43 UTC):
  `AI_LIMITS.monthlySpendDollars` = 50; each real call's token cost (`MODEL_PRICES`, dearest row for fallbacks or unknown
  models) is added to `usage/_global_YYYY-MM.spentMicros`, refused answers included; at $50 every help (family too)
  gets the "taking a rest" message until the 1st. Started at $0 (November's earlier ~$1.30 not counted).
- **Interim protection, live 2026-11-25** (`Recipe/Claude/firebase/functions`, not in git; deployed with Todd's OK):
  free accounts 15 helps a month (was 30) and an app-wide free pool `AI_LIMITS.freeGlobalPerMonth` = 300 a month
  (`usage/_global_free_YYYY-MM`), so all free people together cost at most ~$5-10 a month; Plus/family never count
  in it. 16 unit + 135 emulator + 45 functions tests pass. Phase 8 replaces the monthly free 15 with the one-time
  starter and the action ledger.
- To build: action ledger + per-kind debit in `aiRequest`; a RevenueCat (or store) webhook that credits packs;
  `globalPerMonth` scaled with packs sold. Needs Todd: Play payments profile, Apple Paid Apps agreement + tax/bank +
  Small Business Program, RevenueCat account, deploy OKs.

## Decisions taken by Todd, 2026-11-24 (before Phase 6)

| Question | Answer |
|---|---|
| Android Auto Backup | **Keep on**, with backup rules that exclude `databases/kotlin-backup/` |
| SQLite on Android/iOS | **The sqlite3 package's prebuilt** (sha256-pinned download at build time) |
| Sync + photo backup while the app is closed | Todd chose **also in background**, then said **skip for now** (same day): release 1 drains in-process only. Revisit later; needs a safe second-engine design for recipe.db |
| HEIC photos in photo backup | Todd chose **native decoder**, then said **skip for now**: HEIC counts as unreadable for backup. Revisit later |
| Photo backup on low battery | **Wait** (as Kotlin) |
| One-time `kotlin-backup\` copy | **Delete after the first successful sync** (signed-out phones keep it until then) |
| Kotlin "Fable-pass" leftovers (3 P2, 14 P3, `Recipe\HANDOVER.md` ~161-181) | **Fix all of them in the Flutter screens** (each marked "Fable-pass fix"; deliberate differences from the Kotlin screenshots) |

Battery wait, backup rules and the backup-copy deletion are services work for a small "Phase 6 prep" step after
Phase 5 (**done 2026-11-25**, see "Phase 6 prep"; so is the sync Fable-pass P2). Background work and HEIC are deferred (Todd, 2026-11-24: "skip these two for now").

## Open for Todd

1. `D:\VS_Claude\BluegrassDigital\.claude\settings.local.json` is still invalid JSON: a trailing comma at the end of
   line 18, before the `]` on line 19. Permission config, so Todd's to fix (PowerShell 7's `ConvertFrom-Json` accepts
   it; a strict parser does not).
2. The remaining FLUTTER-HANDOVER section 9 decisions (pricing, Apple enrolment, GitHub + Codemagic) and the Fable-pass
   leftovers, each when its phase comes up.

Settled 2026-11-24: versionCode 100, Kotlin freeze, the cook-timer changes, inverse slots, the plaintext Play key
(deleted after a byte-for-byte DPAPI check), and `gradle-locked.ps1`: **left as is**. Probed with `powershell -File`:
`--debug`, `-d` and `-v` are silently swallowed; `--info`, `-i`, `--warn`, `-w`, `-o` and `-t` stop with a PowerShell
parameter error; everything else (`--offline`, `--stacktrace`, `-P`, `-D`, `--tests`, `-x`) passes through. Gradle names
the variant in the task (`assembleDebug` vs `assembleRelease`), so unlike Flutter it can never build the wrong
variant: the worst case is a lost log flag or a loud error. Kotlin is frozen, `flutter-locked.ps1` already waits for
orphaned Gradle builds of either project, and an edit would trip the freeze check. Fix it only if a Kotlin hotfix
is ever needed (copy `flutter-locked.ps1`'s `$args` handling, abandoned-lock wait and Ctrl+C cleanup).

## Log

- **2026-11-27 02:38Z** Firebase DEPLOY (Todd typed "deploy all") to recipe-14bb2 via tools\with-deployer.ps1, in order:
  `firestore:rules` (ideas up/down votes with counts checked by the rules; users/{uid}/consents/adapt_v{N}
  create-only with acceptedAt == request.time), `functions:aiRequest` (Adapt verdict adaptable/partly/not, refused
  without the consent record, "partly" pays on Save via kind `adaptsave` + users/{uid}/entitlements/adaptPending,
  verdict in aiModel logs), `functions:deleteAccount` (store-readiness thread's vote-undo fix; App Check still off),
  `hosting` from Recipe\Claude\hosting (Terms: "Automatically adapted or simplified recipes", effective 2026-11-27).
  All "Successful"/"release complete"; no ERROR logs on airequest/deleteaccount after rollout; live /terms/ checked.
  Not deployed: revenueCatWebhook. Pre-deploy live copies: `Recipe\Outputs\firebase-backups\2026-11-27-v22\`
  (+ deleteAccount in `2026-11-27-votes-pre\`). Billing guard: Android builds omit REVENUECAT_ANDROID_KEY until the
  webhook is live.
- **2026-11-27 01:41Z** Firebase DEPLOY (Todd typed "deploy both") to recipe-14bb2 via tools\with-deployer.ps1:
  `functions:aiRequest` (new AI kind `adapt` for 1.0.21 "Adapt to my preferences": config.js AI_KINDS, lib/aiKinds.js
  prompt, lib/model.js stand-in, lib/aiGuards.js claim check) and `firestore:rules` (a signed-in person may get/list
  their OWN feedback docs, uid == auth.uid; still no update/delete; for 1.0.20 "Your feedback"). Both "Successful";
  no aiRequest errors after rollout. Pre-deploy live copies: `Recipe\Outputs\firebase-backups\2026-11-27-adapt-rules\`.
- **2026-11-27 00:47Z** Firebase DEPLOY by the store-readiness thread (Todd's typed OK) to recipe-14bb2: Firestore
  rules; functions aiRequest (includes the 1.0.12 refused-vs-down `details`), getQuota, deleteAccount and joinGroup
  (App Check OFF on both, which fixes the "deleted account came back" refusal on GrapheneOS), hosting. Not deployed:
  revenueCatWebhook (REVENUECAT_WEBHOOK_ENABLED=false). Pre-deploy backups: `Recipe\Outputs\firebase-backups\2026-11-27-deploy\`.
  Still undeployed after it: aiRequest kind `adapt` (1.0.21) and the own-feedback read rule (1.0.20), both waiting
  for Todd's OK.
- **2026-11-24** Phase 0. Created with `flutter create --org digital.bluegrass --project-name coquina --platforms
  android,ios`. Android configured, icons and fonts copied from the Kotlin app, design tokens ported, lints tightened
  (strict casts, strict raw types), `tools\flutter-locked.ps1` written. First locked build ran a *release* build
  (PowerShell ate `--debug`); fixed by dropping the param block; the release guard refused as intended.
- **2026-11-24** Phase 0 review (4 reviewers + a skeptic per finding): 25 findings, 18 confirmed. Fixed: profile id
  could reach the Play id; `install`/`run`/`attach` refused by the lock script; lock fails closed, Ctrl+C stops the
  build, abandoned lock waits for orphans; `android\build\` and `.kotlin\` ignored; licence CRLF; parity tests made
  strict (all ColorScheme slots, pinned Kotlin helpers, spacing parity, fail-not-skip); pure-Dart allowlist. Deferred
  to Phase 5: must-dos 1-5. Rejected by the skeptics: `-x:y` argument mangling (not under `powershell -File`), letter
  spacing scaling, a `.dev` versionCode note, the Food School mockup file name in a comment, log location.
- **2026-11-24** Todd's decisions: versionCode 100; Kotlin frozen (freeze manifest + test, notice in
  `Recipe\CLAUDE.md`); cook-timer changes into Flutter; inverse slots to my recommendation (`schemeFromTokens` takes the
  opposite theme; `inverse_slots_test.dart`, 6 tests incl. a real SnackBar in both themes); plaintext
  `C:\Users\todd\keys\coquina-play.json` deleted after the DPAPI copy matched byte for byte (row updated in
  `Recipe\HANDOVER.md`); `gradle-locked.ps1` left as is (probe results under Open for Todd). Design + architecture
  tests: 32 pass, analyze clean.
- **2026-11-24** Phase 2 importer ported (lean mode, two agents). Accepted deviations to carry into PORTING.md if a
  review agrees: html5lib vs jsoup on broken markup (CR kept/dropped, text merging around foster-parented tags,
  noscript placement: spacing only); `&#xD800;` -> U+FFFD; IDN via NFKC+punycode, not full UTS #46; no OkHttp
  auto-retry of 408/503, Dart network error texts; cancellation by callback; archive's inflater may accept a deflate
  stream ending 1-2 bytes short; HashMap order emulated without treeified buckets; Tandoor inner zip read into memory
  (still budgeted); HTML blocks split by a tokenizer (no foster parenting); no Zip64 extra-field validation; GZIP
  `available()` approximated; big-box memory test checks RSS < 30 MB. Renames: `titleOf`, `descriptionOf`,
  `SafeZip.openFile`, `photoBytesOf`. Small perf fixes in `jsoup.dart` jText and `heuristic_extractor.dart` (100 s ->
  0.7 s on a page of bold words; same output).
