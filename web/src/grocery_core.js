// The grocery list's logic is the phone app's own (coquina-app packages/core/src/grocery, through coquina-core.ref, as
// build.mjs resolves `@coquina/core-src/`): the merge key, the aisle, reading "2 lb chicken thighs", putting a plan's
// recipes on the list (scaled by the planned servings, tsp + tbsp merged, water and ice left off), the pantry's "At
// home", bought = full in the pantry, a store's learned walking order, the names typed before and the list as text.
// This file only turns the synced documents into the core's GroceryItem / PantryItem / Recipe and the core's answers
// back into the fields to write (pushFields: only what changed). No Firebase or DOM, so the parity tests bundle it with
// the core (test/grocery_parity.test.js) and run the same fixtures through the app's functions and through this.
import { GroceryLists, GroceryMerger, AisleCategorizer } from '@coquina/core-src/grocery/merger';
import { itemFromText, restockFromGrocery, StoreBookFile, atHomeLeftovers as coreAtHomeLeftovers } from '@coquina/core-src/grocery/groceryList';
import { StoreBook } from '@coquina/core-src/grocery/storeBook';
import { StoreSync } from '@coquina/core-src/grocery/storeSync';
import { isOn } from './optional_ingredients.js';
import { groceryItem, groceryItemFromJson, pantryItem, pantryItemFromJson } from '@coquina/core-src/model/models';
import { isMeasureUnit } from '@coquina/core-src/model/units';
import { pantryGroceryItem } from '@coquina/core-src/pantry/pantryScreen';
import { reconciled } from '@coquina/core-src/pantry/draw';
import { groceryDetailLine as coreDetailLine } from '@coquina/core-src/pantry/brand';
import { storeWrites } from './stores_sync.js';

export { GroceryLists, GroceryMerger, AisleCategorizer };

/** GroceryMerger.keyOf: "Large Eggs" -> "egg", "extra-virgin olive oil" -> "olive oil". */
export const groceryKey = (name) => GroceryMerger.keyOf(String(name ?? ''));
/** AisleCategorizer.categorize: the head noun wins ("black pepper" -> SPICES). */
export const aisleOf = (name) => AisleCategorizer.categorize(String(name ?? ''));
/** The brand and the person's note, small under the name ("Lawry's · the big one"). */
export const groceryDetailLine = (g) => coreDetailLine({ brand: g?.brand ?? null, note: g?.note ?? null });

// ------------------------------------------------------------------------------------------------ documents <-> core

const str = (v) => (typeof v === 'string' ? v : null);
const text = (v) => {
  if (typeof v !== 'string') return null;
  const t = v.replace(/\s+/g, ' ').trim();
  return t === '' ? null : t;
};
const num = (v) => (typeof v === 'number' && Number.isFinite(v) ? v : v && typeof v === 'object' && typeof v.value === 'number' ? v.value : null);
const amountOf = (a) => {
  const min = num(a?.min);
  if (min === null) return null;
  const max = num(a?.max);
  return { min, max };
};
const unitOf = (u) => (typeof u === 'string' && isMeasureUnit(u) ? u : null);
const strings = (v) => (Array.isArray(v) ? v.filter((x) => typeof x === 'string') : []);

/** A synced list document (with its id) as the core's GroceryItem. A document the core can't read is read leniently. */
export function itemOf(d) {
  // Synced docs carry sortOrder / _ts / _m / isDeleted beside the app's fields.
  const { sortOrder, _ts, _m, isDeleted, ...rest } = d || {}; // eslint-disable-line no-unused-vars
  try {
    return groceryItemFromJson({ ...rest, id: String(d.id) });
  } catch {
    const name = String(d?.name ?? '');
    return groceryItem(String(d?.id ?? ''), str(d?.key) ?? groceryKey(name), name, {
      amount: amountOf(d?.amount), unit: unitOf(d?.unit), unitText: str(d?.unitText), category: str(d?.category) ?? 'OTHER',
      fromRecipes: strings(d?.fromRecipes), checked: d?.checked === true, manual: d?.manual === true, pantryNote: str(d?.pantryNote),
      sources: strings(d?.sources), store: str(d?.store), brand: text(d?.brand), note: text(d?.note),
    });
  }
}

/** Every field of an item's document, as the phone's GroceryItem.toJson(encodeDefaults) + sortOrder (store, brand and
 * note only when set). */
