// Report, block, the Terms of Use and Blocked people on the website: the app's apps/mobile/src/ui/safetyUi.tsx
// (coquina-app), with the app's words (core SafetyText, ReportReasons). In-page dialogs only. Names and excerpts are
// other people's text and only ever go in as text.
import { h, toast, dialog } from '../dom.js';
import { state } from '../store.js';
import { Agreements } from '@coquina/core-src/ai/aiGate';
import { ContentReports, ReportLimits, ReportReasons, SafetyProblem, SafetyText } from '@coquina/core-src/safety/safety';
import { agreements, safetyRemote } from '../ideas_remote.js';
import { blocked, blockedNow } from '../safety.js';
import { LEGAL } from './account.js';

/** Where Blocked people is on the website (the app says Settings). */
export const blockHelp = SafetyText.blockHelp.replace('Settings > Blocked people', 'Account > Blocked people');

/** A short list of choices in a dialog (the app's action sheet); resolves with the index picked, or null. */
export function choose(title, options) {
  return dialog(title, (close) => h('div.pick-list.choose-list', { role: 'menu' },
    options.map((o, i) => h('button.pick', { type: 'button', role: 'menuitem', onclick: () => close(i) }, o))));
}

/** Asks for a reason (and an optional note), then sends the report. Resolves true when it was sent. */
export function reportDialog(base, title = SafetyText.reportTitle) {
  return dialog(title, (close) => {
    let reason = null;
    let sending = false;
    const sendBtn = h('button.btn', { type: 'submit', disabled: true }, 'Send report');
    const name = `reason-${Math.random().toString(36).slice(2)}`;
    const radios = ReportReasons.forTarget(base.target).map((r) => h('label.check.reason',
      h('input', { type: 'radio', name, value: r, onchange: () => { reason = r; sendBtn.disabled = false; } }),
      ReportReasons.label(r)));
    const note = h('textarea', { rows: 3, maxlength: ReportLimits.note, 'aria-label': 'Anything else? (optional)' });
    return h('form.form', {
      onsubmit: async (e) => {
        e.preventDefault();
        if (reason === null || sending) return;
        sending = true;
        sendBtn.disabled = true;
        sendBtn.textContent = 'Sending…';
        try {
          await safetyRemote.report(state.user.uid, ContentReports.withReason(base, reason, note.value));
          toast(SafetyText.reportSent);
          close(true);
        } catch (err) {
          toast(err instanceof SafetyProblem ? err.message : SafetyText.reportFailed);
          sending = false;
          sendBtn.disabled = false;
          sendBtn.textContent = 'Send report';
        }
      },
    },
    h('p', "What's wrong with it?"),
    h('div.reasons', { role: 'radiogroup', 'aria-label': "What's wrong with it?" }, radios),
    h('label', h('span.muted.small', 'Anything else? (optional)'), note),
    h('div.row.end', h('button.btn.ghost', { type: 'button', onclick: () => close(false) }, 'Cancel'), sendBtn));
  });
}

/** "Block (name)?" then blocks; resolves true when they were blocked. */
export async function confirmBlock(uid, name) {
  const who = String(name || '').trim() || 'this person';
  const yes = await dialog(`Block ${who}?`, (close) => h('div',
    h('p', blockHelp),
    h('div.row.end',
      h('button.btn.ghost', { type: 'button', onclick: () => close(false) }, 'Cancel'),
      h('button.btn', { type: 'button', onclick: () => close(true) }, 'Block'))));
  if (!yes) return false;
  try {
    await safetyRemote.block(state.user.uid, uid, who);
    blockedNow();
    blocked.add(uid, who);
    toast(SafetyText.blocked);
    return true;
  } catch (e) {
    toast(e instanceof SafetyProblem ? e.message : SafetyText.blockFailed);
    return false;
  }
}

/** The Terms of Use, once per account (the same account fields the app reads). Resolves true = agreed (now or before). */
export async function ensureTermsAccepted(uid) {
  if (!uid) return false;
  if (await agreements.has(uid, Agreements.terms)) return true;
  const yes = await dialog(SafetyText.termsTitle, (close) => h('div',
    h('p', SafetyText.termsSummary),
    h('div.row.end.wrap',
      h('a.btn.ghost', { href: LEGAL.terms, target: '_blank', rel: 'noopener', onclick: () => close(false) }, 'Read the full Terms of Use'),
      h('button.btn.ghost', { type: 'button', onclick: () => close(false) }, 'Cancel'),
      h('button.btn', { type: 'button', onclick: () => close(true) }, 'I agree'))));
  if (!yes) return false;
  await agreements.record(uid, Agreements.terms);
  return true;
}

/** The website's one block list (../safety.js, block_list.js): the Ideas board hides the same people the recipe pages
 *  do, and Account > Blocked people (../safety.js blockedPeoplePanel) is the one place to undo a block. */
export { blocked };
