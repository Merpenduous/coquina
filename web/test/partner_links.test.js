// "Shopping partner links" on the website (Todd 2026-12-03): every store link the site builds goes through the app's
// partner-link wrapper (coquina-app packages/core/src/shop/partnerLinks.ts), the switch follows the account doc the app
// writes, and Walmart links for items from a recipe that mentions alcohol are plain.
import assert from 'node:assert/strict';
import { coreTest as test, load, bundle } from './core.js';

const { searchUrl, searchLinkFor, setShopLinkContext, partnerLinksFrom, itemTouchesAlcohol, partnerNote, PartnerLinkWords, azureSignInUrl } =
  (await load('shopping.js')) ?? {};
const core = (await bundle("export * from '@coquina/core-src/shop/partnerLinks';")) ?? {};

const item = (name, extra = {}) => ({ id: name, name, key: name.toLowerCase(), ...extra });

test('the switch: the account field while signed in (the app writes the same), else this browser; default on', () => {
  assert.equal(partnerLinksFrom(null, false, undefined), true);
  assert.equal(partnerLinksFrom(null, false, false), false);
  assert.equal(partnerLinksFrom({ partnerLinks: false }, true, true), false);
  assert.equal(partnerLinksFrom({ partnerLinks: true }, true, false), true);
  assert.equal(partnerLinksFrom({ enabled: true, off: '' }, true, false), false, 'no choice on the account yet: this browser');
  assert.equal(partnerLinksFrom({ partnerLinks: false }, false, true), true, 'signed out: the account is not read');
});

test('store links go through the wrapper, on and off (plain search pages today, never tagged)', () => {
  for (const enabled of [true, false]) {
    const ctx = { enabled };
    assert.deepEqual(searchLinkFor('walmart', item('Roma tomatoes'), ctx), { url: 'https://www.walmart.com/search?q=roma%20tomatoes', tagged: false });
    assert.equal(searchUrl('kroger', item('milk'), ctx), 'https://www.kroger.com/search?query=milk');
    assert.equal(searchUrl('meijer', item('eggs'), ctx), 'https://www.meijer.com/shopping/search.html?text=eggs');
    assert.equal(searchUrl('azure', item('black beans'), ctx), 'https://www.azurestandard.com/shop/search/black%20beans');
    assert.equal(searchUrl('other', item('milk'), ctx), null);
  }
  assert.equal(partnerNote([searchLinkFor('walmart', item('rice'), { enabled: true })]), null, 'no "Partner link" note today');
  for (const p of Object.values(core.PARTNER_PROGRAMS)) assert.equal(p, null);
});

test('the live context set by the shop view is what links use by default', () => {
  const asked = [];
  setShopLinkContext(() => ({ enabled: false, alcohol: (g) => (asked.push(g.name), false) }));
  assert.equal(searchUrl('walmart', item('flour')), 'https://www.walmart.com/search?q=flour');
  assert.deepEqual(asked, ['flour']);
  assert.match(azureSignInUrl(item('black beans')), /^https:\/\/www\.azurestandard\.com\/sign-in\?next=%2Fshop%2Fsearch%2Fblack%2520beans$/);
  setShopLinkContext(() => ({ enabled: true }));
});

test('the alcohol rule reads website recipe documents', () => {
  const recipes = [
    { title: 'Mushroom risotto', ingredients: [{ raw: '1 cup arborio rice' }, { raw: '1/2 cup dry white wine' }], steps: [{ text: 'Stir.' }] },
    { title: 'Green salad', ingredients: [{ raw: 'lettuce' }], steps: [] },
    { title: 'Vanilla cake', ingredients: [{ raw: '1 tsp vanilla extract' }], steps: [] },
  ];
  assert.equal(itemTouchesAlcohol(item('shallots', { fromRecipes: ['Mushroom risotto'] }), recipes), true);
  assert.equal(itemTouchesAlcohol(item('lettuce', { fromRecipes: ['Green salad'] }), recipes), false);
  assert.equal(itemTouchesAlcohol(item('flour', { fromRecipes: ['Vanilla cake'] }), recipes), false);
  assert.equal(itemTouchesAlcohol(item('dry sherry'), []), true);
});

test('the same words as the app', () => {
  assert.equal(PartnerLinkWords.label, 'Shopping partner links');
  assert.equal(PartnerLinkWords.note, "When on, some store links may include a Coquina partner tag. It doesn't change your price. Turn off for plain links with no partner tags or partner cookies.");
  assert.doesNotMatch(PartnerLinkWords.note, /unlimited/i);
});
