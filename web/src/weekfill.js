// "Fill my week", the same as the phone's (coquina-app packages/core/src/plan/weekFill.ts, FillWeek.tsx): no AI, a
// plain rule. It fills the week's open meal slots from today on (a note or leftovers there count as taken), never puts
// one recipe twice in the week, splits the picks between favorites and new by the slider, and "Mixed" keeps the day
// before and after from repeating a main protein or cuisine. Pure: no Firebase or DOM, so node --test can load it.
//
// One difference: the phone also counts a recipe cooked in the last 60 days (its own cook log, which is not synced) as
// a favorite. The web has no cook log, so lastCooked is empty there unless a caller passes one.
import { fold, words } from './filters.js';

/** The app's MealSlot wire names, in its order, with the course each slot takes recipes from. */
export const FILL_SLOTS = [
  ['BREAKFAST', 'Breakfast', 'BREAKFAST'], ['LUNCH', 'Lunch', 'LUNCH'], ['DINNER', 'Dinner', 'DINNER'], ['SNACK', 'Snack', 'SNACKS'],
];
const COURSE_OF = Object.fromEntries(FILL_SLOTS.map(([s, , c]) => [s, c]));
const SLOT_INDEX = Object.fromEntries(FILL_SLOTS.map(([s], i) => [s, i]));
export const FILL_STEPS = [0, 25, 50, 75, 100];

// ------------------------------------------------------------------------------------------------ meal variety (Mixed)

const PROTEINS = new Map(Object.entries({
  chicken: 'chicken', chickens: 'chicken', poultry: 'chicken',
  beef: 'beef', steak: 'beef', steaks: 'beef', brisket: 'beef', sirloin: 'beef', veal: 'beef',
  pork: 'pork', bacon: 'pork', ham: 'pork', sausage: 'pork', sausages: 'pork', chorizo: 'pork', prosciutto: 'pork', pancetta: 'pork',
  turkey: 'turkey',
  lamb: 'lamb', mutton: 'lamb',
  fish: 'seafood', salmon: 'seafood', tuna: 'seafood', shrimp: 'seafood', prawn: 'seafood', prawns: 'seafood', seafood: 'seafood',
  cod: 'seafood', tilapia: 'seafood', halibut: 'seafood', crab: 'seafood', lobster: 'seafood', scallops: 'seafood', mussels: 'seafood', clams: 'seafood',
  tofu: 'tofu', tempeh: 'tofu',
  beans: 'beans', bean: 'beans', lentils: 'beans', lentil: 'beans', chickpeas: 'beans', chickpea: 'beans', garbanzo: 'beans',
  egg: 'eggs', eggs: 'eggs',
}));
const NOT_PROTEIN = new Set(['broth', 'stock', 'bouillon', 'sauce', 'paste', 'powder', 'base', 'fat', 'drippings', 'noodles', 'sprouts']);
const CUISINE_ALIAS = new Map(Object.entries({
  'tex mex': 'mexican', texmex: 'mexican', cajun: 'southern', creole: 'southern', 'soul food': 'southern',
  bbq: 'american', barbecue: 'american', 'middle eastern cuisine': 'middle eastern', lebanese: 'middle eastern',
  persian: 'middle eastern', turkish: 'middle eastern',
}));
const CUISINES = new Set([
  'italian', 'mexican', 'chinese', 'thai', 'indian', 'japanese', 'korean', 'vietnamese', 'french', 'greek',
  'mediterranean', 'spanish', 'american', 'southern', 'middle eastern', 'moroccan', 'caribbean', 'german',
  'british', 'irish', 'cuban', 'brazilian', 'peruvian', 'filipino', 'ethiopian', 'african', 'asian',
]);

function proteinIn(ws, eggs, line) {
  if (line && ws.some((w) => NOT_PROTEIN.has(w))) return null;
  for (const w of ws) {
    const p = PROTEINS.get(w);
    if (p !== undefined && (p !== 'eggs' || eggs)) return p;
  }
  return null;
}

export function mainProtein(r) {
  const title = words(r.title);
  const names = (r.ingredients || []).map((i) => words(i?.name || ''));
  for (const eggs of [false, true]) {
    const named = proteinIn(title, eggs, false);
    if (named !== null) return named;
    for (const w of names) {
      const p = proteinIn(w, eggs, true);
      if (p !== null) return p;
    }
  }
  return null;
}

export function cuisine(r) {
  for (const t of r.tags || []) {
    const f = fold(t).trim();
    const c = CUISINE_ALIAS.get(f) ?? f;
    if (CUISINES.has(c)) return c;
    for (const w of words(t)) {
      const cw = CUISINE_ALIAS.get(w) ?? w;
      if (CUISINES.has(cw)) return cw;
    }
  }
  return null;
}

