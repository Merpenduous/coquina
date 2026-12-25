// Add a recipe on the web: from a recipe website's link (its schema.org data, read by the Worker; no AI), pasted whole
// (the app's own splitter), typed in, or from another app's file. Todd (2026-12-02): it goes to the box the Recipes
// screen shows ("Adding to: Family", changeable here): My box with every field the app expects; the family or a
// Friend Group's box through addToFamilyBox (the same call as Add to family: duplicates are checked; a member's waits
// for the owner in My box, as in the app); a Cooking Class group as a copy shared by you (as Copy to does).
import { h, add, toast } from '../dom.js';
import { state, uid } from '../store.js';
import { auth, pushFields, uploadRecipePhoto } from '../firebase.js';
import { newId, newRecipeFields, ingredientsFromText, stepsFromText, ingredientsToText, stepsToText, webLink } from '../model.js';
import { filePanel } from './add_file.js';
import { splitLines, withOptional } from '../optional_ingredients.js';
import { importToBox } from './family_box.js';
import { copyToGroup } from './copy_to.js';
import { boxesNow, boxHref, resolveBox, startBox, targetsOf } from '../box_choice.js';
import { handedLink } from '../share_in.js';
import { searchOrLink } from '../recipe_search.js';
import { photoRow } from './add_photo.js';
import { snapPanel, setSnapMode } from './add_snap.js';

const ui = { draft: null, busy: false, url: '', dest: 'me', destLabel: null, to: null, paste: '', handed: null };
let destHolder = null;
/** How long a save made right after the page opened waits for the box it goes to to be listed (the app's BOX_WAIT_MS). */
const BOX_WAIT_MS = 10000;

/** Where a recipe saved now goes: {target, fallback}. While the family and groups are still loading, the box last used
 *  is kept as remembered (waiting, named as it was last shown) rather than My box (Todd 2026-12-02). */
export function destination() {
  const b = boxesNow();
  const r = resolveBox(ui.dest, b, ui.destLabel);
  return { ...r, loading: !b.loaded };
}

/** The destination once the box it goes to is known (a save right after a share waits up to BOX_WAIT_MS for the family
 *  and groups); still not there: My box, and why. */
export async function settledDestination() {
  for (let w = 0; destination().waiting && w < BOX_WAIT_MS; w += 250) await new Promise((r) => setTimeout(r, 250));
  const d = destination();
  if (!d.waiting) return d;
  return { target: targetsOf(boxesNow())[0], fallback: `${d.target.label} isn't available right now. It goes in My recipes instead.` };
}

/** "Adding to: <box>" with a picker; redrawn when the family and groups arrive (app.js refreshAdd). */
function destRow() {
  const { target, fallback, loading, waiting } = destination();
  const listed = targetsOf(boxesNow());
  // The remembered box, until the family and groups arrive, is a choice too (it is the one chosen).
  const opts = listed.some((t) => t.key === target.key) ? listed : [...listed, target];
  const sel = h('select.dest-pick', { 'aria-label': 'Add recipes to', onchange: (e) => { ui.dest = e.target.value; refreshAdd(); } },
    opts.map((t) => h('option', { value: t.key, selected: t.key === target.key ? true : null }, t.label)));
  const note = target.kind === 'family' ? "It goes into the family box, not into My box. A member's waits in My box until the family's owner approves it."
    : target.kind === 'friends' ? `It goes straight into ${target.label}'s box, not into My box.`
      : target.kind === 'class' ? `It's shared with ${target.label} as your recipe.` : null;
  return h('div.dest-row',
    h('label.dest', h('strong', 'Adding to: '), opts.length > 1 ? sel : h('span', target.label)),
    waiting ? h('p.muted.small', 'The box you last used. Loading your family and groups…')
      : loading ? h('p.muted.small', 'Loading your family and groups…') : null,
    fallback ? h('p.note.warn', fallback) : null,
    note ? h('p.muted.small', note) : null);
}

/** Redraws the destination line (the family and groups arrive after the page). */
export function refreshAdd() {
  if (destHolder?.isConnected) destHolder.replaceChildren(destRow());
  for (const b of document.querySelectorAll('button[data-save-label]')) b.textContent = saveLabel();
  for (const b of document.querySelectorAll('button[data-file-go]')) b.relabel?.();
  // The photo and the duplicate check are My box's (a shared box keeps its own photos and checks its own copies).
  const mine = photoHere();
  for (const el of document.querySelectorAll('[data-photo-row]')) el.hidden = !mine;
  for (const el of document.querySelectorAll('[data-dup-note]')) el.hidden = destination().target.kind !== 'me' || !el.textContent;
}

