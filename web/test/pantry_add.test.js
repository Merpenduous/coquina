// Pantry: the Add dialog's Brand / Size / Note and "Add anyway", and the Probably low card, as the app's Pantry tab
// (PantryScreens.tsx PantryItemDialog and its NoteCard). The rules are the app's core (coquina-core.ref; CI clones it
// into web/.core); skipped without it locally.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { importWithCore } from './core_bundle.js';

const P = await importWithCore('src/pantry_core.js');
const skip = P === null ? 'the app core (coquina-core.ref) is not here' : false;

const doc = (id, name, o = {}) => ({ id, name, category: 'SPICES', level: 'FULL', usesSinceRestock: 0, updatedAt: 1, ...o });

test('a new item carries Brand, Size and Note as the app saves them', { skip }, () => {
  const it = P.addedPantryItem('a', { name: '  Seasoned salt ', category: 'SPICES', bars: 5, size: '16oz', brand: " Lawry's ", note: ' top shelf ' }, 7);
  assert.equal(it.name, 'Seasoned salt');
  assert.equal(it.brand, "Lawry's");
  assert.equal(it.quantity, P.PantryPackage.typed('16oz').quantity);
  assert.equal(it.note, 'top shelf');
  assert.equal(it.level, 'FULL');
  const f = P.newPantryFields(it);
  assert.equal(f.brand, "Lawry's");
  assert.equal(f.quantity, it.quantity);
  assert.equal(f.note, 'top shelf');
  assert.equal(f.isDeleted, false);
});

test('empty Brand, Size and Note write nothing extra; a blank name or an unreadable size adds nothing', { skip }, () => {
  const it = P.addedPantryItem('b', { name: 'Cumin', category: null, bars: 3 }, 7);
  assert.equal(it.category, P.SpiceStarter.categoryOf('Cumin'), '"Pick for me" is the app\'s guess');
  assert.equal(it.brand, null);
  assert.equal(it.quantity, null);
  assert.equal(it.note, null);
  const f = P.newPantryFields(it);
  assert.equal('brand' in f, false);
  assert.equal('quantity' in f, false);
  assert.equal(P.addedPantryItem('c', { name: '   ', bars: 5 }, 7), null);
  assert.equal(P.sizeBad('a big jar'), true);
  assert.equal(P.sizeBad('500 g'), false);
  assert.equal(P.sizeBad(''), false);
  assert.equal(P.addedPantryItem('d', { name: 'Rice', bars: 5, size: 'a big jar' }, 7), null);
});

test('a name the pantry has warns (Egg and Eggs are one thing) instead of refusing', { skip }, () => {
  const have = [doc('1', 'Eggs', { category: 'FRIDGE' }), doc('2', 'Cumin')].map(P.asPantryItem);
  assert.equal(P.addDuplicateLine(have, 'egg', 'FRIDGE'), 'You already have Eggs in Fridge.');
  assert.equal(P.addDuplicateLine(have, ' CUMIN ', P.addCategory('CUMIN', '')), 'You already have Cumin in Spices.');
  assert.equal(P.addDuplicateLine(have, 'Paprika', 'SPICES'), null);
  assert.equal(P.addDuplicateLine(have, '', 'SPICES'), null);
  assert.equal(P.PANTRY_ADD_WORDS.addAnyway, 'Add anyway');
});

test('Probably low: used three times since filling, still Full or Half, not drawn down by cooking; lower-cased', { skip }, () => {
  const items = [
    doc('1', 'Rice', { usesSinceRestock: 3, category: 'PANTRY' }),
    doc('2', 'Ketchup', { usesSinceRestock: 5, level: 'HALF', category: 'FRIDGE' }),
    doc('3', 'Pasta', { usesSinceRestock: 1, category: 'PANTRY' }),
    doc('4', 'Beans', { usesSinceRestock: 9, level: 'LOW', category: 'PANTRY' }),
    doc('5', 'Cumin', { usesSinceRestock: 9 }), // spices drain as you cook: the gauge already shows it
  ].map(P.asPantryItem);
  const low = P.pantryView(items, '').probablyLow;
  assert.deepEqual(low.map((i) => i.name).sort(), ['Ketchup', 'Rice']);
  assert.equal(P.probablyLowLine([items[0], items[1]]), 'rice, ketchup. Add to list?');
});

test('a pasted list in Name adds one item per line, each on its own shelf unless picked; ones already there are left out (bug hunt p4)', { skip }, () => {
  const have = [P.asPantryItem(doc('p1', 'Butter', { category: 'FRIDGE' }))];
  let n = 0;
  const got = P.addedPantryItems(() => `n${++n}`, ['Butter', 'Maple syrup', 'Cumin', 'maple syrup'], { category: null, bars: 4 }, 7, have);
  assert.deepEqual(got.items.map((p) => p.name), ['Maple syrup', 'Cumin']);
  assert.equal(got.already, 2);
  assert.notEqual(got.items.find((p) => p.name === 'Cumin').category, 'OTHER');
  const picked = P.addedPantryItems(() => `n${++n}`, ['Rice', 'Beans'], { category: 'PANTRY', bars: 4 }, 7, []);
  assert.deepEqual(picked.items.map((p) => p.category), ['PANTRY', 'PANTRY']);
  assert.equal(P.addedManyLine(2, 1), 'Added 2 to the pantry. 1 was already there.');
  assert.equal(P.addedManyLine(3, 0), 'Added 3 to the pantry.');
});
