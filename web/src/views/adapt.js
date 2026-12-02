// "Adapt to my preferences" (#/adapt/<recipe id>), the app's AdaptScreen (Todd's changes 1.0.21 and 1.0.22) on the
// website (Todd, 2026-12-02: "AI features should come to the website"). Pick suggestion chips or type preferences,
// the Adapt price (getQuota `costs`, shown before the click: 2 actions on Opus, 1 on Sonnet), review before / after per line, then Save as a NEW copy "<title> (adapted)"; the original
// is never written. In the order a click goes through them, as in the app:
//   1. the app's own pre-check (AdaptPreCheck): "Probably not adaptable. Try anyway?", nothing sent;
//   2. the one-time disclaimer: "I understand" writes the server record first (users/{uid}/consents/adapt_v1);
//   3. the server's verdict: "not" = nothing to review, no use counted; "partly" = the review lists what could not be
//      changed, and the one use is paid only on Save (adaptsave); Cancel costs nothing.
// Same words as the app; nothing here says the result is safe for an allergy or meets a diet.
import { h, add, toast, dialog } from '../dom.js';
import { state, uid } from '../store.js';
import { createDoc } from '../firebase.js';
import { reportDialog, SafetyText } from '../safety.js';
import { ContentReports } from '@coquina/core-src/safety/safety';
import {
  AdaptWords, AdaptLogic, FunctionsAiGateway, paysOnSave, adaptAsk, adaptPay, adaptCopyFields, adaptDiff, adaptPreFlag,
  adaptHasText, adaptTooLong, AiWords, getActionsLink, ActionCosts,
} from '../ai_core.js';
import { webAi, advancedNow } from './recipe_ai.js';

/** The page's state while it is open (PICK, ASKING, REVIEW), for one recipe. */
const ui = { id: null, stage: 'PICK', picked: [], typed: '', answer: null, sent: [], message: null, saving: false, probablyNot: null, notAdaptable: null, quota: null };

function reset(id) {
  Object.assign(ui, { id, stage: 'PICK', picked: [], typed: '', answer: null, sent: [], message: null, saving: false, probablyNot: null, notAdaptable: null, quota: null });
  webAi().gate.remaining().then((q) => { if (ui.id === id) { ui.quota = q; redraw(); } }).catch(() => {});
}

const redraw = () => dispatchEvent(new HashChangeEvent('hashchange'));
const clearNotes = () => Object.assign(ui, { message: null, probablyNot: null, notAdaptable: null });

export function renderAdapt(main, id) {
  if (ui.id !== id) reset(id);
  const r = state.recipes.get(id);
  const busy = ui.stage === 'ASKING' || ui.saving;
  const back = h('p.crumb', h('a', {
    href: `#/recipe/${encodeURIComponent(id)}`,
    onclick: (e) => { if (busy) e.preventDefault(); },
    'aria-disabled': busy ? 'true' : null,
  }, `← ${r?.title || 'Recipe'}`));
  const page = h('section.adapt-page', h('h1', AdaptWords.title));
  add(main, back, page);
  if (!r) { add(page, h('p', state.loaded.recipes ? AdaptWords.gone : 'Loading…')); return; }
  if (!advancedNow()) { add(page, h('p', AdaptWords.off)); return; }
  if (ui.stage === 'ASKING') {
    add(page, h('div.adapt-asking', { 'aria-live': 'polite' }, h('span.spinner', { 'aria-hidden': 'true' }),
      h('p', `Adapting ${r.title}`), h('p.muted', FunctionsAiGateway.workingMessage)));
  } else if (ui.stage === 'REVIEW' && ui.answer) {
    add(page, review(r));
  } else {
    add(page, pick(r));
  }
  const more = getActionsLink(ui.quota);
  if (more === 'button') add(page, h('a.btn.small', { href: '#/account' }, AiWords.getActions));
  else if (more === 'link') add(page, h('p', h('a.get-actions', { href: '#/account' }, AiWords.getActions)));
}

