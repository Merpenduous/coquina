// Seeds the Firestore EMULATOR (project demo-coquina) with recipes, a meal plan and a grocery list for one uid, in
// the app's own sync format (every field stamped in _ts, doubles kept as doubles). Never points at a real project.
//
//   node tools\seed-emulator.mjs            seeds the first account in the Auth emulator
//   node tools\seed-emulator.mjs <uid>
const HOST = 'http://127.0.0.1';
const PROJECT = 'demo-coquina';
const FS = `${HOST}:8280/v1/projects/${PROJECT}/databases/(default)/documents`;
const AUTH = { Authorization: 'Bearer owner', 'Content-Type': 'application/json' };

class D { constructor(v) { this.v = v; } } // force a double, as the phone writes 2.0
const dbl = (v) => new D(v);

function val(v) {
  if (v === null || v === undefined) return { nullValue: null };
  if (v instanceof D) return { doubleValue: v.v };
  if (typeof v === 'boolean') return { booleanValue: v };
  if (typeof v === 'number') return Number.isInteger(v) ? { integerValue: String(v) } : { doubleValue: v };
  if (typeof v === 'string') return { stringValue: v };
  if (Array.isArray(v)) return { arrayValue: { values: v.map(val) } };
  return { mapValue: { fields: Object.fromEntries(Object.entries(v).map(([k, x]) => [k, val(x)])) } };
}

async function put(path, fields, at) {
  const ts = Object.fromEntries(Object.keys(fields).map((k) => [k, at]));
  const body = { fields: Object.fromEntries(Object.entries({ ...fields, _ts: ts }).map(([k, v]) => [k, val(v)])) };
  const r = await fetch(`${FS}/${path}`, { method: 'PATCH', headers: AUTH, body: JSON.stringify(body) });
  if (!r.ok) throw new Error(`${path}: ${r.status} ${await r.text()}`);
}

async function firstUid() {
  const r = await fetch(`${HOST}:9299/emulator/v1/projects/${PROJECT}/accounts`, { headers: AUTH });
  const j = await r.json();
  const users = j.userInfo || j.users || [];
  if (!users.length) throw new Error('No account in the Auth emulator yet: sign in on the site first.');
  return users[0].localId;
}

const ing = (raw, name, min, unit, extra = {}) => ({
  raw, amount: min == null ? null : { min: dbl(min), max: null }, unit: unit ?? null, unitText: null, name, note: null,
  section: null, ...extra,
});
const step = (text) => ({ text, section: null, ingredientRefs: [], detail: null, highlights: [] });

function recipe(id, title, o) {
  return [id, {
    title, description: o.description ?? '', photo: o.photo ?? null, photoRef: null, prepMinutes: o.prep ?? null,
    cookMinutes: o.cook ?? null, totalMinutes: null, servings: o.servings ?? 4, yieldText: null,
    sourceUrl: o.sourceUrl ?? null, sourceName: o.sourceName ?? null, ingredients: o.ingredients, steps: o.steps,
    simplifiedSteps: null, tags: o.tags ?? [], courses: o.courses ?? [], favorite: o.favorite ?? false,
    rating: o.rating ?? null, notes: o.notes ?? '', boxId: 'my-box', cookedCount: o.cooked ?? 0,
    createdAt: o.createdAt, updatedAt: o.createdAt, isDeleted: false,
  }];
}

const uid = process.argv[2] || await firstUid();
const now = Date.now();
const today = Math.floor(Date.UTC(new Date().getFullYear(), new Date().getMonth(), new Date().getDate()) / 86400000);

