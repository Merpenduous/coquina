// Sounds good, for Plan my meals (Todd, 2026-12-02): "on rate - those aren't doing 'sounds good' to add to suggestions
// for the week, they are just adding to 'sounds good' in general. When you do 'plan my week/month' give an option for
// including sounds goods." The same list as the app's (coquina-app packages/core/src/plan/soundsGood.ts), in plain JS
// so node --test can load it:
// - the person's own thumbs up in Rate on recipes in their box (users/{uid}/foodCourt/{yyyy-mm-dd}
//   {votes: {m_<recipeId>: 'up' | 'down'}}; the latest answer on a card wins), and
// - the family's Sounds good (families/{fid}/mealWishes), on the family's plan.
// Todd (2026-12-02, round 4): "Sounds good stays until the person changes it", and planning never takes it off: every
// Rate answer counts however old (RATE_ALL), an older build's plannedFor on a wish is ignored, and the planner rotates
// (order: the ones not planned or cooked since their Sounds good first, then the least recently planned or cooked).
// And "sounds good filter by people in family or group": who said it on each recipe of a box (whoInBox), the people
// the filter offers (people), and the planner's people choice (byPeople). Thumbs up on a group's recipe is not on the
// planner's list (a group recipe can't be planned), but it is in that group's filter.

const DAY_MS = 86400000;
const OWN_KEY = 'm_';
/** As the app's FOOD_COURT_MEMORY_DAYS: how far back an answer keeps a card out of Rate's deck (only the deck). */
export const RATE_MEMORY_DAYS = 90;
/** As the app's CourtDays.ALL: read Rate's answers from here, every day doc (Sounds good never expires). */
export const RATE_ALL = '0000-01-01';
/** As the app's SOUNDS_GOOD_ANYONE: the filter's "Anyone". */
export const ANYONE = '*';

const epochDayOfIso = (iso) => {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(iso);
  return m ? Math.floor(Date.UTC(Number(m[1]), Number(m[2]) - 1, Number(m[3])) / DAY_MS) : null;
};

/** The first day doc id that still keeps a card out of Rate's deck on epochDay (the app's CourtDays.sinceId). */
export function rateSinceId(epochDay) {
  return new Date((epochDay - RATE_MEMORY_DAYS + 1) * DAY_MS).toISOString().slice(0, 10);
}

/** Rate's cards the person's latest answer is a thumbs up on: card key -> epoch day of that answer. */
export function rateUps(dayDocs) {
  const latest = new Map();
  const sorted = [...dayDocs].filter(([id]) => epochDayOfIso(id) !== null).sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0));
  for (const [id, data] of sorted) {
    const votes = data && typeof data.votes === 'object' && data.votes ? data.votes : {};
    for (const [key, v] of Object.entries(votes)) if (v === 'up' || v === 'down') latest.set(key, { v, day: epochDayOfIso(id) });
  }
  const out = new Map();
  for (const [key, { v, day }] of latest) if (v === 'up') out.set(key, day);
  return out;
}

/** [{recipeId, since}] from Rate's day docs ([[id, data]]): thumbs up on your own recipes, newest first; with [me],
 *  each says who ({by: [me]}). */
export function fromRate(dayDocs, me = null) {
  const out = [];
  for (const [key, since] of rateUps(dayDocs)) {
    if (!key.startsWith(OWN_KEY) || key.length <= OWN_KEY.length) continue;
    out.push(me === null ? { recipeId: key.slice(OWN_KEY.length), since } : { recipeId: key.slice(OWN_KEY.length), since, by: [me] });
  }
  return out.sort((a, b) => b.since - a.since);
}

/** [{recipeId, since, by}] from meal wishes (planned ones too), most votes (members) first; only `by`'s own when given. */
export function fromWishes(wishes, by = null) {
  const groups = new Map();
  for (const w of wishes) {
    if (!w || !w.recipeId || (by !== null && w.wishedBy !== by)) continue;
    if (!groups.has(w.recipeId)) groups.set(w.recipeId, []);
    groups.get(w.recipeId).push(w);
  }
  return [...groups.entries()]
    .map(([recipeId, ws]) => ({ recipeId, who: [...new Set(ws.map((w) => w.wishedBy))], at: Math.max(0, ...ws.map((w) => w.wishedAt || 0)) }))
    .sort((a, b) => b.who.length - a.who.length || b.at - a.at)
    .map(({ recipeId, at, who }) => ({ recipeId, since: Math.floor(at / DAY_MS), by: who }));
}

/** One list: the first list's order first; a recipe on several keeps its first place, its latest day and everyone. */
export function mergeMarks(...lists) {
  const out = [];
  const at = new Map();
  for (const list of lists) {
    for (const m of list) {
      const i = at.get(m.recipeId);
      if (i === undefined) { at.set(m.recipeId, out.length); out.push(m); continue; }
      const was = out[i];
      const by = was.by === undefined && m.by === undefined ? undefined : [...new Set([...(was.by || []), ...(m.by || [])])];
      out[i] = { recipeId: was.recipeId, since: Math.max(was.since, m.since), ...(by === undefined ? {} : { by }) };
    }
  }
  return out;
}

/** The planner's people choice: only marks someone in [uids] (a Set) said; null = everyone's. */
export function byPeople(marks, uids) {
  if (uids == null) return [...marks];
  return marks.filter((m) => (m.by || []).some((u) => uids.has(u)));
}

