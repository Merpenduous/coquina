// Coquina on the web: shell, sign-in and routing.
import { h, clear, toast } from './dom.js';
import './places.js'; // the place picked for Recipes, Plan and Pantry, read by the store (before anything renders)
import { state, setUser, onStateChange, hiddenFeatures } from './store.js';
import { dialog, onDialogClosed } from './dom.js';
import { browserBanner, maybeFirstNotice } from './views/browser_saving.js';
import { watchUser, signInGoogle, signInApple, appleEnabled, isEmulator, familyEnabled, webBuild, readAppConfig, setUpdateRequiredHandler } from './firebase.js';
import { startUpdateGate } from './update_gate.js';
import { showUpdatePrompt } from './views/update_prompt.js';
import { renderBox } from './views/box.js';
import { renderRecipe } from './views/recipe.js';
import { renderAdapt } from './views/adapt.js';
import { renderPlan, renderPlanned } from './views/plan.js';
import { renderGrocery } from './views/grocery.js';
import { renderCookbook, refreshCookbook } from './views/cookbook.js';
import { renderAccount, LEGAL } from './views/account.js';
import { renderAdd, refreshAdd } from './views/add.js';
import { renderPantry } from './views/pantry.js';
import { renderFamily } from './views/family.js';
import { renderGroups, renderGroupRecipes } from './views/groups.js';
import { renderFamilyBox } from './views/family_box.js';
import { renderFriendGroup, renderFriendGroupPage } from './views/friends.js';
import { renderCollection } from './views/collection.js';
import { renderRate } from './views/rate.js';
import { renderTidy } from './views/tidy.js';
import { renderDigest } from './views/digest.js';
import { renderMockups } from './views/mockups.js';
import { boxHome } from './views/box_pills.js';
import { openFeedback } from './views/feedback.js';
import { shareHref } from './share_in.js';
import { startMealtime } from './mealtime_live.js';
import { startShoppingLive } from './shopping_live.js';

const root = document.getElementById('app');
let authKnown = false;

// Experience (2026-12-01): the app's hidden tabs leave the nav too.
const NAV_FEATURE = { '#/plan': 'plan', '#/pantry': 'pantry', '#/grocery': 'list', '#/groups': 'groups' };
const NAV = [
  ['#/box', 'Recipes'],
  ['#/plan', 'Meal plan'],
  ['#/pantry', 'Pantry'],
  // Todd (2026-12-02): "shorten grocery list header to 'List'", as the app's tab.
  ['#/grocery', 'List'],
  ['#/cookbook', 'Cookbook'],
  ['#/groups', 'Groups'],
  ['#/account', 'Account'],
];

/** The public site (2026-12-02): "/" is the home page for visitors and the app for someone who has signed in in this
 *  browser (public/boot.js reads this flag before the page is drawn). Kept while signed in, gone on sign-out. */
function rememberSignedIn(on) {
  try {
    if (on) localStorage.setItem('coquina.web.signedIn', '1');
    else localStorage.removeItem('coquina.web.signedIn');
  } catch { /* storage blocked: "/" shows the home page, whose Open Coquina button starts the app */ }
}

// An invite link (https://coquina.cooking/family/CODE, or the same path on any address the Worker serves) opens the Family page with the code filled in.
{
  const m = /^\/family\/([A-Za-z0-9-]{8,9})\/?$/.exec(location.pathname);
  if (m) history.replaceState(null, '', `/#/family/${m[1]}`);
  const j = /^\/join\/([A-Za-z0-9-]{8,9})\/?$/.exec(location.pathname);
  if (j) history.replaceState(null, '', `/#/groups/join/${j[1]}`);
  // A recipe shared into the installed site (manifest share_target, Todd 2026-12-02): Add a recipe, in the last box used.
  const shared = shareHref(location.pathname, location.search);
  if (shared) history.replaceState(null, '', shared);
}

