// Tidy up on the website (Todd, 2026-12-02: "AI features should come to the website"): the app's Tidy up screen and its
// tools (coquina-app apps/mobile/src/ui/screens/TidyScreens.tsx and AiTidyScreens.tsx), with the same entries, words
// and order, on the box showing: My box, the family box, or a Cooking Class's box (the app doesn't offer it on a
// Friend Group's box yet, so neither does this). The logic is the app's core (tidy_core.js, through tidy_web.js);
// this file only draws it.
//
//   #/tidy[?box=family|group:<id>]            Tidy up
//   #/tidy/everything | organize | cleanup    the advanced features tools
//   #/tidy/duplicates                         Find duplicates (My box only)
//   Tidy pantry is the Pantry page's Clean up pantry (one tool, not two), opened here, on the pantry the Pantry page
//   shows (yours or the family's), as the app's Tidy pantry since coquina-app#177. Tidy everything ends with the same
//   preview for that pantry when it has anything to change (My box only).
// The entries' words are the app's (core TidyUpWords, through tidy_home.js, with the website's few own words).
import { h, add, dialog, letterTile, toast } from '../dom.js';
import { state, changed } from '../store.js';
import { tidyCore, tidyCoreFailed, sessionFor, targetOf, boxParam, opened, advancedOn, simplifyOn } from '../tidy_web.js';
import { tidyUpSections, everythingPantry, everythingIntro, forWeb } from '../tidy_home.js';
import { pantryCore, shownPantryItems, openPantryCleanUp } from './pantry.js';

const TIDY_SIGN_IN = 'Sign in to use advanced features.';
const TIDY_OFFLINE = "Can't reach advanced features right now. Connect to the internet and try again.";
const TIDY_NOT_ON = "This isn't switched on yet.";
// The app says "even if Coquina is closed": a closed tab ends a run on the website, and what came back so far is kept
// in this browser and comes back as the review.
const KEEPS_GOING = 'You can leave this page. It keeps going while Coquina is open in this tab, and what is done so far is kept even if the tab is closed.';
const KEEPS_GOING_EVERYTHING = `${KEEPS_GOING} Each part is its own step, so a large box can take a while.`;
const recipeCount = (n) => (n === 1 ? '1 recipe' : `${n} recipes`);
const stepsLabel = (n) => (n === 1 ? '1 step' : `${n} steps`);

let css = false;
function styles() {
  if (css) return;
  css = true;
  document.head.append(h('link', { rel: 'stylesheet', href: '/tidy.css' }));
}

/** The app's undoText (tidy_parts.dart). */
export function undoText(r) {
  if (r.leftAlone === 0) return 'Everything is back as it was.';
  if (r.restored === 0) return 'It was changed again since, so it was left as it is now.';
  return `Put back what hadn't changed since. ${r.leftAlone} left as they are now.`;
}

// ------------------------------------------------------------------------------------------------ pieces

function note(bold, text, warn = false) {
  return h(`div.tidy-note${warn ? '.warn' : ''}`, bold ? h('strong', bold) : null, bold && text ? ' ' : null, text || null);
}
const muted = (text) => h('p.muted.small.tidy-muted', text);

function tick(on, label, onclick) {
  return h('label.tidy-tick', h('input', { type: 'checkbox', checked: on, onchange: onclick }), h('span', label));
}

function toggle(label, body, on, onchange) {
  return h('label.switch-row.tidy-switch', h('span.switch-text', h('strong', label), body ? h('span.muted.small', body) : null),
    h('input', { type: 'checkbox', role: 'switch', checked: on, 'aria-label': label, onchange: (e) => onchange(e.currentTarget.checked) }));
}

const button = (label, onclick, filled = true) => h(`button.btn${filled ? '' : '.ghost'}`, { type: 'button', onclick }, label);
const link = (label, onclick) => h('button.link.tidy-link', { type: 'button', onclick }, label);

function option(title, body, cost, href, onclick = null) {
  return h('a.tidy-option', { href, onclick }, h('strong.tidy-option-title', title), h('span', body), h('span.tidy-cost', cost));
}

/** "Tidy them?" over TIDY_CONFIRM_OVER recipes (the app's confirmThen): the count and the actions it uses, Cancel first. */
function confirmThen(text, go, yes = 'Tidy them') {
  if (text === null) { go(); return; }
  dialog(text, (close) => h('div.row.end',
    h('button.btn.ghost', { type: 'button', autofocus: true, onclick: () => close(false) }, 'Cancel'),
    h('button.btn', { type: 'button', onclick: () => close(true) }, yes))).then((ok) => { if (ok) go(); });
}

// ------------------------------------------------------------------------------------------------ in the background
// Todd (2026-12-02): 50 or more recipes run in the background (the app's core tidy/tidyBatch.ts). The words are the
// core's TidyBatchWords, the app's own; the screens are the app's AiTidyScreens Waiting / WayNote / ReadyNote.

/** The confirm's yes for a run going [way]. */
const yesFor = (c, way) => (way === 'background' ? c.TidyBatchWords.confirmButton : 'Tidy them');

/** Before starting: which way this run will go. */
function wayNote(c, way, recipes) {
  if (recipes <= 0) return null;
  const W = c.TidyBatchWords;
  return way === 'background' ? note(`${W.wayBackgroundTitle}.`, W.wayBackground(recipes)) : note(`${W.wayInstantTitle}.`, W.wayInstant);
}

/** The top of the first screen: a background tidy that couldn't start or was cleared, another tool's job in this box. */
function backgroundNotes(c, vm, s) {
  const W = c.TidyBatchWords;
  return [
    s.notice ? h('div.stack', note(s.notice.title ? `${s.notice.title}.` : '', s.notice.text, s.notice.title === null), link(W.ok, () => vm.dismissNotice())) : null,
    s.otherTool ? note('', W.otherTool(s.otherTool)) : null,
  ];
}

