// The recipe page's advanced features (Todd, 2026-12-02: "AI features should come to the website"), where the app's
// RecipeScreen has them and in its words:
//   - Steps: the "Simplify and standardize" card with its switch (Advanced features on; otherwise the plain Show
//     simplified / Show original). Switching it on opens the strength menu (Simplify, Aggressive Simplify, Ruthless
//     Simplify; "Each uses 1 AI help"), unless a strength is remembered; then Keep / Undo, Compare with original and
//     Report this answer. On a family or friend group recipe the new steps go to the box (the owner's straight in, a
//     member's to the owner for approval); on a Cooking Class recipe you shared, to your recipe and the group's copy;
//     on anyone else's they show on this page only.
//   - Ingredients: "Standardize · 1 use" on your own recipe, a review before anything is saved, then Undo standardize.
//   - More: "Adapt to my preferences" (your own recipe, unless switched off), its own page (views/adapt.js).
// The asking is ai_core.js (the app's core); this is the page around it. No tidy flags are written: the app's
// single-recipe tools set none (only Tidy up's runs do).
import { h, toast, dialog } from '../dom.js';
import { state, uid } from '../store.js';
import { pushFields, callWithin, agreementsRemote, consentRemote, webBuild } from '../firebase.js';
import { webVersionText } from '../feedback.js';
import { reportDialog, SafetyText } from '../safety.js';
import { ContentReports } from '@coquina/core-src/safety/safety';
import {
  makeWebAi, browserFiles, AI_CONSENT, AiWords, FunctionsAiGateway, SIMPLIFY_STRENGTHS, strengthLabel, strengthOf,
  advancedOn, advancedOffSet, adaptOffered, simplifyOffered, standardizeOffered, getActionsLink, savedUsable, simplifyCardLine,
  compareTitle, madeByOf, simplifyRecipe, withSimplifiedBy, standardizeRecipe, standardizedFields, restoredFields,
  StandardizeIngredients,
} from '../ai_core.js';

// ------------------------------------------------------------------------------------------------ the gateway

let web = null;

/** The advanced features, made once (as the app's cloud): the aiRequest callable with its 190 s deadline. */
export function webAi() {
  web ??= makeWebAi({
    raw: callWithin,
    uid: () => state.user?.uid ?? null,
    files: browserFiles(),
    agreementsRemote,
    consentRemote,
    askConsent: askAiConsent,
    onOutOfActions,
    version: webVersionText(webBuild),
  });
  return web;
}

let everything = null;

/** Tidy everything's own door (the app's everythingGate): the same callable, consent and actions check as webAi(),
 *  with every request and quota read marked bulk: 'everything' (views/tidy.js). */
export function webAiEverything() {
  everything ??= makeWebAi({
    raw: callWithin,
    uid: () => state.user?.uid ?? null,
    files: browserFiles(),
    agreementsRemote,
    consentRemote,
    askConsent: askAiConsent,
    onOutOfActions,
    version: webVersionText(webBuild),
    bulk: 'everything',
  });
  return everything;
}

/** The app's AI consent sheet (Alert with Not now / Allow): true = Allow; closing it is Not now. */
export function askAiConsent() {
  return dialog(AI_CONSENT.title, (close) => h('div.form.ai-consent',
    h('p', AI_CONSENT.provider), h('p', AI_CONSENT.sent), h('p', AI_CONSENT.training), h('p', AI_CONSENT.ask),
    h('div.row.end',
      h('button.btn.ghost', { type: 'button', onclick: () => close(false) }, 'Not now'),
      h('button.btn', { type: 'button', onclick: () => close(true) }, 'Allow')))).then((v) => v === true);
}

/** The app opens Your actions here; packs are bought in the app, so the website says so and offers its count. */
function onOutOfActions() {
  toast(FunctionsAiGateway.outOfActionsMessage, { ms: 8000, action: 'Your actions', onAction: () => { location.hash = '#/account'; } });
}

// ------------------------------------------------------------------------------------------------ switches, settings

/** Advanced features on for the person signed in (their switch, and no family turning them off for them). */
export function advancedNow() {
  return advancedOn(state.advanced, [state.family, ...(state.friendGroups?.values?.() ?? [])].filter(Boolean), uid());
}

