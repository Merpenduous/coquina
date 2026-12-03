// Shopping a store's list on the web (src/shopping.js) must match the phone: it runs the app's own rules
// (coquina-app packages/core/src/grocery/, bundled as build.mjs bundles them; test/core.js).
import assert from 'node:assert/strict';
import { coreTest as test, load, bundle } from './core.js';

const {
  chainOf, SUGGESTED_STORES, storeChoices, searchQuery, searchUrl, StepShop, productFromJson, KrogerMatch, productLine,
  krogerAuthorizeUrl, newWebState, WEB_STATE_PREFIX, krogerTerm, AzureSignIn, azureSignInUrl, KROGER_REDIRECT, krogerRedirect,
} = (await load('shopping.js')) ?? {};
// The app's own step-through module, to hold the website to it.
const coreStepShop = (await bundle("export * from '@coquina/core-src/grocery/stepShop';")) ?? {};

const item = (name, id = name) => ({ id, name, key: name.toLowerCase() });

test('store chains by name, as the phone', () => {
  assert.equal(chainOf('Kroger'), 'kroger');
  assert.equal(chainOf('kroger on main'), 'kroger');
  assert.equal(chainOf('Meijer'), 'meijer');
  assert.equal(chainOf('Walmart Supercenter'), 'walmart');
  assert.equal(chainOf('Costco'), 'other');
  assert.equal(chainOf(''), 'other');
});

test('search words: prep and amounts out, product words kept', () => {
  assert.equal(searchQuery(item('ripe Roma tomatoes, diced')), 'roma tomatoes');
  assert.equal(searchQuery(item('diced tomatoes')), 'diced tomatoes');
  assert.equal(searchQuery(item('ground beef')), 'ground beef');
  assert.equal(searchQuery(item('juice of 1 lemon')), 'lemon');
  assert.equal(searchQuery(item('salt to taste')), 'salt');
  assert.equal(searchQuery(item('fresh (organic) basil')), 'basil');
  assert.equal(searchQuery({ id: 'x', name: '!!!', key: 'mystery' }), 'mystery', 'never blank');
});

test('plain public search links only, %20 for spaces', () => {
  assert.equal(searchUrl('walmart', item('Roma tomatoes')), 'https://www.walmart.com/search?q=roma%20tomatoes');
  assert.equal(searchUrl('meijer', item('Roma tomatoes')), 'https://www.meijer.com/shopping/search.html?text=roma%20tomatoes');
  assert.equal(searchUrl('kroger', item('milk')), 'https://www.kroger.com/search?query=milk');
  assert.equal(searchUrl('other', item('milk')), null);
  assert.equal(searchUrl('walmart', item('half & half')), 'https://www.walmart.com/search?q=half%20%26%20half');
});

test('step-through: added, skip, back, done', () => {
  const stops = ['a', 'b', 'c'].map((id) => ({ item: { id } }));
  let t = StepShop.start();
  t = StepShop.added(t, stops);
  assert.deepEqual([t.index, t.done, [...t.added]], [1, false, ['a']]);
  t = StepShop.skip(t, stops);
  assert.deepEqual([t.index, [...t.added]], [2, ['a']]);
  t = StepShop.added(t, stops);
  assert.equal(t.done, true);
  assert.deepEqual([...t.added], ['a', 'c']);
  t = StepShop.back(t);
  assert.deepEqual([t.done, t.index], [false, 2]);
  t = StepShop.skip(t, stops);
  assert.deepEqual([t.done, [...t.added]], [true, ['a']], 'skipping forgets an earlier "added"');
});