export function itemFields(g, sortOrder) {
  const f = {
    key: g.key, name: g.name, amount: g.amount === null ? null : { min: g.amount.min, max: g.amount.max ?? null },
    unit: g.unit, unitText: g.unitText, category: g.category, fromRecipes: [...g.fromRecipes], checked: g.checked,
    manual: g.manual, pantryNote: g.pantryNote, sources: [...g.sources], sortOrder: Math.trunc(sortOrder), isDeleted: false,
  };
  if (g.store !== null) f.store = g.store;
  if (g.brand !== null) f.brand = g.brand;
  if (g.note !== null) f.note = g.note;
  return f;
}

const ITEM_FIELDS = ['key', 'name', 'amount', 'unit', 'unitText', 'category', 'fromRecipes', 'checked', 'manual', 'pantryNote', 'sources', 'store', 'brand', 'note'];

/** The fields of `after` that differ from `before` (both GroceryItems). */
export function itemChanges(before, after) {
  const a = itemFields(before, 0);
  const b = itemFields(after, 0);
  const out = {};
  for (const k of ITEM_FIELDS) if (JSON.stringify(a[k] ?? null) !== JSON.stringify(b[k] ?? null)) out[k] = b[k] ?? null;
  return out;
}

/** The list in the phone's order (its grocery table: ORDER BY checked, sortOrder). */
export const listOrder = (docs) => [...docs].sort((a, b) => (a.checked === true) - (b.checked === true) || (a.sortOrder ?? 0) - (b.sortOrder ?? 0));

/**
 * What to write so the list `docs` becomes `list` (the core's answer, GroceryItems): an update with only the changed
 * fields for an item already there, a whole new document (after everything else) for a new one. [{ id, fields, create }].
 */
export function listWrites(docs, list) {
  const byId = new Map(docs.map((d) => [String(d.id), d]));
  let order = Math.max(0, ...docs.map((d) => (Number.isInteger(d.sortOrder) ? d.sortOrder : 0)));
  const out = [];
  for (const g of list) {
    const d = byId.get(g.id);
    if (d === undefined) {
      out.push({ id: g.id, fields: itemFields(g, ++order), create: true });
      continue;
    }
    const fields = itemChanges(itemOf(d), g);
    if (Object.keys(fields).length) out.push({ id: g.id, fields, create: false });
  }
  return out;
}

/** A recipe document (or a family snapshot) as what GroceryLists.fromRecipe reads: its title and ingredients. */
export function recipeOf(r) {
  const ings = Array.isArray(r?.ingredients) ? r.ingredients : [];
  return {
    id: String(r?.id ?? ''),
    title: String(r?.title ?? ''),
    servings: Number.isInteger(r?.servings) ? r.servings : null,
    // An optional ingredient switched off (2026-12-07) stays off the list, as the app's GroceryLists.fromRecipe.
    ingredients: ings.filter((i) => i && typeof i === 'object' && isOn(i)).map((i) => {
      const raw = String(i.raw ?? '');
      return { raw, name: typeof i.name === 'string' ? i.name : raw, amount: amountOf(i.amount), unit: unitOf(i.unit), unitText: str(i.unitText), note: null, section: null };
    }),
  };
}

/** The phone's scale for a planned meal: its servings over the recipe's (1 when either is missing). */
export const planFactor = (entry, recipe) => (entry?.servings != null && recipe?.servings ? entry.servings / recipe.servings : 1);

// ------------------------------------------------------------------------------------------------ adding to the list

/** The plan days to read for [around] (the app's core WeekToList.aroundDays): four weeks before today to six after,
 *  and the days asked about. */
export const aroundDays = (today, from = today, to = from) => [Math.min(from, today - 28), Math.max(to, today + 42)];

/**
 * The planned meals (ids) whose ingredients are already on [list] (the app's core WeekToList.covered, bug hunt
 * 2026-12-03; kept here until coquina-core.ref moves past it): their own tag plan:<id> is there, bought or not; or an
 * older recipe:<id> tag still to buy (the app's Add to a day wrote those on 2026-12-02) stands for ONE meal, the
 * earliest of that recipe in [meals] ({ id, epochDay, recipeId }) without a tag of its own.
 */