/** The planner's order (round 4: it rotates, nothing is dropped): not cooked (lastCooked: id -> epoch ms) and not on
 *  the plan (entries) on or after their day first, in the list's order; then the least recently planned or cooked. */
export function order(marks, planEntries, lastCooked = new Map()) {
  const lastPlanned = new Map();
  for (const e of planEntries) {
    if (!e.recipeId || !Number.isInteger(e.epochDay)) continue;
    if (!lastPlanned.has(e.recipeId) || e.epochDay > lastPlanned.get(e.recipeId)) lastPlanned.set(e.recipeId, e.epochDay);
  }
  const fresh = [];
  const used = [];
  marks.forEach((m, i) => {
    const cooked = lastCooked.get(m.recipeId);
    const uses = [cooked === undefined ? null : Math.floor(cooked / DAY_MS), lastPlanned.has(m.recipeId) ? lastPlanned.get(m.recipeId) : null]
      .filter((d) => d !== null && d >= m.since);
    if (!uses.length) fresh.push(m);
    else used.push({ m, last: Math.max(...uses), i });
  });
  used.sort((a, b) => a.last - b.last || a.i - b.i);
  return [...fresh, ...used.map((u) => u.m)];
}

/** Was "still to try" (it dropped a recipe once planned or cooked); now the same rotation as order. */
export function stillToTry(marks, planEntries, lastCooked = new Map()) {
  return order(marks, planEntries, lastCooked);
}

/**
 * Who said Sounds good on each recipe of a box, by its id there (the app's SoundsGood.whoInBox): Map recipeId -> Set of
 * uids. [box]: {kind: 'own'} | {kind: 'family', familyId} (the family's or a friend group's box) | {kind: 'group',
 * groupId}. [days]: Rate's day docs ([[id, data]]); [wishes]: that family's or friend group's (on My box, the current
 * family's); [groupMarks]: Map recipeId -> {uid: at}, from a Cooking Class's vote copy.
 */
export function whoInBox(box, { me = null, days = [], wishes = [], groupMarks = new Map() } = {}) {
  const out = new Map();
  const add = (rid, u) => {
    if (!rid || !u) return;
    if (!out.has(rid)) out.set(rid, new Set());
    out.get(rid).add(u);
  };
  const prefix = box.kind === 'own' ? OWN_KEY : box.kind === 'family' ? `f_${box.familyId}_` : `g_${box.groupId}_`;
  if (me) for (const key of rateUps(days).keys()) if (key.startsWith(prefix)) add(key.slice(prefix.length), me);
  if (box.kind !== 'group') for (const w of wishes) if (w) add(w.recipeId, w.wishedBy);
  if (box.kind === 'group') for (const [rid, byUid] of groupMarks) for (const u of Object.keys(byUid || {})) add(rid, u);
  return out;
}

/** The people the filter offers: Anyone (with anyone besides you), You, then the rest by name; [blocked] left out. */
export function people(who, me, names = new Map(), blocked = new Set()) {
  const others = new Set();
  for (const uids of who.values()) for (const u of uids) if (u !== me && !blocked.has(u)) others.add(u);
  const rest = [...others].map((uid) => ({ uid, name: (names.get(uid) || '').trim() || 'Someone' }))
    .sort((a, b) => a.name.toLowerCase().localeCompare(b.name.toLowerCase()) || (a.uid < b.uid ? -1 : 1));
  return [...(rest.length ? [{ uid: ANYONE, name: 'Anyone' }] : []), ...(me ? [{ uid: me, name: 'You' }] : []), ...rest];
}

/** The who-map without people [blocked]. */
export function withoutBlocked(who, blocked = new Set()) {
  const out = new Map();
  for (const [rid, uids] of who) {
    const keep = new Set([...uids].filter((u) => !blocked.has(u)));
    if (keep.size) out.set(rid, keep);
  }
  return out;
}

/** Whether someone in [picked] (a Set of uids, ANYONE for anybody) said Sounds good on recipe [id]. */
export function saidBy(who, id, picked) {
  const s = who.get(id);
  if (!s || !s.size) return false;
  if (picked.has(ANYONE)) return true;
  for (const u of s) if (picked.has(u)) return true;
  return false;
}

/** Recipe Votes copy docs ([[id, data]]) -> Map recipeId -> {uid: at} (the app's GroupDocs.parseSoundsGoodCopy). */
export function parseSoundsGoodCopy(docs) {
  const out = new Map();
  for (const [id, data] of docs) {
    if (id === 'meta') continue;
    const sg = data && data.soundsGood;
    if (!sg || typeof sg !== 'object') continue;
    for (const [rid, byUid] of Object.entries(sg)) {
      if (!byUid || typeof byUid !== 'object') continue;
      const v = { ...(out.get(rid) || {}) };
      for (const [u, at] of Object.entries(byUid)) if (typeof at === 'number' && Number.isFinite(at)) v[u] = at;
      if (Object.keys(v).length) out.set(rid, v);
    }
  }
  return out;
}

/** A friend group's wish id: one per person per recipe (the app's FamilyWishIds.of). */
export function wishIdOf(uid, recipeId) {
  return `sg-${uid}-${recipeId}`.replace(/[^A-Za-z0-9_-]/g, '_').slice(0, 300);
}

/** The recipes, in order (resolve: the person's own copy, else the family's snapshot; null = gone). */
export function marksToRecipes(marks, resolve) {
  return marks.map((m) => resolve(m.recipeId)).filter(Boolean);
}
