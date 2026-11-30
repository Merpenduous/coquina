// "Saved in this browser" (Todd, 2026-11-30): the words a pack-less person sees, the backup download and restore.
// Todd's asks: clear warnings that it lives in this one browser and goes if site data is cleared; say plainly that
// saving to the cloud costs Coquina money and a pack passes that cost on; point to the phone app, which has a much
// better free experience. Honest and warm, not a hard sell.
import { h, toast, dialog } from '../dom.js';
import { state, uid } from '../store.js';
import { pushFields } from '../firebase.js';
import { readAllLocal, backupOf, readBackup, countsOf, LOCAL_SEGMENTS, fieldsForUpload } from '../localstore.js';
import { isLive } from '../model.js';

export const PLAY_URL = 'https://play.google.com/store/apps/details?id=digital.bluegrass.coquina';
export const IPHONE_URL = 'https://testflight.apple.com/join/h6nJ6vDW';

export const WORDS = {
  banner: 'Saved in this browser only. Your recipes, meal plan and grocery list are kept on this computer, in this '
    + "browser. They won't show on your phone or in another browser, and clearing this site's data erases them.",
  whyTitle: 'Why is it saved in this browser?',
  why: [
    "Keeping your recipes in the cloud, so they're on every device and safe if a computer dies, costs Coquina real "
      + "money every month for storage and syncing. We don't show ads or sell your data, so we simply pass that cost "
      + 'on: a feature pack (from $4.99, and it never expires) turns on cloud saving for your account and your family, '
      + 'and adds Advanced feature actions too.',
    'Until then, the website saves what you add here, in this browser, for free. Download a backup now and then '
      + '(Account > Saved in this browser), because clearing site data or switching computers leaves it behind.',
    'The Coquina phone app has a much better free experience: everything stays on your phone with no pack needed, '
      + 'plus the pantry, barcode scanning and a herb and spice starter, and it works offline. If you have a phone handy, '
      + 'we recommend starting there.',
  ],
  moveNote: 'Once a pack is on your account, everything saved here moves up to your account by itself.',
  firstTitle: 'Before you start',
  first: 'This account has no feature pack, so the website will save your recipes, meal plan and grocery list in this '
    + "browser only, on this computer. They won't show on your phone or another browser, and clearing this site's "
    + 'data erases them. Download a backup from Account now and then.',
};

function appLinks() {
  return h('p.row.wrap',
    h('a.btn', { href: PLAY_URL, target: '_blank', rel: 'noopener' }, 'Coquina on Google Play'), ' ',
    h('a.btn.ghost', { href: IPHONE_URL, target: '_blank', rel: 'noopener' }, 'iPhone: join the beta'));
}

export function whyDialog() {
  return dialog(WORDS.whyTitle, (close) => h('div',
    WORDS.why.map((p) => h('p', p)),
    appLinks(),
    h('p.muted', WORDS.moveNote),
    h('div.row.end',
      h('button.btn.ghost', { onclick: () => { close(); downloadBackup(); } }, 'Download a backup'),
      h('button.btn', { onclick: () => close() }, 'Got it'))));
}

/** Shown once per account in this browser, the first time saving here starts. */
export function maybeFirstNotice() {
  const k = `coquina.browserNotice.${uid()}`;
  if (!uid() || localStorage.getItem(k)) return;
  localStorage.setItem(k, String(Date.now()));
  dialog(WORDS.firstTitle, (close) => h('div',
    h('p', WORDS.first),
    h('p', WORDS.why[2]),
    appLinks(),
    h('div.row.end',
      h('button.btn.ghost', { onclick: () => { close(); whyDialog(); } }, 'Why?'),
      h('button.btn', { onclick: () => close() }, 'OK, save in this browser'))));
}

/** The banner on every page while saving here. */
export function browserBanner() {
  return h('div.banner.pack.no-print', { role: 'status' },
    h('span', WORDS.banner),
    h('span.row', h('button.btn.small.ghost', { onclick: whyDialog }, 'Why?'),
      h('button.btn.small', { onclick: downloadBackup }, 'Download a backup')));
}

const plural = (n, one, many) => `${n} ${n === 1 ? one : many}`;
const summary = (n) => `${plural(n.recipes, 'recipe', 'recipes')}, ${plural(n.plan, 'planned meal', 'planned meals')}, `
  + plural(n.grocery, 'grocery item', 'grocery items');

export function downloadBackup() {
  const all = readAllLocal(uid());
  const n = countsOf(all);
  if (!n.recipes && !n.plan && !n.grocery && !n.pantry) { toast('Nothing is saved in this browser yet.'); return; }
  const blob = new Blob([JSON.stringify(backupOf(uid(), all, Date.now()), null, 1)], { type: 'application/json' });
  const a = h('a', { href: URL.createObjectURL(blob), download: `coquina-backup-${new Date().toISOString().slice(0, 10)}.json` });
  document.body.append(a);
  a.click();
  setTimeout(() => { URL.revokeObjectURL(a.href); a.remove(); }, 1000);
  toast(`Backup downloaded: ${summary(n)}.`);
}

/** Restores a backup file: each document goes through pushFields (into this browser, or the cloud with a pack). */
export function restoreBackup() {
  const input = h('input', { type: 'file', accept: '.json,application/json' });
  input.addEventListener('change', async () => {
    const file = input.files?.[0];
    if (!file) return;
    try {
      if (file.size > 20 * 1024 * 1024) throw new Error('That file is too big to be a Coquina backup.');
      const docs = readBackup(await file.text());
      let n = 0;
      for (const seg of LOCAL_SEGMENTS) {
        for (const [id, d] of Object.entries(docs[seg] || {})) {
          if (!isLive(d)) continue;
          await pushFields(uid(), seg, id, fieldsForUpload(d));
          n += 1;
        }
      }
      toast(n ? `Restored ${n} thing${n === 1 ? '' : 's'} from the backup.` : 'That backup has nothing in it to restore.');
    } catch (e) {
      toast(e?.code === 'local-full' ? e.message : (e?.message?.startsWith('That') ? e.message : "Couldn't restore that backup."), { ms: 8000 });
    }
  });
  input.click();
}

/** The Account page's section. */
export function browserSavingPanel() {
  const n = countsOf(readAllLocal(uid()));
  return h('section.panel',
    h('h2', 'Saved in this browser'),
    state.browserSaving
      ? h('p', WORDS.banner)
      : h('p', 'Your account saves to the cloud. A backup from another browser can be restored into it here.'),
    state.browserSaving ? h('p.muted', `In this browser now: ${summary(n)}.`) : null,
    h('p.row.wrap',
      state.browserSaving ? h('button.btn', { onclick: downloadBackup }, 'Download a backup') : null,
      h('button.btn.ghost', { onclick: restoreBackup }, 'Restore from a backup'),
      state.browserSaving ? h('button.btn.ghost', { onclick: whyDialog }, 'Why is it saved here?') : null),
    state.browserSaving ? h('p.muted.small', WORDS.moveNote) : null);
}
