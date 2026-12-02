// Recipe search, filters and sort, the same as the phone's Recipes screen (coquina-app PR #33, 2026-11-30).
// A port of packages/core/src/search/recipeSearch.ts, libraryFilters.ts and dietTags.ts, plus GroceryMerger.keyOf
// (packages/core/src/grocery/merger.ts) for the Ingredient filter. Keep it in step with those, so a filter picks the
// same recipes on the website as in the app. Pure: no Firebase or DOM, so node --test can load it.
//
// Filters combine with AND, except that several of one kind (courses, lifestyles, ingredients, tags, proteins) mean
// "any of these". Ease and Time hold one choice each. Sounds good (people) needs who said it, from the box's page.

import { saidBy } from './sounds_good.js';

// ------------------------------------------------------------------------------------------------ text

const PLAIN = new Map([[0xdf, 'ss'], [0xe6, 'ae'], [0x153, 'oe'], [0xf8, 'o'], [0x142, 'l'], [0x111, 'd'], [0x131, 'i']]);
const APOSTROPHES = new Set([0x27, 0x60, 0x2018, 0x2019, 0x2bc]);
const MARK = /^\p{Mn}$/u;
const LETTER_OR_DIGIT = /^[\p{L}\p{Nd}]$/u;

/** Folded for matching: accents and apostrophes dropped, lower case, any run of other characters one space. */
export function fold(s) {
  const t = String(s ?? '').normalize('NFD');
  let out = '';
  let gap = false;
  for (let i = 0; i < t.length; i++) {
    const code = t.charCodeAt(i);
    if (APOSTROPHES.has(code)) continue;
    const ch = t[i];
    const surrogate = code >= 0xd800 && code <= 0xdfff;
    if (code >= 128 && !surrogate && MARK.test(ch)) continue;
    if (surrogate || !LETTER_OR_DIGIT.test(ch)) { gap = true; continue; }
    if (gap && out !== '') out += ' ';
    gap = false;
    const low = ch.toLowerCase();
    const c = low.length === 1 ? low : ch;
    out += (c.charCodeAt(0) >= 128 && PLAIN.get(c.charCodeAt(0))) || c;
  }
  return out;
}

/** The distinct words of a query, folded, in order. */
export function words(query) {
  return [...new Set(fold(query).split(' ').filter(Boolean))];
}

// ------------------------------------------------------------------------------------------------ lifestyle (diet tags)

const KNOWN_DIETS = new Set([
  'glutenfree', 'dairyfree', 'vegetarian', 'vegan', 'sugarfree', 'lowcarb', 'keto', 'paleo', 'whole30',
  'pescatarian', 'plantbased', 'lowfat', 'lowsodium', 'lowsugar', 'lowcalorie', 'highprotein', 'kosher', 'halal',
  'lowfodmap', 'diabetic', 'nosugaradded',
]);
export const BUILT_IN_DIETS = ['Gluten-free', 'Dairy-free', 'Vegetarian', 'Vegan', 'Sugar-free', 'Low-carb'];
/** "Gluten-free", "gluten free" and "GLUTENFREE" are one diet. */
export const dietKey = (tag) => fold(tag).replaceAll(' ', '');
export function isDiet(tag) {
  const k = dietKey(tag);
  return k !== '' && (KNOWN_DIETS.has(k) || (k.length > 4 && k.endsWith('free')));
}

// ------------------------------------------------------------------------------------------------ ingredient keys

const DESCRIPTORS = new Set([
  'large', 'small', 'medium', 'extra-large', 'jumbo', 'fresh', 'freshly', 'ripe', 'chopped', 'minced',
  'diced', 'sliced', 'softened', 'melted', 'cold', 'warm', 'room', 'temperature', 'room-temperature',
  'unsalted', 'salted', 'finely', 'roughly', 'coarsely', 'thinly', 'grated', 'shredded', 'peeled',
  'packed', 'lightly', 'firmly', 'beaten', 'divided', 'boneless', 'skinless', 'organic', 'about', 'of',
  'the', 'a', 'an', 'plus', 'more', 'optional', 'halved', 'quartered', 'cubed', 'trimmed', 'rinsed',
  'drained', 'extra-virgin', 'virgin', 'good', 'quality', 'good-quality', 'ground', 'pure', 'heaping',
  'level', 'scant', 'yellow',
]);
const IRREGULAR = new Map([
  ['leaves', 'leaf'], ['loaves', 'loaf'], ['halves', 'half'], ['knives', 'knife'], ['cookies', 'cookie'],
  ['brownies', 'brownie'], ['veggies', 'veggie'], ['chilies', 'chili'], ['chillies', 'chilli'],
  ['smoothies', 'smoothie'], ['calories', 'calorie'], ['pies', 'pie'],
]);
const UNCHANGED = new Set([
  'molasses', 'asparagus', 'hummus', 'couscous', 'swiss', 'grits', 'citrus', 'bass', 'glass', 'watercress',
  'cress', 'species', 'series', 'brussels', 'tortellini', 'gnocchi',
]);
/** Never offered or matched as an ingredient (pantry ALWAYS_ASSUMED). */
const ALWAYS_ASSUMED = new Set(['water', 'ice', 'ice water', 'hot water', 'warm water', 'cold water']);

