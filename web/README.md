# Coquina web (coquina.cooking)

The Coquina recipe box, meal plan and grocery list in a browser, signed in with the same Google / Apple accounts as
the app and reading and writing the **same Firestore documents** (`users/{uid}/recipes|plan|grocery`). Static site +
a small Cloudflare Worker, on Todd's Bluegrass Digital Cloudflare account.

## What it does
- Recipe box: search (titles, tags, ingredients), filters (favorites, meals), sort; recipe page with favorite,
  rating, notes, edit details (title, description, servings, meals, tags), delete (with undo), add to plan, add
  ingredients to the grocery list, print.
- Meal plan: month calendar; drag a meal to another day to move it; drag a recipe from the side list onto a day; a
  day's + adds a recipe, a note or leftovers; a meal's menu changes day / meal or removes it. Undo on moves and removes.
  A long press on a meal (touch), a right-click, the menu key or Shift+F10 opens the app's hold menu: Open recipe (not
  for a meal planned by name), Move to another day, Remove ("Removed Tuesday dinner · Undo"); `src/hold.js`,
  `src/plan_hold.js` (2026-12-02). A long press on a recipe card is Add to day, as the app's long press on a tile (the
  family and group boxes' cards also on right-click / the menu key; My box's right-click keeps the recipe menu).
- Grocery: All plus one list per store name found on items (`store`), picked with the Store choice; add (reads "2 lemons", "1/2 lb ham"), tick =
  bought (`checked`), move to a store, remove, clear bought.
- Cookbook: the recipes planned between two dates, a contents page and one recipe a page, printed with the browser's
  print dialog ("Save as PDF").
