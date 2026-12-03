// Todd (2026-12-03): "groceries bought from family list go to family pantry". On the website as on the phone (the
// app's core listPantry and GroceryController.setChecked): a check-off on the family's list fills the family's pantry
// (families/{fid}/pantry), on the person's own list their own (users/{uid}/pantry); checking it back on undoes it in the
// pantry the check-off filled, whichever list shows by then. Every check-off on the List (the row's tick, Shopping mode's
// rows, Mark bought, Kroger's sent items) goes through views/grocery.js setChecked, which writes what this answers.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { boughtPantryWrite, listPantryDocs, listPantryOwner } from '../src/list_pantry.js';
import { coreTest, load } from './core.js';

const web = (await load('grocery_core.js')) ?? {};

const FAMILY = 'families/fam1';
const doc = (id, name, more = {}) => ({ id, name, level: 'FULL', fraction: 1, category: 'OTHER', isDeleted: false, ...more });
const docs = (...ds) => new Map(ds.map((d) => [d.id, d]));
/** store.js state: the family's list showing (space = the family share), or the person's own. */
const state = (familyList, { me = [], family = [], share = FAMILY } = {}) => ({
  space: familyList ? share : 'users/u1',
  familyShare: share,
  pantry: docs(...me),
  familyPantry: docs(...family),
});
const line = (id, name) => ({ id, key: name.toLowerCase(), name, manual: true, checked: false });
let n = 0;
const newId = () => `new${++n}`;

test('whose pantry the List writes: the family share for the family list, the uid for the own list', () => {
  assert.equal(listPantryOwner(state(true), 'u1'), FAMILY);
  assert.equal(listPantryOwner(state(false), 'u1'), 'u1');
  // No family share (not entitled): the list is the person's own.
  assert.equal(listPantryOwner({ space: 'users/u1', familyShare: null }, 'u1'), 'u1');
  assert.equal(listPantryOwner(state(false), null), null);
  // The same place as "At home" reads.
  const s = state(true, { me: [doc('m', 'Milk')], family: [doc('f', 'Eggs')] });
  assert.deepEqual([...listPantryDocs(s).keys()], ['f']);
});

/** A restock stand-in: records which pantry docs it was given. */
const spy = () => {
  const seen = [];
  const fn = (pantryDocs, g) => {
    seen.push(pantryDocs.map((d) => d.id));
    return { write: { id: `p-${g.id}`, fields: { name: g.name, level: 'FULL' }, create: true }, undo: { id: `p-${g.id}`, fields: { isDeleted: true } } };
  };
  return { seen, fn };
};

test('a check-off on the family list goes to the family pantry; the check-back undoes there', () => {
  const r = spy();
  const restocked = new Map();
  const s = state(true, { me: [doc('m', 'Milk')], family: [doc('f', 'Eggs')] });
  const w = boughtPantryWrite(s, 'u1', line('g1', 'Milk'), true, restocked, r.fn, 5, newId);
  assert.deepEqual(w, { owner: FAMILY, id: 'p-g1', fields: { name: 'Milk', level: 'FULL' } });
  assert.deepEqual(r.seen, [['f']], 'restocked against the family pantry, not the own');
  const back = boughtPantryWrite(s, 'u1', line('g1', 'Milk'), false, restocked, r.fn, 6, newId);
  assert.deepEqual(back, { owner: FAMILY, id: 'p-g1', fields: { isDeleted: true } });
  assert.equal(restocked.size, 0);
  assert.equal(boughtPantryWrite(s, 'u1', line('g1', 'Milk'), false, restocked, r.fn, 7, newId), null, 'nothing more to undo');
});

test('a check-off on the own list goes to the own pantry, never the family one', () => {
  const r = spy();
  const restocked = new Map();
  const s = state(false, { me: [doc('m', 'Milk')], family: [doc('f', 'Eggs')] });
  const w = boughtPantryWrite(s, 'u1', line('g1', 'Milk'), true, restocked, r.fn, 5, newId);
  assert.equal(w.owner, 'u1');
  assert.deepEqual(r.seen, [['m']]);
  assert.equal(boughtPantryWrite(s, 'u1', line('g1', 'Milk'), false, restocked, r.fn, 6, newId).owner, 'u1');
});

test('the check-back undoes in the pantry the check-off filled, even after the list switched place', () => {
  const r = spy();
  const restocked = new Map();
  const g = line('g1', 'Milk');
  boughtPantryWrite(state(true), 'u1', g, true, restocked, r.fn, 5, newId);
  const back = boughtPantryWrite(state(false), 'u1', g, false, restocked, r.fn, 6, newId);
  assert.equal(back.owner, FAMILY);
});

test('signed out: nothing is written', () => {
  const r = spy();
  assert.equal(boughtPantryWrite(state(true), null, line('g1', 'Milk'), true, new Map(), r.fn, 5, newId), null);
  assert.deepEqual(r.seen, []);
});

coreTest('with the core restock: the family list fills the family pantry item (or adds one to an empty family pantry)', () => {
  const restocked = new Map();
  // The family pantry has Eggs low; the own pantry has Eggs low too: only the family one is filled.
  const s = state(true, { me: [doc('m-eggs', 'Eggs', { level: 'LOW', fraction: 0.2 })], family: [doc('f-eggs', 'Eggs', { level: 'LOW', fraction: 0.2 })] });
  const eggs = boughtPantryWrite(s, 'u1', line('g1', 'Eggs'), true, restocked, web.restockFor, 5, newId);
  assert.equal(eggs.owner, FAMILY);
  assert.equal(eggs.id, 'f-eggs');
  assert.equal(eggs.fields.level, 'FULL');
  const back = boughtPantryWrite(s, 'u1', line('g1', 'Eggs'), false, restocked, web.restockFor, 6, newId);
  assert.deepEqual({ owner: back.owner, id: back.id, level: back.fields.level }, { owner: FAMILY, id: 'f-eggs', level: 'LOW' });

  // An empty family pantry: the check-off adds the item there (it becomes non-empty).
  const empty = state(true, { me: [doc('m-milk', 'Milk', { level: 'LOW', fraction: 0.2 })] });
  const milk = boughtPantryWrite(empty, 'u1', line('g2', 'Milk'), true, restocked, web.restockFor, 7, newId);
  assert.equal(milk.owner, FAMILY);
  assert.notEqual(milk.id, 'm-milk');
  assert.equal(milk.fields.name, 'Milk');
  assert.equal(milk.fields.level, 'FULL');
  const undo = boughtPantryWrite(empty, 'u1', line('g2', 'Milk'), false, restocked, web.restockFor, 8, newId);
  assert.deepEqual(undo, { owner: FAMILY, id: milk.id, fields: { isDeleted: true } });
});
