// Account: who is signed in, sign out, advanced features (actions left and the switches), privacy and terms, and
// deleting the account.
import { h, add, toast, dialog } from '../dom.js';
import { state, changed } from '../store.js';
import { signOutNow, deleteAccountNow, providerOf, call, saveAdvanced } from '../firebase.js';
import { advancedSettings, encodeAdvancedOff, ownerTurnedOff, actionsLine, ADVANCED_FEATURES } from '../model.js';
import { browserSavingPanel } from './browser_saving.js';
import { exportPanel } from './export_panel.js';
import { LOCAL_SEGMENTS, clearLocal } from '../localstore.js';

// getQuota's answer for the signed-in person (Todd, 2026-11-30: the same count as the app's Settings > Your actions).
const quota = { uid: null, value: null, failed: false, at: 0, busy: false };
const QUOTA_FRESH_MS = 60 * 1000;

function refreshQuota(uid) {
  if (quota.busy) return;
  if (quota.uid === uid && Date.now() - quota.at < QUOTA_FRESH_MS) return;
  if (quota.uid !== uid) Object.assign(quota, { uid, value: null, failed: false });
  quota.busy = true;
  call('getQuota', {})
    .then((q) => { if (quota.uid === uid) Object.assign(quota, { value: q, failed: false }); })
    .catch(() => { if (quota.uid === uid) quota.failed = quota.value == null; })
    .finally(() => { quota.busy = false; quota.at = Date.now(); changed(); });
}

function switchRow(label, note, on, onToggle, disabled = false) {
  const input = h('input', { type: 'checkbox', role: 'switch', checked: on, disabled, onchange: (e) => onToggle(e.currentTarget.checked) });
  return h('label.switch-row', h('span.switch-text', h('strong', label), note ? h('span.muted.small', note) : null), input);
}

function advancedPanel(u) {
  refreshQuota(u.uid);
  const s = advancedSettings(state.advanced);
  const save = (next) => saveAdvanced(u.uid, { enabled: next.enabled, off: encodeAdvancedOff(next.off) })
    .catch(() => toast("Couldn't save that. Check your connection and try again."));
  const blocked = ownerTurnedOff(state.family, u.uid);
  const on = blocked ? false : s.enabled;
  return h('section.panel',
    h('h2', 'Advanced features'),
    h('div.actions-left', { 'aria-live': 'polite' },
      h('span.muted.small', 'Your actions'),
      h('strong.actions-count', actionsLine(quota.value, quota.failed))),
    h('p.muted.small', 'Actions never expire and follow your account to every phone. Feature packs are bought in the '
      + 'Coquina app on your phone (Settings > Your actions), where advanced features run.'),
    blocked ? h('div.banner.soft', { role: 'note' }, "Your family's owner has turned advanced features off for you.") : null,
    switchRow('Advanced features', 'Off: no AI help is offered and nothing is sent for it. This follows your account to every phone.',
      on, (v) => save({ ...s, enabled: v }), blocked),
    on ? h('div.switch-list', ADVANCED_FEATURES.map((f) => switchRow(f.label, f.note, !s.off.has(f.name), (v) => {
      const off = new Set(s.off);
      if (v) off.delete(f.name); else off.add(f.name);
      save({ ...s, off });
    }))) : null);
}

export const LEGAL = {
  privacy: 'https://recipe-14bb2.web.app/privacy',
  terms: 'https://recipe-14bb2.web.app/terms',
  deleteAccount: 'https://recipe-14bb2.web.app/delete-account',
};

export function renderAccount(main) {
  const u = state.user;
  const provider = providerOf(u);
  add(main, 
    h('section.panel',
      h('h2', 'Signed in'),
      h('p', u.displayName || 'Coquina cook', u.email ? h('span.muted', ` · ${u.email}`) : null),
      h('p.muted', `With ${provider === 'apple.com' ? 'Apple' : provider === 'google.com' ? 'Google' : 'your account'}. `
        + 'This is the same account as the Coquina app: changes here show up on your phone, and the other way round.'),
      h('button.btn.ghost', { onclick: () => signOutNow() }, 'Sign out')),
    browserSavingPanel(),
    exportPanel(),
    advancedPanel(u),
    h('section.panel',
      h('h2', 'Privacy'),
      h('p', h('a', { href: LEGAL.privacy, target: '_blank', rel: 'noopener' }, 'Privacy policy'), ' · ',
        h('a', { href: LEGAL.terms, target: '_blank', rel: 'noopener' }, 'Terms of use'), ' · ',
        h('a', { href: LEGAL.deleteAccount, target: '_blank', rel: 'noopener' }, 'What deleting your account removes'))),
    h('section.panel.danger-zone',
      h('h2', 'Delete account'),
      h('p', 'Deletes your Coquina account and everything synced to the cloud: recipes, notes, ratings, meal plans, '
        + 'pantry and grocery lists, photos, and your groups. Unused advanced feature actions go with it. This cannot be undone.'),
      provider === 'apple.com'
        ? h('p.muted', 'Your account signs in with Apple. Delete it in the Coquina app on your iPhone (Settings > Delete account), '
          + 'so Coquina can also be disconnected from your Apple ID, or ',
        h('a', { href: LEGAL.deleteAccount, target: '_blank', rel: 'noopener' }, 'ask by email'), '.')
        : h('button.btn.danger', { onclick: () => deleteFlow() }, 'Delete my account…')));
}

async function deleteFlow() {
  const ok = await dialog('Delete your account?', (close) => {
    const typed = h('input', { placeholder: 'Type DELETE', autocomplete: 'off', 'aria-label': 'Type DELETE to confirm' });
    const go = h('button.btn.danger', { disabled: true, onclick: () => close(true) }, 'Delete everything');
    typed.addEventListener('input', () => { go.disabled = typed.value.trim().toUpperCase() !== 'DELETE'; });
    return h('div.form',
      h('p', 'Your recipes, plans, lists and photos are deleted from the cloud straight away, on every device.'),
      typed, h('div.row.end', h('button.btn.ghost', { onclick: () => close(false) }, 'Cancel'), go));
  });
  if (!ok) return;
  toast('Deleting your account…', { ms: 20000 });
  try {
    const me = state.user.uid;
    await deleteAccountNow();
    // Whatever was saved in this browser goes too.
    for (const seg of LOCAL_SEGMENTS) try { clearLocal(me, seg); } catch { /* storage unavailable */ }
    await signOutNow().catch(() => {});
    toast('Your account was deleted.');
  } catch (e) {
    const code = String(e?.code || '');
    const msg = code.includes('unauthenticated')
      ? 'Your account was NOT deleted: please sign out and in again, then try once more.'
      : 'Your account was NOT deleted: the server refused or could not finish. Try again in a minute, '
        + 'delete it from the app, or ask by email (see "What deleting your account removes").';
    toast(msg, { ms: 12000 });
  }
}