test('Kroger products: price (promo first), size, aisle, stock', () => {
  const p = productFromJson({
    productId: '1', upc: '0001111041700', description: 'Whole Milk', brand: 'Kroger',
    items: [{ size: '1 gal', price: { regular: 3.49, promo: 2.99 }, inventory: { stockLevel: 'HIGH' } }],
    aisleLocations: [{ description: 'Aisle 12', number: '12' }],
  });
  assert.deepEqual(p, { productId: '1', upc: '0001111041700', description: 'Whole Milk', brand: 'Kroger', size: '1 gal', price: 2.99, imageUrl: null, inStock: true, aisle: 'Aisle 12' });
  assert.equal(productLine(p), 'Whole Milk · 1 gal · $2.99 · Aisle 12');
  assert.equal(productFromJson({ upc: '1', description: 'x' }), null);
  assert.equal(productFromJson({ productId: '2', upc: '2', description: 'Eggs', items: [{ inventory: { stockLevel: 'TEMPORARILY_OUT_OF_STOCK' } }] }).inStock, false);
});

test('Kroger best guess: the same rule as the phone', () => {
  assert.equal(KrogerMatch.searchTerm('2 ripe Hass avocados, diced'), 'hass avocado');
  const oil = { description: 'Avocado Oil', inStock: true };
  const hass = { description: 'Hass Avocados', inStock: true };
  assert.equal(KrogerMatch.best('hass avocado', [oil, hass]), hass);
  assert.equal(KrogerMatch.best('saffron', [oil]), null);
});

test('Kroger sign-in from the web: registered redirect, web- state', () => {
  const s = newWebState();
  assert.ok(s.startsWith(WEB_STATE_PREFIX));
  assert.match(s, /^web-[A-Za-z0-9]{32}$/);
  const u = new URL(krogerAuthorizeUrl('cid', s));
  assert.equal(u.origin + u.pathname, 'https://api.kroger.com/v1/connect/oauth2/authorize');
  assert.equal(u.searchParams.get('redirect_uri'), 'https://coquina.cooking/kroger/callback');
  assert.equal(u.searchParams.get('state'), s);
  assert.match(u.searchParams.get('scope'), /cart\.basic:write/);
});

test('Kroger sign-in from the web: the return page is on the address the tab runs on (2026-12-03 domain move)', () => {
  assert.equal(KROGER_REDIRECT, 'https://coquina.cooking/kroger/callback');
  assert.equal(krogerRedirect('https://coquina.cooking'), 'https://coquina.cooking/kroger/callback');
  // A tab still open on the old address hears back on that address (same-origin BroadcastChannel); it stays registered.
  assert.equal(krogerRedirect('https://coquina.classical.coffee'), 'https://coquina.classical.coffee/kroger/callback');
  // Anything else (local, staging, no window) gets the site's own.
  assert.equal(krogerRedirect('http://127.0.0.1:8787'), KROGER_REDIRECT);
  assert.equal(krogerRedirect(undefined), KROGER_REDIRECT);
  assert.equal(krogerRedirect('https://coquina.cooking.evil.example'), KROGER_REDIRECT);
  const u = new URL(krogerAuthorizeUrl('cid', 'web-x', krogerRedirect('https://coquina.classical.coffee')));
  assert.equal(u.searchParams.get('redirect_uri'), 'https://coquina.classical.coffee/kroger/callback');
});

test('Azure Standard: chain, path-segment search URL, offered as a default store', () => {
  assert.equal(chainOf('Azure Standard'), 'azure');
  assert.equal(searchUrl('azure', item('black beans')), 'https://www.azurestandard.com/shop/search/black%20beans');
  assert.equal(searchUrl('azure', item('half & half')), 'https://www.azurestandard.com/shop/search/half%20%26%20half');
  assert.equal(searchUrl('azure', item('jalapeño')), 'https://www.azurestandard.com/shop/search/jalape%C3%B1o');
  assert.equal(searchUrl('azure', { name: 'and/or salt', key: 'x' }), 'https://www.azurestandard.com/shop/search/and%20or%20salt');
  assert.deepEqual([...SUGGESTED_STORES], ['Kroger', 'Meijer', 'Walmart', 'Azure Standard']);
  assert.deepEqual(storeChoices(['Aldi', 'azure standard']), ['Aldi', 'azure standard', 'Kroger', 'Meijer', 'Walmart']);
});

