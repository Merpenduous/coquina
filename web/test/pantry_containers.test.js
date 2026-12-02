// Several containers, A-Z and the card's brand line must match the phone (coquina-app pantry/containers.ts,
// pantryScreen.ts pantryAZ; Todd 2026-12-01).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  amountsOf, containerBars, withContainers, addContainer, usedUpContainer, setContainerBars, reconcileContainers,
  containerSaveFields, barsFields, overallLevel, pantryAZ, pantrySortKey, brandLine,
} from '../src/pantry_containers.js';

const P = (o = {}) => ({ id: 'pepper', name: 'Black pepper', level: 'FULL', fraction: 1, count: null, containers: null, ...o });

test('one container is stored as before; Add another makes ×2 with level and fraction the overall amount', () => {
  const half = P({ level: 'HALF', fraction: 0.4 });
  assert.deepEqual(amountsOf(half), [0.4]);
  const two = addContainer(half);
  assert.deepEqual(two.containers, [0.4, 1]);
  assert.equal(two.level, 'FULL');
  assert.equal(two.fraction, 1);
  assert.deepEqual(addContainer(P({ level: 'OUT', fraction: 0 })), P({ containers: null, level: 'FULL', fraction: 1 }));
});

test('out only when every container is gone; low when the bars across them are one', () => {
  assert.equal(overallLevel([0.2, 0.2]), 'HALF');
  assert.equal(overallLevel([0.2]), 'LOW');
  assert.equal(overallLevel([]), 'OUT');
  const two = withContainers(P(), [1, 0.4]);
  const one = usedUpContainer(two, 1);
  assert.equal(one.containers, null);
  assert.equal(one.level, 'FULL');
  assert.equal(usedUpContainer(one, 0).level, 'OUT');
});

test('bars tapped on one container set only that one; none is used up; an out item has one gauge to set', () => {
  const two = withContainers(P(), [1, 0.4]);
  assert.deepEqual(setContainerBars(two, 1, 1).containers, [1, 0.2]);
  assert.deepEqual(amountsOf(setContainerBars(two, 0, 0)), [0.4]);
  assert.equal(setContainerBars(P({ level: 'OUT', fraction: 0 }), 0, 3).fraction, 0.6);
  assert.equal(containerBars(0.01), 1);
});

test('an older phone that tapped or marked out: its change goes into the containers', () => {
  // [0.4, 1] shows a full gauge on an older phone; one tap there leaves 0.8.
  assert.deepEqual(reconcileContainers(P({ containers: [0.4, 1], level: 'FULL', fraction: 0.8 })).containers, [0.2, 1]);
  assert.equal(reconcileContainers(P({ containers: [0.4, 1], level: 'OUT', fraction: 0 })).level, 'OUT');
  // In agreement: unchanged.
  assert.deepEqual(reconcileContainers(P({ containers: [0.4, 1], level: 'FULL', fraction: 1 })).containers, [0.4, 1]);
});

test('saved fields: level and fraction always, containers when it has or had several (null clears it)', () => {
  const one = P({ level: 'HALF', fraction: 0.4 });
  const two = addContainer(one);
  assert.deepEqual(containerSaveFields(one, two), { level: 'FULL', fraction: 1, containers: [0.4, 1] });
  assert.deepEqual(containerSaveFields(two, usedUpContainer(two, 0)), { level: 'FULL', fraction: 1, containers: null });
  assert.deepEqual(containerSaveFields(one, setContainerBars(one, 0, 5)), { level: 'FULL', fraction: 1 });
  assert.deepEqual(barsFields({ count: 3 }), { count: null, level: 'FULL', fraction: 1, containers: [1, 1, 1] });
  assert.deepEqual(barsFields({ count: 0 }), { count: null, level: 'OUT', fraction: 0 });
});

test('A-Z: one list by product name, case, accents and a leading "the" ignored; the search still filters', () => {
  const items = ['the Spice Hunter Sage', 'cumin', 'Éclair filling', 'Basil', 'apple cider vinegar', 'Thyme', 'theobroma cocoa']
    .map((name, i) => P({ id: String(i), name }));
  assert.deepEqual(pantryAZ(items, '').map((p) => p.name),
    ['apple cider vinegar', 'Basil', 'cumin', 'Éclair filling', 'the Spice Hunter Sage', 'theobroma cocoa', 'Thyme']);
  assert.deepEqual(pantryAZ(items, 'th').map((p) => p.name), ['the Spice Hunter Sage', 'theobroma cocoa', 'Thyme']);
  assert.equal(pantrySortKey('  The   Éclair '), 'eclair');
});

test('brand line: "8 oz pack · Lawry\'s" shows as "Lawry\'s · 8 oz"; other notes as they are', () => {
  assert.equal(brandLine("8 oz pack · Lawry's"), "Lawry's · 8 oz");
  assert.equal(brandLine('500 g pack'), '500 g');
  assert.equal(brandLine("Lawry's"), "Lawry's");
  assert.equal(brandLine('16 oz pack · use by Thu · McCormick'), 'use by Thu · McCormick · 16 oz');
  assert.equal(brandLine(null), '');
});
