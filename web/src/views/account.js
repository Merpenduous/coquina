// Account: who is signed in, sign out, Experience (what shows on screen), advanced features (actions left and the
// switches), privacy and terms, and deleting the account.
import { RATE_ON } from '../features.js';
import { h, add, toast, dialog } from '../dom.js';
import { state, changed, hiddenFeatures } from '../store.js';
import { signOutNow, deleteAccountNow, providerOf, call, saveAdvanced, saveExperience, webBuild } from '../firebase.js';
import { Experience, EXPERIENCE_FEATURES, EXPERIENCE_PRESETS } from '@coquina/core-src/settings/experience';
import { AdvancedFeatures } from '@coquina/core-src/cloud/advancedFeature';
import { FamilyOwners } from '@coquina/core-src/cloud/advancedAccount';
import { isIdeaAdmin } from '@coquina/core-src/ideas/ideas';
import { readStartBox, saveStartBox, startBoxOptions, startBoxShown, LAST_USED } from '../start_box.js';
import { advancedSettings, encodeAdvancedOff, actionsLine, starterLine, ADVANCED_FEATURES } from '../model.js';
import { browserSavingPanel } from './browser_saving.js';
import { exportPanel } from './export_panel.js';
import { LOCAL_SEGMENTS, clearLocal } from '../localstore.js';
import { unitSystem, setUnitSystem } from '../recipe_page.js';
import { blockedPeoplePanel } from '../safety.js';
import { yourFeedbackPanel } from './your_feedback.js';
import { Mealtime, mealtimeOn, setMealtimeOn } from '../mealtime.js';
import { partnerLinksOn, setPartnerLinks } from '../partner_links.js';
import { PartnerLinkWords } from '../shopping.js';
import { supportMailto } from '../about_links.js';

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
  const blocked = FamilyOwners.blocks(state.family, u.uid); // the owner's switch for you, or the whole family's
  const on = blocked ? false : s.enabled;
  return h('section.panel',
    h('h2', 'Advanced features'),
    h('div.actions-left', { 'aria-live': 'polite' },
      h('span.muted.small', 'Your actions'),
      h('strong.actions-count', actionsLine(quota.value, quota.failed))),
    // 2026-12-02: the one-time starter, said plainly (the app's packs screen says the same).
    starterLine(quota.value) ? h('p.small', starterLine(quota.value)) : null,
    h('p.muted.small', 'Actions never expire and follow your account to every phone. Feature packs are bought in the '
      + 'Coquina app on your phone (Settings > Your actions). The website uses the same actions.'),
    blocked ? h('div.banner.soft', { role: 'note' }, "Your family's owner has turned advanced features off for you.") : null,
    switchRow('Advanced features', 'Off: no AI help is offered and nothing is sent for it. This follows your account to every phone.',
      on, (v) => save({ ...s, enabled: v }), blocked),
    on ? h('div.switch-list', ADVANCED_FEATURES.map((f) => switchRow(f.label, f.note, !s.off.has(f.name), (v) => {
      const off = new Set(s.off);
      if (v) off.delete(f.name); else off.add(f.name);
      save({ ...s, off });
    }))) : null,
    // Todd (2026-12-03): "another 'Advanced Features' option that turns all the affiliate stuff off". Not an AI feature:
    // always shown, whatever the switches above say. The app's Settings > Experience > Advanced features has the same.
    h('div.switch-list.partner-links', switchRow(PartnerLinkWords.label, PartnerLinkWords.note, partnerLinksOn(), (v) => {
      const saving = setPartnerLinks(v); // this browser and the page at once; the account after
      changed();
      void saving.then((saved) => {
        changed();
        if (!saved) toast("Saved in this browser. Couldn't save it to your account just now.");
      });
    })));
}

/** Settings > Experience (Todd, 2026-12-01: "ensure parity between the app and the website. website needs to turn
 *  features on and off and have the groups"). The app's ExperienceScreen: one question, four presets, and a switch for
 *  each feature they set. A preset isn't stored: it is whichever one matches every switch, else Custom. Writes the same
 *  users/{uid}/settings/advanced fields the app does (core settings/experience.ts has the rules). */
function experiencePanel(u) {
  const doc = state.advanced;
  const offStored = typeof doc?.off === 'string' ? doc.off : '';
  const enabled = advancedSettings(doc).enabled;
  const hidden = hiddenFeatures();
  const preset = Experience.presetOf({ hidden, advanced: enabled, advancedOff: AdvancedFeatures.parse(offStored) });
  const write = (fields) => saveExperience(u.uid, { enabled, off: offStored, ...fields })
    .catch(() => toast("Couldn't save that. Check your connection and try again."));
  const choose = (id) => {
    const w = Experience.apply(id, offStored);
    write({ experience: w.hidden, enabled: w.advanced, off: w.advancedOff });
  };
  const toggle = (name, show) => {
    const next = new Set(hidden);
    if (show) next.delete(name); else next.add(name);
    write({ experience: Experience.encodeHidden(next) });
  };
  return h('section.panel',
    h('h2', 'Experience'),
    h('h3', 'How do you use Coquina?'),
    h('p.muted.small', 'Pick one and Coquina shows only what fits. Hiding something never deletes it, and you can change '
      + 'this any time. It follows your account, so the Coquina app on your phone shows the same.'),
    h('div.kinds', { role: 'radiogroup', 'aria-label': 'How do you use Coquina?' }, EXPERIENCE_PRESETS.map((p) => {
      const on = preset === p.id;
      return h(`button.kind${on ? '.on' : ''}`, { type: 'button', role: 'radio', 'aria-checked': on ? 'true' : 'false',
        onclick: () => choose(p.id) },
      h('strong', p.label), h('span', p.blurb), h('span.small', p.ai));
    })),
    preset === null ? h('p.muted.small', h('strong', 'Custom: '), 'your own mix below.') : null,
    h('h3', 'Show on screen'),
    h('div.switch-list.flush', EXPERIENCE_FEATURES.filter((f) => RATE_ON || f.name !== 'rate').map((f) =>
      switchRow(f.label, f.note, !hidden.has(f.name), (v) => toggle(f.name, v)))));
}

