// "You have this at home": the grocery list's pantry check, the same as the phone's (coquina-app
// packages/core/src/pantry/names.ts PantryNames + PantryIndex.matching, grocery/merger.ts GroceryLists.skipPantry,
// grocery/groceryList.ts atHomeLeftovers from PR #28). Nothing is skipped when a recipe is added: every ingredient
// goes on the list, and the list shows what the pantry covers apart, as "At home". Pure, so node --test can load it.
import { ingredientKey } from './filters.js';

const CHILES = new Set(['jalapeno', 'jalapeño', 'poblano', 'serrano', 'habanero', 'cayenne']);
const tokens = (text) => String(text).toLowerCase().split(/[^a-z0-9à-ÿ]+/).filter(Boolean);
const dropChilePepper = (words) => words.filter((w, i) => !(w === 'pepper' && i > 0 && CHILES.has(words[i - 1])));
const keyTokens = (name) => dropChilePepper(tokens(ingredientKey(name)));

function contains(hay, needle) {
  const n = needle.length;
  if (!n) return false;
  outer: for (let i = 0; i + n <= hay.length; i++) {
    for (let j = 0; j < n; j++) if (hay[i + j] !== needle[j]) continue outer;
    return true;
  }
  return false;
}

/** Compound foods whose last word is another food: "butter" must not match "peanut butter". */
let compoundList = null;
const compounds = () => (compoundList ??= [
  'peanut butter', 'almond butter', 'apple butter', 'buttermilk', 'butternut squash', 'cream cheese',
  'sour cream', 'ice cream', 'cream of tartar', 'coconut cream', 'coconut milk', 'almond milk',
  'oat milk', 'evaporated milk', 'condensed milk', 'garlic powder', 'onion powder', 'chili powder',
  'baking powder', 'baking soda', 'brown sugar', 'powdered sugar', 'bell pepper', 'red pepper flake',
  'chicken stock', 'chicken broth', 'beef stock', 'beef broth', 'vegetable stock', 'vegetable broth',
  'egg noodle', 'rice vinegar', 'tomato paste', 'tomato sauce', 'garlic salt', 'celery salt',
  'lemon pepper', 'cocoa butter', 'banana pepper', 'chili pepper',
  'chile pepper', 'sweet pepper', 'green pepper', 'red pepper', 'yellow pepper', 'orange pepper',
  'onion salt', 'seasoned salt', 'truffle salt', 'smoked salt', 'pepper jack',
].map(keyTokens));

const names = new Map();
export function nameOf(name) {
  const n = String(name ?? '');
  if (names.has(n)) return names.get(n);
  const words = keyTokens(n);
  const held = new Set();
  compounds().forEach((c, i) => { if (c.length && words.includes(c[0]) && contains(words, c)) held.add(i); });
  const out = { words, compounds: held };
  if (names.size > 8192) names.clear();
  names.set(n, out);
  return out;
}

/** The same food: the same words, or the shorter's words inside the longer's without a compound only one of them holds. */
export function matchNames(pantry, ingredient) {
  const a = pantry.words;
  const b = ingredient.words;
  if (!a.length || !b.length) return false;
  if (a.length === b.length && a.every((w, i) => w === b[i])) return true;
  const [shorter, longer] = a.length <= b.length ? [pantry, ingredient] : [ingredient, pantry];
  if (!contains(longer.words, shorter.words)) return false;
  for (const c of longer.compounds) if (!shorter.compounds.has(c)) return false;
  return true;
}

export const matching = (pantry, itemName) => {
  const want = nameOf(itemName);
  return pantry.filter((p) => matchNames(nameOf(p.name), want));
};

/**
 * Splits items into [toBuy, covered]: covered is what the pantry has FULL, HALF or LOW. A hand-added item is always to
 * buy; an item the pantry has as OUT gets the note "From your pantry: out" (shown, never saved).
 */
export function skipPantry(items, pantry) {
  const toBuy = [];
  const covered = [];
  const live = (pantry || []).filter((p) => p && p.name && !p.isDeleted);
  for (const item of items) {
    if (item.manual) { toBuy.push(item); continue; }
    const m = matching(live, item.name || '');
    if (m.some((p) => p.level !== 'OUT')) covered.push(item);
    else if (m.length) toBuy.push({ ...item, pantryNote: 'From your pantry: out' });
    else toBuy.push(item);
  }
  return [toBuy, covered];
}

/**
 * What the list shows: [toBuy, atHome]. An item pushed to a store is wanted, so the pantry never hides it; a bought
 * (checked) item stays with the bought ones.
 */
export function splitAtHome(items, pantry) {
  const [toBuy0, covered] = skipPantry(items, pantry);
  return [[...toBuy0, ...covered.filter((g) => g.store || g.checked)], covered.filter((g) => !g.store && !g.checked)];
}

/**
 * PR #28: when [gone] leave the list (Clear bought, Remove), the at-home rows that shared a recipe with them and now
 * have nothing of any of their recipes left to buy go too, so they are not left behind holding the recipe's source.
 */
export function atHomeLeftovers(items, pantry, gone) {
  const goneIds = new Set(gone.map((g) => g.id));
  const goneSources = new Set(gone.flatMap((g) => g.sources || []));
  if (!goneSources.size) return [];
  const left = items.filter((g) => !goneIds.has(g.id));
  const [toBuy, covered] = skipPantry(left, pantry);
  const atHome = covered.filter((g) => !g.store && !g.checked);
  const atHomeIds = new Set(atHome.map((g) => g.id));
  const stillWanted = new Set([...toBuy, ...covered.filter((g) => !atHomeIds.has(g.id))].flatMap((g) => g.sources || []));
  return atHome.filter((g) => (g.sources || []).length > 0 && g.sources.some((s) => goneSources.has(s)) && g.sources.every((s) => !stillWanted.has(s)));
}