function pick(r) {
  const chips = [...AdaptLogic.suggestions, ...ui.picked.filter((p) => !AdaptLogic.suggestions.includes(p))];
  const toggle = (p) => {
    const next = [...ui.picked];
    const i = next.indexOf(p);
    if (i >= 0) next.splice(i, 1); else next.push(p);
    ui.picked = AdaptLogic.preferences(next);
    clearNotes();
    redraw();
  };
  const input = h('input', {
    value: ui.typed, maxlength: AdaptLogic.maxPreferenceChars, placeholder: AdaptWords.typeHint, 'aria-label': AdaptWords.typeHint,
    'data-keep': 'adapt-typed',
    oninput: (e) => { ui.typed = e.currentTarget.value.slice(0, AdaptLogic.maxPreferenceChars); },
    onkeydown: (e) => { if (e.key === 'Enter') { e.preventDefault(); addTyped(); } },
  });
  const addTyped = () => {
    ui.picked = AdaptLogic.preferences([...ui.picked, ui.typed]);
    ui.typed = '';
    clearNotes();
    redraw();
  };
  const none = AdaptLogic.preferences(ui.picked).length === 0;
  return h('div.form.adapt-pick',
    h('p.adapt-intro', AdaptWords.intro(ActionCosts.of(ui.quota, 'adapt'))),
    h('div.chips', chips.map((c) => h('button.chip', { type: 'button', class: ui.picked.includes(c) ? 'on' : '',
      'aria-pressed': ui.picked.includes(c) ? 'true' : 'false', onclick: () => toggle(c) }, c))),
    h('div.row.adapt-type', input, h('button.btn.ghost.small', { type: 'button', 'aria-label': 'Add', onclick: addTyped }, '+')),
    ui.message ? h('p.error-text', { role: 'alert' }, ui.message) : null,
    ui.probablyNot ? h('div.adapt-card',
      h('strong', AdaptWords.probablyNot),
      h('p.muted', AdaptWords.probablyNotWhy(ui.probablyNot)),
      h('div.row.end',
        h('button.btn.ghost', { type: 'button', onclick: () => { ui.probablyNot = null; redraw(); } }, AdaptWords.cancel),
        h('button.btn', { type: 'button', onclick: () => ask(r, true) }, AdaptWords.tryAnyway))) : null,
    ui.notAdaptable !== null ? h('div.adapt-card',
      h('strong', AdaptWords.notAdaptable),
      ui.notAdaptable !== '' ? h('p', ui.notAdaptable) : null,
      h('p.muted', AdaptWords.noUse)) : null,
    h('div', h('button.btn', { type: 'button', class: none ? 'ghost' : '', onclick: () => ask(r) }, AdaptWords.ask)));
}

/** The app's disclaimer sheet (once per browser, and the server record before the first Adapt). */
function disclaimer() {
  return dialog(AdaptWords.disclaimerTitle, (close) => h('div.form',
    h('p', AdaptLogic.disclaimerText),
    h('div.row.end', h('button.btn', { type: 'button', onclick: () => close(true) }, AdaptWords.understand)))).then((v) => v === true);
}

async function disclaimerAccepted(me) {
  const consent = webAi().consent;
  if (await consent.acceptedHere(me)) return true;
  if (!(await disclaimer())) return false;
  try {
    await consent.accept(me);
    return true;
  } catch {
    ui.message = AdaptWords.disclaimerNotSaved;
    return false;
  }
}

async function ask(r, anyway = false) {
  if (ui.stage !== 'PICK') return;
  const id = ui.id;
  const prefs = AdaptLogic.preferences(ui.picked);
  if (prefs.length === 0) { ui.message = AdaptWords.pickOne; redraw(); return; }
  if (!adaptHasText(r)) { ui.message = AdaptWords.nothing; redraw(); return; }
  if (adaptTooLong(r, prefs)) { ui.message = AdaptWords.tooLong; redraw(); return; }
  if (!anyway) {
    const flagged = adaptPreFlag(r, prefs);
    if (flagged !== null) { Object.assign(ui, { probablyNot: flagged, message: null, notAdaptable: null }); redraw(); return; }
  }
  clearNotes();
  const me = uid();
  if (me && !(await disclaimerAccepted(me))) { redraw(); return; }
  ui.stage = 'ASKING';
  redraw();
  const out = await adaptAsk(webAi().gate, r, prefs);
  if (ui.id !== id) return;
  ui.stage = 'PICK';
  if (out.kind === 'review') Object.assign(ui, { answer: out.answer, sent: out.sent, stage: 'REVIEW' });
  else if (out.kind === 'notAdaptable') ui.notAdaptable = out.why;
  else if (out.kind === 'consentAgain') {
    // The server has no record of the disclaimer: ask again next time.
    if (me) await webAi().consent.forget(me);
    ui.message = AdaptWords.consentAgain;
  } else ui.message = out.text;
  webAi().gate.remaining().then((q) => { if (ui.id === id) { ui.quota = q; redraw(); } }).catch(() => {});
  redraw();
}