/** Under the price: a background run needs more actions than the person has (it sets them all aside). */
function shortNote(c, short) {
  return short ? note('', c.TidyBatchWords.needsAllUpFront(short.needed, short.left), true) : null;
}

/** The waiting screen: warm, plain, and what happens next. */
function waiting(c, vm, view) {
  const W = c.TidyBatchWords;
  if (view.phase === 'sending' || view.phase === 'collecting') {
    return h('div.stack.tidy-waiting', { 'aria-live': 'polite' },
      h('h2.tidy-wait-title', view.phase === 'sending' ? W.headline : W.readyTitle),
      h('div.tidy-spinner', { role: 'progressbar', 'aria-label': 'Working' }),
      view.phase === 'sending' ? muted(W.sending) : null);
  }
  const ask = () => dialog(W.cancelQuestion, (close) => [
    h('p', W.cancelBody),
    h('div.row.end',
      h('button.btn.ghost', { type: 'button', autofocus: true, onclick: () => close(false) }, W.cancelKeep),
      h('button.btn.danger', { type: 'button', onclick: () => close(true) }, W.cancelYes)),
  ]).then((yes) => { if (yes) void vm.cancelBackground(); });
  return h('div.stack.tidy-waiting', { 'aria-live': 'polite' },
    h('div.tidy-wait-head', h('span.tidy-wait-clock', { 'aria-hidden': 'true' }), h('h2.tidy-wait-title', W.headline)),
    h('p.tidy-wait-body', W.body),
    h('ul.tidy-reassure', W.reassurance.map((line) => h('li', line))),
    muted(W.started(view.recipes, view.startedAt, Date.now())),
    view.phase === 'canceling' ? note('', W.canceling) : null,
    view.offline ? note('', W.offline, true) : null,
    view.notYet && !view.offline && !view.checking && view.phase === 'waiting' ? muted(W.stillGoing) : null,
    button(view.checking ? W.checking : W.checkNow, () => { if (!view.checking) void vm.checkBackground(); }, false),
    view.phase === 'waiting' ? link(W.cancel, ask) : null);
}

/** On top of a review that came from a background tidy. */
function readyNote(c, ready) {
  if (!ready) return null;
  const W = c.TidyBatchWords;
  return note(`${W.readyTitle}.`, [ready.canceled ? W.readyCanceled : W.ready, W.givenBack(ready.givenBack, ready.unit)].filter((x) => x !== '').join(' '));
}

/** "Get more advanced feature actions": packs are bought in the app; the Account page says how. Not for family
 *  accounts, which never buy packs. */
function getActions(quota, c) {
  if (!quota || quota.plusSource === 'FAMILY') return null;
  const go = () => { location.hash = '#/account'; };
  return c.usesLeft(quota) <= 0 ? button('Get more advanced feature actions', go) : link('Get more advanced feature actions', go);
}

// Todd 2026-12-02: prices in actions at the server's price (Organize 3 per 20 recipes), the core's TidyCostWords.
const priceOf = (c, r, needed) => c.TidyCostWords.price(r, needed);

function problem(text, label, onclick) {
  return h('div.stack', note('', text, true), button(label, onclick, false));
}

const signIn = () => { location.hash = '#/account'; };

/** What a run costs, or why it can't run (the app's AiCost). */
function aiCost(c, vm, s, needed) {
  const r = s.readiness;
  if (r === null) return muted(c.TidyCostWords.checking);
  if (r.kind === 'SignedOut') return problem(TIDY_SIGN_IN, 'Sign in', signIn);
  if (r.kind === 'Offline') return problem(TIDY_OFFLINE, 'Try again', () => vm.check());
  if (r.kind === 'NotOnYet') return problem(TIDY_NOT_ON, 'Try again', () => vm.check());
  const left = c.usesLeft(r.quota);
  const family = c.TidyCostWords.family(r);
  const text = left <= 0 ? c.TidyCostWords.noneLeft(family) : needed === 0 ? 'Pick some recipes first.'
    : needed > left ? c.TidyCostWords.tooMany(needed, left, family) : '';
  return h('div.stack', note(needed > 0 ? priceOf(c, r, needed) : '', text, needed > left || left <= 0), getActions(r.quota, c));
}

/** "Redo recipes already tidied": off every time the page opens (never remembered), with how many it would add. */
function redoSwitch(on, count, onchange) {
  if (count === 0 && !on) return null;
  return toggle('Redo recipes already tidied', `Off: they're skipped. On: ${recipeCount(count)} already tidied would be done again, and use actions again.`, on, onchange);
}

/** The one-tap run: every recipe this tool hasn't done, with one review at the end. */
function oneTapRun(c, vm, s, verb) {
  const [fresh, done] = vm.doneCounts.value;
  const n = s.redo ? fresh + done : fresh;
  return h('div.stack.tidy-onetap',
    h(`button.btn${n === 0 ? '.ghost' : ''}`, { type: 'button', onclick: () => { if (n > 0) confirmThen(vm.confirmText(vm.allNew()), () => vm.runAllNew(true), yesFor(c, vm.wayFor(vm.allNew()))); } },
      n === 0 ? 'All recipes done' : `${verb} all ${s.redo ? '' : 'new '}(${n})`),
    muted(done === 0
      ? 'Recipes not tidied yet. Runs in the background, with one review at the end.'
      : `Runs in the background, with one review at the end. ${recipeCount(done)} already tidied ${s.redo ? 'are included' : 'are skipped, even after an edit'}.`),
    redoSwitch(s.redo, done, (on) => vm.setRedo(on)));
}

function page(main, title, back, body, footer) {
  styles();
  add(main, h('div.tidy-page',
    h('p.crumb', h('a', { href: back[0] }, back[1])),
    h('h1', title),
    h('div.tidy-body', body),
    footer ? h('div.tidy-footer', footer) : null));
}