export function coveredMeals(list, meals) {
  const seen = new Set();
  const ms = meals.filter((e) => e && e.recipeId && !seen.has(e.id) && (seen.add(e.id), true));
  const out = new Set(ms.filter((e) => GroceryLists.hasSource(list, `plan:${e.id}`)).map((e) => e.id));
  const tags = new Set(list.filter((it) => !it.checked).flatMap((it) => it.sources.filter((x) => x.startsWith('recipe:'))));
  const ordered = [...ms].sort((a, b) => (a.epochDay ?? 0) - (b.epochDay ?? 0));
  for (const tag of tags) {
    const first = ordered.find((e) => !out.has(e.id) && `recipe:${e.recipeId}` === tag);
    if (first) out.add(first.id);
  }
  return out;
}

/**
 * The phone's "Add this week to the list" (PlanScreen addAll -> GroceryRepository.addRecipeOnce, one meal at a time):
 * jobs = [{ recipe, factor, source, entry }] (entry: the planned meal, { id, epochDay, recipeId }); a meal already on
 * the list (coveredMeals) is skipped. [around]: the plan near today, to place older recipe:<id> tags. Returns
 * { list, writes, added, skipped }.
 */
export function addRecipes(docs, jobs, ids, around = []) {
  let list = listOrder(docs).map(itemOf);
  let added = 0;
  let skipped = 0;
  // Bug hunt 2026-12-02 / 2026-12-03 (the app's core plan/weekToList.ts): each planned meal once. Not once per recipe:
  // the same recipe in another week is added again, merged into the lines still to buy.
  const mealOf = (j) => j.entry ?? (j.recipeId ? { id: String(j.source).replace(/^plan:/, ''), epochDay: j.epochDay ?? 0, recipeId: j.recipeId } : null);
  const covered = coveredMeals(list, [...jobs.map(mealOf), ...around]);
  for (const job of jobs) {
    const { recipe, factor = 1, source } = job;
    if (GroceryLists.hasSource(list, source)) { skipped++; continue; }
    const meal = mealOf(job);
    if (meal && covered.has(meal.id)) { skipped++; continue; }
    list = GroceryLists.merge(list, GroceryLists.fromRecipe(recipeOf(recipe), factor, source, ids));
    added++;
  }
  return { list, writes: listWrites(docs, list), added, skipped };
}

/** The phone's addItems: items merged into the list (same key and a unit that adds up), else added at the end. */
export function addItems(docs, items) {
  const list = GroceryLists.merge(listOrder(docs).map(itemOf), items);
  return { list, writes: listWrites(docs, list) };
}

/** "2 lb chicken thighs" -> Chicken thighs, 2 lb (the phone's itemFromText): hand-added, in `store` when one is shown. */
export const itemFromTyped = (typed, store = null) => itemFromText(String(typed ?? ''), store || null);

/** A pantry item's "Add to list" (the phone's pantryGroceryItem: its name and brand, hand-added). */
export const itemFromPantry = (p) => pantryGroceryItem(pantryOf(p));

/**
 * The pantry's "Probably low: ... Add" (#148): every low item as the phone's pantryGroceryItem (its name and brand,
 * hand-added), merged into the list [docs] the way one item's Add to list is (addItems), so an item already waiting on
 * the list merges into its line instead of being added twice. [own] = onto your own list while the family's is shown
 * (not loaded here): the items are merged among themselves and created after anything that list may hold ([now] ms).
 * Answers [{id, fields, create}].
 */
export function pantryItemsToList(docs, pantryItems, { own = false, now = Date.now() } = {}) {
  const lines = (pantryItems || []).map(itemFromPantry);
  if (!own) return addItems(docs || [], lines).writes;
  const base = Math.floor(now / 1000);
  return GroceryLists.merge([], lines).map((g, i) => ({ id: g.id, fields: itemFields(g, base + i), create: true }));
}

// ------------------------------------------------------------------------------------------------ the pantry

/** A synced pantry document (with its id) as the core's PantryItem, reconciled as the phone stores it (a count or
 * containers and the level agree). */
export function pantryOf(d) {
  const { _ts, _m, isDeleted, ...rest } = d || {}; // eslint-disable-line no-unused-vars
  try {
    return reconciled(pantryItemFromJson({ ...rest, id: String(d.id), name: String(d.name ?? '') }));
  } catch {
    return reconciled(pantryItem(String(d?.id ?? ''), String(d?.name ?? ''), {
      category: str(d?.category) ?? 'OTHER', level: str(d?.level) ?? 'FULL', note: str(d?.note),
      count: Number.isInteger(d?.count) ? d.count : null, brand: text(d?.brand), quantity: text(d?.quantity),
      ...(num(d?.fraction) !== null ? { fraction: num(d.fraction) } : {}),
    }));
  }
}