function singular(word) {
  const w = word.toLowerCase();
  if (IRREGULAR.has(w)) return IRREGULAR.get(w);
  if (w.length <= 3 || UNCHANGED.has(w)) return w;
  if (w.endsWith('ies') && w.length > 4) return `${w.slice(0, -3)}y`;
  if (w.endsWith('oes')) return w.slice(0, -2);
  if (/(ches|shes|xes|sses|zzes)$/.test(w)) return w.slice(0, -2);
  if (w.endsWith('ss') || w.endsWith('us') || w.endsWith('is')) return w;
  if (w.endsWith('s')) return w.slice(0, -1);
  return w;
}

function takeInnerParens(s) {
  if (!s.includes('(')) return s;
  let out = '';
  let i = 0;
  for (;;) {
    const open = s.indexOf('(', i);
    const close = open < 0 ? -1 : s.indexOf(')', open);
    if (close < 0) return out + s.substring(i);
    out += `${s.substring(i, open)} `;
    i = close + 1;
  }
}

const keyCache = new Map();
/** The grocery list's merge key: "Large Eggs" -> "egg", "ripe Roma tomatoes" -> "roma tomato". */
export function ingredientKey(name) {
  const n = String(name ?? '');
  if (keyCache.has(n)) return keyCache.get(n);
  let s = takeInnerParens(n.toLowerCase());
  const comma = s.indexOf(',');
  if (comma >= 0) s = s.substring(0, comma);
  s = s.replace(/\bto taste\b|\bas needed\b|\bfor serving\b/g, ' ').replace(/[^a-z0-9à-ÿ\- \t\n\x0B\f\r]/g, ' ');
  const key = s.split(/[ \t\n\x0B\f\r]+/).map((w) => w.replace(/^-+|-+$/g, ''))
    .filter((w) => w !== '' && !DESCRIPTORS.has(w)).map(singular).join(' ');
  const out = key !== '' ? key : n.toLowerCase().trim();
  if (keyCache.size > 8192) keyCache.clear();
  keyCache.set(n, out);
  return out;
}

/** The distinct ingredient keys of a recipe, without water and ice. */
export function ingredientKeys(r) {
  const out = new Set();
  for (const i of r.ingredients || []) {
    if (!i?.name || !String(i.name).trim()) continue;
    const k = ingredientKey(i.name);
    if (k.trim() && !ALWAYS_ASSUMED.has(k)) out.add(k);
  }
  return out;
}
/** "roma tomato" -> "Roma tomato". */
export const ingredientLabel = (key) => (key ? key[0].toUpperCase() + key.slice(1) : key);

// ------------------------------------------------------------------------------------------------ ease, time, protein

/** prep + cook when total is missing. */
export function effectiveMinutes(r) {
  if (r.totalMinutes != null) return r.totalMinutes;
  if (r.prepMinutes == null && r.cookMinutes == null) return null;
  return (r.prepMinutes || 0) + (r.cookMinutes || 0);
}

/** Easy (4-5), Medium (3), Takes effort (1-2), as the Filters sheet lists them. */
export const EASE = [['easy', 'Easy'], ['medium', 'Medium'], ['effort', 'Takes effort']];
export function easeOf(r) {
  const e = r.easeRating;
  if (e == null) return null;
  if (e >= 4) return 'easy';
  if (e === 3) return 'medium';
  return 'effort';
}