// The app keeps these per phone (settings simplify_strength, simplified_by); the website per browser.
const STRENGTH_KEY = 'coquina.simplifyStrength';
const BY_KEY = 'coquina.simplifiedBy';
const here = { strength: '', by: '' }; // when this browser keeps nothing (blocked storage)
function readSetting(key, fallback) {
  try { const v = localStorage.getItem(key); if (v !== null) return v; } catch { /* blocked storage */ }
  return fallback;
}
function writeSetting(key, v) {
  try { if (v === '') localStorage.removeItem(key); else localStorage.setItem(key, v); } catch { /* this visit only */ }
}
const remembered = () => strengthOf(readSetting(STRENGTH_KEY, here.strength));
function setRemembered(s) { here.strength = s; writeSetting(STRENGTH_KEY, s); }
const simplifiedByJson = () => readSetting(BY_KEY, here.by);
function setSimplifiedBy(json) { const v = json === '{}' ? '' : json; here.by = v; writeSetting(BY_KEY, v); }

// GetActionsButton: the quota read once in a while (the app reads it once per screen).
const quota = { uid: null, value: null, at: 0, busy: false };
function quotaNow() {
  const me = uid();
  if (quota.uid !== me) Object.assign(quota, { uid: me, value: null, at: 0 });
  if (me && !quota.busy && Date.now() - quota.at > 60000) {
    quota.busy = true;
    const was = JSON.stringify(quota.value);
    webAi().gate.remaining()
      .then((q) => { if (quota.uid === me && q !== null) quota.value = q; })
      .catch(() => {})
      .finally(() => {
        quota.busy = false;
        quota.at = Date.now();
        if (JSON.stringify(quota.value) !== was) redraw(); // only when the link would change
      });
  }
  return quota.value;
}

const redraw = () => dispatchEvent(new HashChangeEvent('hashchange'));

// ------------------------------------------------------------------------------------------------ the page's parts

/**
 * The AI parts of the recipe page for [r] (what it shows; a shared recipe with your marks on it), [host] (null = your
 * own) and [v] (the page's remembered state: simplified, simplifying, undo, standardizing, stdUndo, localSteps).
 * Answers { advanced, simplifyOn, ings, steps, more }: elements for under the ingredient and step headings, and the
 * More rows. simplifyOn: Simplify and Standardize are offered (Experience's "Simplify and standardize" switch, #176).
 */
export function aiParts(r, host, v) {
  const advanced = advancedNow();
  if (!advanced) return { advanced, simplifyOn: false, ings: null, steps: null, more: [] };
  const own = !host;
  const off = advancedOffSet(state.advanced);
  const simplifyOn = simplifyOffered({ advanced, off });
  const ings = standardizeOffered({ advanced, off, own, doc: r }) ? standardizeLink(r, v) : null;
  const more = adaptOffered({ advanced, off, own })
    ? [['Adapt to my preferences', '⚙', () => { location.hash = `#/adapt/${encodeURIComponent(r.id)}`; }]] : [];
  return { advanced, simplifyOn, ings, steps: simplifyOn ? simplifySection(r, host, v) : null, more };
}

/** The doc to work on: your own recipe as it is now, or what the page shows. */
const current = (r, host) => (host ? r : state.recipes.get(r.id) || r);

// ---- Simplify