/** The app's Settings > Metric units: ingredients in grams and millilitres. A setting of this browser, as the app's is
 *  a setting of that phone. */
function unitsPanel() {
  return h('section.panel',
    h('h2', 'Units'),
    h('div.switch-list.flush', switchRow('Metric units', 'Ingredients show in grams and millilitres. In this browser only; '
      + 'the app on your phone has its own switch in Settings.', unitSystem() === 'METRIC', (on) => {
      setUnitSystem(on ? 'METRIC' : 'US');
      changed();
    })));
}

/** Settings > "Open to the meal I'm about to cook" (Todd, 2026-12-02; mealtime.js): on by default. In this browser only,
 *  as the app's is per phone. Hidden while Experience hides Plan. */
function mealtimePanel() {
  if (hiddenFeatures().has('plan')) return null;
  return h('section.panel',
    h('h2', 'Meal time'),
    h('div.switch-list.flush', switchRow(Mealtime.SETTING_LABEL, `${Mealtime.SETTING_NOTE} In this browser only; the app on your phone has its own switch in Settings.`,
      mealtimeOn(), (on) => { setMealtimeOn(on); changed(); })));
}

/** Settings > Recipe box on startup (the app's DefaultBoxRow): where Recipes, Plan and Pantry open. In this browser only, as the app's
 *  is per phone. Hidden while Experience hides Groups (Recipes is then always My box). */
function startBoxPanel() {
  if (hiddenFeatures().has('groups')) return null;
  const b = { family: !!(state.familyId && state.family), classes: [...(state.groups?.values() || [])].sort((x, y) => (x.name || '').localeCompare(y.name || '')) };
  const options = startBoxOptions(b);
  if (options.length < 3) return null;
  const shown = startBoxShown(readStartBox(), b);
  const label = options.find((o) => o.value === shown)?.label || 'My box';
  return h('section.panel',
    h('h2', 'Recipe box on startup'),
    h('label.start-box',
      h('span.muted.small', shown === LAST_USED
        ? 'Last used. Recipes, Plan and Pantry open where you left off. In this browser only; the app on your phone has its own setting.'
        : `${label}. Recipes, Plan and Pantry open on it each time you visit. In this browser only; the app on your phone has its own setting.`),
      h('select', { 'aria-label': 'Recipe box on startup', onchange: (e) => { saveStartBox(e.currentTarget.value); changed(); } },
        options.map((o) => h('option', { value: o.value, selected: o.value === shown ? true : null }, o.label)))));
}

export const LEGAL = {
  // On this site since the public pages (2026-12-02): the same texts as recipe-14bb2.web.app/<page>, which older phone
  // app builds link to (web/site/content/legal.js publishes them from hosting/public).
  privacy: '/privacy',
  terms: '/terms',
  deleteAccount: '/delete-account',
};

/** The owner's own tools (the verified address the rules' isTodd() and the app's isIdeaAdmin use). Only a link: the
 *  feedbackDigest callable refuses everyone else whatever this shows. */
function ownerPanel(u) {
  if (!u.emailVerified || !isIdeaAdmin(u.email)) return null;
  return h('section.panel',
    h('h2', 'Owner'),
    h('p', h('a', { href: '#/digest' }, 'Feedback digest')),
    h('p.muted.small', 'The nightly summary of new feedback: urgent bugs first, top requests, questions with draft replies. Only your account can open it.'));
}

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
    startBoxPanel(),
    mealtimePanel(),
    browserSavingPanel(),
    exportPanel(),
    experiencePanel(u),
    unitsPanel(),
    advancedPanel(u),
    // The app's Settings > Blocked people and Your feedback (P85). One block list for the whole site (block_list.js).
    blockedPeoplePanel(),
    yourFeedbackPanel(u.uid),
    ownerPanel(u),
    // The app's Settings > About (launch audit S2): Privacy policy, Terms of Use, Delete my account, Contact support.
    h('section.panel',
      h('h2', 'About'),
      h('p', h('a', { href: LEGAL.privacy, target: '_blank', rel: 'noopener' }, 'Privacy policy'), ' · ',
        h('a', { href: LEGAL.terms, target: '_blank', rel: 'noopener' }, 'Terms of Use'), ' · ',
        h('a', { href: LEGAL.deleteAccount, target: '_blank', rel: 'noopener' }, 'What deleting your account removes'), ' · ',
        h('a', { href: supportMailto(webBuild ? `Coquina website, build ${webBuild}` : '') }, 'Contact support')),
      // What is running, as the app's Settings shows its version (and the number config/app minWeb compares with).
      webBuild ? h('p.muted.small', `Coquina website, build ${webBuild}`) : null),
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
