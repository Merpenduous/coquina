// Brand, size and note as their own fields (Todd 2026-12-01: "Store it properly", "Make it usable", "have a field for
// quantity and another for note"). Must match the phone (coquina-app packages/core/src/pantry/brand.ts, #150).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { pantryMatches, pantryByBrand, pantryAZ, detailLine, groceryDetailLine, textField, NO_BRAND } from '../src/pantry_containers.js';
import { coreTest, load } from './core.js';

const { brandedQuery, searchQuery, searchUrl, krogerTerm } = (await load('shopping.js')) ?? {};
const grocery = await load('grocery_core.js');

const items = [
  { id: '1', name: 'Seasoned salt', brand: "Lawry's" },
  { id: '2', name: 'Garlic salt', brand: "lawry's" },
  { id: '3', name: 'Paprika', brand: 'McCormick' },
  { id: '4', name: 'Cumin', brand: null },
  { id: '5', name: 'Black pepper', brand: 'Badia' },
];

test('pantry search matches the brand as well as the name', () => {
  assert.equal(pantryMatches(items[0], 'lawry'), true);
  assert.deepEqual(pantryAZ(items, 'lawry').map((p) => p.id), ['2', '1']);
  assert.deepEqual(pantryAZ(items, 'cumin').map((p) => p.id), ['4']);
});

test('the Brand sort: by brand A-Z (case ignored), items A-Z inside, "No brand" last', () => {
  assert.deepEqual(pantryByBrand(items, '').map(([b, l]) => [b, l.map((p) => p.name)]), [
    ['Badia', ['Black pepper']],
    ["Lawry's", ['Garlic salt', 'Seasoned salt']],
    ['McCormick', ['Paprika']],
    [NO_BRAND, ['Cumin']],
  ]);
  assert.deepEqual(pantryByBrand(items, 'salt').map(([b]) => b), ["Lawry's"]);
});

test('the card line: "Brand · Size" from the fields; an item not moved yet shows its note as before', () => {
  assert.equal(detailLine({ brand: "Lawry's", quantity: '8 oz', note: 'top shelf' }), "Lawry's · 8 oz");
  assert.equal(detailLine({ brand: null, quantity: '1.7 oz', note: null }), '1.7 oz');
  assert.equal(detailLine({ brand: null, quantity: null, note: "8 oz pack · Lawry's" }), "Lawry's · 8 oz");
  assert.equal(groceryDetailLine({ brand: "Lawry's", note: 'the big one' }), "Lawry's · the big one");
  assert.equal(groceryDetailLine({}), '');
  assert.equal(textField('  Morton '), 'Morton');
  assert.equal(textField(42), null);
});

coreTest('shopping searches put the brand in front; the product alone without one', () => {
  const branded = { id: 'a', name: 'Seasoned salt', key: 'seasoned salt', brand: "Lawry's" };
  const plain = { id: 'b', name: 'Seasoned salt', key: 'seasoned salt' };
  assert.equal(searchQuery(branded), "lawry's seasoned salt");
  assert.equal(searchQuery(plain), 'seasoned salt');
  // The app's link encodes the apostrophe (Java's URLEncoder), as the phone opens it.
  assert.equal(searchUrl('meijer', branded), 'https://www.meijer.com/shopping/search.html?text=lawry%27s%20seasoned%20salt');
  assert.equal(searchUrl('walmart', plain), 'https://www.walmart.com/search?q=seasoned%20salt');
  assert.equal(krogerTerm(branded), "lawry's seasoned salt");
  assert.equal(krogerTerm(plain), 'seasoned salt');
  assert.equal(brandedQuery("Lawry's", "lawry's seasoned salt"), "lawry's seasoned salt");
  assert.equal(brandedQuery('  ', 'salt'), 'salt');
});

coreTest('a new grocery line carries the brand only when set', () => {
  const line = (brand) => grocery.itemFields(grocery.itemFromPantry({ id: 'p', name: 'Seasoned salt', brand }), 1);
  assert.equal(line("Lawry's").brand, "Lawry's");
  assert.equal('brand' in line(null), false);
});
