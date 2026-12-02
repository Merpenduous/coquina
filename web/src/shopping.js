// Shopping a store's list on the retailer's own site (web, 2026-11-30: "make the web site have parity with the app").
// Pure, so it is unit-tested (test/shopping.test.js). The phone's versions are coquina-app packages/core/src/grocery/
// storeBook.ts (storeChainOf), meijerSearch.ts (the search words), stepShop.ts (Walmart + the trip) and krogerMatch.ts.
//
// The line the Meijer/Walmart half must not cross (both retailers' terms ban bots, scraping and unofficial endpoints):
// it only ever builds the ordinary public search link a person gets by typing in the site's search box, opened in a
// tab of their own. Nothing reads the retailer's page, nothing is injected or clicked for them, and they sign in to
// the retailer on the retailer's page. Kroger is different: it has a public API with the customer's own permission
// (the krogerToken function).

/** 'kroger' | 'meijer' | 'walmart' | 'azure' | 'other', from a store's name (the phone's storeChainOf). */
export function chainOf(storeName) {
  const n = String(storeName || '').toLowerCase();
  if (n.includes('kroger')) return 'kroger';
  if (n.includes('meijer')) return 'meijer';
  if (n.includes('walmart')) return 'walmart';
  if (n.includes('azure standard') || n.includes('azurestandard')) return 'azure';
  return 'other';
}

export const SITES = Object.freeze({
  kroger: { name: 'Kroger', site: 'kroger.com', url: 'https://www.kroger.com/search?query=' },
  meijer: { name: 'Meijer', site: 'meijer.com', url: 'https://www.meijer.com/shopping/search.html?text=' },
  walmart: { name: 'Walmart', site: 'walmart.com', url: 'https://www.walmart.com/search?q=' },
  // Todd 2026-12-01: "build step through shopping for them". Azure Standard has no public API; the query is a path
  // segment (`/shop/search/black%20beans`), so slashes and ampersands must be encoded. No affiliate parameters.
  azure: { name: 'Azure Standard', site: 'azurestandard.com', url: 'https://www.azurestandard.com/shop/search/' },
});

/** Stores offered when setting up a store (never added for the person). Todd 2026-12-01: "show Azure Standard as one of
 * the default stores to add". Same list as the phone's SUGGESTED_STORES. */
export const SUGGESTED_STORES = Object.freeze(['Kroger', 'Meijer', 'Walmart', 'Azure Standard']);

/** The stores to offer in a "move to a store" menu: the person's own, then the suggested ones they don't have yet. */
export function storeChoices(stores) {
  const have = new Set(stores.map((s) => s.toLowerCase().trim()));
  return [...stores, ...SUGGESTED_STORES.filter((s) => !have.has(s.toLowerCase()))];
}

// Words that describe preparation or size, not the product (meijerSearch.ts PREP_WORDS). Product words ("ground"
// beef, "shredded" cheese) are kept.
const PREP = new Set(['large', 'small', 'medium', 'extra-large', 'jumbo', 'ripe', 'fresh', 'freshly', 'chopped',
  'minced', 'diced', 'sliced', 'softened', 'melted', 'cold', 'warm', 'room-temperature', 'finely', 'roughly',
  'coarsely', 'thinly', 'peeled', 'seeded', 'deseeded', 'cored', 'pitted', 'packed', 'lightly', 'firmly', 'beaten',
  'whisked', 'divided', 'halved', 'quartered', 'cubed', 'trimmed', 'rinsed', 'drained', 'patted', 'heaping', 'scant',
  'level', 'optional', 'about', 'approximately', 'torn', 'plus', 'more']);
const LEADING = new Set(['of', 'a', 'an', 'the', 'some']);
const TRAILING = new Set(['or', 'and', 'of', 'for', 'to', 'with']);
const PHRASES = ['at room temperature', 'room temperature', 'or to taste', 'to taste', 'as needed', 'for serving',
  'for garnish', 'for frying', 'for greasing', 'if desired', 'plus more', 'or more'];