function pick(c, vm, s, header) {
  const needed = vm.needed(s);
  return [
    backgroundNotes(c, vm, s),
    header,
    s.selected.size > 0 ? h('p', c.runSizeLabel(s.selected.size, needed, c.TidyCostWords.family(s.readiness))) : null,
    aiCost(c, vm, s, needed),
    wayNote(c, vm.wayFor(vm.picked(s)), s.selected.size),
    shortNote(c, vm.backgroundShort(s)),
    s.loaded && s.recipes.length === 0 ? muted('Your box is empty.') : null,
    h('div.tidy-list', s.recipes.map((r) => tick(s.selected.has(r.id), s.doneIds.has(r.id) ? `${r.title} · already tidied` : r.title, () => vm.toggle(r.id)))),
  ];
}

function pickFooter(c, vm, s, label) {
  const needed = vm.needed(s);
  const can = s.readiness !== null && s.readiness.kind === 'Ready' && c.usesLeft(s.readiness.quota) > 0 && needed > 0;
  return [
    needed > 0 ? h('p.tidy-price', priceOf(c, s.readiness, needed)) : null,
    h(`button.btn${can ? '' : '.ghost'}`, { type: 'button', onclick: () => { if (can) confirmThen(vm.confirmText(vm.picked(s)), () => void vm.run(true), yesFor(c, vm.wayFor(vm.picked(s)))); } }, label),
  ];
}

function running(c, vm, s) {
  const [done, total] = s.progress;
  const label = c.batchProgressLabel(done, total, vm.batchSize, s.selected.size);
  const left = c.timeLeftLabel(done, total, vm.runElapsed);
  return h('div.stack', { 'aria-live': 'polite' },
    h('p', label ?? 'Asking advanced features'),
    h('div.tidy-spinner', { role: 'progressbar', 'aria-label': 'Working' }),
    muted(left ?? c.FunctionsAiGateway.workingMessage),
    muted(KEEPS_GOING),
    button(s.stopping ? 'Cancelling after this one…' : 'Cancel', () => vm.stopRun(), false));
}

function stoppedText(c, s) {
  return s.stopped === null ? null : s.stopped === c.FunctionsAiGateway.notOnYetMessage && s.used > 0 ? TIDY_NOT_ON : s.stopped;
}

function review(c, vm, s, header, row, back) {
  const stopped = stoppedText(c, s);
  return [
    readyNote(c, s.ready),
    stopped !== null ? note('Stopped early.', s.rows.length > 0 ? `${stopped} What came back so far is below.` : stopped, true) : null,
    muted(`${c.TidyCostWords.used(s.used, c.TidyCostWords.family(s.readiness))} Nothing has been changed yet.`),
    s.rows.length === 0 && s.stopped === null ? h('p', 'Nothing to change.') : null,
    s.rows.length > 0 ? header : null,
    s.error !== null ? h('p.error', s.error) : null,
    s.rows.length > 0 ? link('Throw these suggestions away', () => { if (!s.busy) vm.reset(); }) : null,
    s.rows.map((r) => h('div.tidy-card', row(r))),
    s.skipped.length > 0 ? h('div.stack.tidy-skipped', h('strong', 'Left as they were'), s.skipped.map(([title, why]) => muted(`${title}: ${why}`))) : null,
    s.rows.length === 0 ? button('Done', () => { vm.reset(); location.hash = back; }) : null,
  ];
}

function reviewFooter(vm, s, label) {
  if (s.rows.length === 0) return null;
  return [
    button(`Accept all ${s.rows.length}`, () => { if (!s.busy) vm.acceptAllAndApply(); }, false),
    h(`button.btn${!s.busy && vm.toApply(s).length > 0 ? '' : '.ghost'}`, { type: 'button', onclick: () => vm.applyAccepted() }, label),
  ];
}

function doneView(vm, s, back) {
  const result = s.result;
  return [
    note(s.undone !== null ? 'Undone.' : `Changed ${recipeCount(result.changed)}.`, s.undone === null ? '' : undoText(s.undone)),
    result.stale.length > 0 ? note('Left alone:', `${result.stale.join(', ')}. Changed since you looked, so nothing was overwritten.`) : null,
    s.undone === null && result.batchId !== null ? button('Undo all of it', () => vm.undo(), false) : null,
    button('Done', () => { vm.reset(); location.hash = back; }),
  ];
}

function beforeAfter(before, after) {
  return h('div.tidy-ba',
    h('span.tidy-ba-label', 'Now'), h('span.muted', before.trim() === '' ? '(none)' : before),
    h('span.tidy-ba-label.on', 'Suggested'), h('span', after.trim() === '' ? '(none)' : after));
}

const labels = (c, r) => [...r.courses.map((x) => c.COURSE_LABELS[x]), ...r.tags].join(' · ');
const sameSet = (a, b) => a.size === b.length && b.every((r) => a.has(r.id));

// ------------------------------------------------------------------------------------------------ Organize, Clean up

function organizeView(main, c, sess, back, home) {
  const vm = sess.runs.organize;
  const s = vm.state.value;
  const missing = s.recipes.filter((r) => vm.startSelected(r));
  let body;
  let footer = null;
  if (s.stage === 'PICK') {
    body = pick(c, vm, s, [
      oneTapRun(c, vm, s, 'Fill in courses and tags for'),
      h('p', c.TidyCostWords.organizeIntro(c.ActionCosts.perGroup(s.readiness && s.readiness.kind === 'Ready' ? s.readiness.quota : null, 'organize'), c.TidyCostWords.family(s.readiness))),
      h('div.chips',
        h(`button.chip${sameSet(s.selected, missing) ? '.on' : ''}`, { type: 'button', onclick: () => vm.selectOnly(missing) }, `Missing details (${missing.length})`),
        h(`button.chip${sameSet(s.selected, s.recipes) ? '.on' : ''}`, { type: 'button', onclick: () => vm.selectOnly(s.recipes) }, `All (${s.recipes.length})`)),
    ]);
    footer = pickFooter(c, vm, s, `Suggest for ${recipeCount(s.selected.size)}`);
  } else if (s.stage === 'RUNNING') {
    body = running(c, vm, s);
  } else if (s.stage === 'WAITING') {
    body = s.background ? waiting(c, vm, s.background) : h('div.tidy-spinner', { role: 'progressbar', 'aria-label': 'Working' });
  } else if (s.stage === 'REVIEW') {
    const label = `Apply to ${recipeCount(vm.toApply(s).length)}`;
    body = review(c, vm, s,
      toggle("Replace what's there", 'Off: only adds. On: the new courses and tags take the place of the old ones.', s.replace, (on) => vm.setReplace(on)),
      (row) => {
        const next = c.TidyFilters.applyOrganize(row.recipe, row.value, s.replace);
        return [
          tick(row.accepted === true, row.recipe.title, () => vm.setAccepted(row.recipe.id, row.accepted !== true)),
          c.recipeEquals(next, row.recipe) ? muted('Already organized.') : beforeAfter(labels(c, row.recipe), labels(c, next)),
        ];
      }, home);
    footer = reviewFooter(vm, s, label);
  } else {
    body = doneView(vm, s, home);
  }
  page(main, c.TidyUpWords.organize.title, back, body, footer);
}