const clash = (a, b) => (a.protein !== null && a.protein === b.protein ? 1 : 0) + (a.cuisine !== null && a.cuisine === b.cuisine ? 1 : 0);

// ------------------------------------------------------------------------------------------------ which recipes fit

const DINNER = new Set(['dinner', 'dinners', 'supper', 'main', 'mains', 'entree', 'entrees']);
const JOINERS = new Set(['with', 'and', 'in', 'on', 'over']);
const NOT_DINNER_NAMES = new Set([
  'bread', 'breads', 'muffins', 'biscuits', 'rolls', 'cookies', 'brownies', 'cupcakes', 'cheesecake', 'fudge',
  'pudding', 'frosting', 'icing', 'dressing', 'vinaigrette', 'marinade', 'rub', 'seasoning', 'jam', 'jelly',
  'preserves', 'syrup', 'pickles', 'granola', 'oatmeal', 'pancakes', 'waffles', 'smoothie', 'cocktail',
  'lemonade', 'coffee', 'latte', 'margarita',
]);
const NOT_DINNER = new Set([
  'dessert', 'desserts', 'cake', 'cakes', 'cookie', 'cookies', 'candy', 'drink', 'drinks', 'beverage',
  'beverages', 'cocktail', 'cocktails', 'smoothie', 'smoothies', 'sauce', 'sauces', 'dressing', 'dressings',
  'condiment', 'condiments', 'breakfast', 'brunch', 'snack', 'snacks', 'dip', 'dips', 'side', 'sides', 'bread',
  'breads', 'appetizer', 'appetizers', 'starter', 'starters', 'salad', 'salads', 'baking', 'pie', 'pies', 'jam',
  'jams', 'preserves', 'marinade', 'marinades', 'rub', 'rubs', 'seasoning', 'seasonings', 'coffee', 'icing',
  'frosting',
]);
const iceCream = (w) => w.some((x, i) => x === 'ice' && w[i + 1] === 'cream');
const saysDinner = (r) => (r.courses || []).includes('DINNER') || (r.tags || []).some((t) => words(t).some((w) => DINNER.has(w)));
function namesNoDinner(title) {
  const w = words(title);
  if (w.some((x) => JOINERS.has(x))) return false;
  return (w.length > 0 && NOT_DINNER_NAMES.has(w[w.length - 1])) || iceCream(w) || w[0] === 'pickled'
    || (w.length >= 2 && w[w.length - 2] === 'pie' && w[w.length - 1] === 'crust');
}

/** Dinner is one of its courses; or it has no course and neither a tag nor its name says it is clearly not. */
export function isDinner(r) {
  const courses = r.courses || [];
  if (courses.length > 0) return courses.includes('DINNER');
  if (saysDinner(r)) return true;
  return !(r.tags || []).some((t) => { const w = words(t); return w.some((x) => NOT_DINNER.has(x)) || iceCream(w); })
    && !namesNoDinner(r.title);
}

export const fitsSlot = (r, slot) => (slot === 'DINNER' ? isDinner(r) : (r.courses || []).includes(COURSE_OF[slot]));

// ------------------------------------------------------------------------------------------------ the draft

const RECENT_MS = 60 * 86400000;
const slotOfEntry = (e) => e.course || 'DINNER';

function shuffled(list, random) {
  const a = [...list];
  for (let i = a.length - 1; i > 0; i--) {
    const j = Math.floor(random() * (i + 1));
    [a[i], a[j]] = [a[j], a[i]];
  }
  return a;
}

function ordered(style, pool, lastCooked, now, random) {
  if (style === 'FAV') {
    return shuffled(pool.filter((r) => {
      const c = lastCooked.get(r.id);
      return r.favorite || (r.rating ?? 0) >= 4 || (c !== undefined && now - c <= RECENT_MS);
    }), random);
  }
  const fresh = [];
  const cooked = [];
  for (const r of pool) ((r.cookedCount || 0) <= 0 && !lastCooked.has(r.id) ? fresh : cooked).push(r);
  const sure = [];
  const maybe = [];
  for (const r of shuffled(fresh, random)) (saysDinner(r) ? sure : maybe).push(r);
  const byAge = cooked.map((r, i) => [lastCooked.get(r.id) ?? 0, i, r]).sort((a, b) => a[0] - b[0] || a[1] - b[1]).map(([, , r]) => r);
  return [...sure, ...maybe, ...byAge];
}

function firstOfEachTitle(rs, seen) {
  return rs.filter((r) => {
    const t = fold(r.title);
    if (seen.has(t)) return false;
    seen.add(t);
    return true;
  });
}

