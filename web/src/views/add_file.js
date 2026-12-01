// Add page, "From a file": another recipe app's export (or a Coquina export, or plain text), read in this browser by the
// phone app's own importer (file_import.js, loaded only when a file is picked). The person ticks what to add.
import { h, toast } from '../dom.js';
import { uid, recipeList, state } from '../store.js';
import { createDoc } from '../firebase.js';
import { fieldsFromImported, alreadyInBox } from '../fileimport_map.js';
import { addFieldsToFamily } from './family_box.js';

const APPS = 'Paprika, Recipe Keeper, RecipeSage, Plan to Eat, Mealie, Tandoor, MasterCook, Meal-Master, Copy Me That, '
  + 'Living Cookbook, a Coquina export, recipe data files, or plain text';

export function filePanel() {
  const status = h('p.muted', { role: 'status' });
  const results = h('div');
  const input = h('input', { type: 'file', 'aria-label': 'Recipe file' });

  const read = async (file, treatAsText = false) => {
    results.replaceChildren();
    status.textContent = `Reading ${file.name}…`;
    try {
      const { readRecipeFile } = await import('../file_import.js');
      const bytes = new Uint8Array(await file.arrayBuffer());
      const found = readRecipeFile(file.name, bytes, { treatAsText });
      showFound(found);
    } catch (e) {
      status.textContent = e?.message || "We couldn't read that file.";
      if (e?.canTreatAsText) {
        results.replaceChildren(h('button.btn.ghost', { onclick: () => read(file, true) }, 'Read it as plain text instead'));
      }
    }
  };

  const showFound = ({ formatLabel, untested, recipes }) => {
    const dupes = alreadyInBox(recipes, recipeList());
    status.textContent = `Found ${recipes.length} recipe${recipes.length === 1 ? '' : 's'} in ${formatLabel}.`
      + (untested ? ' (Not tested with a real export yet: check them after adding.)' : '')
      + (dupes.size ? ` ${dupes.size} already in your box ${dupes.size === 1 ? 'is' : 'are'} left unticked.` : '');
    const boxes = recipes.map((r) => {
      const cb = h('input', { type: 'checkbox', checked: !dupes.has(r.key) });
      return { r, cb, row: h('label.check.import-row', cb, h('span', r.title || 'Untitled recipe'),
        dupes.has(r.key) ? h('span.muted.small', ' · already in your box') : null,
        r.needsReview ? h('span.muted.small', ' · check this one') : null) };
    });
    const count = () => boxes.filter((b) => b.cb.checked).length;
    const go = h('button.btn', { type: 'button' });
    // Todd (2026-12-01): ask where they go. Into the family box, they go there straight (the owner approves a
    // member's), with no copy left in your own box.
    let dest = 'me';
    const destPick = state.familyId ? h('div.row.wrap', h('strong', 'Import into: '),
      ...[['me', 'My box'], ['family', 'Family box']].map(([v, l]) => h('label.check',
        h('input', { type: 'radio', name: 'import-dest', value: v, checked: v === dest ? true : null, onchange: () => { dest = v; label(); } }), ` ${l}`))) : null;
    const label = () => { const n = count(); go.textContent = `${dest === 'family' ? 'Add to the family box: ' : 'Add '}${n} recipe${n === 1 ? '' : 's'}`; go.disabled = !n; };
    for (const b of boxes) b.cb.addEventListener('change', label);
    label();
    const all = (on) => () => { for (const b of boxes) b.cb.checked = on; label(); };
    go.onclick = async () => {
      const picked = boxes.filter((b) => b.cb.checked).map((b) => b.r);
      go.disabled = true;
      let done = 0;
      const now = Date.now();
      if (dest === 'family') {
        try {
          const said = await addFieldsToFamily(picked.map((r, k) => fieldsFromImported(r, now + k)),
            (d, n) => { status.textContent = `Sending to the family box… ${d} of ${n}`; });
          toast(said, { ms: 10000 });
          location.hash = '#/familybox';
        } catch (e) {
          status.textContent = String(e?.message || '').replace(/^.*?:\s*/, '') || "Couldn't reach Coquina right now. Try again.";
          label();
        }
        return;
      }
      try {
        for (const r of picked) {
          // A millisecond apart, so "Recently added" keeps the file's order.
          await createDoc(uid(), 'recipes', fieldsFromImported(r, now + done));
          done += 1;
          if (done % 10 === 0) status.textContent = `Adding… ${done} of ${picked.length}`;
        }
        toast(`Added ${done} recipe${done === 1 ? '' : 's'} to your recipe box`);
        location.hash = '#/box';
      } catch (e) {
        status.textContent = `Added ${done} of ${picked.length}, then stopped: ${e?.code === 'local-full' ? e.message : 'check your connection and try again.'}`;
        label();
      }
    };
    results.replaceChildren(
      destPick,
      h('div.row.wrap', h('button.btn.small.ghost', { type: 'button', onclick: all(true) }, 'Tick all'),
        h('button.btn.small.ghost', { type: 'button', onclick: all(false) }, 'Untick all')),
      h('div.import-list', boxes.map((b) => b.row)),
      h('p.muted.small', 'Pictures inside the file stay behind on the website; links, notes, ratings and tags come along.'),
      h('div.row.end', go));
  };

  input.addEventListener('change', () => { if (input.files?.[0]) read(input.files[0]); input.value = ''; });
  return h('section.panel.wide',
    h('h2', 'From a file'),
    h('p.muted', `An export from another recipe app: ${APPS}. It's read here in your browser; nothing is uploaded.`),
    input, status, results);
}