function cleanUpView(main, c, sess, back, home) {
  const vm = sess.runs.cleanUp;
  const s = vm.state.value;
  let body;
  let footer = null;
  if (s.stage === 'PICK') {
    body = pick(c, vm, s, [
      oneTapRun(c, vm, s, 'Fix the text of'),
      h('p', c.TidyCostWords.cleanUpIntro(c.TidyCostWords.family(s.readiness))),
      link(s.selected.size === 0 ? 'Select all' : 'Select none', () => vm.selectOnly(s.selected.size === 0 ? s.recipes : [])),
    ]);
    footer = pickFooter(c, vm, s, `Fix ${recipeCount(s.selected.size)}`);
  } else if (s.stage === 'RUNNING') {
    body = running(c, vm, s);
  } else if (s.stage === 'WAITING') {
    body = s.background ? waiting(c, vm, s.background) : h('div.tidy-spinner', { role: 'progressbar', 'aria-label': 'Working' });
  } else if (s.stage === 'REVIEW') {
    body = review(c, vm, s, null, (row) => [
      h('strong.tidy-title', row.recipe.title),
      c.CleanUpLogic.diff(row.recipe, row.value).map((d) => beforeAfter(d.before, d.after)),
      h('div.chips',
        h(`button.chip${row.accepted === true ? '.on' : ''}`, { type: 'button', onclick: () => vm.setAccepted(row.recipe.id, true) }, 'Accept'),
        h(`button.chip${row.accepted === false ? '.on' : ''}`, { type: 'button', onclick: () => vm.setAccepted(row.recipe.id, false) }, 'Skip')),
    ], home);
    footer = reviewFooter(vm, s, `Save ${recipeCount(s.rows.filter((r) => r.accepted === true).length)}`);
  } else {
    body = doneView(vm, s, home);
  }
  page(main, c.TidyUpWords.cleanUp.title, back, body, footer);
}

// ------------------------------------------------------------------------------------------------ Tidy everything

const openParts = new Set();