test("the phone's search words: a leading amount is read by the app's parser; the brand goes in front", () => {
  assert.equal(searchQuery(item('2 lb ripe Roma tomatoes, diced')), 'roma tomatoes');
  assert.equal(searchQuery({ id: 'x', name: 'Seasoned salt', key: 'seasoned salt', brand: "Lawry's" }), "lawry's seasoned salt");
  assert.equal(searchUrl('kroger', { id: 'x', name: 'Seasoned salt', key: 'seasoned salt', brand: "Lawry's" }), 'https://www.kroger.com/search?query=lawry%27s%20seasoned%20salt');
  assert.equal(krogerTerm({ name: '2 ripe Hass avocados, diced', brand: null }), 'hass avocado');
  assert.equal(krogerTerm({ name: 'Seasoned salt', brand: "Lawry's" }), "lawry's seasoned salt");
});

test('Azure Standard: sign in first, with a link to Azure\'s sign-in page that goes on to item 1\'s search', () => {
  assert.equal(AzureSignIn.text.webReminder, 'Sign in to Azure Standard first, so items go into your cart.');
  assert.equal(AzureSignIn.text.webLink, 'Sign in to Azure Standard');
  assert.equal(azureSignInUrl(item('Slivered almonds')), 'https://www.azurestandard.com/sign-in?next=%2Fshop%2Fsearch%2Fslivered%2520almonds');
  assert.equal(azureSignInUrl(item('half & half')), 'https://www.azurestandard.com/sign-in?next=%2Fshop%2Fsearch%2Fhalf%2520%2526%2520half');
  assert.equal(azureSignInUrl(undefined), 'https://www.azurestandard.com/sign-in');
  // `next` stays on Azure, and is the search page the step-through itself opens for that item.
  const next = new URL(azureSignInUrl(item('Rolled oats'))).searchParams.get('next');
  assert.equal(`https://www.azurestandard.com${next}`, searchUrl('azure', item('Rolled oats')));
});

test("parity: the website's Azure sign-in link and words are the app's (core AzureSignIn)", () => {
  const core = coreStepShop.AzureSignIn;
  assert.ok(core, 'the core at coquina-core.ref has AzureSignIn (coquina-app#178)');
  // A separate bundle here, so the same fields and answers, not the same object.
  assert.deepEqual(Object.keys(AzureSignIn).sort(), Object.keys(core).sort());
  for (const next of [undefined, 'https://www.azurestandard.com/shop/search/slivered%20almonds', 'https://azurestandard.com/shop/search/a%2Fb?x=1',
    'https://www.azurestandard.com/shop/search/lawry%27s%20seasoned%20salt', 'https://example.com/shop/search/x']) {
    assert.equal(AzureSignIn.signInUrl(next), core.signInUrl(next), String(next));
  }
  assert.deepEqual(AzureSignIn.text, core.text);
});

test("parity: Azure gets the app's search words, the brand only when it is Azure's own", () => {
  const almonds = (brand) => ({ id: 'a', name: 'Slivered almonds', key: 'slivered almonds', brand });
  assert.equal(searchUrl('azure', almonds('Kirkland')), 'https://www.azurestandard.com/shop/search/slivered%20almonds');
  assert.equal(searchUrl('azure', almonds('Azure Market')), 'https://www.azurestandard.com/shop/search/azure%20market%20slivered%20almonds');
  assert.equal(searchUrl('walmart', almonds('Blue Diamond')), 'https://www.walmart.com/search?q=blue%20diamond%20slivered%20almonds');
  for (const b of [null, 'Kirkland', 'Azure Market Organics']) {
    assert.equal(searchUrl('azure', almonds(b)), coreStepShop.AzureSearch.urlForItem({ ...almonds(b), amount: null, unit: null, unitText: null, category: 'OTHER', fromRecipes: [], checked: false }));
  }
});