export const TIME = [['quick', 'Quick (under 30 min)'], ['average', 'Average (30 to 60 min)'], ['long', 'Long (over an hour)']];
export function timeOf(r) {
  const m = effectiveMinutes(r);
  if (m == null || m <= 0) return null;
  if (m < 30) return 'quick';
  if (m <= 60) return 'average';
  return 'long';
}

const PROTEIN_WORDS = new Map([
  ['Chicken', ['chicken', 'poultry', 'drumstick', 'drumsticks', 'chicken thigh', 'chicken thighs']],
  ['Beef', ['beef', 'steak', 'brisket', 'sirloin', 'ground chuck', 'chuck roast', 'short ribs', 'veal', 'oxtail']],
  ['Pork', ['pork', 'bacon', 'ham', 'sausage', 'sausages', 'chorizo', 'prosciutto', 'pancetta', 'pork chop']],
  ['Turkey', ['turkey']],
  ['Seafood', ['shrimp', 'prawn', 'prawns', 'crab', 'lobster', 'scallop', 'scallops', 'mussels', 'clams', 'oysters', 'squid', 'calamari']],
  ['Fish', ['fish', 'salmon', 'tuna', 'cod', 'tilapia', 'halibut', 'trout', 'catfish', 'haddock', 'mahi', 'sardines', 'anchovies', 'snapper']],
  ['Eggs', ['egg', 'eggs', 'frittata', 'omelet', 'omelette', 'quiche']],
  ['Beans and lentils', ['beans', 'bean', 'lentils', 'lentil', 'chickpeas', 'chickpea', 'garbanzo', 'black beans', 'kidney beans', 'pinto beans', 'split peas']],
  ['Tofu', ['tofu', 'tempeh', 'seitan']],
]);
export const PROTEINS = ['Chicken', 'Beef', 'Pork', 'Turkey', 'Seafood', 'Fish', 'Eggs', 'Beans and lentils', 'Tofu', 'Vegetarian', 'Other'];

/** The cook's own pick, else a guess from the title and ingredient names. */
export function proteinOf(r) {
  if (r.protein && PROTEINS.includes(r.protein)) return r.protein;
  const ings = r.ingredients || [];
  const title = ` ${fold(r.title)} `;
  const all = ` ${fold([r.title || '', ...ings.map((i) => i?.name || '')].join(' '))} `;
  const has = (hay, w) => hay.includes(` ${w} `);
  for (const n of PROTEINS) {
    const ws = PROTEIN_WORDS.get(n);
    if (!ws || n === 'Eggs') continue;
    if (ws.some((w) => has(all, w))) return n;
  }
  const eggs = PROTEIN_WORDS.get('Eggs');
  const baking = has(all, 'flour') || has(all, 'sugar');
  if (eggs.some((w) => has(title, w)) || (!baking && eggs.some((w) => has(all, w)))) return 'Eggs';
  if (!ings.length) return 'Other';
  return 'Vegetarian';
}

// ------------------------------------------------------------------------------------------------ search text

const COURSE_LABELS = { BREAKFAST: 'Breakfast', LUNCH: 'Lunch', DINNER: 'Dinner', SNACKS: 'Snacks' };
export const COURSES = Object.keys(COURSE_LABELS);
const host = (url) => {
  const after = url.includes('://') ? url.slice(url.indexOf('://') + 3) : url;
  return after.split('/')[0].split('?')[0].replace(/^www\./, '');
};
const joinFolded = (parts) => parts.filter((p) => p && String(p).trim()).map((p) => `${fold(p)}\n`).join('');

const docs = new WeakMap();
function doc(r) {
  let d = docs.get(r);
  if (d) return d;
  const ingredients = (r.ingredients || []).flatMap((i) => [
    i?.raw, ...(i?.name !== i?.raw ? [i?.name] : []), i?.note, i?.section,
  ]);
  const steps = [...(r.steps || []), ...(r.simplifiedSteps || [])];
  const rest = [
    ...(r.tags || []), ...(r.courses || []).map((c) => COURSE_LABELS[c]),
    ...steps.flatMap((s) => [s?.text, s?.section, s?.detail]),
    r.description, r.notes, r.sourceName, r.sourceUrl ? host(String(r.sourceUrl)) : null,
  ];
  d = { name: fold(r.title), ingredients: joinFolded(ingredients), rest: joinFolded(rest), keys: null };
  docs.set(r, d);
  return d;
}

