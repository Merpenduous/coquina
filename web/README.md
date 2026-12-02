# Coquina web (coquina.classical.coffee)

The Coquina recipe box, meal plan and grocery list in a browser, signed in with the same Google / Apple accounts as
the app and reading and writing the **same Firestore documents** (`users/{uid}/recipes|plan|grocery`). Static site +
a small Cloudflare Worker, on Todd's Bluegrass Digital Cloudflare account.

## What it does
- Recipe box: search (titles, tags, ingredients), filters (favorites, meals), sort; recipe page with favorite,
  rating, notes, edit details (title, description, servings, meals, tags), delete (with undo), add to plan, add
  ingredients to the grocery list, print.
- Meal plan: month calendar; drag a meal to another day to move it; drag a recipe from the side list onto a day; a
  day's + adds a recipe, a note or leftovers; a meal's menu changes day / meal or removes it. Undo on moves and removes.
- Grocery: All plus one list per store name found on items (`store`); add (reads "2 lemons", "1/2 lb ham"), tick =
  bought (`checked`), move to a store, remove, clear bought.
- Cookbook: the recipes planned between two dates, a contents page and one recipe a page, printed with the browser's
  print dialog ("Save as PDF").
- Account: sign out, privacy / terms / delete-account links, delete account (calls the app's `deleteAccount`).
- **No advanced features (AI) on the web.** They stay in the app, sold as packs.

## Added 2026-11-27
- Cookbook cover designer: title, subtitle, byline, dedication page, 7 color themes, 5 layouts, patterns, title
  lettering, a little picture, cover photo (from a recipe, or uploaded and kept only in this browser), contents / photos /
  notes / sources / days toggles, Letter or A4. The design is saved per account in localStorage (not Firestore).
- Meal plan: Week / Month views (week by default on phones); clicking a meal shows only the four meal buttons and a tap
  changes it (Todd's request), × removes; drag moves, Ctrl / Option-drag copies; "Add this week's meals to the grocery
  list" (sources `plan:<entry id>`, like the app's Make list).
- Add a recipe: typed in, or from a recipe page's link (`/api/import` in the Worker reads its schema.org JSON-LD; needs a
  Firebase ID token; honest user agent, so sites that block bots say so and the person pastes instead). Full recipe edit
  (unchanged ingredient / step lines keep the app's original objects), servings scaling (no cook mode on the website: Todd, 2026-12-01).
- Grocery: edit an item (text + aisle), print the list. Offline notice, error toasts, "/" to search, web app manifest.
- Family (behind `"familyEnabled": true` in config\firebase-web.json, OFF in production until the family rules and
  callables are deployed): Family page (start, invite code/link, join by code or /family/CODE link, members, remove,
  leave, rename, merge-my-plan offer), shared plan / grocery / Meal wishes under families/{fid}/ when entitled, "Sounds
  good" on recipe pages, drag a wish onto a day. Model: coquina_flutter\.claude\handover.md "Family data model for web".
- Local testing runs on its OWN emulators (emulator\firebase.json: auth 9299, firestore 8280, storage 9399) so it never
  collides with the app thread's emulators; copy ..\firebase\*.rules into emulator\ first. `tools\seed-family.mjs`.

## Added 2026-12-02
- Pantry: **Clean up pantry** (the button that was Fix categories). The app's own plan (coquina-app
  `packages/core/src/pantry/pantryCleanUp.ts`, bundled into the Pantry chunk through `src/pantry_core.js`): a known brand
  comes off the product's name into Brand ("McCormick Ground Cumin" -> "Ground Cumin", McCormick), a size in the name
  goes to Size, items go on the right shelf, and the same thing listed twice becomes one item with containers. A preview
  lists every change, ticked; untick any; Make N changes saves them through pushFields / deleteDoc (`src/pantry_cleanup.js`),
  with Undo. The brand list is the app's `KNOWN_BRANDS` (firebase/tools/lib/pantry-note-split.js keeps a checked copy).
  While `coquina-core.ref` predates pantryCleanUp.ts (coquina-app#162), build.mjs puts an empty stand-in there
  (`src/core_pending.js`, PENDING_CORE) and the page keeps the older Fix categories button; bump the ref to get Clean
  up pantry, then drop the stand-in and fixCategories. `test/pantry_cleanup.test.js` runs the app's shared name cases
  against the bundled core (skipped while the ref predates it).

## The data contract (do not drift from the app)
Writes follow the phone's sync exactly (`coquina_flutter/lib/services/sync/firestore_field_sync.dart`): one
transaction per document, each changed field stamped in `_ts`, `set(..., {merge: true})`, deletes as `isDeleted:
true` tombstones, new documents with every field of the model (defaults included, minus `id`). The web stamps a field
`max(now, server stamp + 1)` so a person's action is the newest write even if a phone's clock runs ahead.
Field shapes: `coquina_flutter/lib/domain/model/models.dart` (Recipe, PlanEntry, GroceryItem). Pure helpers in
`src/model.js` are unit-tested (`npm test`). The web writes recipe fields the person edits; ingredients / steps only when their text changed, keeping
unchanged lines' original objects (and clearing simplifiedSteps when steps change).
No Firestore / Storage rule or function changes are needed: `users/{uid}/**` is the owner's.

## Build, test, deploy
```powershell
npm install
npm test                                   # model unit tests
node build.mjs --emulator                  # local build against the emulators
# emulators: from ..\firebase:  firebase emulators:start --only auth,firestore,storage --project demo-coquina
wrangler dev --port 8787 --ip 127.0.0.1 --var LOCAL_DEV:1    # http://127.0.0.1:8787
node tools\seed-emulator.mjs <uid>         # sample recipes / plan / list in the EMULATOR only
node build.mjs                             # production build: needs config\firebase-web.json (gitignored)
wrangler deploy                            # OAuth login todd@bluegrass.digital, CLOUDFLARE_API_TOKEN unset
```

## Live setup (Todd's steps / OKs)
1. A web app registered in recipe-14bb2; its config saved as `config\firebase-web.json`.
2. `coquina.classical.coffee` in Firebase Auth > Settings > Authorized domains.
3. The `classical.coffee` zone on the same Cloudflare account as the Worker (for the custom domain).
4. Apple on the web: a Services ID with return URL `https://recipe-14bb2.firebaseapp.com/__/auth/handler` at
   developer.apple.com, filled into Firebase Auth > Apple; then `"appleEnabled": true` in the config file.
5. Optional, for Safari / blocked third-party storage: set `authDomain` to `coquina.classical.coffee` (the Worker
   proxies `/__/auth/*`) and add `https://coquina.classical.coffee/__/auth/handler` to the Google OAuth web client's
   redirect URIs (and the Apple Services ID's return URLs).
6. Web account deletion needs `deleteAccount` deployed without App Check enforcement (owned by the app thread).
