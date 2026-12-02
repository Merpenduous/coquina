// Report and Block (the app's safetyUi.tsx and services/safetyRemote.ts, with core safety/safety.ts for the words, the
// reasons and the report's fields; 1.0.13 store readiness, the same Firestore documents): reports/{id} create-only, and
// users/{uid}/blocked/{other} {name, at} in the person's own tree. A blocked person's shared Cooking Class recipes are
// hidden (groups.js), as the app's GroupsRepository.setBlocked hides them.
import { ContentReports, ReportLimits, ReportReasons, SafetyText } from '@coquina/core-src/safety/safety';
import { h, toast, dialog, confirmDialog } from './dom.js';
import { state, changed } from './store.js';
import { sendReport, watchBlocked, blockPerson, unblockPerson } from './firebase.js';

export { SafetyText };

const blocked = { uid: null, map: new Map(), unsub: null };

/** uid -> name of everyone the signed-in person blocked (empty until the first read, and while signed out). */
export function blockedNow() {
  const me = state.user?.uid ?? null;
  if (blocked.uid !== me) {
    blocked.unsub?.();
    Object.assign(blocked, { uid: me, map: new Map(), unsub: null });
    if (me) {
      blocked.unsub = watchBlocked(me, (m) => {
        if (blocked.uid !== me) return;
        blocked.map = m;
        changed();
      });
    }
  }
  return blocked.map;
}

export const isBlocked = (uid) => uid != null && blockedNow().has(uid);

/** The app's ReportModal: a reason (and an optional note), then the report. [base] from ContentReports.of. */
export function reportDialog(base, title = SafetyText.reportTitle) {
  return dialog(title, (close) => {
    let reason = null;
    let sending = false;
    const send = h('button.btn', { type: 'submit', disabled: true }, 'Send report');
    const note = h('textarea', { rows: 3, maxlength: ReportLimits.note, 'aria-label': 'Anything else? (optional)' });
    const reasons = ReportReasons.forTarget(base.target).map((r) => h('label.check.report-reason',
      h('input', { type: 'radio', name: 'report-reason', value: r, onchange: () => { reason = r; send.disabled = false; } }),
      ReportReasons.label(r)));
    return h('form.form', {
      onsubmit: async (e) => {
        e.preventDefault();
        const me = state.user?.uid;
        if (!reason || sending) return;
        if (!me) { toast(SafetyText.signIn); return; }
        sending = true;
        send.disabled = true;
        send.textContent = 'Sending…';
        try {
          await sendReport(ContentReports.fields(ContentReports.withReason(base, reason, note.value), me));
          toast(SafetyText.reportSent);
          close(true);
        } catch {
          toast(SafetyText.reportFailed);
          sending = false;
          send.disabled = false;
          send.textContent = 'Send report';
        }
      },
    },
    h('p', "What's wrong with it?"),
    h('div.report-reasons', { role: 'radiogroup', 'aria-label': "What's wrong with it?" }, reasons),
    h('label', h('span.muted.small', 'Anything else? (optional)'), note),
    h('div.row.end', h('button.btn.ghost', { type: 'button', onclick: () => close(false) }, 'Cancel'), send));
  });
}

/** The app's confirmBlock: "Block (name)?", then blocks. Resolves true when they were blocked. */
export async function confirmBlock(other, name) {
  const who = String(name || '').trim() || 'this person';
  const me = state.user?.uid;
  if (!(await confirmDialog(`Block ${who}?`, SafetyText.blockHelp, 'Block'))) return false;
  if (!me) { toast(SafetyText.signIn); return false; }
  if (other === me) { toast(SafetyText.notYourself); return false; }
  try {
    await blockPerson(me, other, who.slice(0, 60));
    // Hidden at once, before the listener catches up (as core Safety.block).
    blocked.map = new Map([...blockedNow(), [other, who]]);
    toast(SafetyText.blocked);
    changed();
    return true;
  } catch {
    toast(SafetyText.blockFailed);
    return false;
  }
}

export async function unblock(other) {
  const me = state.user?.uid;
  if (!me) return;
  try {
    await unblockPerson(me, other);
    const next = new Map(blockedNow());
    next.delete(other);
    blocked.map = next;
    changed();
  } catch {
    toast(SafetyText.unblockFailed);
  }
}

/** Account > Blocked people (the app's Settings > Blocked people, BlockedPeopleSection). */
export function blockedPeoplePanel() {
  const m = blockedNow();
  const n = m.size;
  return h('section.panel',
    h('h2', 'Blocked people'),
    h('p.muted', n === 0 ? "You haven't blocked anyone." : n === 1 ? '1 person. Their ideas and shared recipes are hidden.'
      : `${n} people. Their ideas and shared recipes are hidden.`),
    n ? h('ul.plain.blocked-list', [...m].map(([u, name]) => h('li.row.between',
      h('span', String(name || '').trim() || 'Someone'),
      h('button.btn.ghost.small', { type: 'button', onclick: () => unblock(u) }, 'Unblock')))) : null);
}