const HEADS = ['tomato', 'almond', 'olive'];

/**
 * Todd (2026-12-01): use the brand in shopping searches. "brand product" when the item has a brand ("lawry's seasoned
 * salt"), the product alone otherwise; the brand is left off when the product words already hold it. The phone's
 * grocery/brandQuery.ts brandedQuery. No second search without the brand: none had a fallback before.
 */
export function brandedQuery(brand, product) {
  const b = String(brand ?? '').replace(/\s+/g, ' ').trim();
  const q = String(product ?? '').replace(/\s+/g, ' ').trim();
  if (!b) return q;
  const lb = b.toLowerCase();
  if (q.toLowerCase().includes(lb)) return q;
  return q ? `${lb} ${q}` : lb;
}

/** The words a store's search gets for an item: its brand (if any) and its product words. */
export const searchQuery = (item) => brandedQuery(item?.brand, productQuery(item));

/** The Kroger product search's words (the cart guesses): the brand (if any) and krogerMatch's four product words. */
export const krogerTerm = (item) => brandedQuery(item?.brand, KrogerMatch.searchTerm(item?.name ?? '') || productQuery(item));

/** Plain product words for a search box: "Roma tomatoes, diced (about 2)" -> "roma tomatoes". Never blank. */
export function productQuery(item) {
  let s = String(item?.name || '').replace(/ /g, ' ').toLowerCase();
  s = s.replace(/\([^)]*\)?/g, ' ').split(',')[0].split(';')[0];
  for (const p of PHRASES) s = s.replace(new RegExp(`\\b${p}\\b`, 'g'), ' ');
  s = s.replace(/^\s*(?:juice|zest)(?:\s+and\s+(?:juice|zest))?\s+of\s+(?:\d+\s+|one\s+|a\s+|half\s+(?:a\s+)?)?/, '');
  s = s.replace(/[^a-z0-9à-ÿ&'\- ]/g, ' ');
  const raw = s.split(/\s+/).map((w) => w.replace(/^[-']+|[-']+$/g, '')).filter(Boolean);
  const words = raw.filter((w, i) => !PREP.has(w) || (i + 1 < raw.length && HEADS.some((h) => raw[i + 1].startsWith(h))));
  while (words.length && LEADING.has(words[0])) words.shift();
  while (words.length && TRAILING.has(words[words.length - 1])) words.pop();
  const q = words.join(' ');
  return q || String(item?.key || '').trim() || String(item?.name || '').trim().toLowerCase();
}

/** The retailer's public search page for one item (%20 for spaces, as the sites themselves use). */
export function searchUrl(chain, item) {
  const site = SITES[chain];
  if (!site) return null;
  return site.url + encodeURIComponent(searchQuery(item));
}

/** Step-through shopping: a trip through [items] on Meijer, Walmart or Azure Standard (stepShop.ts). `added` = what the person said. */
export const StepShop = {
  start: () => ({ index: 0, added: new Set(), done: false }),
  added(trip, n, id) {
    if (trip.done || trip.index >= n) return trip;
    const added = new Set(trip.added); added.add(id);
    return StepShop.next({ ...trip, added }, n);
  },
  skip(trip, n, id) {
    if (trip.done || trip.index >= n) return trip;
    const added = new Set(trip.added); added.delete(id);
    return StepShop.next({ ...trip, added }, n);
  },
  next: (trip, n) => (trip.index + 1 >= n ? { ...trip, index: Math.max(n - 1, 0), done: true } : { ...trip, index: trip.index + 1 }),
  back: (trip) => (trip.done ? { ...trip, done: false } : { ...trip, index: Math.max(trip.index - 1, 0) }),
};

// ---- Kroger: products and best guesses (krogerMatch.ts) ----

const isMap = (v) => typeof v === 'object' && v !== null && !Array.isArray(v);

/** One `data[]` entry of Kroger's GET /v1/products, or null when it lacks the basics. */
export function productFromJson(j) {
  if (!isMap(j) || typeof j.productId !== 'string' || typeof j.upc !== 'string' || typeof j.description !== 'string') return null;
  let size = null; let price = null; let inStock = true; let aisle = null;
  const it = Array.isArray(j.items) && isMap(j.items[0]) ? j.items[0] : null;
  if (it) {
    if (typeof it.size === 'string' && it.size.trim()) size = it.size.trim();
    if (isMap(it.price)) {
      const { promo, regular } = it.price;
      price = typeof promo === 'number' && promo > 0 ? promo : typeof regular === 'number' ? regular : null;
    }
    if (isMap(it.inventory) && it.inventory.stockLevel === 'TEMPORARILY_OUT_OF_STOCK') inStock = false;
  }
  const a = Array.isArray(j.aisleLocations) && isMap(j.aisleLocations[0]) ? j.aisleLocations[0] : null;
  if (a) {
    if (typeof a.description === 'string' && a.description.trim()) aisle = a.description.trim();
    else if (typeof a.number === 'string' && a.number.trim()) aisle = `Aisle ${a.number.trim()}`;
  }
  const brand = typeof j.brand === 'string' && j.brand.trim() ? j.brand.trim() : null;
  return { productId: j.productId, upc: j.upc, description: j.description, brand, size, price, inStock, aisle };
}

const DROP = new Set(['fresh', 'freshly', 'chopped', 'diced', 'minced', 'sliced', 'large', 'small', 'medium', 'ripe',
  'boneless', 'skinless', 'to', 'taste', 'of', 'and', 'or', 'a', 'an', 'the', 'for', 'about', 'optional', 'divided',
  'packed', 'softened', 'melted', 'room', 'temperature', 'cold', 'warm', 'finely', 'roughly', 'peeled', 'ground',
  'lb', 'pound', 'oz', 'ounce', 'cup', 'tbsp', 'tablespoon', 'tsp', 'teaspoon', 'g', 'kg', 'ml', 'l', 'clove', 'pinch',
  'dash', 'pkg', 'package', 'can', 'jar', 'quart', 'pint', 'gallon']);

function singular(w) {
  if (w.length > 4 && w.endsWith('ies')) return `${w.slice(0, -3)}y`;
  if (w.length > 4 && (w.endsWith('oes') || w.endsWith('ches') || w.endsWith('shes'))) return w.slice(0, -2);
  if (w.length > 3 && w.endsWith('s') && !w.endsWith('ss')) return w.slice(0, -1);
  return w;
}
const words = (s) => String(s).toLowerCase().replace(/[^a-z0-9 ]/g, ' ').split(/\s+/).filter(Boolean).map(singular);

export const KrogerMatch = {
  /** "2 ripe Hass avocados, diced" -> "hass avocado" (at most four words). */
  searchTerm(name) {
    const kept = words(String(name).split(',')[0]).filter((w) => !DROP.has(w) && !/^[0-9]+$/.test(w));
    return (kept.length > 4 ? kept.slice(kept.length - 4) : kept).join(' ');
  },
  /** 0..1: the share of the term's words in the product (the last word counts double), halved when out of stock. */
  score(term, p) {
    const t = words(term);
    if (!t.length) return 0;
    const d = new Set(words(`${p.brand ?? ''} ${p.description}`));
    let got = 0; let total = 0;
    t.forEach((w, i) => { const weight = i === t.length - 1 ? 2 : 1; total += weight; if (d.has(w)) got += weight; });
    return (got / total) * (p.inStock ? 1 : 0.5);
  },
  /** The best guess, or null below [minimum]. Ties keep Kroger's own order. */
  best(term, results, minimum = 0.5) {
    let top = null; let topScore = -1;
    for (const p of results) { const s = KrogerMatch.score(term, p); if (s > topScore) { top = p; topScore = s; } }
    return topScore >= minimum ? top : null;
  },
};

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
