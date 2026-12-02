// Add page, "From a file": another recipe app's export (or a Coquina export, or plain text), read in this browser by the
// phone app's own importer (file_import.js, loaded only when a file is picked). The person ticks what to add.
import { h, toast } from '../dom.js';
import { uid, recipeList } from '../store.js';
import { createDoc } from '../firebase.js';
import { fieldsFromImported, alreadyInBox } from '../fileimport_map.js';
import { importToBox } from './family_box.js';
import { copyToGroup } from './copy_to.js';
import { boxHref } from '../box_choice.js';

/** [where]: () => {target} (the Add page's "Adding to", add.js destination()): Todd (2026-12-01) "pick the recipe box
 *  first, at the top"; 2026-12-02 any box. The family or a Friend Group's box takes them with no copy left in your own box
 *  (a family member's wait there for the owner's approval, as in the app); a Cooking Class group gets each one shared by you. */
export function filePanel(where = () => ({ target: { kind: 'me', key: 'me', label: 'My recipes' } }), settled = async () => where()) {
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
    const label = () => {
      const n = count(); const t = where().target;
      go.textContent = `${t.kind === 'me' ? 'Add ' : `Add to ${t.label}: `}${n} recipe${n === 1 ? '' : 's'}`; go.disabled = !n;
    };
    go.dataset.fileGo = '';
    go.relabel = label;
    for (const b of boxes) b.cb.addEventListener('change', label);
    label();
    const all = (on) => () => { for (const b of boxes) b.cb.checked = on; label(); };
    go.onclick = async () => {
      const picked = boxes.filter((b) => b.cb.checked).map((b) => b.r);
      go.disabled = true;
      let done = 0;
      const now = Date.now();
      // Right after a share or a new tab, the box last used may still be loading: wait for it (add.js settledDestination).
      const t = (await settled()).target;
      if (t.kind === 'family' || t.kind === 'friends') {
        try {
          const said = await importToBox(picked.map((r, k) => fieldsFromImported(r, now + k)),
            (d, n) => { status.textContent = `Sending to ${t.label}… ${d} of ${n}`; }, t.kind === 'friends' ? t.id : null);
          toast(said, { ms: 10000 });
          location.hash = boxHref(t);
        } catch (e) {
          status.textContent = String(e?.message || '').replace(/^.*?:\s*/, '') || "Couldn't reach Coquina right now. Try again.";
          label();
        }
        return;
      }
      if (t.kind === 'class') {
        let said = '';
        for (const r of picked) {
          try {
            said = await copyToGroup(t.id, fieldsFromImported(r, now + done));
            done += 1;
            status.textContent = `Sharing with ${t.label}… ${done} of ${picked.length}`;
          } catch {
            status.textContent = `Shared ${done} of ${picked.length} with ${t.label}, then stopped: check your connection and try again.`;
            label();
            return;
          }
        }
        toast(picked.length === 1 ? said : `Shared ${done} recipes with ${t.label}.`);
        location.hash = boxHref(t);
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
      h('div.row.wrap', h('button.btn.small.ghost', { type: 'button', onclick: all(true) }, 'Tick all'),
        h('button.btn.small.ghost', { type: 'button', onclick: all(false) }, 'Untick all')),
      h('div.import-list', boxes.map((b) => b.row)),
      h('p.muted.small', 'Pictures inside the file stay behind on the website; links, notes, ratings and tags come along.'),
      h('div.row.end', go));
  };

  input.addEventListener('change', () => { if (input.files?.[0]) read(input.files[0]); input.value = ''; });
  return h('section.panel.wide', { id: 'add-file' },
    h('h2', 'From a file'),
    // Todd (2026-12-01): no list of apps or formats; people should try any file they have.
    h('p.muted', "Pick any file with recipes in it. It's read here in your browser; nothing is uploaded."),
    input, status, results);
}