/** A photo can be added here: saving to My box, with cloud saving (a browser-only save has no Storage). */
const photoHere = () => destination().target.kind === 'me' && !state.browserSaving;

/** The app's duplicate check (add_core.js, core DuplicateChecker) of [fields] against My box: {id, title, reason} | null. */
async function duplicateIn(fields) {
  const { duplicateOf, duplicateLine } = await import('../add_core.js');
  const dup = duplicateOf(fields, state.recipes.values());
  return dup && { ...dup, line: duplicateLine(dup) };
}

function saveLabel() {
  const { target } = destination();
  return target.kind === 'me' ? 'Save to my recipe box' : `Save to ${target.label}`;
}

/** Saves [fields] (one recipe) where the person is adding to, with [photo] (JPEG bytes) in My box; returns the page to
 *  open after. */
async function saveTo(fields, photo = null) {
  const { target, fallback } = await settledDestination();
  if (target.kind === 'family' || target.kind === 'friends') {
    const said = await importToBox([fields], null, target.kind === 'friends' ? target.id : null);
    toast(said, { ms: 8000 });
    return boxHref(target);
  }
  if (target.kind === 'class') {
    toast(await copyToGroup(target.id, fields), { ms: 8000 });
    return boxHref(target);
  }
  const id = newId();
  if (photo) {
    // The app's photo backup path (users/{uid}/recipes/{id}/{hash}.jpg) and photoRef, as the recipe page's Edit does.
    try {
      fields = { ...fields, photoRef: await uploadRecipePhoto(uid(), id, photo), photo: null };
    } catch {
      toast("Couldn't upload the photo. The recipe is saved; add the photo again with Edit.", { ms: 8000 });
    }
  }
  await pushFields(uid(), 'recipes', id, fields);
  toast(fallback ? `Saved "${fields.title}" to your recipe box. ${fallback}` : `Saved "${fields.title}" to your recipe box`, { ms: fallback ? 8000 : 4000 });
  return `#/recipe/${encodeURIComponent(id)}`;
}

async function fetchRecipe(link) {
  // The app's own importer (link_import.js, a chunk): JSON-LD, then microdata, then the page reader, in the app's words.
  const token = await auth.currentUser?.getIdToken();
  const { importLink } = await import('../link_import.js');
  const r = await importLink(link, { token });
  if (r.recipe) return r.recipe;
  throw new Error(r.message);
}