/** Every word is found in the ticked fields; none ticked = name, ingredients and everything else. */
export function textMatches(r, ws, fields) {
  if (!ws.length) return true;
  const d = doc(r);
  const none = !fields.length;
  const name = none || fields.includes('NAME');
  const ing = none || fields.includes('INGREDIENTS');
  return ws.every((w) => (name && d.name.includes(w)) || (ing && d.ingredients.includes(w)) || (none && d.rest.includes(w)));
}

function keysOf(r) {
  const d = doc(r);
  return (d.keys ??= ingredientKeys(r));
}

// ------------------------------------------------------------------------------------------------ the query

/**
 * What is typed, ticked and picked. Sets of keys per kind; ease and time are one value or null.
 * @returns a fresh, empty query.
 */
export function emptyQuery() {
  return {
    text: '', fields: [], favorites: false,
    courses: new Set(), ease: null, time: null, proteins: new Set(), diets: new Set(), ingredients: new Set(), tags: new Set(),
    under30: false,
    // Todd (2026-12-02): "sounds good filter by people in family or group": uids (ANYONE = anybody), any of them.
    people: new Set(),
  };
}

/** What the Filters button counts: everything in the Filters panel (not Favorites, which is the heart). */
export function filterCount(q) {
  return q.courses.size + (q.ease ? 1 : 0) + (q.time ? 1 : 0) + q.proteins.size + q.diets.size + q.ingredients.size
    + q.tags.size + (q.under30 ? 1 : 0) + (q.people?.size || 0);
}

/** Clear all: everything in the panel off; the search text, ticks and Favorites stay. */
export function clearFilters(q) {
  const e = emptyQuery();
  return { ...e, text: q.text, fields: q.fields, favorites: q.favorites };
}

// Todd (2026-12-01): "when I hit the filter and 'lunch' it doesn't find anything". Imports put the site's category
// ("Lunch", "Lunch Recipes") in the tags and leave courses empty, so a recipe counts for a course when it is saved with it
// or a tag names only that course (ignoring case, plurals and filler such as "recipes"). Twin of the app's courseOfTag.
const COURSE_TAG_WORDS = {
  breakfast: 'BREAKFAST', breakfasts: 'BREAKFAST', brunch: 'BREAKFAST',
  lunch: 'LUNCH', lunches: 'LUNCH', luncheon: 'LUNCH',
  dinner: 'DINNER', dinners: 'DINNER', supper: 'DINNER', suppers: 'DINNER', entree: 'DINNER', entrees: 'DINNER',
  snack: 'SNACKS', snacks: 'SNACKS', appetizer: 'SNACKS', appetizers: 'SNACKS', starter: 'SNACKS', starters: 'SNACKS',
};
const COURSE_TAG_FILLER = new Set(['recipe', 'recipes', 'idea', 'ideas', 'meal', 'meals', 'food', 'foods', 'dish', 'dishes', 'course', 'courses', 'menu', 'easy', 'quick', 'simple', 'healthy']);
const COURSE_TAG_PHRASES = { main: 'DINNER', 'main dish': 'DINNER', 'main course': 'DINNER', 'main dishes': 'DINNER', mains: 'DINNER' };

export function courseOfTag(tag) {
  const ws = String(tag).toLowerCase().split(/[^a-z0-9à-ÿ]+/).filter(Boolean);
  const phrase = COURSE_TAG_PHRASES[ws.filter((w) => !COURSE_TAG_FILLER.has(w) || w === 'dish' || w === 'dishes' || w === 'course').join(' ')];
  if (phrase) return phrase;
  const named = ws.filter((w) => Object.hasOwn(COURSE_TAG_WORDS, w));
  if (named.length !== 1 || !ws.every((w) => w === named[0] || COURSE_TAG_FILLER.has(w))) return null;
  return COURSE_TAG_WORDS[named[0]];
}
const hasCourse = (r, c) => (r.courses || []).includes(c) || (r.tags || []).some((t) => courseOfTag(t) === c);

const hasTag = (r, name) => (r.tags || []).some((t) => String(t).trim().toLowerCase() === name.toLowerCase());

/** The recipes that match, in the order given. */
/** [who]: Map recipeId -> Set of uids who said Sounds good in this box (sounds_good.js whoInBox), for q.people;
 *  without it, picked people let nothing through. */