/** The days from..to (inclusive, from today on) with nothing in that slot. to defaults to a week from from. */
export function openDays(from, today, entries, slot, to = from + 6) {
  const taken = new Set(entries.filter((e) => slotOfEntry(e) === slot).map((e) => e.epochDay));
  const out = [];
  for (let d = from; d <= to; d++) if (d >= today && !taken.has(d)) out.push(d);
  return out;
}

/** How many of n go to favorites at percent, rounded half up: [favorites, new]. */
export function split(n, percent) {
  const p = Math.min(100, Math.max(0, percent));
  const fav = Math.trunc((Math.max(0, n) * p + 50) / 100);
  return [fav, Math.max(0, n) - fav];
}

/** "3 favorites, 4 new" / "All 7 favorites" / "All 7 new"; with Sounds good picks (Todd, 2026-12-02), "2 Sounds good,
 * 3 favorites, 2 new" (the slider splits what is left). */
export function mixLabel(n, percent, soundsGood = 0) {
  if (n <= 0) return 'Nothing open on those dates';
  const sg = Math.min(Math.max(0, soundsGood), n);
  if (sg > 0) {
    const head = sg === n && n > 1 ? `All ${sg} Sounds good` : `${sg} Sounds good`;
    if (sg === n) return head;
    const [f, x] = split(n - sg, percent);
    return [head, f > 0 ? `${f} favorite${f === 1 ? '' : 's'}` : null, x > 0 ? `${x} new` : null].filter(Boolean).join(', ');
  }
  const [fav, fresh] = split(n, percent);
  if (fresh === 0) return n === 1 ? '1 favorite' : `All ${n} favorites`;
  if (fav === 0) return n === 1 ? '1 new' : `All ${n} new`;
  return `${fav} favorite${fav === 1 ? '' : 's'}, ${fresh} new`;
}

class Neighbours {
  constructor(entries, recipes) {
    this.days = new Map();
    this.kinds = new Map();
    const byId = new Map(recipes.map((r) => [r.id, r]));
    for (const e of entries) {
      const r = e.recipeId ? byId.get(e.recipeId) : undefined;
      if (r) this.add(e.epochDay, r);
    }
  }
  kind(r) {
    if (!this.kinds.has(r.id)) this.kinds.set(r.id, { protein: mainProtein(r), cuisine: cuisine(r) });
    return this.kinds.get(r.id);
  }
  add(day, r) {
    if (!this.days.has(day)) this.days.set(day, []);
    this.days.get(day).push(this.kind(r));
  }
  bestIndex(line, day) {
    let best = 0;
    let bestScore = -1;
    for (let i = 0; i < line.length; i++) {
      const k = this.kind(line[i]);
      let s = 0;
      for (const o of [...(this.days.get(day - 1) || []), ...(this.days.get(day + 1) || [])]) s += clash(k, o);
      if (s === 0) return i;
      if (bestScore < 0 || s < bestScore) { best = i; bestScore = s; }
    }
    return best;
  }
}

/**
 * One slot: split of the days from the favorites line, the rest from the new line, spread through the week.
 *
 * Sounds good (Todd, 2026-12-02: "When you do 'plan my week/month' give an option for including sounds goods"), when
 * soundsGood has any (the list from sounds_good.js, best first, while "Include Sounds good recipes" is on): those that
 * fit the slot and are not already planned in the range go first, a line of their own, as many days as there are of
 * them (up to every day), spread like the favorites; the slider then splits the days left. Mixed, one recipe per title
 * and never twice in the range hold for them too; what is left of them is first in line for Swap. Empty or omitted:
 * the draft is exactly what it was. The app's core WeekFill.draftMix does the same.
 */