function everythingView(main, c, sess, back, home) {
  const vm = sess.runs.everything;
  const s = vm.state.value;
  const p = s.plan;
  const family = c.TidyCostWords.family(s.readiness);
  const line = (what, n, u) => `${what}: ${recipeCount(n)}${n === 0 ? '' : `, ${c.TidyCostWords.amount(u, family)}`}`;
  const leave = () => { if (vm.state.value.stage === 'DONE') vm.reset(); location.hash = home; };
  const r = s.readiness;
  // Organize's part at the server's price (ActionCosts.perGroup: 3 actions per 20 recipes, 1 use on a family account).
  const perGroup = vm.organizePerGroup;
  const needed = c.EverythingPlans.uses(p, perGroup);
  let body;
  let footer;
  if (s.stage === 'PICK') {
    let cost;
    if (r === null) cost = muted(c.TidyCostWords.checking);
    else if (r.kind === 'SignedOut') cost = problem(TIDY_SIGN_IN, 'Sign in', signIn);
    else if (r.kind === 'Offline') cost = problem(TIDY_OFFLINE, 'Try again', () => vm.check());
    else if (r.kind === 'NotOnYet') cost = problem(TIDY_NOT_ON, 'Try again', () => vm.check());
    else {
      const left = c.usesLeft(r.quota);
      const text = left <= 0 ? c.TidyCostWords.noneLeft(family) : needed > left ? c.TidyCostWords.tooMany(needed, left, family) : '';
      cost = h('div.stack', needed > 0 ? note(priceOf(c, r, needed), text, needed > left || left <= 0) : null, getActions(r.quota, c));
    }
    const level = c.SIMPLIFY_LEVELS.find((l) => l.level === s.level);
    const intro = everythingIntro(sess.box === null);
    body = [
      backgroundNotes(c, vm, s),
      h('p', h('strong', intro.bold), intro.text),
      simplifyOn(c) ? [
        h('h2.tidy-h', 'Simplify'),
        h('div.chips', c.SIMPLIFY_LEVELS.map((l) => h(`button.chip${s.level === l.level ? '.on' : ''}`, { type: 'button', onclick: () => vm.setLevel(l.level) }, l.label))),
        muted(level ? level.note : ''),
        muted('Each one is a single answer per recipe, the same three as Simplify on a recipe. Simplify keeps your own steps: the recipe shows the simpler ones when you switch Simplify on.'),
      ] : null,
      h('h2.tidy-h', 'This run'),
      !s.loaded ? muted('Counting your recipes…')
        : c.EverythingPlans.recipes(p) === 0 ? h('p.tidy-big', 'Every recipe is already tidy.')
          : [
            h('p', line(c.TidyUpWords.cleanUp.title, p.cleanUp.length, c.EverythingPlans.cleanUpUses(p))),
            h('p', line(c.TidyUpWords.organize.title, p.organize.length, c.EverythingPlans.organizeUses(p, perGroup))),
            p.level !== 'off' ? h('p', line('Simplify', p.simplifyNew.length + p.simplifyHave.length, c.EverythingPlans.simplifyUses(p))) : null,
            h('p', h('strong', c.runSizeLabel(c.EverythingPlans.recipes(p), needed, family).replace('about', 'at most'))),
            muted("Answers that change nothing don't count, so it usually takes fewer."),
          ],
      cost,
      wayNote(c, vm.wayFor(), c.EverythingPlans.recipes(p)),
      shortNote(c, vm.backgroundShort()),
      redoSwitch(s.redo, s.redoExtra, (on) => vm.setRedo(on)),
    ];
    const n = c.EverythingPlans.recipes(p);
    footer = h(`button.btn${vm.canStart ? '' : '.ghost'}`, { type: 'button', onclick: () => { if (vm.canStart) confirmThen(vm.confirmText(), () => void vm.run(true), yesFor(c, vm.wayFor())); } },
      n === 0 ? 'All recipes done' : `Tidy ${recipeCount(n)}`);
  } else if (s.stage === 'WAITING') {
    body = s.background ? waiting(c, vm, s.background) : h('div.tidy-spinner', { role: 'progressbar', 'aria-label': 'Working' });
    footer = null;
  } else if (s.stage === 'RUNNING') {
    const [done, total] = s.progress;
    const step = s.phase === 'cleanUp' ? 'Step 1 of 3: ' + c.TidyUpWords.cleanUp.title : s.phase === 'organize' ? 'Step 2 of 3: ' + c.TidyUpWords.organize.title : 'Step 3 of 3: Simpler steps';
    const perCall = s.phase === 'organize' ? 20 : s.phase === 'cleanUp' ? vm.cleanUpPerCall : 1;
    const inPhase = s.phase === 'cleanUp' ? c.EverythingPlans.cleanUpUses(p) : s.phase === 'organize' ? p.organize.length : c.EverythingPlans.simplifyUses(p);
    const range = c.batchProgressLabel(done, total, perCall, inPhase);
    body = h('div.stack', { 'aria-live': 'polite' },
      h('p', h('strong', step)),
      range !== null ? muted(range) : null,
      h('div.tidy-spinner', { role: 'progressbar', 'aria-label': 'Working' }),
      muted(c.MANY_BATCHES_MESSAGE),
      muted(KEEPS_GOING_EVERYTHING),
      button(s.stopping ? 'Cancelling after this one…' : 'Cancel', () => vm.stopRun(), false));
  } else if (s.stage === 'REVIEW') {
    const stopped = stoppedText(c, s);
    const accepted = c.EverythingStates.accepted(s);
    const part = (phase, title, rows, setOne, details) => {
      if (rows.length === 0) return null;
      const on = rows.filter((it) => it.accepted).length;
      const isOpen = openParts.has(phase);
      return h('div.stack.tidy-part',
        h('div.tidy-part-head',
          h('button.tidy-part-open', { type: 'button', 'aria-expanded': isOpen ? 'true' : 'false', onclick: () => { if (!openParts.delete(phase)) openParts.add(phase); changed(); } },
            h('span.tidy-caret', isOpen ? '▾' : '▸'), h('span', h('strong', title), h('span.muted.small', ` ${on} of ${recipeCount(rows.length)}`))),
          h('input', { type: 'checkbox', role: 'switch', checked: on === rows.length, 'aria-label': `All of ${title}`, onchange: (e) => vm.setAll(phase, e.currentTarget.checked) })),
        isOpen ? rows.map((row) => h('div.tidy-card', tick(row.accepted, row.recipe.title, () => setOne(row.recipe.id, !row.accepted)), details(row))) : null);
    };
    body = [
      readyNote(c, s.ready),
      stopped !== null ? note('Stopped early.', c.EverythingStates.hasRows(s) ? `${stopped} What came back so far is below.` : stopped, true) : null,
      muted(`${c.TidyCostWords.used(s.used, family)} Nothing has been changed yet. Everything is ticked: untick what you don't want, then apply.`),
      !c.EverythingStates.hasRows(s) && s.stopped === null ? h('p', 'Nothing to change.') : null,
      s.error !== null ? h('p.error', s.error) : null,
      c.EverythingStates.hasRows(s) ? link('Throw these suggestions away', () => vm.reset()) : null,
      part('cleanUp', c.TidyUpWords.cleanUp.title, s.cleanRows, (id, on) => vm.setClean(id, on), (row) => [
        row.value.changes.map((x) => muted(x)),
        c.CleanUpLogic.diff(row.recipe, row.value).map((d) => beforeAfter(d.before, d.after)),
      ]),
      part('organize', c.TidyUpWords.organize.title, s.organizeRows, (id, on) => vm.setOrganize(id, on), (row) =>
        beforeAfter(labels(c, row.recipe), labels(c, c.TidyFilters.applyOrganize(row.recipe, row.value, false)))),
      part('simplify', 'Simplify', s.simplifyRows, (id, on) => vm.setSimplify(id, on), (row) => [
        muted(`${stepsLabel(row.recipe.steps.length)} become ${stepsLabel(row.value.length)}.`),
        row.value.map((st, i) => muted(`${i + 1}. ${st.text}`)),
      ]),
      s.skipped.length > 0 ? h('div.stack.tidy-skipped', h('strong', 'Left out'), s.skipped.map(([title, why]) => muted(`${title}: ${why}`))) : null,
    ];
    const total = s.cleanRows.length + s.organizeRows.length + s.simplifyRows.length;
    footer = accepted > 0 || total > 0 ? [
      total > 0 ? button(`Accept all ${total === 1 ? '1 change' : `${total} changes`}`, () => vm.acceptAllAndApply(), false) : null,
      accepted > 0 ? button(s.busy ? 'Applying…' : `Apply ${accepted === 1 ? '1 change' : `${accepted} changes`}`, () => vm.applyAccepted()) : null,
    ] : button('Done', leave);
  } else {
    const a = s.applied;
    const undone = s.undone;
    const summary = a === null ? '' : [a.cleaned > 0 ? `Cleaned up ${recipeCount(a.cleaned)}` : null, a.organized > 0 ? `organized ${recipeCount(a.organized)}` : null,
      a.simplified > 0 ? `simplified ${recipeCount(a.simplified)}` : null].filter(Boolean).join(', ');
    body = [
      note(undone !== null ? 'Undone.' : 'Done.', undone !== null ? undoText(undone) : summary === '' ? 'Nothing needed changing.' : `${summary[0].toUpperCase()}${summary.substring(1)}.`),
      a !== null && a.stale.length > 0 ? note('Left alone:', `${a.stale.join(', ')}. Changed since you looked, so nothing was overwritten.`, true) : null,
      a !== null && a.batchIds.length > 0 && undone === null ? button('Undo all of it', () => vm.undo(), false) : null,
      undone === null ? muted('Each part is also in Tidy up > Recent changes, to undo on its own.') : null,
    ];
    footer = button('Done', leave);
  }
  page(main, c.TidyUpWords.everything(sess.box === null).title, back, [body, pantryStep(c, sess, s)], footer);
}