/** The editable draft form; [src] is an imported recipe or empty. */
function draftForm(main, src) {
  const d = {
    title: src.title || '', description: src.description || '', servings: src.servings ?? '',
    prep: src.prepMinutes ?? '', cook: src.cookMinutes ?? '', courses: src.courses || [],
    // Todd (2026-12-07): lines that say they are optional start in the Optional box (the app's Check screen).
    ...(() => {
      const split = splitLines(Array.isArray(src.ingredients) ? src.ingredients : []);
      return { ingredients: split.main.join('\n'), optional: split.optional.join('\n') };
    })(),
    steps: Array.isArray(src.steps) ? stepsToText(src.steps.map((s) => (typeof s === 'string' ? { text: s } : s))) : '',
    notes: src.notes || '', tags: (src.tags || []).join(', '),
  };
  const field = (label, el) => h('label', label, el);
  const title = h('input', { value: d.title, maxlength: 200, required: true, 'data-keep': 'add-title' });
  const desc = h('textarea', { rows: 2, value: d.description, 'data-keep': 'add-desc' });
  const servings = h('input', { type: 'number', min: 1, max: 1000, value: d.servings, 'data-keep': 'add-serv' });
  const prep = h('input', { type: 'number', min: 0, max: 10000, value: d.prep, placeholder: 'min', 'data-keep': 'add-prep' });
  const cook = h('input', { type: 'number', min: 0, max: 10000, value: d.cook, placeholder: 'min', 'data-keep': 'add-cook' });
  const ings = h('textarea', { rows: 10, value: d.ingredients, placeholder: '2 cups flour\n1 tsp salt\n\nFor the glaze:\n1 cup powdered sugar', 'data-keep': 'add-ings' });
  const opts = h('textarea', { rows: 3, value: d.optional, placeholder: 'Fresh cilantro, for garnish', 'data-keep': 'add-opts' });
  const steps = h('textarea', { rows: 10, value: d.steps, placeholder: 'One step per line', 'data-keep': 'add-steps' });
  const notes = h('textarea', { rows: d.notes ? 4 : 2, value: d.notes, 'data-keep': 'add-notes' });
  const tags = h('input', { value: d.tags, placeholder: 'comma, separated', 'data-keep': 'add-tags' });
  const courses = ['BREAKFAST', 'LUNCH', 'DINNER', 'SNACKS'].map((c) =>
    h('label.check', h('input', { type: 'checkbox', value: c, checked: d.courses.includes(c) }), c[0] + c.slice(1).toLowerCase()));
  const save = h('button.btn', { type: 'submit', 'data-save-label': '' }, saveLabel());
  const n = (el) => { const v = parseInt(el.value, 10); return Number.isInteger(v) && v > 0 ? v : null; };
  // The app's Check screen: "You already saved this page as …" / "This looks like …. Save it anyway?" (My box only).
  // Shown as soon as an imported, pasted or snapped recipe opens; a typed one is checked on Save, which then waits for
  // a second press ("Save anyway").
  const dupNote = h('p.note.warn', { role: 'status', hidden: true, 'data-dup-note': '' });
  let warned = null;
  const warn = (dup) => {
    dupNote.textContent = dup ? dup.line : '';
    dupNote.hidden = !dup || destination().target.kind !== 'me';
  };
  const fieldsNow = () => newRecipeFields({
    title: title.value, description: desc.value.trim(), servings: n(servings), prepMinutes: n(prep), cookMinutes: n(cook),
    yieldText: src.yieldText || null, photo: src._photo === 'remove' ? null : src.photo || null, sourceUrl: src.sourceUrl || null,
    sourceName: src.sourceName || null, ingredients: [...ingredientsFromText(ings.value), ...ingredientsFromText(opts.value).map((i) => withOptional(i, true))], steps: stepsFromText(steps.value),
    notes: notes.value.trim(), tags: tags.value.split(',').map((t) => t.trim()).filter(Boolean),
    courses: courses.map((l) => l.querySelector('input')).filter((i) => i.checked).map((i) => i.value),
    totalMinutes: src.totalMinutes || null,
  }, Date.now());
  if (d.title) {
    duplicateIn(fieldsNow()).then((dup) => { if (dup) { warned = dup.id; warn(dup); } }).catch(() => {});
  }

  return h('form.form.add-form', {
    onsubmit: async (e) => {
      e.preventDefault();
      if (!title.value.trim()) { title.focus(); return; }
      save.disabled = true;
      try {
        const mine = destination().target.kind === 'me';
        if (mine) {
          const dup = await duplicateIn(fieldsNow()).catch(() => null);
          if (dup && dup.id !== warned) {
            warned = dup.id;
            warn(dup);
            save.textContent = 'Save anyway';
            save.disabled = false;
            dupNote.scrollIntoView({ behavior: 'smooth', block: 'center' });
            return;
          }
        }
        const fields = fieldsNow();
        const next = await saveTo(fields, photoHere() && src._photo instanceof Uint8Array ? src._photo : null);
        ui.draft = null; ui.url = ''; ui.paste = '';
        location.hash = next;
      } catch (err) {
        save.disabled = false;
        const m = String(err?.message || '').replace(/^.*?:\s*/, '');
        toast(m && m.length < 140 ? m : "Couldn't save it. Check your connection and try again.");
      }
    },
  },
  src.note ? h('p.note', src.note) : null,
  dupNote,
  photoHere() ? photoRow(src, () => title.value)
    : src.photo && src._photo !== 'remove' ? h('img.add-photo', { src: src.photo, alt: '', referrerpolicy: 'no-referrer' }) : null,
  field('Title', title), field('Short description', desc),
  h('div.row.wrap', field('Servings', servings), field('Prep minutes', prep), field('Cook minutes', cook)),
  h('fieldset', h('legend', 'Meals'), h('div.row.wrap', courses)),
  h('div.two-col', h('div.col', field('Ingredients, one per line', ings), field('Optional ingredients', opts)), field('Steps, one per line', steps)),
  h('p.muted.small', 'A line ending in ":" starts a section, like "For the sauce:".'),
  field('Your notes', notes), field('Tags', tags),
  // Only a web address becomes a link (2026-12-07 audit): the address can come from an imported file.
  webLink(src.sourceUrl) ? h('p.muted.small', 'From ', h('a', { href: webLink(src.sourceUrl).href, target: '_blank', rel: 'noopener noreferrer' }, src.sourceName || src.sourceUrl))
    : src.sourceUrl ? h('p.muted.small', `From ${src.sourceName || src.sourceUrl}`) : null,
  h('div.row.end', h('a.btn.ghost', { href: '#/box' }, 'Cancel'), save));
}

