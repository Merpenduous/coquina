// Shopping mode on the List (Todd 2026-12-03: "on grocery list, can you add something similar to the ladle where it's
// basically actively shopping for stuff? if someone adds something while you are shopping (regardless of store) it
// puts a huge popup on the screen and says <family member> added X"). The rules are the phone's own: coquina-app
// packages/core/src/grocery/shoppingMode.ts, through coquina-core.ref (build.mjs resolves `@coquina/core-src/`), with
// the same tests (test/shopping_mode.test.js). No DOM, no Firebase: the live half is shopping_live.js, the List's cart,
// bar and rows views/grocery.js. The live half hands AddWatch plain lines (shopping_live.js lineOf).
export {
  SHOPPING_MAX_MS, SHOPPING_AWAY_MS, SHOPPING_SETTLE_MS, ShoppingWords, Shopping, AddWatch, firstName, itemsText, whoText, AddPopup,
} from '@coquina/core-src/grocery/shoppingMode';