function review(r) {
  const a = ui.answer;
  const lines = adaptDiff(r, a);
  const none = (s) => (s.trim() === '' ? '(none)' : s);
  return h('div.form.adapt-review',
    h('div.adapt-note', h('strong', 'Please note: '), AdaptLogic.disclaimerText),
    h('p.muted', AdaptWords.reviewHead),
    h('p.muted', AdaptWords.savesCopy),
    a.unmet.length > 0 || paysOnSave(a) ? h('div.adapt-card',
      h('strong', AdaptWords.partlyHead),
      a.unmet.length > 0 ? h('p', AdaptWords.notChanged(a.unmet)) : null,
      a.reason !== '' ? h('p.muted', a.reason) : null,
      paysOnSave(a) ? h('p.muted', AdaptWords.paysOnSave(ActionCosts.of(ui.quota, 'adapt'))) : null) : null,
    h('div.adapt-card',
      h('h2.adapt-copy-title', AdaptLogic.copyTitle(a.text.title)),
      h('p.muted', `You asked for: ${ui.sent.join(', ')}`),
      a.text.changes.map((c) => h('p.muted', c)),
      lines.map((c) => h('div.adapt-line',
        h('span.small.muted', 'Now'), h('p.muted', none(c.before)),
        h('span.small.accent', 'Suggested'), h('p', none(c.after)))),
      uid() ? h('button.link.small.report-answer', { type: 'button', onclick: () => reportDialog(ContentReports.of('aiAnswer', 'ai/adapt',
        { kind: 'adapt', excerpt: [a.text.title, ...a.text.ingredients, ...a.text.steps, ...a.text.changes].join('\n') }), SafetyText.reportAnswer) },
      `⚑ ${SafetyText.reportAnswer}`) : null),
    ui.message ? h('p.error-text', { role: 'alert' }, ui.message) : null,
    h('div.row.wrap',
      h('button.btn.ghost', { type: 'button', onclick: () => { if (!ui.saving) { Object.assign(ui, { stage: 'PICK', answer: null, message: null }); redraw(); } } }, AdaptWords.again),
      h('button.btn.ghost', { type: 'button', onclick: () => { if (!ui.saving) location.hash = `#/recipe/${encodeURIComponent(r.id)}`; } }, AdaptWords.cancel)),
    h('div', h('button.btn', { type: 'button', disabled: ui.saving, onclick: () => save(r) }, ui.saving ? 'Saving…' : AdaptWords.save)));
}

async function save(r) {
  if (!ui.answer || ui.saving) return;
  const id = ui.id;
  ui.saving = true;
  ui.message = null;
  redraw();
  const why = await adaptPay(webAi().gate, ui.answer);
  if (why !== null) {
    if (ui.id === id) Object.assign(ui, { saving: false, message: why });
    redraw();
    return;
  }
  try {
    const fields = adaptCopyFields(state.recipes.get(r.id) || r, ui.sent, ui.answer, Date.now());
    const newId = await createDoc(uid(), 'recipes', fields);
    ui.id = null; // a fresh page next time
    location.hash = `#/recipe/${encodeURIComponent(newId)}`;
  } catch (e) {
    if (ui.id === id) Object.assign(ui, { saving: false, message: AdaptWords.couldNotSave });
    if (!e?.handled) toast(AdaptWords.couldNotSave);
    redraw();
  }
}