/** [params]: to = the box to add to (else the box the Recipes screen showed last), from = link | paste | memory | type | file
 *  (the + menu's choice: that part of the page comes first into view). */
export function renderAdd(main, params = null) {
  const to = params?.get('to') || null;
  // The + on a box names it; anything else (a link shared in, a new tab) starts on the box last used.
  const start = to ? { key: to, label: null } : startBox();
  if (ui.to !== start.key) { ui.to = start.key; ui.dest = start.key; ui.destLabel = start.label; }
  const from = params?.get('from') || null;
  if (from === 'snap-cookbook' || from === 'snap-handwritten') setSnapMode(from.slice(5));
  // Search for recipes (Todd, 2026-12-05): words search Google in a new tab, a link is read (recipe_search.js).
  const link = h('input', { type: 'text', placeholder: 'Waffles, or paste a recipe link', value: ui.url, 'aria-label': 'What do you want to make, or a recipe link', 'data-keep': 'add-url',
    autocomplete: 'off', spellcheck: 'false', oninput: () => { go.textContent = goLabel(); } });
  const status = h('p.muted', { role: 'status' });
  const goLabel = () => (searchOrLink(link.value)?.kind === 'link' ? 'Get recipe' : 'Search');
  const go = h('button.btn', { type: 'submit' }, goLabel());
  const holder = h('div', { id: 'add-type' });
  destHolder = h('div', destRow());

  const showDraft = (src) => { holder.replaceChildren(draftForm(main, src)); };

  const pasteBox = h('textarea', { rows: 8, value: ui.paste, 'aria-label': 'The recipe: title on the first line, then ingredients and steps', 'data-keep': 'add-paste',
    placeholder: 'Title on the first line, then the ingredients and steps. Type it, or paste a whole recipe and we split it up.', oninput: (e) => { ui.paste = e.target.value; } });
  const pasteStatus = h('p.muted', { role: 'status' });
  const pastePanel = h('section.panel.wide', { id: 'add-paste' },
    h('h2', 'Write my own'),
    pasteBox, pasteStatus,
    h('div.row.end', h('button.btn', { type: 'button', onclick: async () => {
      if (!pasteBox.value.trim()) { pasteBox.focus(); return; }
      try {
        const { splitPasted } = await import('../paste_split.js');
        const r = splitPasted(pasteBox.value);
        if (r.error) { pasteStatus.textContent = r.error; return; }
        ui.draft = r;
        pasteStatus.textContent = `Split into "${r.title || 'Untitled'}". Check it below, then save.`;
        showDraft(r);
        holder.scrollIntoView({ behavior: 'smooth', block: 'start' });
      } catch {
        pasteStatus.textContent = "We couldn't split that up. Fill in the form below instead.";
      }
    } }, 'Next: check it')));

  // Meals from memory (Todd, 2026-12-24): the name alone, saved at once, as the app's. A name already in My box asks once.
  const memoryName = h('input', { type: 'text', maxlength: 200, placeholder: "Grandma's meatloaf", 'aria-label': 'Name of the meal', 'data-keep': 'add-memory',
    oninput: () => { memoryLike = null; memoryStatus.textContent = ''; memorySave.textContent = 'Save'; } });
  const memorySave = h('button.btn', { type: 'submit' }, 'Save');
  const memoryStatus = h('p.muted', { role: 'status' });
  let memoryLike = null;
  const memoryPanel = h('section.panel.wide', { id: 'add-memory' },
    h('h2', 'Meals from memory'),
    h('p.muted', 'Just the name, for a meal you know by heart. You can add ingredients and steps later with Edit.'),
    h('form.addbar', {
      onsubmit: async (e) => {
        e.preventDefault();
        const title = memoryName.value.trim().replace(/\s+/g, ' ');
        if (!title) { memoryName.focus(); return; }
        memorySave.disabled = true;
        try {
          const fields = newRecipeFields({ title }, Date.now());
          if (memoryLike === null && destination().target.kind === 'me') {
            const dup = await duplicateIn(fields).catch(() => null);
            if (dup) {
              memoryLike = dup.id;
              memoryStatus.textContent = dup.line;
              memorySave.textContent = 'Save anyway';
              memorySave.disabled = false;
              return;
            }
          }
          const next = await saveTo(fields);
          memoryName.value = '';
          location.hash = next;
        } catch (err) {
          memorySave.disabled = false;
          const m = String(err?.message || '').replace(/^.*?:\s*/, '');
          toast(m && m.length < 140 ? m : "Couldn't save it. Check your connection and try again.");
        }
      },
    }, memoryName, memorySave),
    memoryStatus);

  const linkForm = h('form.addbar', {
        onsubmit: async (e) => {
          e.preventDefault();
          const what = searchOrLink(link.value);
          if (!what) { link.focus(); return; }
          if (what.kind === 'search') {
            window.open(what.url, '_blank', 'noopener');
            status.textContent = `Google is open in a new tab. Found a recipe? Copy its address, come back to this tab and paste it above.`;
            // Back on this tab: the box is ready for the pasted address.
            window.addEventListener('focus', () => { if (link.isConnected) { link.focus(); link.select(); } }, { once: true });
            return;
          }
          const v = what.url;
          link.value = v;
          go.textContent = goLabel();
          ui.url = v;
          go.disabled = true;
          status.textContent = 'Reading the page…';
          try {
            const r = await fetchRecipe(v);
            ui.draft = r;
            status.textContent = `Found "${r.title}". Check it below, then save.`;
            showDraft(r);
          } catch (err) {
            status.textContent = err.message;
          } finally {
            go.disabled = false;
          }
        },
      }, link, go);
  const linkPanel = h('section.panel.wide', { id: 'add-link' },
      h('h2', 'From the web'),
      h('p.muted', 'Type what you want to make to search Google, or paste the link to a recipe page. Coquina reads the recipe and lets you check it before saving.'),
      linkForm,
      status);
  const typePanel = h('section.panel.wide',
    h('h2', ui.draft ? 'Check and save' : 'Or fill in the form'),
    holder);
  const filePart = filePanel(() => destination(), settledDestination);
  // Snap a cookbook page / Scan a handwritten card (add_snap.js): the answer opens in the form below to check.
  const snapPart = snapPanel((src) => {
    ui.draft = src;
    showDraft(src);
    holder.scrollIntoView({ behavior: 'smooth', block: 'start' });
  });
  // The + menu's choice comes first, right under "Adding to" (the rest stay below, in the app's order).
  const parts = { link: linkPanel, snap: snapPart, paste: pastePanel, memory: memoryPanel, file: filePart, type: typePanel };
  const order = ['link', 'snap', 'paste', 'memory', 'file', 'type'];
  const want = from?.startsWith('snap-') ? 'snap' : from === 'type' ? 'paste' : from;
  const first = parts[want] ? want : 'link';
  add(main,
    h('p.crumb', h('a', { href: boxHref(destination().target) }, '← Recipes')),
    h('div.page-head', h('h1', 'Add a recipe')),
    destHolder,
    parts[first], ...order.filter((k) => k !== first).map((k) => parts[k]));
  showDraft(ui.draft || {});
  if (!state.loaded.recipes) status.textContent = '';
  // A recipe shared in (/share, manifest share_target) or an import link (#/add?url=...): its link, read at once, once.
  const handed = handedLink(params);
  if (handed && ui.handed !== handed) {
    ui.handed = handed;
    history.replaceState(null, '', `#/add?from=link${to ? `&to=${encodeURIComponent(to)}` : ''}`);
    import('../link_import.js').then(({ firstSharedUrl }) => {
      const url = firstSharedUrl(handed);
      if (!url) { status.textContent = "There's no recipe link in what was shared. Paste the recipe below instead."; return; }
      link.value = url;
      ui.url = url;
      ui.draft = null;
      linkForm.requestSubmit();
    }).catch(() => { status.textContent = "Couldn't read that link here. Paste it above and press Get recipe."; });
  }
  if (from) {
    queueMicrotask(() => {
      const el = from === 'link' ? link : from === 'paste' ? pasteBox : from === 'memory' ? memoryName : from === 'type' ? main.querySelector('#add-type input') : null;
      el?.focus({ preventScroll: true });
    });
  }
}

/** "Edit ingredients and steps" text for the recipe page's editor. */
export { ingredientsToText, stepsToText };