// Tidy everything's last step (coquina-app#177, the app's EverythingPantryStep): once the recipe steps are over, Clean up
// pantry's preview (the Pantry page's) for the pantry shown, yours or the family's, when it has anything to change;
// nothing at all when it hasn't, and never on a family or group box. Free, no advanced feature uses; its own Undo.
let evPantry = { vm: null, applied: null, offered: false };

function pantryStep(c, sess, s) {
  const vm = sess.runs.everything;
  if (evPantry.vm !== vm) evPantry = { vm, applied: null, offered: false };
  if (s.stage === 'PICK' || s.stage === 'RUNNING' || s.stage === 'WAITING') {
    evPantry.offered = false;
    if (s.stage === 'RUNNING' || s.stage === 'WAITING') evPantry.applied = null;
  }
  const mine = sess.box === null;
  const items = mine && pantryCore() ? shownPantryItems() : null;
  const step = everythingPantry(c, s, items, evPantry.applied);
  if (step === null) return null;
  const open = () => openPantryCleanUp({
    onApplied: ({ n, undo }) => { if (n > 0) evPantry.applied = { n, undo, undone: null }; changed(); },
  });
  // The preview opens by itself once a run, when the recipe steps are over (not on the first screen).
  if (step.plan !== null && !evPantry.offered && (s.stage === 'REVIEW' || s.stage === 'DONE')) {
    evPantry.offered = true;
    setTimeout(open, 0);
  }
  const a = evPantry.applied;
  const W = pantryCore().PantryCleanUpWords;
  return h('div.stack.tidy-pantry-step',
    h('h2.tidy-h', step.heading),
    a !== null ? [
      note(a.undone !== null ? 'Undone.' : W.applied(a.n), a.undone !== null ? undoText(a.undone) : ''),
      a.undone === null ? button(step.undo, () => undoPantry(a), false) : null,
    ] : null,
    step.plan !== null ? [h('p', step.line), muted(step.note), button(step.review, open, a === null)] : null);
}

/** Undo for a Clean up pantry applied from Tidy up: every row back as it was (the Pantry page's own Undo). */
function undoPantry(a) {
  if (a.undone !== null) return;
  a.undo().then(() => { a.undone = { restored: a.n, leftAlone: 0 }; changed(); })
    .catch(() => toast("Couldn't change it. Check your connection."));
}

// ------------------------------------------------------------------------------------------------ Find duplicates

const REASONS = { SAME_SOURCE_URL: 'Same web page', SAME_TITLE: 'Same name', SIMILAR_TITLE_AND_INGREDIENTS: 'Similar name and ingredients' };
const plural = (n, word) => `${n} ${word}${n === 1 ? '' : 's'}`;
const summary = (r) => [plural(r.ingredients.length, 'ingredient'), plural(r.steps.length, 'step'), ...(r.rating !== null ? [`${r.rating} stars`] : []),
  ...(r.favorite ? ['favorite'] : []), ...(r.sourceName !== null ? [r.sourceName] : [])].join(' · ');

// The screen's own state (the app keeps it in the screen): which copy to keep, groups put aside, the last merge. The
// groups are worked out again only after a change (every pair of recipes is compared).
let dup = { key: null, keep: {}, putAside: new Set(), last: null, version: 0, found: null };

function appliedCard(last, onUndo) {
  return h('div.tidy-card',
    note(last.undone !== null ? 'Undone.' : last.text, last.undone === null ? '' : undoText(last.undone)),
    last.result.stale.length > 0 ? note('Left alone:', `${last.result.stale.join(', ')}. Changed since you looked, so nothing was overwritten.`) : null,
    last.undone === null && last.result.batchId !== null ? button('Undo all of it', onUndo, false) : null);
}

