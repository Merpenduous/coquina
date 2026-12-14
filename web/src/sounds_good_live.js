// The Sounds good filter's data on the website (Todd, 2026-12-02: "sounds good filter by people in family or group"):
// who said Sounds good on each recipe of the box showing on Recipes, as the app's LibraryScreen works it out
// (sounds_good.js whoInBox). Listened to only while the Filters panel is open or a person is picked, and only for the
// box showing: your Rate answers (users/{uid}/foodCourt, every one: Sounds good never expires), a friend group's
// mealWishes, or a Cooking Class's vote copy (groups/{g}/recipeVotes). The family's wishes are already in the store.
// Each change redraws the page (store.changed), which draws the box again with the new who-map.
import { state, uid, familyShareId, changed } from './store.js';
import { onUserChange } from './user_resets.js';
import { watchFoodCourt, watchCollection, watchGroupSoundsGood } from './firebase.js';
import { whoInBox, withoutBlocked, people, RATE_ALL } from './sounds_good.js';
import { blockedNow } from './safety.js';

let live = { key: null, days: [], daysIn: false, friend: [], groupMarks: new Map(), stops: [] };

// Sign-out ended these listeners; the same person signing in again has the same key, so forget it and start afresh.
onUserChange(() => {
  stopAll();
  live = { key: null, days: [], daysIn: false, friend: [], groupMarks: new Map(), stops: [] };
});

function stopAll() {
  for (const s of live.stops) { try { s?.(); } catch { /* already gone */ } }
}

const friendOf = (boxKey) => (boxKey?.startsWith('friends:') ? boxKey.slice('friends:'.length) : null);
const isClass = (boxKey) => !!boxKey && boxKey !== 'me' && boxKey !== 'family' && !friendOf(boxKey);

/** Starts (or, with [needed] false, stops) the listeners for [boxKey]. Cheap to call on every draw. */
export function follow(boxKey, needed) {
  const me = uid();
  const key = needed && me ? `${me}|${boxKey}` : null;
  if (key === live.key) return;
  stopAll();
  live = { key, days: [], daysIn: false, friend: [], groupMarks: new Map(), stops: [] };
  if (!key) return;
  const mine = live;
  live.stops.push(watchFoodCourt(me, RATE_ALL, (days) => { if (live !== mine) return; mine.days = days; mine.daysIn = true; changed(); }));
  const fid = friendOf(boxKey);
  if (fid) {
    live.stops.push(watchCollection(`families/${fid}`, 'mealWishes', (docs) => {
      if (live !== mine) return;
      mine.friend = [...docs.values()];
      changed();
    }, () => {}));
  } else if (isClass(boxKey)) {
    live.stops.push(watchGroupSoundsGood(boxKey, (m) => { if (live !== mine) return; mine.groupMarks = m; changed(); }));
  }
}

/** The family's wishes for the family box or My box (while the family shares; the store loads them whichever plan
 *  shows, 2026-12-02). */
function familyWishes() {
  return familyShareId() && familyShareId() === state.familyId ? [...state.wishes.values()] : [];
}

/** Map recipeId -> Set of uids who said Sounds good, for the box showing (blocked people left out). */
export function whoFor(boxKey) {
  if (!live.key) return new Map();
  const me = uid() ?? null;
  const fid = friendOf(boxKey);
  const raw = boxKey === 'me' ? whoInBox({ kind: 'own' }, { me, days: live.days, wishes: familyWishes() })
    : boxKey === 'family' ? whoInBox({ kind: 'family', familyId: state.familyId }, { me, days: live.days, wishes: familyWishes() })
      : fid ? whoInBox({ kind: 'family', familyId: fid }, { me, days: live.days, wishes: live.friend })
        : whoInBox({ kind: 'group', groupId: boxKey }, { me, days: live.days, groupMarks: live.groupMarks });
  return withoutBlocked(raw, new Set(blockedNow().keys()));
}

/** The people the filter offers for the box: Anyone, You, then the rest by name. */
export function peopleFor(boxKey, who = whoFor(boxKey)) {
  const names = new Map();
  const fid = friendOf(boxKey);
  const wishes = fid ? live.friend : familyWishes();
  for (const w of wishes) if (w?.wishedByName) names.set(w.wishedBy, w.wishedByName);
  const doc = fid ? state.friendGroups?.get(fid) : isClass(boxKey) ? state.groups?.get(boxKey) : state.family;
  for (const [id, m] of Object.entries(doc?.members || {})) if (m?.name) names.set(id, m.name);
  return people(who, uid() ?? null, names, new Set(blockedNow().keys()));
}

/** Your Rate answers are still on their way. */
export const loadingNow = () => !!live.key && !live.daysIn;
