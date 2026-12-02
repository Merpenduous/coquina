// Open to the meal I'm about to cook (Todd, 2026-12-02, the app's ui/mealtime.ts): around breakfast, lunch and dinner,
// the website opens on the recipe planned for that meal today, with a "Start cooking" invite whose ladle wobbles a few
// times (a still highlight with prefers-reduced-motion). The rules are the app's core (coquina-app
// packages/core/src/plan/mealtime.ts): the windows, once per meal window per day, a recipe vs a meal planned by name,
// never when the page was opened by a link or a share, never in the middle of something. The website has no Cook mode
// (Todd, 2026-12-01), so its Start cooking takes you to the ingredients. This file is the pure half (node-tested); the
// live half, which watches the page and the plan, is mealtime_live.js.
import { Mealtime, MEALTIME_AWAY_MS } from '@coquina/core-src/plan/mealtime';

export { Mealtime, MEALTIME_AWAY_MS };

/** Account > "Open to the meal I'm about to cook": a setting of this browser (the app's is per phone). Default on. */
export const OPEN_KEY = 'coquina.mealtimeOpen';
/** The meal it last opened in this browser, per account (Mealtime.key). */
export const shownKeyFor = (uid) => `coquina.mealtimeShown.${uid || 'none'}`;

let openHere = true; // storage blocked: this visit only
const shownHere = new Map();

export function mealtimeOn(storage = globalThis.localStorage) {
  try {
    const v = storage?.getItem(OPEN_KEY);
    if (v != null) return v !== 'off';
  } catch {
    // blocked storage
  }
  return openHere;
}

export function setMealtimeOn(on, storage = globalThis.localStorage) {
  openHere = !!on;
  try {
    storage?.setItem(OPEN_KEY, on ? 'on' : 'off');
  } catch {
    // a private window: this visit only
  }
}

export function shownFor(uid, storage = globalThis.localStorage) {
  try {
    const v = storage?.getItem(shownKeyFor(uid));
    if (v != null) return v;
  } catch {
    // blocked storage
  }
  return shownHere.get(uid) ?? null;
}

export function rememberShown(uid, key, storage = globalThis.localStorage) {
  shownHere.set(uid, key);
  try {
    storage?.setItem(shownKeyFor(uid), key);
  } catch {
    // this visit only
  }
}

/** The hash route as app.js reads it: name, its parts after the name, and whether it has a query. */
export function parseHash(hash) {
  const raw = String(hash || '').replace(/^#/, '');
  const [path, query = ''] = raw.split('?');
  const parts = path.split('/').filter(Boolean);
  return { name: parts[0] || '', rest: parts.slice(1), query };
}

/**
 * Pure: a page of the website that is one of the app's tabs, with nothing open over it: Recipes (any place's box),
 * Plan, Pantry, Grocery and Groups. A recipe, Add, Account, the cookbook, a family invite and the rest are not (the
 * person is doing something there, or a link brought them).
 */
export function isRestRoute(hash) {
  const { name, rest, query } = parseHash(hash);
  if (query) return false;
  if (name === '' || name === 'box' || name === 'plan' || name === 'pantry' || name === 'grocery' || name === 'groups' || name === 'familybox') return rest.length === 0;
  if (name === 'friends' || name === 'grouprecipes') return rest.length === 1;
  return false;
}

/**
 * Pure: what opened the page ([at]: location's pathname, search and hash before app.js rewrote them). The site's
 * front door, or one of the tab pages (a bookmark, a reload), is 'normal'; a shared recipe (the installed site's share
 * target, /share) is 'share'; anything else (an invite link, a recipe's address, Add with a link) is 'link'.
 */
export function landingLaunch(at) {
  const path = at?.path || '/';
  if (/^\/share\/?$/.test(path)) return 'share';
  if (path !== '/' && path !== '/index.html') return 'link';
  if (at?.search) return 'link';
  return isRestRoute(at?.hash || '') ? 'normal' : 'link';
}

/** How the page was opened, read when this module loads (before app.js turns a link's address into a hash). */
export const LANDING = typeof location === 'undefined' ? null : { path: location.pathname, search: location.search, hash: location.hash };

// ------------------------------------------------------------------------------------------------ the invite

/** The wobble: three times, 1.3 s each (the movement in the first part, then still), after half a second. */
export const WOBBLE_DELAY_MS = 500;
export const WOBBLE_CYCLE_MS = 1300;
export const WOBBLES = 3;
export const WOBBLE_TOTAL_MS = WOBBLE_DELAY_MS + WOBBLE_CYCLE_MS * WOBBLES;

let invite = null; // { href, slot, title, at }

/** The recipe page at [href] invites Start cooking for meal [slot]. */
export function setInvite(href, slot, title = '', now = Date.now()) {
  invite = { href, slot, title, at: now };
}

export function clearInvite() {
  invite = null;
}

/** The invite for the page at [hash], or null. A page re-drawn mid-wobble carries on where it was (a negative delay);
 *  after the wobbles it is a still highlight. */
export function inviteFor(hash, now = Date.now()) {
  if (!invite || invite.href !== hash) return null;
  const elapsed = Math.max(0, now - invite.at);
  return {
    slot: invite.slot,
    meal: Mealtime.mealWord(invite.slot),
    title: invite.title,
    wobbling: elapsed < WOBBLE_TOTAL_MS,
    delayMs: WOBBLE_DELAY_MS - elapsed,
  };
}

/** Leaving the page ends its invite. */
export function followRoute(hash) {
  if (invite && invite.href !== hash) invite = null;
}

/** The words on the website's invite. */
export const inviteText = (meal) => `${meal} is on today's plan.`;
export const INVITE_BUTTON = 'Start cooking';
export const inviteHint = (meal) => `${meal} is planned for now. Start cooking takes you to the ingredients.`;
