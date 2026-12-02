// Open to the meal I'm about to cook on the website (the live half; the rules are in mealtime.js and the app's core).
// It looks once the page has loaded the person's plan (the plan of the place picked: the family's for Family while the
// family shares one, else their own), and again when the tab comes back after MEALTIME_AWAY_MS hidden, the website's
// "back to the front". It opens with an ordinary navigation, so Back returns to the page the person landed on.
import { Mealtime, MEALTIME_AWAY_MS, mealtimeOn, landingLaunch, LANDING, isRestRoute, shownFor, rememberShown, setInvite, followRoute } from './mealtime.js';
import { state, onStateChange, hiddenFeatures, inFamilyShare } from './store.js';
import { currentPlace } from './places.js';
import { slotOf, todayEpochDay } from './model.js';
import { entriesByDay, entryRecipe, entryRecipeHref, planShowToday } from './views/plan.js';

/** How often, and how long at most, to wait for the plan of the place picked and for the boxes it names. */
const POLL_MS = 300;
const MAX_WAIT_MS = 12000;
/** After the data is in, a moment for the family box's titles (a planned recipe in the family box opens there). */
const SETTLE_MS = 600;

/** The page is in the middle of something: a dialog or a menu is open, or the person is typing. */
function midFlow() {
  if (!isRestRoute(location.hash)) return true;
  if (document.querySelector('dialog[open], .ctx-menu, .course-pop')) return true;
  const a = document.activeElement;
  return !!a && (/^(input|textarea|select)$/i.test(a.tagName) || a.isContentEditable);
}

/** The plan on screen is the one for the place picked (the family's plan arrives after the family loads). */
function planReady() {
  const l = state.loaded;
  if (!state.user || !l.recipes || !l.plan || !l.family || !l.friendGroups) return false;
  const side = Mealtime.planSide(currentPlace() === 'family' ? 'family' : '', inFamilyShare());
  return (side === 'family') === String(state.space || '').startsWith('families/');
}

let uidLooked = null;
let run = 0;

/** One look: [awayMs] null on load. */
function look(awayMs, launch) {
  const mine = ++run;
  const started = Date.now();
  let readyAt = null;
  let off = null;
  let timer = null;
  const stop = () => { off?.(); off = null; clearTimeout(timer); };
  const step = () => {
    if (mine !== run) return stop();
    const waited = Date.now() - started;
    const now = Mealtime.localNow(new Date());
    const ask = { enabled: mealtimeOn() && !hiddenFeatures().has('plan'), launch, midFlow: midFlow(), awayMs, ...now };
    if (Mealtime.skip(ask) !== null) return stop();
    if (!planReady()) {
      if (waited >= MAX_WAIT_MS) return stop();
      return void (timer = setTimeout(step, POLL_MS));
    }
    readyAt ??= Date.now();
    if (Date.now() - readyAt < SETTLE_MS) return void (timer = setTimeout(step, POLL_MS));
    const today = todayEpochDay();
    // In the plan's own order (by meal, then name), as the Plan page lists the day.
    const entries = (entriesByDay().get(today) || []).filter((e) => e.isDeleted !== true);
    const d = Mealtime.decide({ ...ask, epochDay: today, lastShown: shownFor(state.user.uid), entries, slotOf: (e) => slotOf(e, entryRecipe(e)) });
    if (d.kind === 'none') return stop();
    let href = null;
    if (d.kind === 'recipe') {
      href = entryRecipeHref(d.entry);
      // A recipe in the family box: its titles may still be loading.
      if (!href && waited < MAX_WAIT_MS) return void (timer = setTimeout(step, POLL_MS));
    }
    stop();
    rememberShown(state.user.uid, d.key);
    if (href) {
      // The recipe pages (your own and the family box's) carry the invite; the family's copy of someone else's recipe
      // (#/planned) just opens.
      if (!href.startsWith('#/planned/')) setInvite(href, d.slot, d.entry.title || '');
      location.hash = href;
    } else {
      planShowToday();
      if (location.hash === '#/plan') dispatchEvent(new HashChangeEvent('hashchange'));
      else location.hash = '#/plan';
    }
  };
  // Data arriving moves it on at once; the timer covers the rest.
  off = onStateChange(() => { clearTimeout(timer); timer = setTimeout(step, 0); });
  step();
}

let started = false;
/** From app.js, once. */
export function startMealtime() {
  if (started) return;
  started = true;
  // On load (and after signing in on this page): once per account per page load.
  onStateChange(() => {
    const uid = state.user?.uid ?? null;
    if (!uid || uid === uidLooked) return;
    uidLooked = uid;
    look(null, landingLaunch(LANDING));
  });
  addEventListener('hashchange', () => followRoute(location.hash));
  let hiddenAt = null;
  document.addEventListener('visibilitychange', () => {
    if (document.visibilityState === 'hidden') {
      hiddenAt = Date.now();
      run += 1; // a look still waiting stops
      return;
    }
    if (hiddenAt === null || !state.user) return;
    const awayMs = Date.now() - hiddenAt;
    hiddenAt = null;
    if (awayMs >= MEALTIME_AWAY_MS) look(awayMs, 'normal');
  });
}
