// Account > Export my recipes: the app's export as a .zip download (export_zip.js), from what this page shows, so it
// works the same for a cloud account and for one saved in this browser.
import { h, toast } from '../dom.js';
import { state, recipeList, inFamilySpace } from '../store.js';

export function exportPanel() {
  const tick = (label, on = true) => {
    const cb = h('input', { type: 'checkbox', checked: on });
    return { cb, el: h('label.check', cb, label) };
  };
  const plan = tick(inFamilySpace() ? 'Meal plan (your family\'s)' : 'Meal plan');
  const pantry = tick('Pantry');
  const grocery = tick(inFamilySpace() ? 'Grocery list (your family\'s)' : 'Grocery list');
  const go = h('button.btn', { type: 'button' }, 'Download the .zip');
  go.onclick = async () => {
    go.disabled = true;
    const was = go.textContent;
    go.textContent = 'Building…';
    try {
      const { buildExport } = await import('../export_zip.js');
      const { bytes, name, result, skipped } = await buildExport({
        recipes: recipeList(),
        plan: plan.cb.checked ? [...state.plan.values()] : null,
        pantry: pantry.cb.checked ? [...state.pantry.values()] : null,
        grocery: grocery.cb.checked ? [...state.grocery.values()] : null,
      });
      const a = h('a', { href: URL.createObjectURL(new Blob([bytes], { type: 'application/zip' })), download: name });
      document.body.append(a);
      a.click();
      setTimeout(() => { URL.revokeObjectURL(a.href); a.remove(); }, 1000);
      toast(`Downloaded ${name}: ${result.recipes} recipe${result.recipes === 1 ? '' : 's'}`
        + (skipped ? ` (${skipped} item${skipped === 1 ? '' : 's'} couldn't be read and were left out)` : '') + '.', { ms: 8000 });
    } catch {
      toast("Couldn't build the export. Reload the page and try again.");
    } finally {
      go.disabled = false;
      go.textContent = was;
    }
  };
  return h('section.panel',
    h('h2', 'Export my recipes'),
    h('p', 'Downloads everything in your recipe box as a .zip, in the same format as the app\'s Export my recipes. '
      + 'Import a file (on the Add page here, or in the app) reads it back, so it works as a backup too.'),
    h('div.row.wrap', h('span.muted', 'Also include:'), plan.el, pantry.el, grocery.el),
    h('p.muted.small', 'Photos saved as web links come along. Photos backed up from your phone stay in your account; '
      + "they aren't inside the file."),
    h('div.row', go));
}