function duplicatesView(main, c, sess, back) {
  const data = sess.data;
  if (dup.key !== sess) dup = { key: sess, keep: {}, putAside: new Set(), last: null, version: 0, found: null };
  if (dup.found === null || dup.found.version !== dup.version) {
    dup.found = { version: dup.version, groups: c.DuplicateFinder.groups(data.recipes.all(), data.tidy.notDuplicates()) };
  }
  const reload = () => { dup.version++; changed(); };
  const groups = dup.found.groups.filter((g) => !dup.putAside.has(c.duplicateGroupKey(g)));
  const keepOf = (g) => g.recipes.find((r) => r.id === dup.keep[c.duplicateGroupKey(g)]) ?? g.recipes[0];
  const merge = (g) => {
    const k = keepOf(g);
    const r = data.tidy.mergeDuplicates(k, g.recipes.filter((x) => x !== k));
    dup.last = { text: r.changed > 0 ? `Merged into ${k.title}.` : 'Nothing was merged.', result: r, undone: null, moreBatchIds: [] };
    reload();
  };
  // "Merge all" (Todd, 2026-11-25): every group on screen into its chosen copy, one Undo for all of them.
  const mergeAll = () => {
    if (groups.length === 0) return;
    let n = 0;
    let merged = 0;
    const stale = [];
    const batches = [];
    for (const g of groups) {
      const k = keepOf(g);
      const r = data.tidy.mergeDuplicates(k, g.recipes.filter((x) => x !== k));
      n += r.changed;
      stale.push(...r.stale);
      if (r.changed > 0) merged++;
      if (r.batchId !== null) batches.push(r.batchId);
    }
    const text = merged === 0 ? 'Nothing was merged.' : merged === 1 ? 'Merged 1 group of duplicates.' : `Merged ${merged} groups of duplicates.`;
    dup.last = { text, result: { changed: n, stale, batchId: batches[0] ?? null }, undone: null, moreBatchIds: batches.slice(1) };
    reload();
  };
  const undo = () => {
    const last = dup.last;
    if (last === null || last.result.batchId === null) return;
    let restored = 0;
    let leftAlone = 0;
    for (const b of [last.result.batchId, ...last.moreBatchIds].reverse()) {
      const u = data.tidy.undo(b);
      restored += u.restored;
      leftAlone += u.leftAlone;
    }
    dup.last = { ...last, undone: { restored, leftAlone } };
    reload();
  };
  page(main, 'Duplicates', back, [
    groups.length > 0 ? button(groups.length === 1 ? 'Merge all (1 group)' : `Merge all (${groups.length} groups)`, mergeAll) : null,
    dup.last !== null ? appliedCard(dup.last, undo) : null,
    h('p', groups.length === 0 ? 'No duplicates found.'
      : "Pick the copy to keep. Merging also keeps every tag, course, note, photo, favorite, rating and cook from the others. Cook history and photos kept only on another phone don't move."),
    groups.map((g) => {
      const key = c.duplicateGroupKey(g);
      const keepId = keepOf(g).id;
      return h('div.tidy-card', { role: 'radiogroup', 'aria-label': REASONS[g.reason] },
        h('span.muted', REASONS[g.reason]),
        g.recipes.map((r) => h('label.tidy-pick',
          h('input', { type: 'radio', name: `keep-${key}`, checked: r.id === keepId, onchange: () => { dup.keep = { ...dup.keep, [key]: r.id }; changed(); } }),
          letterTile(r.title),
          h('span.tidy-pick-text', h('strong', r.title), h('span.muted.small', summary(r))),
          r.id === keepId ? h('span.tidy-keep', 'Keep') : null)),
        button('Merge into the one to keep', () => merge(g)),
        button('Not duplicates', () => { data.tidy.markNotDuplicates(g.recipes); reload(); }, false),
        link('Keep them all for now', () => { dup.putAside = new Set([...dup.putAside, key]); changed(); }));
    }),
  ]);
}

// ------------------------------------------------------------------------------------------------ Tidy up

/** What a shared box's Tidy up has sent back so far (the app's boxSaved). */
function boxSaved(s, name) {
  const bits = [];
  if (s.updated > 0) bits.push(`${s.updated} saved to ${name}`);
  if (s.pending > 0) bits.push(`${s.pending} sent to the family's owner for approval`);
  if (s.failed > 0) bits.push(`${s.failed} couldn't be saved (check the connection, then run it again)`);
  if (s.flagsFailed) bits.push("which recipes are tidied couldn't be saved to the box yet (it tries again)");
  return bits.length === 0 ? null : `${bits.join('; ')}.`;
}

let homeUndone = null;
/** Tidy pantry's last result here ({ n, undo, undone }), for its card with Undo (the app's). */
let homePantry = null;

/** Tidy pantry: the Pantry page's Clean up pantry (coquina#122, the app's pantryCleanUp.ts), opened here on the pantry
 *  that page shows. Until pantry_core.js has loaded, the link goes to the Pantry page. */
function tidyPantry(e) {
  if (!pantryCore()) return;
  e.preventDefault();
  openPantryCleanUp({ onApplied: ({ n, undo }) => { if (n > 0) homePantry = { n, undo, undone: null }; changed(); } });
}

function pantryCard() {
  const a = homePantry;
  const core = pantryCore();
  if (a === null || !core) return null;
  const W = core.PantryCleanUpWords;
  return h('div.tidy-card',
    note(a.undone !== null ? 'Undone.' : W.applied(a.n), a.undone !== null ? undoText(a.undone) : ''),
    a.undone === null ? button(W.undo, () => undoPantry(a), false) : null);
}

const quotaOf = (r) => (r !== null && r.kind === 'Ready' ? r.quota : null);