const recipes = [
  recipe('11111111-1111-4111-8111-111111111111', 'Tomato soup', {
    description: 'Smooth, bright and ready in half an hour.', prep: 10, cook: 25, courses: ['LUNCH', 'DINNER'],
    favorite: true, rating: 5, cooked: 3, createdAt: now - 5e8, tags: ['soup', 'vegetarian'],
    notes: 'Add a pinch of sugar if the tomatoes are sharp.',
    ingredients: [ing('2 tbsp olive oil', 'olive oil', 2, 'TBSP'), ing('1 onion, chopped', 'onion', 1, null),
      ing('2 cloves garlic', 'garlic', 2, null, { unitText: 'cloves' }),
      ing('28 oz canned tomatoes', 'canned tomatoes', 28, 'OZ'), ing('2 cups stock', 'stock', 2, 'CUP'),
      ing('salt and pepper', 'salt and pepper', null, null)],
    steps: [step('Warm the oil and soften the onion for 8 minutes.'), step('Add the garlic for 1 minute.'),
      step('Add tomatoes and stock; simmer 15 minutes.'), step('Blend smooth and season.')],
  }),
  recipe('22222222-2222-4222-8222-222222222222', 'Overnight oats', {
    prep: 5, courses: ['BREAKFAST'], rating: 4, createdAt: now - 4e8,
    ingredients: [ing('1/2 cup oats', 'oats', 0.5, 'CUP'), ing('1/2 cup milk', 'milk', 0.5, 'CUP'),
      ing('1 tbsp honey', 'honey', 1, 'TBSP'), ing('berries', 'berries', null, null)],
    steps: [step('Stir everything together in a jar.'), step('Chill overnight. Top with berries.')],
  }),
  recipe('33333333-3333-4333-8333-333333333333', 'Sheet-pan chicken', {
    prep: 15, cook: 35, courses: ['DINNER'], favorite: true, createdAt: now - 3e8, servings: 4,
    sourceUrl: 'https://example.com/sheet-pan-chicken', sourceName: 'Example Kitchen',
    ingredients: [ing('4 chicken thighs', 'chicken thighs', 4, null), ing('1 lb potatoes', 'potatoes', 1, 'LB'),
      ing('1 lemon', 'lemon', 1, null), ing('2 tbsp olive oil', 'olive oil', 2, 'TBSP')],
    steps: [step('Heat the oven to 425°F.'), step('Toss everything with oil, salt and lemon.'),
      step('Roast 35 minutes until golden.')],
  }),
  recipe('44444444-4444-4444-8444-444444444444', 'Hummus plate', {
    prep: 10, courses: ['LUNCH', 'SNACKS'], createdAt: now - 2e8,
    ingredients: [ing('1 can chickpeas', 'chickpeas', 1, null, { unitText: 'can' }), ing('2 tbsp tahini', 'tahini', 2, 'TBSP'),
      ing('1 lemon', 'lemon', 1, null)],
    steps: [step('Blend chickpeas, tahini, lemon and a splash of water.'), step('Serve with vegetables and pita.')],
  }),
];
for (const [id, f] of recipes) await put(`users/${uid}/recipes/${id}`, f, now - 1000);

const plan = [
  [today, '11111111-1111-4111-8111-111111111111', 'Tomato soup', 'DINNER'],
  [today + 1, '22222222-2222-4222-8222-222222222222', 'Overnight oats', 'BREAKFAST'],
  [today + 1, '33333333-3333-4333-8333-333333333333', 'Sheet-pan chicken', 'DINNER'],
  [today + 2, '44444444-4444-4444-8444-444444444444', 'Hummus plate', 'LUNCH'],
  [today + 3, '33333333-3333-4333-8333-333333333333', 'Sheet-pan chicken', null],
];
let n = 0;
for (const [day, rid, title, course] of plan) {
  await put(`users/${uid}/plan/aaaaaaaa-0000-4000-8000-00000000000${n++}`, {
    epochDay: day, kind: 'RECIPE', title, recipeId: rid, servings: null, note: null, makesExtra: false, course,
    isDeleted: false,
  }, now - 1000);
}
await put(`users/${uid}/plan/aaaaaaaa-0000-4000-8000-000000000009`, {
  epochDay: today + 4, kind: 'NOTE', title: 'Pizza night out', recipeId: null, servings: null, note: null,
  makesExtra: false, course: 'DINNER', isDeleted: false,
}, now - 1000);

const groc = [
  ['Lemons', 'lemon', 'PRODUCE', 2, null, false],
  ['Milk', 'milk', 'DAIRY_EGGS', null, null, false],
  ['Chicken thighs', 'chicken thigh', 'MEAT_SEAFOOD', 4, 'Meijer', false],
  ['Oats', 'oat', 'PASTA_GRAINS', null, 'Meijer', true],
  ['Paper towels', 'paper towel', 'OTHER', null, null, false],
];
n = 0;
for (const [name, key, category, amt, store, checked] of groc) {
  const f = {
    key, name, amount: amt == null ? null : { min: dbl(amt), max: null }, unit: null, unitText: null, category,
    fromRecipes: [], checked, manual: true, pantryNote: null, sources: [], sortOrder: n, isDeleted: false,
  };
  if (store) f.store = store;
  await put(`users/${uid}/grocery/bbbbbbbb-0000-4000-8000-00000000000${n++}`, f, now - 1000);
}
console.log(`Seeded ${recipes.length} recipes, ${plan.length + 1} plan entries, ${groc.length} grocery items for ${uid}`);