function route() {
  const raw = location.hash.replace(/^#/, '') || '/box';
  const [path, query = ''] = raw.split('?');
  const parts = path.split('/').filter(Boolean).map(decodeURIComponent);
  return { name: parts[0] || 'box', arg: parts[1], rest: parts.slice(2), params: new URLSearchParams(query) };
}

function signInScreen() {
  const err = h('p.error', { role: 'alert' });
  const go = (fn) => async () => {
    err.textContent = '';
    try {
      await fn();
    } catch (e) {
      const code = e?.code || '';
      if (code === 'auth/popup-closed-by-user' || code === 'auth/cancelled-popup-request') return;
      err.textContent = code === 'auth/unauthorized-domain'
        ? 'Sign-in is not switched on for this web address yet.'
        : code === 'auth/popup-blocked' || code === 'auth/operation-not-supported-in-this-environment' || code === 'auth/web-storage-unsupported'
          ? "Your browser stopped the sign-in window from opening. Open coquina.cooking in Safari or Chrome itself (not inside another app), allow pop-ups if it asks, and tap sign in again."
        : code === 'auth/account-exists-with-different-credential'
          ? 'That email already has a Coquina account with the other sign-in. Use the button you use in the app.'
          : "Couldn't sign you in. Please try again.";
    }
  };
  return h('main.signin',
    h('div.signin-card',
      h('div.brand-big', 'Coquina'),
      h('p.lede', 'Your recipe box, meal plan and grocery list, on the big screen.'),
      h('p.muted', 'New to Coquina? Signing in makes your account. Already use the app? Sign in the same way you do there.'),
      h('div.stack',
        h('button.btn.provider.google', { onclick: go(signInGoogle) }, h('span.g', 'G'), 'Sign in with Google'),
        appleEnabled ? h('button.btn.provider.apple', { onclick: go(signInApple) }, h('span.a', ''), 'Sign in with Apple') : null),
      err,
      isEmulator ? h('p.muted.small', 'Local test mode: signing in uses the Firebase emulator, not real accounts.') : null,
      h('p.small.links',
        h('a', { href: LEGAL.privacy, target: '_blank', rel: 'noopener' }, 'Privacy'), ' · ',
        h('a', { href: LEGAL.terms, target: '_blank', rel: 'noopener' }, 'Terms'), ' · ',
        h('a', { href: LEGAL.deleteAccount, target: '_blank', rel: 'noopener' }, 'Delete your account'), ' · ',
        h('a', { href: '/about' }, 'About Coquina'))));
}

function shell(content, current) {
  return [
    h('header.top.no-print',
      h('a.brand', { href: boxHome() }, 'Coquina'),
      h('nav', NAV.filter(([href]) => !hiddenFeatures().has(NAV_FEATURE[href])).map(([href, label]) => h('a', { href: href === '#/box' ? boxHome() : href, class: href === `#/${current}` ? 'on' : '', 'aria-current': href === `#/${current}` ? 'page' : null }, label))),
      // The app's "Feedback" pill at the far right of the top bar.
      h('button.feedback-pill', { type: 'button', onclick: () => openFeedback(route().name) }, 'Feedback')),
    state.error ? h('div.banner.no-print', { role: 'alert' }, state.error) : null,
    state.browserSaving ? browserBanner() : null,
    state.syncBlocked && !state.browserSaving ? h('div.banner.pack.no-print', { role: 'status' },
      h('span', 'View only: saving changes to your recipes, meal plan and grocery list needs a Coquina feature pack. Everything already in your account stays here.'),
      h('button.btn.small', { onclick: packInfo }, 'Get a pack')) : null,
    // Todd (2026-12-01): no "Shared with <family>" banner; the Me | family toggle already shows whose plan it is.
    content,
    h('footer.foot.no-print',
      h('a', { href: LEGAL.privacy, target: '_blank', rel: 'noopener' }, 'Privacy'), ' · ',
      h('a', { href: LEGAL.terms, target: '_blank', rel: 'noopener' }, 'Terms'), ' · ',
      h('a', { href: LEGAL.deleteAccount, target: '_blank', rel: 'noopener' }, 'Delete your account'), ' · ',
      h('span', '© Bluegrass Digital Strategies')),
  ];
}

/** Keeps focus, caret and scroll across a re-render, for inputs marked data-keep. */
function keepFocus(fn) {
  const a = document.activeElement;
  const key = a?.dataset?.keep;
  const sel = key && 'selectionStart' in a ? [a.selectionStart, a.selectionEnd] : null;
  const value = key ? a.value : null;
  const y = scrollY;
  fn();
  if (key) {
    const b = root.querySelector(`[data-keep="${key}"]`);
    if (b) {
      if (value != null && b.value !== value) b.value = value;
      b.focus();
      if (sel) try { b.setSelectionRange(...sel); } catch { /* not a text input */ }
    }
  }
  scrollTo(0, y);
}

/** Packs are sold in the app (Google Play / App Store), so the web explains where to get one. */
function packInfo() {
  dialog('Get a feature pack', () => h('div',
    h('p', 'Feature packs are bought in the Coquina app on your phone: Settings > Advanced features. One pack turns on cloud saving for your account (and your family), and adds advanced-feature actions that never expire.'),
    h('p.muted', 'Once the pack is on your account, this page saves again by itself; no need to reload.'),
    h('p', h('a.btn', { href: 'https://play.google.com/store/apps/details?id=digital.bluegrass.coquina', target: '_blank', rel: 'noopener' }, 'Coquina on Google Play'), ' ',
      h('span.muted', 'On iPhone: in the Coquina app.'))));
}

let lastRoute = '';

/** [fromData]: a Firestore change, not a navigation. Forms that hold typing (add, cookbook designer) are not rebuilt. */
let heldBack = false; // a redraw was skipped while a dialog was open
function render(fromData = false) {
  if (!authKnown) {
    clear(root, h('div.loading', 'Coquina'));
    return;
  }
  if (!state.user) {
    clear(root, signInScreen());
    document.title = 'Coquina';
    return;
  }
  // A dialog is open: let it be. The page is redrawn when the dialog closes (onDialogClosed, below).
  if (document.querySelector('dialog[open]')) { heldBack = true; return; }
  heldBack = false;
  // Landing with no page named: the family box for someone in a family (Todd, 2026-12-01). Wait for the family to load
  // so the page doesn't open on My box and then jump.
  if (!location.hash.replace(/^#\/?/, '')) {
    if (!state.loaded.family) { clear(root, h('div.loading', 'Coquina')); return; }
    history.replaceState(null, '', boxHome());
  }
  const r = route();
  if (fromData === true && location.hash === lastRoute && (r.name === 'add' || r.name === 'cookbook') && root.querySelector('#main')) {
    if (r.name === 'cookbook') refreshCookbook(); // redraw the cover and pages (family name, plan) and leave the form be
    if (r.name === 'add') refreshAdd(); // the family and groups arrived: "Adding to" can name them now
    return;
  }
  const main = h('main.page', { id: 'main' });
  const views = {
    box: () => renderBox(main),
    recipe: () => renderRecipe(main, r.arg),
    adapt: () => renderAdapt(main, r.arg),
    plan: () => renderPlan(main),
    planned: () => renderPlanned(main, r.arg),
    grocery: () => renderGrocery(main),
    pantry: () => renderPantry(main),
    cookbook: () => renderCookbook(main, r.params),
    account: () => renderAccount(main),
    add: () => renderAdd(main, r.params),
    family: () => (familyEnabled ? renderFamily(main, r.arg) : renderGroups(main)),
    groups: () => renderGroups(main, r.arg, r.rest),
    familybox: () => renderFamilyBox(main, r.arg),
    friends: () => renderFriendGroup(main, r.arg, r.rest[0]),
    friendgroup: () => renderFriendGroupPage(main, r.arg),
    grouprecipes: () => renderGroupRecipes(main, r.arg),
    collection: () => renderCollection(main),
    rate: () => renderRate(main),
    tidy: () => renderTidy(main, r.arg, r.params),
    // The nightly feedback digest: owner-only (the server answers only the owner's verified account).
    digest: () => renderDigest(main, r.arg),
    // The mockup gallery (2026-12-03): not in the nav; the server answers only the owner and his named reviewers, and
    // everyone else sees "Not found" (views/mockups.js).
    mockups: () => renderMockups(main, r.arg),
  };
  (views[r.name] || views.box)();
  const here = location.hash;
  const tab = r.name === 'recipe' || r.name === 'adapt' || r.name === 'add' || r.name === 'familybox' || r.name === 'friends' || r.name === 'collection' || r.name === 'grouprecipes' || r.name === 'rate' || r.name === 'tidy' ? 'box' : r.name === 'family' || r.name === 'friendgroup' ? 'groups' : r.name === 'planned' ? 'plan' : r.name === 'digest' ? 'account' : r.name;
  keepFocus(() => clear(root, shell(main, tab)));
  if (state.browserSaving) maybeFirstNotice();
  if (here !== lastRoute) {
    lastRoute = here;
    scrollTo(0, 0);
    // Most pages have no title of their own now (Todd, 2026-12-01): the tab then takes the nav label.
    const title = main.querySelector('h1')?.textContent || NAV.find(([href]) => href === `#/${tab}`)?.[1];
    document.title = title ? `${title} · Coquina` : 'Coquina';
  }
}

// The minimum-version gate (update_gate.js): config/app's minWeb / recommendWeb against this build, on load and when the
// tab comes back; a callable's "update required" brings up the same screen.
const updateGate = startUpdateGate({ build: webBuild, read: readAppConfig, show: showUpdatePrompt });
setUpdateRequiredHandler(() => updateGate.refused());

watchUser((user) => {
  authKnown = true;
  rememberSignedIn(Boolean(user));
  if ((user?.uid ?? null) !== (state.user?.uid ?? null)) setUser(user);
  else render();
});
onStateChange(() => render(true));
addEventListener('hashchange', () => render());
// Around breakfast, lunch and dinner: the recipe planned for that meal today (mealtime_live.js).
startMealtime();
// Shopping mode on the List: the family's adds pop up while shopping (shopping_live.js).
startShoppingLive();

// Offline: the page keeps working from Firestore's local copy and catches up when the connection is back.
function netBanner() {
  document.body.classList.toggle('offline', !navigator.onLine);
}
addEventListener('online', () => { netBanner(); toast('Back online. Your changes are syncing.'); });
addEventListener('offline', () => { netBanner(); toast("You're offline. Changes are kept and sent when you're back online.", { ms: 6000 }); });
netBanner();

// Anything unexpected: say so plainly instead of failing silently.
addEventListener('unhandledrejection', (e) => {
  console.error(e.reason);
  toast('Something went wrong. If it keeps happening, reload the page.');
});

// Keyboard: "/" jumps to the search box on pages that have one.
addEventListener('keydown', (e) => {
  if (e.key !== '/' || e.ctrlKey || e.metaKey || /input|textarea|select/i.test(document.activeElement?.tagName || '')) return;
  const s = root.querySelector('input.search');
  if (s) { e.preventDefault(); s.focus(); }
});
// A redraw skipped while a dialog was open happens once it has closed. (This used to listen for the browser's "close"
// event, which never arrives: the page stayed as it was, or on "Loading", until something else changed.)
onDialogClosed(() => setTimeout(() => { if (heldBack) render(true); }));