function simplifySection(r, host, v) {
  const key = v.key;
  const live = () => v.key === key;
  const doc = current(r, host);
  const saved = Array.isArray(doc.simplifiedSteps) ? doc.simplifiedSteps : null;
  const madeBy = madeByOf(simplifiedByJson(), doc);
  const strength = remembered();

  const openMenu = async () => {
    if (v.simplifying) return;
    const pick = await strengthMenu(strength, savedUsable(doc));
    if (!pick) return;
    if (pick === 'saved') { v.simplified = true; redraw(); return; }
    setRemembered(pick.remember ? pick.strength : '');
    run(pick.strength);
  };

  const run = async (s) => {
    if (v.simplifying) return;
    const now = current(r, host);
    const prev = Array.isArray(now.simplifiedSteps) ? now.simplifiedSteps : null;
    Object.assign(v, { undo: null, simplified: true, simplifying: true });
    redraw();
    let st = null;
    try {
      st = await simplifyRecipe(webAi().recipeAi, now, s);
    } catch {
      st = null;
    }
    if (live()) v.simplifying = false;
    if (st === null) {
      if (live() && prev === null) v.simplified = false;
      toast(AiWords.failed);
      redraw();
      return;
    }
    // A family copy saved for everyone can't be taken back to "never simplified", so it gets no Undo then.
    if (live() && !(host && host.canChange && prev === null)) v.undo = { prev };
    setSimplifiedBy(withSimplifiedBy(simplifiedByJson(), r.id, s, st));
    quota.at = 0; // the count changed
    if (!host) {
      await pushFields(uid(), 'recipes', r.id, { simplifiedSteps: st, updatedAt: Date.now() })
        .catch(() => toast("Couldn't save. Check your connection and try again."));
    } else {
      if (live()) v.localSteps = st;
      if (host.canChange && host.saveSimplified) host.saveSimplified(st).then((m) => m && toast(m));
    }
    redraw();
  };

  const undo = () => {
    if (!v.undo) return;
    const { prev } = v.undo;
    v.undo = null;
    if (prev === null) v.simplified = false;
    if (!host) {
      pushFields(uid(), 'recipes', r.id, { simplifiedSteps: prev, updatedAt: Date.now() })
        .catch(() => toast("Couldn't save. Check your connection and try again."));
    } else {
      v.localSteps = prev;
      if (host.canChange && prev !== null && host.saveSimplified) host.saveSimplified(prev).then((m) => m && toast(m));
    }
    redraw();
  };

  // The switch: on opens the menu, or with a remembered strength shows the saved steps (free) or runs it. Off shows
  // the original. Nothing runs without the person's tap.
  const setOn = (on) => {
    if (v.simplifying) return;
    if (!on) { Object.assign(v, { simplified: false, undo: null }); redraw(); return; }
    if (strength === null) { redraw(); openMenu(); } else if (savedUsable(doc)) { v.simplified = true; redraw(); } else run(strength);
  };

  const sw = v.simplifying
    ? h('span.spinner', { role: 'status', 'aria-label': FunctionsAiGateway.workingMessage })
    : h('input.switch', { type: 'checkbox', role: 'switch', checked: !!v.simplified, 'aria-label': AiWords.card,
      onchange: (e) => setOn(e.currentTarget.checked) });
  const card = h('div.simplify-card', {
    class: v.simplified ? 'on' : '',
    // The app's long press: a right-click (or the menu key) opens the strength menu.
    oncontextmenu: (e) => { if (e.shiftKey) return; e.preventDefault(); openMenu(); },
    title: 'Right-click to pick how hard to simplify',
  },
  h('div.simplify-text',
    h('strong', AiWords.card),
    h('span.muted.small', { 'aria-live': 'polite' }, simplifyCardLine({ simplifying: !!v.simplifying, simplified: !!v.simplified, doc, madeBy })),
    v.simplified && !v.simplifying && saved && saved.length
      ? h('button.link.small.inline', { type: 'button', onclick: () => compareSheet(doc, madeBy) }, AiWords.compare) : null,
    strength !== null && !v.simplifying
      ? h('span.muted.small', `Always ${strengthLabel(strength)} · `, h('button.link.small.inline', { type: 'button', onclick: openMenu }, 'Change')) : null),
  sw);

  const undoBar = v.undo && v.simplified && !v.simplifying ? h('div.undo-bar', { role: 'status' },
    h('span', v.undo.prev === null ? AiWords.keepFirst : AiWords.keepAgain),
    h('button.link', { type: 'button', onclick: () => { v.undo = null; redraw(); } }, 'Keep'),
    h('button.link', { type: 'button', onclick: undo }, 'Undo')) : null;

  const q = quotaNow();
  const getMore = getActionsLink(q);
  const actions = getMore === 'button'
    ? h('a.btn.small', { href: '#/account' }, AiWords.getActions)
    : getMore === 'link' ? h('a.get-actions', { href: '#/account' }, AiWords.getActions) : null;

  const report = v.simplified && saved && uid()
    ? h('button.link.small.report-answer', { type: 'button', onclick: () => reportDialog(ContentReports.of('aiAnswer', 'ai/simplify',
      { kind: 'simplify', excerpt: saved.map((s) => s.text).join('\n') }), SafetyText.reportAnswer) }, `⚑ ${SafetyText.reportAnswer}`)
    : null;

  return h('div.simplify-tools', card, undoBar, actions, report);
}

/** The app's SimplifyMenu sheet: the three strengths (one AI help each), "Show the last simplified steps" when there
 *  are some (free), Remember my preference and Cancel. Resolves {strength, remember}, 'saved', or null. */
