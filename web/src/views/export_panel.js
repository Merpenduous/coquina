// Account > Back up my recipes: the app's backup zip as a download (export_zip.js), from what this page shows, so it
// works the same for a cloud account and for one saved in this browser. Photos backed up from a phone come along
// (through this site's own /api/photo, signed-in only, since the page may not read Storage directly). The date of the
// last download is kept in this browser.
import { h, toast } from '../dom.js';
import { state, recipeList, inFamilySpace } from '../store.js';
import { auth, photoUrlOf } from '../firebase.js';

const lastKey = () => `coquina.lastBackup.${auth.currentUser?.uid || 'local'}`;
const DATE = new Intl.DateTimeFormat(undefined, { month: 'short', day: 'numeric', year: 'numeric' });
const lastLine = () => {
  const at = Number(localStorage.getItem(lastKey()) || 0);
  return at ? `Last downloaded here ${DATE.format(new Date(at))}` : 'Not downloaded from this browser yet';
};
export const sizeText = (bytes) => (bytes >= 2 ** 20
  ? `${(bytes / 2 ** 20).toFixed(bytes >= 100 * 2 ** 20 ? 0 : 1)} MB` : `${Math.max(1, Math.round(bytes / 1024))} KB`);

/** A photo backed up from a phone (photoRef), as bytes, or null. */
async function photoBytes(ref) {
  const url = await photoUrlOf({ photo: null, photoRef: ref });
  if (!url) return null;
  const token = await auth.currentUser?.getIdToken();
  const res = await fetch(`/api/photo?url=${encodeURIComponent(url)}`, {
    headers: token ? { Authorization: `Bearer ${token}` } : {}, signal: AbortSignal.timeout(30000),
  });
  if (!res.ok) return null;
  return new Uint8Array(await res.arrayBuffer());
}

export function exportPanel() {
  const tick = (label, on = true) => {
    const cb = h('input', { type: 'checkbox', checked: on });
    return { cb, el: h('label.check', cb, label) };
  };
  const plan = tick(inFamilySpace() ? 'Meal plan (your family\'s)' : 'Meal plan');
  const pantry = tick('Pantry');
  const grocery = tick(inFamilySpace() ? 'Grocery list (your family\'s)' : 'Grocery list');
  const last = h('p.muted.small', lastLine());
  const go = h('button.btn', { type: 'button' }, 'Back up now');
  go.onclick = async () => {
    go.disabled = true;
    const was = go.textContent;
    go.textContent = 'Getting ready…';
    try {
      const { buildExport } = await import('../export_zip.js');
      const { blob, name, result, skipped } = await buildExport({
        recipes: recipeList(),
        plan: plan.cb.checked ? [...state.plan.values()] : null,
        pantry: pantry.cb.checked ? [...state.pantry.values()] : null,
        grocery: grocery.cb.checked ? [...state.grocery.values()] : null,
      }, {
        photoBytes: auth.currentUser ? photoBytes : undefined,
        progress: (done, total, bytes) => {
          go.textContent = `Backing up ${done} of ${total}${bytes > 0 ? ` (${sizeText(bytes)})` : ''}…`;
        },
      });
      const a = h('a', { href: URL.createObjectURL(blob), download: name });
      document.body.append(a);
      a.click();
      setTimeout(() => { URL.revokeObjectURL(a.href); a.remove(); }, 1000);
      localStorage.setItem(lastKey(), String(Date.now()));
      last.textContent = lastLine();
      const n = (k, one) => `${k} ${one}${k === 1 ? '' : 's'}`;
      toast(`Downloaded ${name} (${sizeText(result.bytes)}): ${n(result.recipes, 'recipe')}, ${n(result.photos, 'photo')}`
        + (result.photosMissing ? `. ${n(result.photosMissing, 'photo')} couldn't be fetched and ${result.photosMissing === 1 ? 'was' : 'were'} left out` : '')
        + (skipped ? `. ${n(skipped, 'item')} couldn't be read and ${skipped === 1 ? 'was' : 'were'} left out` : '') + '.', { ms: 10000 });
    } catch {
      toast("Couldn't build the backup. Reload the page and try again.");
    } finally {
      go.disabled = false;
      go.textContent = was;
    }
  };
  return h('section.panel',
    h('h2', 'Back up my recipes'),
    h('p', 'Downloads everything in your recipe box as one .zip, with the photos backed up from your phone, in the same '
      + 'format as the app\'s backup. Keep it in Google Drive, iCloud Drive, Dropbox or OneDrive. Import a file (on the Add '
      + 'page here, or in the app) brings it back.'),
    h('div.row.wrap', h('span.muted', 'Also include:'), plan.el, pantry.el, grocery.el),
    h('p.muted.small', 'Photos saved as web links stay links. A photo that is only on your phone (not backed up yet) '
      + 'isn\'t in the website\'s copy: use Back up my recipes in the app for those.'),
    last,
    h('div.row', go));
}
