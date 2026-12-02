// Shopping a store's list on the retailer's own site (web, 2026-11-30: "make the web site have parity with the app").
// Unit-tested with the core (test/shopping.test.js).
//
// The line the Meijer/Walmart half must not cross (both retailers' terms ban bots, scraping and unofficial endpoints):
// it only ever builds the ordinary public search link a person gets by typing in the site's search box, opened in a
// tab of their own. Nothing reads the retailer's page, nothing is injected or clicked for them, and they sign in to
// the retailer on the retailer's page. Kroger is different: it has a public API with the customer's own permission
// (the krogerToken function).
import { storeChainOf, SUGGESTED_STORES as CORE_SUGGESTED } from '@coquina/core-src/grocery/storeBook';
import { MeijerSearch } from '@coquina/core-src/grocery/meijerSearch';
import { stepShopUrl, StepShop as CoreStepShop } from '@coquina/core-src/grocery/stepShop';
import * as stepShopCore from '@coquina/core-src/grocery/stepShop';
import { KrogerMatch as CoreKrogerMatch, KrogerProducts } from '@coquina/core-src/grocery/krogerMatch';
import { brandedQuery as coreBrandedQuery } from '@coquina/core-src/grocery/brandQuery';
import { KrogerSearch } from '@coquina/core-src/grocery/groceryList';

// The rules are the app's (coquina-app packages/core/src/grocery through coquina-core.ref): store chains, the search
// words (MeijerSearch.query, the brand in front), every retailer's search link, the step-through trip and the Kroger
// best guess. What stays here is the website's own: the sites' display names, the "move to a store" menu, a product's
// one-line summary and the Kroger sign-in from a browser.

/** 'kroger' | 'meijer' | 'walmart' | 'azure' | 'other', from a store's name (the phone's storeChainOf). */
export const chainOf = (storeName) => storeChainOf(String(storeName ?? ''));

export const SITES = Object.freeze({
  kroger: { name: 'Kroger', site: 'kroger.com' },
  meijer: { name: 'Meijer', site: 'meijer.com' },
  walmart: { name: 'Walmart', site: 'walmart.com' },
  // Todd 2026-12-01: "build step through shopping for them". Azure Standard has no public API. No affiliate parameters.
  azure: { name: 'Azure Standard', site: 'azurestandard.com' },
});

/** Stores offered when setting up a store (never added for the person): the phone's SUGGESTED_STORES. */
export const SUGGESTED_STORES = Object.freeze([...CORE_SUGGESTED]);

/** The stores to offer in a "move to a store" menu: the person's own, then the suggested ones they don't have yet. */
export function storeChoices(stores) {
  const have = new Set(stores.map((s) => s.toLowerCase().trim()));
  return [...stores, ...SUGGESTED_STORES.filter((s) => !have.has(s.toLowerCase()))];
}

/** A list document as the core's GroceryItem fields the searches read (name, key, brand). */
const asItem = (g) => ({ ...g, name: String(g?.name ?? ''), key: String(g?.key ?? ''), brand: g?.brand ?? null });

/** Todd (2026-12-01): use the brand in shopping searches ("lawry's seasoned salt"). The phone's brandedQuery. */
export const brandedQuery = (brand, product) => coreBrandedQuery(brand ?? null, String(product ?? ''));

/** The words a store's search gets for an item: its brand (if any) and its product words (MeijerSearch.query). */
export const searchQuery = (item) => MeijerSearch.query(asItem(item));

/** Plain product words for a search box: "Roma tomatoes, diced (about 2)" -> "roma tomatoes". Never blank. */
export const productQuery = (item) => MeijerSearch.productQuery(asItem(item));

/** The Kroger product search's words (the cart guesses), as the phone's KrogerCart.searchTermOf. */
export const krogerTerm = (item) => coreBrandedQuery(item?.brand ?? null, CoreKrogerMatch.searchTerm(String(item?.name ?? '')));