function homeView(main, c, sess, t, back, q) {
  dup.found = null; // Find duplicates looks again when it opens
  const box = sess.box;
  const advanced = advancedOn();
  const s = box ? box.state.value : null;
  const boxReady = box === null || (s.stage === 'READY' && s.count > 0);
  const data = sess.data;
  const undoable = data.tidy.undoable();
  const saved = box ? boxSaved(s, box.source.name) : null;
  const sent = sess.sender ? sess.sender.state.value : null;
  if (box === null) pantryCore(); // Tidy pantry opens Clean up pantry here once it has loaded
  const hrefs = { everything: `#/tidy/everything${q}`, organize: `#/tidy/organize${q}`, cleanUp: `#/tidy/cleanup${q}`, duplicates: '#/tidy/duplicates' };
  page(main, box === null ? 'Tidy up' : `Tidy up ${box.source.name}`, back, [
    h('p', "You see every change before it's made, and you can undo it."),
    box !== null ? h('div.tidy-card',
      h('p', box.source.note),
      s.stage === 'LOADING' ? h('p.muted', `Reading ${box.source.name}…`)
        : s.stage === 'FAILED' ? h('p.error', s.error)
          : h('p.muted', s.count === 0 ? 'There are no recipes here you can change.' : `${s.count} ${s.count === 1 ? 'recipe' : 'recipes'} you can change.`),
      saved !== null ? h('p', h('strong', saved)) : null) : null,
    box !== null && !advanced ? h('p.muted', 'Tidy up here uses advanced features. Turn them on in ', h('a', { href: '#/account' }, forWeb('Settings')), ' to use it.') : null,
    // Todd 2026-12-02: the prices are the server's (getQuota `costs`, read by the box's Organize: 3 actions per 20 recipes).
    tidyUpSections(c.TidyUpWords.forQuota(quotaOf(sess.runs.organize.state.value.readiness)), { mine: box === null, advanced, boxReady }).map((sec) => [
      h('h2.tidy-h', sec.heading),
      sec.items.map((o) => (o.key === 'pantry'
        ? [option(o.title, o.body, o.cost, '#/pantry', tidyPantry), pantryCard()]
        : option(o.title, o.body, o.cost, hrefs[o.key]))),
    ]),
    sent && sent.failed > 0 ? note('', `${sent.failed} ${sent.failed === 1 ? "change couldn't" : "changes couldn't"} be saved. Check the connection, then run it again.`, true) : null,
    homeUndone !== null ? note('Undone.', undoText(homeUndone)) : null,
    undoable.length > 0 ? [
      h('div.row.between',
        h('h2.tidy-h', 'Recent changes'),
        undoable.length > 1 ? link('Dismiss all', () => { data.tidy.dismiss(null); changed(); }) : null),
      undoable.map((b) => h('div.tidy-card.tidy-recent',
        h('span', b.label),
        link('Undo', () => { homeUndone = data.tidy.undo(b.id); changed(); }),
        h('button.icon', { type: 'button', 'aria-label': `Dismiss ${b.label}`, onclick: () => { data.tidy.dismiss(new Set([b.id])); changed(); } }, '×'))),
      muted('Dismissing only hides the change here; it stays made.'),
    ] : null,
  ]);
}

// ------------------------------------------------------------------------------------------------ the page

// Opening Tidy up from anywhere else (not coming back from one of its own tools) reads the box again, as the app's
// tidyOpening does; a run that is going or waiting in its review keeps its box.
// Views redraw by firing their own hashchange (new HashChangeEvent('hashchange'), or a bare Event), which has an empty
// or no oldURL: the hash before is then the one this last saw, so a redraw is never taken for opening Tidy up.
/** The hash of [url], or null when it isn't a URL (a redraw's empty or missing oldURL). */
export function hashOfUrl(url) {
  if (typeof url !== 'string' || url === '') return null;
  try {
    return new URL(url).hash;
  } catch {
    return null;
  }
}
if (typeof addEventListener === 'function') {
  let lastHash = typeof location === 'object' && location ? String(location.hash || '') : '';
  addEventListener('hashchange', (e) => {
    const now = String(location.hash || '');
    const was = hashOfUrl(e?.oldURL) ?? lastHash;
    lastHash = now;
    if (now.startsWith('#/tidy') && !was.startsWith('#/tidy')) {
      opened();
      homeUndone = null;
      homePantry = null;
    }
  });
}

/** [tool]: undefined (Tidy up), 'duplicates', 'organize', 'cleanup', 'everything'. [params]: ?box=. */
export function renderTidy(main, tool, params) {
  styles();
  const t = targetOf(params.get('box'));
  const q = boxParam(t) ? `?box=${encodeURIComponent(boxParam(t))}` : '';
  const boxHref = t.kind === 'family' ? '#/familybox' : t.kind === 'group' ? `#/grouprecipes/${encodeURIComponent(t.id)}` : '#/box';
  const home = `#/tidy${q}`;
  if (t.kind === 'missing') {
    page(main, 'Tidy up', [boxHref, '← Recipes'], h('div.empty', state.loaded.groups && state.loaded.family ? "That box isn't one of yours." : 'Loading…'));
    return;
  }
  const c = tidyCore();
  if (!c) {
    page(main, 'Tidy up', [boxHref, '← Recipes'], h('div.empty', tidyCoreFailed() ? "Tidy up couldn't load. Reload the page to try again." : 'Loading…'));
    return;
  }
  const sess = sessionFor(t);
  if (!sess) {
    page(main, 'Tidy up', [boxHref, '← Recipes'], h('div.empty', 'Loading…'));
    return;
  }
  const back = [home, '← Tidy up'];
  const advanced = advancedOn();
  const boxOk = !sess.box || (sess.box.state.value.stage === 'READY' && sess.box.state.value.count > 0);
  // The advanced features tools follow the switch: off, Tidy up shows only what is free.
  if ((tool === 'organize' || tool === 'cleanup' || tool === 'everything') && advanced && boxOk) {
    if (tool === 'organize') organizeView(main, c, sess, back, home);
    else if (tool === 'cleanup') cleanUpView(main, c, sess, back, home);
    else everythingView(main, c, sess, back, home);
    return;
  }
  if (tool === 'duplicates' && t.kind === 'me') {
    duplicatesView(main, c, sess, back);
    return;
  }
  homeView(main, c, sess, t, [boxHref, '← Recipes'], q);
}

/** The pill bar's "Tidy up" on a box: My box, the family box and a Cooking Class's (not a Friend Group's, as the app). */
export function tidyLink(boxKey) {
  const q = boxKey === 'me' ? '' : boxKey === 'family' ? '?box=family' : typeof boxKey === 'string' && !boxKey.startsWith('friends:') ? `?box=${encodeURIComponent(`group:${boxKey}`)}` : null;
  if (q === null) return null;
  const label = boxKey === 'me' ? 'Tidy up' : boxKey === 'family' ? 'Tidy up the family box' : 'Tidy up your recipes in this group';
  return h('a.btn.ghost.small.tidy-up-link', { href: `#/tidy${q}`, 'aria-label': label, title: label }, '✦ Tidy up');
}