export function draftMix(percent, days, recipes, entries, lastCooked, now, { slot = 'DINNER', mixed = false, random = Math.random, soundsGood = [] } = {}) {
  const used = new Set(entries.filter((e) => e.recipeId).map((e) => e.recipeId));
  const seen = new Set(entries.map((e) => fold(e.title)));
  const sgIds = new Set();
  const sgPool = soundsGood.filter((r) => {
    if (used.has(r.id) || sgIds.has(r.id) || !fitsSlot(r, slot)) return false;
    sgIds.add(r.id);
    return true;
  });
  const sgQ = firstOfEachTitle(sgPool, seen);
  const sg = Math.min(days.length, sgQ.length);
  const pool = recipes.filter((r) => !used.has(r.id) && !sgIds.has(r.id) && fitsSlot(r, slot));
  const favs = ordered('FAV', pool, lastCooked, now, random);
  const favIds = new Set(favs.map((r) => r.id));
  const fresh = ordered('NEW', pool, lastCooked, now, random).filter((r) => !favIds.has(r.id));
  const favQ = firstOfEachTitle(favs, seen);
  const newQ = firstOfEachTitle(fresh, seen);
  const left = days.length - sg;
  const [wantFav, wantNew] = split(left, percent);
  let fav = Math.min(wantFav, favQ.length);
  let nu = Math.min(wantNew, newQ.length);
  let short = left - fav - nu;
  const moreFav = Math.min(favQ.length - fav, short);
  fav += moreFav;
  short -= moreFav;
  nu += Math.min(newQ.length - nu, short);
  const rest = fav + nu;
  const all = sg + rest;
  const picks = [];
  const near = mixed ? new Neighbours(entries, recipes) : null;
  let si = 0;
  let fi = 0;
  let ni = 0;
  let j = 0;
  for (let i = 0; i < all; i++) {
    // Sounds good when its running share falls behind (never, with none); otherwise favorites / new as before.
    const takeSg = si < sg && (j >= rest || si * all <= i * sg);
    let queue;
    if (takeSg) {
      si++;
      queue = sgQ;
    } else {
      const takeFav = ni >= nu || (fi < fav && fi * rest <= j * fav);
      if (takeFav) fi++; else ni++;
      j++;
      queue = takeFav ? favQ : newQ;
    }
    const r = queue.splice(near ? near.bestIndex(queue, days[i]) : 0, 1)[0];
    near?.add(days[i], r);
    picks.push({ epochDay: days[i], recipe: r, slot });
  }
  return { picks, spare: [...sgQ, ...favQ, ...newQ], openNights: days.length, short: days.length - picks.length, soundsGood: sg };
}

/**
 * Several slots: draftMix per slot in the app's slot order, never one recipe twice in the range.
 * Plan my meals (Todd, 2026-11-30): the range is the dates picked (to defaults to a week); entries are the plan
 * entries inside it. A range longer than a week still never repeats a recipe, so a small box runs short sooner.
 */
export function draftWeek(percent, slots, weekStart, today, recipes, entries, lastCooked, now, { mixed = false, random = Math.random, to = weekStart + 6, soundsGood = [] } = {}) {
  const picks = [];
  const spare = [];
  const taken = [...entries];
  let open = 0;
  let sg = 0;
  for (const [slot] of FILL_SLOTS) {
    if (!slots.includes(slot)) continue;
    const days = openDays(weekStart, today, entries, slot, to);
    if (!days.length) continue;
    open += days.length;
    const d = draftMix(percent, days, recipes, taken, lastCooked, now, { slot, mixed, random, soundsGood });
    sg += d.soundsGood;
    picks.push(...d.picks);
    for (const p of d.picks) taken.push({ epochDay: p.epochDay, title: p.recipe.title, recipeId: p.recipe.id, course: slot });
    for (const r of d.spare) if (!spare.some((s) => s.id === r.id) && !picks.some((p) => p.recipe.id === r.id)) spare.push(r);
  }
  picks.sort((a, b) => a.epochDay - b.epochDay || SLOT_INDEX[a.slot] - SLOT_INDEX[b.slot]);
  return { picks, spare, openNights: open, short: open - picks.length, soundsGood: sg };
}

const pickKey = (p) => `${p.epochDay}|${p.slot}`;

/** Another recipe for that pick; the one it had goes to the back of the line. */
export function swapPick(d, key) {
  const next = d.spare[0];
  const old = d.picks.find((p) => pickKey(p) === key);
  if (!next || !old) return d;
  return { ...d, picks: d.picks.map((p) => (p === old ? { ...p, recipe: next } : p)), spare: [...d.spare.slice(1), old.recipe] };
}

/** Leaves that slot empty. */
export function removePick(d, key) {
  const old = d.picks.find((p) => pickKey(p) === key);
  if (!old) return d;
  return { ...d, picks: d.picks.filter((p) => p !== old), spare: [...d.spare, old.recipe] };
}
export { pickKey };

/** Only the picks whose day and slot are still empty, and whose recipe is not already in the range (addWhereFree). */
export function whereFree(picks, entriesNow) {
  const takenSlots = new Set(entriesNow.map((e) => `${e.epochDay}|${slotOfEntry(e)}`));
  const takenRecipes = new Set(entriesNow.filter((e) => e.recipeId).map((e) => e.recipeId));
  const free = [];
  for (const p of picks) {
    const k = pickKey(p);
    if (takenSlots.has(k) || takenRecipes.has(p.recipe.id)) continue;
    takenSlots.add(k);
    takenRecipes.add(p.recipe.id);
    free.push(p);
  }
  return free;
}