export function strengthMenu(current, offerSaved) {
  return dialog(AiWords.card, (close) => {
    const remember = h('input', { type: 'checkbox', checked: current !== null });
    const row = (label, note, pick) => h('button.pick.menu-row', { type: 'button', role: 'menuitem', onclick: pick },
      h('strong', label), h('span.muted.small', note));
    return h('div.simplify-menu',
      h('p.muted.small', AiWords.menuNote),
      h('div', { role: 'menu', 'aria-label': AiWords.card },
        offerSaved ? row(AiWords.showSaved, AiWords.showSavedNote, () => close('saved')) : null,
        SIMPLIFY_STRENGTHS.map((s) => row(current === s.strength ? `${s.label} (remembered)` : s.label, s.note,
          () => close({ strength: s.strength, remember: remember.checked })))),
      h('div.row.between.menu-foot',
        h('label.check', { title: 'Next time, Simplify uses the strength you pick without asking' }, remember, AiWords.remember),
        h('button.btn.ghost', { type: 'button', onclick: () => close(null) }, 'Cancel')));
  });
}

/** The app's SimplifyCompare: original and simplified side by side (reads only, costs nothing). */
function compareSheet(doc, madeBy) {
  const column = (head, steps) => {
    let sec = null;
    const items = [];
    steps.forEach((s, i) => {
      if (s.section && s.section.trim() && s.section !== sec) items.push(h('li.section', s.section));
      sec = s.section || null;
      items.push(h('li', h('strong', `${i + 1}. `), s.text));
    });
    return h('div.compare-col', h('h3', head), h('ol.plain', items));
  };
  return dialog('Compare steps', (close) => h('div.compare',
    h('p.muted.small', compareTitle(doc, madeBy)),
    h('div.compare-cols', column(`Original · ${doc.steps.length}`, doc.steps), column(`Simplified · ${doc.simplifiedSteps.length}`, doc.simplifiedSteps)),
    h('div.row.end', h('button.btn', { type: 'button', onclick: () => close(null) }, 'Close'))), { wide: true });
}

// ---- Standardize ingredients

function standardizeLink(r, v) {
  if (v.standardizing) {
    return h('div.row.end.ing-tools', h('span.spinner', { role: 'status', 'aria-label': FunctionsAiGateway.workingMessage }),
      h('span.muted.small', FunctionsAiGateway.workingMessage));
  }
  const key = v.key;
  const run = async () => {
    if (v.standardizing) return;
    v.standardizing = true;
    redraw();
    let a;
    try {
      a = await standardizeRecipe(webAi().recipeAi, current(r, null));
    } catch {
      a = { kind: 'failed', message: StandardizeIngredients.failedMessage };
    }
    if (v.key === key) v.standardizing = false;
    quota.at = 0;
    redraw();
    if (a.kind !== 'ok') { toast(a.kind === 'unchanged' ? StandardizeIngredients.unchangedMessage : a.message); return; }
    if (!(await standardizeReview(a.lines, a.changes))) return;
    const doc = current(r, null);
    const before = Array.isArray(doc.ingredients) ? doc.ingredients : [];
    try {
      await pushFields(uid(), 'recipes', r.id, { ...standardizedFields(doc, a.lines), updatedAt: Date.now() });
      if (v.key === key) v.stdUndo = before;
    } catch {
      toast("Couldn't save. Check your connection and try again.");
    }
    redraw();
  };
  const undo = async () => {
    if (!v.stdUndo) return;
    const before = v.stdUndo;
    v.stdUndo = null;
    try {
      await pushFields(uid(), 'recipes', r.id, { ...restoredFields(current(r, null), before), updatedAt: Date.now() });
    } catch {
      toast("Couldn't save. Check your connection and try again.");
    }
    redraw();
  };
  const undoing = v.stdUndo != null;
  return h('div.row.end.ing-tools', h('button.link.small', {
    type: 'button', onclick: undoing ? undo : run,
    title: undoing ? 'Puts the ingredient list back as it was' : AiWords.standardizeHint,
  }, undoing ? AiWords.undoStandardize : AiWords.standardize));
}

/** The app's StandardizeReview: the new list (each changed line over what it was), what changed, Keep the old list or
 *  Save. Resolves true for Save. */
export function standardizeReview(lines, changes) {
  const moved = lines.some((l, at) => l.from !== at);
  return dialog('Standardized ingredients', (close) => h('div.std-review',
    h('p.muted.small', `${moved ? 'In the house style, in the order the steps use them.' : 'In the house style.'} Save to use this list; the steps stay as they are.`),
    h('ul.plain.std-lines', lines.map((l) => h('li', h('span', l.after), l.after !== l.before ? h('s.muted.small', l.before) : null))),
    changes.length ? h('ul.plain.std-changes', changes.map((c) => h('li.muted.small', `• ${c}`))) : null,
    h('div.row.end',
      h('button.btn.ghost', { type: 'button', onclick: () => close(false) }, 'Keep the old list'),
      h('button.btn', { type: 'button', onclick: () => close(true) }, 'Save')))).then((x) => x === true);
}
