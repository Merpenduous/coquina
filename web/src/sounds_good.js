// Sounds good, for Plan my meals (Todd, 2026-12-02): "on rate - those aren't doing 'sounds good' to add to suggestions
// for the week, they are just adding to 'sounds good' in general. When you do 'plan my week/month' give an option for
// including sounds goods." The same list as the app's (coquina-app packages/core/src/plan/soundsGood.ts), in plain JS
// so node --test can load it:
// - the person's own thumbs up in the app's Rate on recipes in their box (users/{uid}/foodCourt/{yyyy-mm-dd}
//   {votes: {m_<recipeId>: 'up' | 'down'}}, the last 90 days; the latest answer on a card wins), and
// - the family's Sounds good (families/{fid}/mealWishes not yet on a day), on the family's plan.
// A Sounds good recipe stops being preferred once it is on the plan on or after the day it got its Sounds good (the
// app also counts its cook log, which the web does not have). Thumbs up on a group's recipe is not on the list.

const DAY_MS = 86400000;
const OWN_KEY = 'm_';
/** As the app's FOOD_COURT_MEMORY_DAYS: how far back Rate's answers count. */
export const RATE_MEMORY_DAYS = 90;

const epochDayOfIso = (iso) => {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(iso);
  return m ? Math.floor(Date.UTC(Number(m[1]), Number(m[2]) - 1, Number(m[3])) / DAY_MS) : null;
};

/** The first day doc id that still counts on epochDay (the app's CourtDays.sinceId). */
export function rateSinceId(epochDay) {
  return new Date((epochDay - RATE_MEMORY_DAYS + 1) * DAY_MS).toISOString().slice(0, 10);
}

/** [{recipeId, since}] from Rate's day docs ([[id, data]]): thumbs up on your own recipes, newest first. */
export function fromRate(dayDocs) {
  const latest = new Map();
  const sorted = [...dayDocs].filter(([id]) => epochDayOfIso(id) !== null).sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0));
  for (const [id, data] of sorted) {
    const votes = data && typeof data.votes === 'object' && data.votes ? data.votes : {};
    for (const [key, v] of Object.entries(votes)) if (v === 'up' || v === 'down') latest.set(key, { v, day: epochDayOfIso(id) });
  }
  const out = [];
  for (const [key, { v, day }] of latest) {
    if (v === 'up' && key.startsWith(OWN_KEY) && key.length > OWN_KEY.length) out.push({ recipeId: key.slice(OWN_KEY.length), since: day });
  }
  return out.sort((a, b) => b.since - a.since);
}

/** [{recipeId, since}] from meal wishes not yet on a day, most votes (members) first; only `by`'s own when given. */
export function fromWishes(wishes, by = null) {
  const groups = new Map();
  for (const w of wishes) {
    if (w.plannedFor != null || !w.recipeId || (by !== null && w.wishedBy !== by)) continue;
    if (!groups.has(w.recipeId)) groups.set(w.recipeId, []);
    groups.get(w.recipeId).push(w);
  }
  return [...groups.entries()]
    .map(([recipeId, ws]) => ({ recipeId, voters: new Set(ws.map((w) => w.wishedBy)).size, at: Math.max(0, ...ws.map((w) => w.wishedAt || 0)) }))
    .sort((a, b) => b.voters - a.voters || b.at - a.at)
    .map(({ recipeId, at }) => ({ recipeId, since: Math.floor(at / DAY_MS) }));
}

/** One list: the first list's order first; a recipe on several keeps its first place and its latest day. */
export function mergeMarks(...lists) {
  const out = [];
  const at = new Map();
  for (const list of lists) {
    for (const m of list) {
      const i = at.get(m.recipeId);
      if (i === undefined) { at.set(m.recipeId, out.length); out.push(m); } else if (m.since > out[i].since) out[i] = { ...out[i], since: m.since };
    }
  }
  return out;
}

/** The ones still to try: not cooked (lastCooked: id -> epoch ms) and not on the plan (entries) on or after their day. */
export function stillToTry(marks, planEntries, lastCooked = new Map()) {
  const lastPlanned = new Map();
  for (const e of planEntries) {
    if (!e.recipeId || !Number.isInteger(e.epochDay)) continue;
    if (!lastPlanned.has(e.recipeId) || e.epochDay > lastPlanned.get(e.recipeId)) lastPlanned.set(e.recipeId, e.epochDay);
  }
  return marks.filter((m) => {
    const cooked = lastCooked.get(m.recipeId);
    if (cooked !== undefined && Math.floor(cooked / DAY_MS) >= m.since) return false;
    const p = lastPlanned.get(m.recipeId);
    return p === undefined || p < m.since;
  });
}

/** The recipes, in order (resolve: the person's own copy, else the family's snapshot; null = gone). */
export function marksToRecipes(marks, resolve) {
  return marks.map((m) => resolve(m.recipeId)).filter(Boolean);
}