export function filterRecipes(recipes, q, who = null) {
  const ws = words(q.text);
  const people = q.people || new Set();
  return recipes.filter((r) =>
    (!q.courses.size || [...q.courses].some((c) => hasCourse(r, c)))
    && (!q.diets.size || (r.tags || []).some((t) => q.diets.has(dietKey(t))))
    && (!q.ingredients.size || [...keysOf(r)].some((k) => q.ingredients.has(k)))
    && (!q.tags.size || [...q.tags].some((name) => hasTag(r, name)))
    && (!q.proteins.size || q.proteins.has(proteinOf(r)))
    && (!q.favorites || !!r.favorite)
    && (!q.under30 || ((m) => m != null && m <= 30)(effectiveMinutes(r)))
    && (!q.ease || easeOf(r) === q.ease)
    && (!q.time || timeOf(r) === q.time)
    && (!people.size || (!!who && saidBy(who, r.id, people)))
    && textMatches(r, ws, q.fields));
}

const MAX_TAGS = 6;

/**
 * What the Filters panel offers for this box: the most common tags (not diets), lifestyles (the built-in ones, then
 * the box's other diet tags by use), every ingredient (in the most recipes first) and the proteins present.
 */
export function offers(recipes) {
  const tags = new Map();
  const diets = new Map();
  const ings = new Map();
  const proteins = new Set();
  for (const r of recipes) {
    const seenTag = new Set();
    const seenDiet = new Set();
    for (const raw of r.tags || []) {
      const t = String(raw).trim();
      if (!t) continue;
      if (isDiet(t)) {
        const k = dietKey(t);
        if (seenDiet.has(k)) continue;
        seenDiet.add(k);
        const [label, n] = diets.get(k) ?? [t, 0];
        diets.set(k, [label, n + 1]);
      } else {
        const k = t.toLowerCase();
        if (seenTag.has(k)) continue;
        seenTag.add(k);
        const [label, n] = tags.get(k) ?? [t, 0];
        tags.set(k, [label, n + 1]);
      }
    }
    for (const k of keysOf(r)) ings.set(k, (ings.get(k) ?? 0) + 1);
    proteins.add(proteinOf(r));
  }
  const cmp = (a, b) => (a < b ? -1 : a > b ? 1 : 0);
  const builtInKeys = new Set(BUILT_IN_DIETS.map(dietKey));
  return {
    tags: [...tags.values()].sort((a, b) => b[1] - a[1] || cmp(a[0].toLowerCase(), b[0].toLowerCase())).slice(0, MAX_TAGS).map(([l]) => l),
    diets: [
      ...BUILT_IN_DIETS.map((label) => ({ key: dietKey(label), label })),
      ...[...diets.entries()].filter(([k]) => !builtInKeys.has(k)).sort((a, b) => b[1][1] - a[1][1] || cmp(a[0], b[0]))
        .map(([key, [label]]) => ({ key, label })),
    ],
    ingredients: [...ings.entries()].sort((a, b) => b[1] - a[1] || cmp(a[0], b[0])).map(([k]) => k),
    proteins: PROTEINS.filter((p) => proteins.has(p)),
  };
}

// ------------------------------------------------------------------------------------------------ sort

export const SORTS = [['recent', 'Recently changed'], ['az', 'A–Z'], ['stars', 'Rating, best first'], ['time', 'Cook time, short to long']];

/** In sort order. Recently changed is newest edit first; no rating or no time goes last; ties keep that order. */
export function sortBy(recipes, sort) {
  const recent = [...recipes].sort((a, b) => (b.updatedAt || b.createdAt || 0) - (a.updatedAt || a.createdAt || 0));
  if (sort === 'recent' || recent.length < 2) return recent;
  const nullsLast = (a, b, desc = false) => {
    if (a == null && b == null) return 0;
    if (a == null) return 1;
    if (b == null) return -1;
    const c = a < b ? -1 : a > b ? 1 : 0;
    return desc ? -c : c;
  };
  const minutes = (r) => { const m = effectiveMinutes(r); return m != null && m > 0 ? m : null; };
  const key = (r) => String(r.title || '').trim().toLowerCase();
  const by = {
    az: (a, b) => (key(a) < key(b) ? -1 : key(a) > key(b) ? 1 : 0),
    stars: (a, b) => nullsLast(a.rating ?? null, b.rating ?? null, true),
    time: (a, b) => nullsLast(minutes(a), minutes(b)),
  }[sort];
  return by ? recent.sort(by) : recent;
}