- Account: sign out, privacy / terms / delete-account links, delete account (calls the app's `deleteAccount`).
- Advanced features (AI) come to the website too (Todd, 2026-12-02: "AI features should come to the website"; this
  replaces "No advanced features (AI) on the web"). They are the app's, metered the same way: the same `aiRequest` /
  `getQuota` callables and kinds, so the action ledger, the tester cap, the daily limits and the Advanced features
  switches (the person's own, and the family owner's per member) apply exactly as on a phone. Packs are still bought
  in the app. On the website so far: the recipe page's Simplify, Standardize and Adapt, and Tidy up (below).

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

## Added 2026-12-02 (recipe page parity with the app)
- Recipe page: Show simplified / Show original (when the recipe has simplified steps), tap an ingredient to tick it
  off, "Your Avg" make time, "I made this" (+1 times made on your own recipe and the pantry drawn down by the app's core
  PantryDraw; no users/{uid}/cooks doc, which the app writes only for a cook photo), More: Share (Web Share API, else
  copied) and Add tags, Copy to… on your own recipe (family box / friend groups through addToFamilyBox; a Cooking Class
  gets it under the same id, as the app's shareRecipe).
- Edit: photo (resized like the app's photo backup, uploaded to users/{uid}/recipes/{id}/{hash}.jpg, sets photoRef),
  Source, Total, Notes, tag chips; the app's order and words.
- Account: Metric units (this browser; ingredients through the core's IngredientFormatter) and Blocked people.
- Cooking Class recipe of someone else: Report this recipe (reports/{id}) and Block (users/{uid}/blocked/{other});
  blocked people's shared recipes are hidden. Same documents as the app; no rule changes.

## Added 2026-12-02: Tidy up
- `#/tidy` (the **Tidy up** button on a box's pill bar): the app's Tidy up screen, same entries, words and order, on
  the box showing: My box, the family box, a Cooking Class's box (not a Friend Group's: the app doesn't offer it there
  yet). Advanced features: Tidy everything (Clean up, Organize and Simplify at Off / Simplify / Aggressive / Ruthless),
  Organize (Missing details, All, "Organize all new"), Clean up (Select all, "Clean up all new"); "Redo recipes already
  tidied"; a run of more than 50 asks first with the count and the actions it uses; review, Accept all, apply, Undo,
  and Recent changes. Free: Find duplicates (Merge, Merge all, Not duplicates); Tidy pantry is the Pantry page's
  Clean up pantry. Hidden when Advanced features is off (own switch, or a family owner's).
- It is the app's code: `src/tidy_core.js` builds the app's DataContainer (recipe database over sql.js, the asm.js
  build, so no CSP change), its TidyRepository, the Organize / Clean up / Tidy everything controllers, BoxTidy, the AI
  gate and FunctionsAiGateway, from `@coquina/core-src` at `coquina-core.ref`. The asking is the recipe page's client
  (`ai_core.js` makeWebAi, `views/recipe_ai.js` webAi / webAiEverything): one consent sheet, one Advanced features check. The
  per-recipe, per-tool flags (`tidy` field) are the synced ones: My box writes them as the phone's outbox does
  (`OutboxSender` sends what the core queued through `pushFields`); the family box through `markFamilyBoxTidy`, a
  member's edits through `updateFamilyBoxRecipe` (to the owner for approval); a group through the sharer's own copies.
- Tidy up's undo list, "Not duplicates" and a run's saved answers live in this browser (localStorage), per account, as
  they live on the phone. Tests: `test/tidy.test.js` (bundles the core like `build.mjs`; skips without it).
- Tidy everything asks through its own gateway that marks each request `bulk: 'everything'`, as the app's.

## Added 2026-12-02: Clean up pantry
- Pantry: **Clean up pantry** (the button that was Fix categories). The app's own plan (coquina-app
  `packages/core/src/pantry/pantryCleanUp.ts`, bundled into the Pantry chunk through `src/pantry_core.js`): a known brand
  comes off the product's name into Brand ("McCormick Ground Cumin" -> "Ground Cumin", McCormick), a size in the name
  goes to Size, items go on the right shelf, and the same thing listed twice becomes one item with containers. A preview
  lists every change, ticked; untick any; Make N changes saves them through pushFields / deleteDoc (`src/pantry_cleanup.js`),
  with Undo. The brand list is the app's `KNOWN_BRANDS` (firebase/tools/lib/pantry-note-split.js keeps a checked copy).
  `test/pantry_cleanup.test.js` runs the app's shared name cases against the bundled core.

## Added 2026-12-02: one place switcher (Recipes, Plan, Pantry)
- Todd: "recipes, plan, and pantry should all behave identically (just different locations) when toggling between me and
  groups". The Recipes pills (Me, Family, the friend groups, the Cooking Classes) are `views/box_pills.js placePills`
  and sit at the top of Plan and Pantry too; their Me | Family toggles went. ONE choice for the three pages
  (`places.js`: kept for the visit, and as the box shown last in this browser). Each page lists only places that have
  that thing (`place_list.js`, the app's core `library/places.ts`): only the family shares a plan and a pantry. A page
  without the choice shows Me with a quiet note and leaves the choice alone.
- The plan and grocery list follow the choice (`store.js`: `state.space` is the family's only for Family) **without**
  `switchFamily`: Me shows your own plan and list while you stay in the family. The family's wishes, recipe snapshots and
  pantry are read from `state.familyShare` whichever plan shows. The Grocery page's Me | Family sets the same choice.
- Pantry: the search moved out of the header into the body, as on Recipes.
- Account > Recipe box on startup gains **Last used** (the default): the three pages open where you left off.

## Added 2026-12-02: Plan quick add, Open recipe from the plan
- Double-click a day (or its **+ Add**, always shown on touch screens): a search box. Typing searches recipe names; the
  first row is always `Add "<typed text>" to <day>` (a meal with no recipe: kind NOTE with that name); Breakfast / Lunch /
  Dinner pick the meal (the one double-clicked, else Dinner); a recipe goes on that day; Leftovers is still there.
  Your own plan searches My box; the family's searches the family box and My box (`quick_add.js`, the app's core
  `plan/quickAdd.ts` written out until coquina-core.ref passes it; same test cases).
- A planned meal's menu has **Open recipe** (the app could, the website couldn't): your own recipe's page, the family
  box's page for a family-box recipe, or `#/planned/<id>` for another member's recipe on the family plan (its snapshot,
  with Save a copy to My box, as the app's family recipe page).

## Added 2026-12-02: Move my pantry to the family pantry
- Pantry (your own showing, while the family shares a pantry): **Move my pantry to the family pantry**, and with items
  Ctrl-clicked, **Move N to the family pantry** on the selection bar. A confirm says how many and how many the family
  pantry already has; those are combined the way Tidy pantry combines duplicates (counts add up, containers keep their
  amounts, notes, brand and size kept) under the family's id, the rest are added, then they leave yours; Undo puts it all
  back (`pantry_move.js`, the app's core `PantryMoves.planMoveAll` written out until coquina-core.ref passes it).

## Added 2026-12-02: Open to the meal I'm about to cook
- On load, and when the tab comes back after 30+ minutes hidden, during breakfast (6-10), lunch (11-14) or dinner
  (16-20), local time: if today's plan for the place picked has a recipe in that meal, its page opens with a highlighted
  **Start cooking** whose ladle wobbles three times, then stays still. With prefers-reduced-motion it doesn't wobble.
  There's still no Cook mode on the website, so Start cooking jumps to the ingredients. A meal planned by name opens the
  Meal plan on today.
- The rules are the app's core (`plan/mealtime.ts` via coquina-core.ref): the windows, once per meal window per day
  (per browser and account, localStorage), and never when a link or a share opened the page, or while a dialog, a menu
  or typing is under way. `src/mealtime.js` (pure, `test/mealtime.test.js`) and `src/mealtime_live.js`. Account > Meal
  time has the switch (this browser; on by default).

## Added 2026-12-02: one search + Sort + Filters control (Recipes, Pantry, List)
- Todd: "recipes, plan, and pantry should all behave identically (just different locations)". `views/list_controls.js`
  is the control Recipes had (the text box; the Filters button with its count; the panel with Clear all; the count line
  with the Sort), now shared, with the app's words (core `misc/listControls.ts`, as the app's `ui/listControls.tsx`).
- Pantry: the sort pills went into the Sort choice on the count line (By category / A–Z / Brand, saved in this browser
  as before); Filters has a Category section (one or more, any of them).
- Grocery list: the store pills went; the Store choice ("Kroger · 3") sits under the add box, the count line says what
  is left to buy and, on a store's list, has that store's Sort (Your usual path / A-Z / By aisle). Send to Kroger cart,
  step-through shopping and the rest follow the store picked as before. Moving items to a store: the selection bar's
  Move to store (the pills were also drop targets).
- Plan: its recipe side list already had the control; Week / Month stays with the date navigation.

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
wrangler deploy                            # OAuth login todd@bluegrass.digital, CLOUDFLARE_API_TOKEN unset (Bluegrass Digital account)
```

## Live setup (Todd's steps / OKs)
1. A web app registered in recipe-14bb2; its config saved as `config\firebase-web.json`.
2. `coquina.cooking` (and, while it is attached, `coquina.classical.coffee`) in Firebase Auth > Settings > Authorized
   domains.
3. Since 2026-12-03 the site is coquina.cooking, a custom domain of this Worker in the Bluegrass Digital Cloudflare
   account (`wrangler.toml` `account_id`, where the coquina.cooking zone is; CI token `CLOUDFLARE_API_TOKEN_BLUEGRASS`).
   The Worker has no secrets: its only binding is ASSETS (and FIREBASE_PROJECT on staging). The old address,
   coquina.classical.coffee, stays in the classical.coffee account: `legacy/` is a redirect-only Worker deployed there
   over the old "coquina-web" by hand (`.github/workflows/old-host-redirect.yml`). Its pages 301 to coquina.cooking, and
   `/kroger/callback`, `/api/*`, `/__/*` and files are fetched from coquina.cooking (`src/legacy_host.js`;
   `LEGACY_SERVE_HOME = "1"` in `legacy/wrangler.toml` serves the old home page with a 200 instead).
4. Apple on the web: a Services ID with return URL `https://recipe-14bb2.firebaseapp.com/__/auth/handler` at
   developer.apple.com, filled into Firebase Auth > Apple; then `"appleEnabled": true` in the config file.
5. Sign-in opens the provider in its own window on every screen size (`src/firebase.js`), never by redirect: with
   `authDomain` on recipe-14bb2.firebaseapp.com a redirect comes back to the sign-in page in Safari, Chrome and Firefox
   (2026-12-12, a person on an iPhone could not get in; `test/signin_flow.test.js` guards it). Redirect is only safe
   after `authDomain` is set to `coquina.cooking` (the Worker proxies `/__/auth/*`), which first needs
   `https://coquina.cooking/__/auth/handler` in the Google OAuth web client's redirect URIs (checked 2026-12-12: Google
   refuses it today with redirect_uri_mismatch; Apple already accepts it).
6. Web account deletion needs `deleteAccount` deployed without App Check enforcement (owned by the app thread).

## Added 2026-12-02: the public website
Real pages for visitors, search engines and affiliate-program reviewers, readable without JavaScript or a sign-in.
Built by `site/build_site.js` (called from `build.mjs`) into `dist\`; words in `site/content/`, facts in `site/config.js`.
- Addresses: `/` home, `/features`, `/recipes/` + 8 recipes (schema.org Recipe), `/kitchen-notes/` + 7 guides, `/about`,
  `/contact`, `/privacy`, `/terms`, `/delete-account`, `/disclosure`, `sitemap.xml`, `robots.txt`; anything else is the
  404 page (`wrangler.toml` `not_found_handling = "404-page"`).
- `/` is the home page AND the app's shell. `public/boot.js` starts the app (before anything is drawn) for any `#/...`
  address (every app link, the manifest's `start_url` `/#/plan`, `#/digest`), on `/share`, `/family/CODE`, `/join/CODE`
  (the Worker answers those with `/`), when installed (standalone), and in a browser that has signed in before
  (`localStorage` `coquina.web.signedIn`, kept by `app.js`). The app's stylesheets and script sit in
  `<template id="app-head">`, so visitors load none of them. `/app` redirects to `/#/`. Manifest, `/api/*`, `/build.txt`,
  `/kroger/callback` and the CSP are unchanged.
- The privacy policy, terms and delete-account page are published from `hosting/public/<page>/index.html`, the same files
  the phone app links to on recipe-14bb2.web.app, so there is one text.
- Affiliate spots in recipes and notes are written `{{slot:name|words}}`: plain words until a program is approved and its
  link is added to `site/config.js` `AFFILIATES.links` (then a `rel="sponsored"` link). `AFFILIATES.amazon: true` adds
  Amazon's required sentence to `/disclosure`.
- Screenshots on the pages (`public/site/shots/`) are the website's real views with sample data; `public/site/og-coquina.png`
  is the share card. Tests: `test/site.test.js`.