/** The retailer's public search page for one item (%20 for spaces, as the sites themselves use). */
export function searchUrl(chain, item) {
  if (chain === 'kroger') return KrogerSearch.urlForItem(asItem(item));
  if (chain === 'meijer' || chain === 'walmart' || chain === 'azure') return stepShopUrl(chain, asItem(item));
  return null;
}

/** Step-through shopping: a trip through the stops ([{item}]) on Meijer, Walmart or Azure Standard (the phone's
 * StepShop). `added` holds the ids of what the person said they added. */
export const StepShop = CoreStepShop;

// Todd 2026-12-02: "make sure user is logged in" at Azure Standard. The phone checks in its own panel; the website opens
// Azure in the person's own tab, so it can't tell. It says so before the first item, with a link to Azure's sign-in
// page that goes on to item 1's search (the phone's AzureSignIn: the same address and words).
// Stand-in until web/coquina-core.ref reaches coquina-app#178, whose core has AzureSignIn: the same address and words,
// checked against the core by test/shopping.test.js whenever the core has it. Drop it when the ref moves.
const AZURE_SIGN_IN_STAND_IN = Object.freeze({
  signInUrl(next) {
    const m = next === undefined ? null : /^https?:\/\/(?:www\.)?azurestandard\.com(\/[^#]*)/i.exec(String(next).trim());
    return m === null ? 'https://www.azurestandard.com/sign-in' : `https://www.azurestandard.com/sign-in?next=${encodeURIComponent(m[1])}`;
  },
  text: Object.freeze({ webReminder: 'Sign in to Azure Standard first, so items go into your cart.', webLink: 'Sign in to Azure Standard' }),
});
/** Azure Standard's sign-in page and the words before the first item: the core's, or the stand-in above. */
export const AzureSignIn = stepShopCore.AzureSignIn ?? AZURE_SIGN_IN_STAND_IN;
export const azureSignInStandIn = AZURE_SIGN_IN_STAND_IN;

/** Azure's sign-in page, going on to the first item's search once signed in. */
export const azureSignInUrl = (firstItem) => AzureSignIn.signInUrl(firstItem ? searchUrl('azure', firstItem) : undefined);

// ---- Kroger: products and best guesses (the phone's krogerMatch.ts) ----

/** One `data[]` entry of Kroger's GET /v1/products, or null when it lacks the basics. */
export const productFromJson = (j) => (typeof j === 'object' && j !== null && !Array.isArray(j) ? KrogerProducts.fromJson(j) : null);

export const KrogerMatch = CoreKrogerMatch;

/** "Whole Milk · 1 gal · $3.49 · Aisle 12" */
export function productLine(p) {
  return [p.description, p.size, p.price != null ? `$${p.price.toFixed(2)}` : null, p.aisle, p.inStock ? null : 'out of stock']
    .filter(Boolean).join(' · ');
}

// ---- Kroger sign-in on the web ----

export const KROGER_AUTHORIZE = 'https://api.kroger.com/v1/connect/oauth2/authorize';
export const KROGER_REDIRECT = 'https://coquina.classical.coffee/kroger/callback';
export const KROGER_SCOPE = 'cart.basic:write product.compact profile.compact';
/** States the website makes start with this, so the callback page answers the website instead of the phone app. */
export const WEB_STATE_PREFIX = 'web-';

export function krogerAuthorizeUrl(clientId, state) {
  const q = new URLSearchParams({ scope: KROGER_SCOPE, response_type: 'code', client_id: clientId, redirect_uri: KROGER_REDIRECT, state });
  return `${KROGER_AUTHORIZE}?${q.toString()}`;
}

export function newWebState(random = () => crypto.getRandomValues(new Uint32Array(1))[0] / 2 ** 32) {
  const abc = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
  let s = WEB_STATE_PREFIX;
  for (let i = 0; i < 32; i++) s += abc[Math.floor(random() * abc.length)];
  return s;
}
