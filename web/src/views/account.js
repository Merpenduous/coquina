// Account: who is signed in, sign out, privacy and terms, and deleting the account.
import { h, add, toast, dialog } from '../dom.js';
import { state } from '../store.js';
import { signOutNow, deleteAccountNow, providerOf } from '../firebase.js';
import { browserSavingPanel } from './browser_saving.js';
import { exportPanel } from './export_panel.js';
import { LOCAL_SEGMENTS, clearLocal } from '../localstore.js';

export const LEGAL = {
  privacy: 'https://recipe-14bb2.web.app/privacy',
  terms: 'https://recipe-14bb2.web.app/terms',
  deleteAccount: 'https://recipe-14bb2.web.app/delete-account',
};

export function renderAccount(main) {
  const u = state.user;
  const provider = providerOf(u);
  add(main, 
    h('div.page-head', h('h1', 'Account')),
    h('section.panel',
      h('h2', 'Signed in'),
      h('p', u.displayName || 'Coquina cook', u.email ? h('span.muted', ` · ${u.email}`) : null),
      h('p.muted', `With ${provider === 'apple.com' ? 'Apple' : provider === 'google.com' ? 'Google' : 'your account'}. `
        + 'This is the same account as the Coquina app: changes here show up on your phone, and the other way round.'),
      h('button.btn.ghost', { onclick: () => signOutNow() }, 'Sign out')),
    browserSavingPanel(),
    exportPanel(),
    h('section.panel',
      h('h2', 'Advanced features'),
      h('p', 'Advanced features (cleaning up recipes, reading a photo of a recipe card, simplifying steps) run in the '
        + 'Coquina app on your phone, where you can buy feature packs. The website shows and edits what is already in your box.')),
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