const livePantry = (pantryDocs) => (pantryDocs || []).filter((p) => p && p.name && !p.isDeleted).map(pantryOf);

/**
 * What the list shows: [toBuy, atHome] documents (GroceryLists.skipPantry). An item pushed to a store is wanted, so the
 * pantry never hides it (the phone's GroceryController); a bought (checked) item stays with the bought ones (the site
 * shows Bought on All too). An item the pantry has as Out carries the phone's "From your pantry: out".
 */
export function splitAtHome(docs, pantryDocs) {
  const byId = new Map(docs.map((d) => [String(d.id), d]));
  const [toBuy, covered] = GroceryLists.skipPantry(docs.map(itemOf), livePantry(pantryDocs));
  const doc = (g) => {
    const d = byId.get(g.id);
    return g.pantryNote !== (d.pantryNote ?? null) ? { ...d, pantryNote: g.pantryNote } : d;
  };
  const stays = (g) => g.store !== null || g.checked;
  return [[...toBuy, ...covered.filter(stays)].map(doc), covered.filter((g) => !stays(g)).map(doc)];
}

/** The phone's atHomeLeftovers: when `gone` leave the list, the at-home rows of a recipe whose shopping that finished. */
export function atHomeLeftovers(docs, pantryDocs, gone) {
  const byId = new Map(docs.map((d) => [String(d.id), d]));
  return coreAtHomeLeftovers(docs.map(itemOf), livePantry(pantryDocs), gone.map(itemOf)).map((g) => byId.get(g.id));
}

const PANTRY_FIELDS = ['name', 'category', 'level', 'note', 'usesSinceRestock', 'fraction', 'count', 'containers', 'brand', 'quantity'];
const pantryValue = (p, k) => (k === 'containers' && p.containers !== null ? [...p.containers] : p[k] ?? null);

/** A new pantry item's document (the phone's pantryItemToJson(encodeDefaults); count, containers, brand and quantity
 * only when set). */
export function pantryFields(p, now) {
  const f = {
    name: p.name, category: p.category, level: p.level, note: p.note, usesSinceRestock: p.usesSinceRestock,
    updatedAt: now, fraction: p.fraction, isDeleted: false,
  };
  if (p.count !== null) f.count = p.count;
  if (p.containers !== null) f.containers = [...p.containers];
  if (p.brand !== null) f.brand = p.brand;
  if (p.quantity !== null) f.quantity = p.quantity;
  return f;
}

/** Fake repositories over the pantry documents, so the core's own restock can run and say what it wrote. */
function pantryData(pantryDocs) {
  const written = [];
  const removed = [];
  return {
    written, removed,
    data: { pantry: { all: () => livePantry(pantryDocs), upsert: (items) => written.push(...items), delete: (id) => removed.push(id) } },
  };
}

/**
 * Todd's change (app 1.0.44), "bought = full in the pantry": checking `groceryDoc` off fills (or adds) its pantry item,
 * exactly as the phone's restockFromGrocery. Returns { write: { id, fields, create }, undo } or null; `undo` is what
 * checking it back on writes (the item as it was, or the new one removed).
 */
export function restockFor(pantryDocs, groceryDoc, now, newId) {
  const { data, written } = pantryData(pantryDocs);
  const r = restockFromGrocery(data, itemOf(groceryDoc));
  if (r === null || written.length === 0) return null;
  const after = written[written.length - 1];
  if (r.before === null) {
    const id = newId ? newId() : after.id;
    return { write: { id, fields: pantryFields(after, now), create: true }, undo: { id, fields: { isDeleted: true } } };
  }
  const fields = {};
  const back = {};
  for (const k of PANTRY_FIELDS) {
    if (JSON.stringify(pantryValue(r.before, k)) === JSON.stringify(pantryValue(after, k))) continue;
    fields[k] = pantryValue(after, k);
    back[k] = pantryValue(r.before, k);
  }
  return {
    write: { id: r.id, fields: { ...fields, updatedAt: now }, create: false },
    undo: { id: r.id, fields: { ...back, updatedAt: now } },
  };
}

// ------------------------------------------------------------------------------------------------ stores: this browser

/**
 * The phone keeps two things about stores on the phone only (StoreBookFile, files/grocery-stores.json; storeSync.ts
 * "Not synced"): which store each item went to last time, and the check-offs of a trip not yet learned. The website
 * keeps its own copy of both in this browser (the same JSON as the phone's book). The stores, sorts and learned paths
 * themselves are the account's (users/{uid}/settings/stores).
 */
export const localBook = (json) => StoreBook.fromJson(json && typeof json === 'object' ? { ...json, stores: [] } : null);
export const localBookJson = (book) => {
  const j = book.toJson();
  return { v: 1, lastStore: j.lastStore, pending: j.pending };
};

/** The account's stores as the phone's book, with this browser's memory. */
export const bookFor = (entries, local) => StoreSync.toBook(entries, local);

const pathChanges = (entries, before, after, now) => (StoreSync.sameStores(before, after) ? null : storeWrites(entries, after, now));

/**
 * One check-off in `store`'s list (the phone's GroceryController.setChecked -> StoreBook.checkedOff): a trip that ended
 * is learned. Returns { local, writes }: this browser's book to keep, and the stores doc fields to write (a path
 * learned) or null.
 */
export function checkedOffIn(entries, local, store, groceryDoc, now) {
  const before = bookFor(entries, local);
  const s = before.find(store);
  if (s === null) return { local, writes: null };
  const after = before.checkedOff(s, itemOf(groceryDoc), now);
  return { local: after, writes: pathChanges(entries, before, after, now) };
}

/** The list opened: trips that ended since are learned (the phone settles its book when the List opens). */
export function settled(entries, local, now) {
  const before = bookFor(entries, local);
  const after = before.settle(now);
  return { local: after, writes: pathChanges(entries, before, after, now) };
}

/** Items put in `store` (the phone's StoreBook.pushed): next time that store is offered first for them. */
export function pushedTo(entries, local, docs, store) {
  const b = bookFor(entries, local);
  const s = b.find(store);
  return s === null ? local : b.pushed(docs.map(itemOf), s);
}

/** Where this item went last time, if that store is still set up (StoreBook.suggest). */
export const lastStoreOf = (entries, local, doc) => bookFor(entries, local).suggest(itemOf(doc));

/** A store's open items in its order (StoreBook.ordered: your usual path, A-Z or by aisle), as documents. */
export function orderedIn(entries, local, store, docs) {
  const b = bookFor(entries, local);
  const s = b.find(store);
  if (s === null) return { rows: [...docs], sort: 'path', learned: false };
  const byId = new Map(docs.map((d) => [String(d.id), d]));
  return { rows: b.ordered(s, docs.map(itemOf)).map((g) => byId.get(g.id)), sort: b.sortOf(s), learned: b.pathOf(s).learned };
}

/**
 * Move up / Move down in a store's list (the phone's GroceryController.reorder): `rows` are the store's open items as
 * shown, the one at `from` goes to `to`. The store's sort becomes "Your usual path" and the path learns the new place.
 * Returns the stores doc fields to write, or null.
 */
export function movedInStore(entries, local, store, rows, from, to, now) {
  const before = bookFor(entries, local);
  const s = before.find(store);
  if (s === null || from < 0 || from >= rows.length) return null;
  const shown = rows.map(itemOf);
  const [moved] = shown.splice(from, 1);
  const at = Math.min(Math.max(to, 0), shown.length);
  shown.splice(at, 0, moved);
  const prev = at > 0 ? shown[at - 1].key : null;
  const next = at < shown.length - 1 ? shown[at + 1].key : null;
  const after = (before.sortOf(s) === 'path' ? before : before.sortBy(s, 'path')).placed(s, moved, prev, next, shown);
  return storeWrites(entries, after, now);
}

// ------------------------------------------------------------------------------------------------ typing and sharing

/** The names typed before (newest first, each once, at most 200), with `name` added (StoreBookFile.typed). */
export function typedName(history, name) {
  const f = new StoreBookFile();
  f.history.value = strings(history);
  f.typed(String(name ?? ''));
  return [...f.history.value];
}

/** Up to four earlier names starting with (then containing) what is typed (StoreBookFile.suggestions). */
export function nameSuggestions(history, typed) {
  const f = new StoreBookFile();
  f.history.value = strings(history);
  return f.suggestions(String(typed ?? ''));
}

/** Plain text of what is left to buy, by aisle (GroceryLists.shareText: "Grocery list", aisle headings, "- item"). */
export const shareText = (docs, system = 'US') => GroceryLists.shareText(docs.map(itemOf), system);
