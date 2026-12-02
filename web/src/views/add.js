// Add a recipe on the web: from a recipe website's link (its schema.org data, read by the Worker; no AI), pasted whole
// (the app's own splitter), typed in, or from another app's file. Todd (2026-12-02): it goes to the box the Recipes
// screen shows ("Adding to: Family", changeable here): My box with every field the app expects; the family or a
// Friend Group's box through addToFamilyBox (the same call as Add to family: the owner approves a member's, duplicates
// are checked, nothing is left in My box); a Cooking Class group as a copy shared by you (as Copy to does).
import { h, add, toast } from '../dom.js';
import { state, uid } from '../store.js';
import { auth, createDoc } from '../firebase.js';
import { newRecipeFields, ingredientsFromText, stepsFromText, ingredientsToText, stepsToText } from '../model.js';
import { filePanel } from './add_file.js';
import { addFieldsToFamily } from './family_box.js';
import { copyToGroup } from './copy_to.js';
import { boxesNow, boxHref, resolveBox, shownBox, targetsOf } from '../box_choice.js';

const ui = { draft: null, busy: false, url: '', dest: 'me', to: null, paste: '' };
let destHolder = null;

/** Where a recipe saved now goes: {target, fallback}; a box still loading reads as My box only once it is known. */
export function destination() {
  const r = resolveBox(ui.dest, boxesNow());
  return r.target ? r : { target: targetsOf(boxesNow())[0], fallback: null, loading: true };
}

/** "Adding to: <box>" with a picker; redrawn when the family and groups arrive (app.js refreshAdd). */
function destRow() {
  const { target, fallback, loading } = destination();
  const opts = targetsOf(boxesNow());
  const sel = h('select.dest-pick', { 'aria-label': 'Add recipes to', onchange: (e) => { ui.dest = e.target.value; refreshAdd(); } },
    opts.map((t) => h('option', { value: t.key, selected: t.key === target.key ? true : null }, t.label)));
  const note = target.kind === 'family' ? "It goes straight into the family box, not into My box. A member's waits for the owner's approval."
    : target.kind === 'friends' ? `It goes straight into ${target.label}'s box, not into My box.`
      : target.kind === 'class' ? `It's shared with ${target.label} as your recipe.` : null;
  return h('div.dest-row',
    h('label.dest', h('strong', 'Adding to: '), opts.length > 1 ? sel : h('span', target.label)),
    loading ? h('p.muted.small', 'Loading your family and groups…') : null,
    fallback ? h('p.note.warn', fallback) : null,
    note ? h('p.muted.small', note) : null);
}

/** Redraws the destination line (the family and groups arrive after the page). */
export function refreshAdd() {
  if (destHolder?.isConnected) destHolder.replaceChildren(destRow());
  for (const b of document.querySelectorAll('button[data-save-label]')) b.textContent = saveLabel();
  for (const b of document.querySelectorAll('button[data-file-go]')) b.relabel?.();
}

function saveLabel() {
  const { target } = destination();
  return target.kind === 'me' ? 'Save to my recipe box' : `Save to ${target.label}`;
}

/** Saves [fields] (one recipe) where the person is adding to; returns the page to open after. */
async function saveTo(fields) {
  const { target, fallback } = destination();
  if (target.kind === 'family' || target.kind === 'friends') {
    const said = await addFieldsToFamily([fields], null, target.kind === 'friends' ? target.id : null);
    toast(said, { ms: 8000 });
    return boxHref(target);
  }
  if (target.kind === 'class') {
    toast(await copyToGroup(target.id, fields), { ms: 8000 });
    return boxHref(target);
  }
  const id = await createDoc(uid(), 'recipes', fields);
  toast(fallback ? `Saved "${fields.title}" to your recipe box. ${fallback}` : `Saved "${fields.title}" to your recipe box`, { ms: fallback ? 8000 : 4000 });
  return `#/recipe/${encodeURIComponent(id)}`;
}

async function fetchRecipe(link) {
  const token = await auth.currentUser?.getIdToken();
  const res = await fetch(`/api/import?url=${encodeURIComponent(link)}`, { headers: token ? { Authorization: `Bearer ${token}` } : {} });
  const body = await res.json().catch(() => ({}));
  if (res.ok && body.recipe) return body.recipe;
  const why = {
    signin: 'Please sign in again, then try once more.',
    url: "That doesn't look like a web address. Paste the whole link, starting with https://",
    fetch: "That site wouldn't let Coquina read the page (some sites only allow people in a browser). Copy the recipe from the page and paste it into the form below.",
    nothtml: "That link isn't a web page.",
    norecipe: "That page has no recipe information Coquina can read. You can type the recipe in below instead.",
  }[body.error] || "Couldn't read that page. Try again, or type the recipe in below.";
  throw new Error(why);
}

/** The editable draft form; [src] is an imported recipe or empty. */
function draftForm(main, src) {
  const d = {
    title: src.title || '', description: src.description || '', servings: src.servings ?? '',
    prep: src.prepMinutes ?? '', cook: src.cookMinutes ?? '', courses: src.courses || [],
    ingredients: Array.isArray(src.ingredients) ? src.ingredients.join('\n') : '',
    steps: Array.isArray(src.steps) ? stepsToText(src.steps.map((s) => (typeof s === 'string' ? { text: s } : s))) : '',
    notes: '', tags: (src.tags || []).join(', '),
  };
  const field = (label, el) => h('label', label, el);
  const title = h('input', { value: d.title, maxlength: 200, required: true, 'data-keep': 'add-title' });
  const desc = h('textarea', { rows: 2, value: d.description, 'data-keep': 'add-desc' });
  const servings = h('input', { type: 'number', min: 1, max: 1000, value: d.servings, 'data-keep': 'add-serv' });
  const prep = h('input', { type: 'number', min: 0, max: 10000, value: d.prep, placeholder: 'min', 'data-keep': 'add-prep' });
  const cook = h('input', { type: 'number', min: 0, max: 10000, value: d.cook, placeholder: 'min', 'data-keep': 'add-cook' });
  const ings = h('textarea', { rows: 10, value: d.ingredients, placeholder: '2 cups flour\n1 tsp salt\n\nFor the glaze:\n1 cup powdered sugar', 'data-keep': 'add-ings' });
  const steps = h('textarea', { rows: 10, value: d.steps, placeholder: 'One step per line', 'data-keep': 'add-steps' });
  const notes = h('textarea', { rows: 2, value: d.notes, 'data-keep': 'add-notes' });
  const tags = h('input', { value: d.tags, placeholder: 'comma, separated', 'data-keep': 'add-tags' });
  const courses = ['BREAKFAST', 'LUNCH', 'DINNER', 'SNACKS'].map((c) =>
    h('label.check', h('input', { type: 'checkbox', value: c, checked: d.courses.includes(c) }), c[0] + c.slice(1).toLowerCase()));
  const save = h('button.btn', { type: 'submit', 'data-save-label': '' }, saveLabel());
  const n = (el) => { const v = parseInt(el.value, 10); return Number.isInteger(v) && v > 0 ? v : null; };

  return h('form.form.add-form', {
    onsubmit: async (e) => {
      e.preventDefault();
      if (!title.value.trim()) { title.focus(); return; }
      save.disabled = true;
      try {
        const fields = newRecipeFields({
          title: title.value, description: desc.value.trim(), servings: n(servings), prepMinutes: n(prep), cookMinutes: n(cook),
          yieldText: src.yieldText || null, photo: src.photo || null, sourceUrl: src.sourceUrl || null,
          sourceName: src.sourceName || null, ingredients: ingredientsFromText(ings.value), steps: stepsFromText(steps.value),
          notes: notes.value.trim(), tags: tags.value.split(',').map((t) => t.trim()).filter(Boolean),
          courses: courses.map((l) => l.querySelector('input')).filter((i) => i.checked).map((i) => i.value),
          totalMinutes: src.totalMinutes || null,
        }, Date.now());
        const next = await saveTo(fields);
        ui.draft = null; ui.url = ''; ui.paste = '';
        location.hash = next;
      } catch (err) {
        save.disabled = false;
        const m = String(err?.message || '').replace(/^.*?:\s*/, '');
        toast(m && m.length < 140 ? m : "Couldn't save it. Check your connection and try again.");
      }
    },
  },
  src.photo ? h('img.add-photo', { src: src.photo, alt: '', referrerpolicy: 'no-referrer' }) : null,
  field('Title', title), field('Short description', desc),
  h('div.row.wrap', field('Servings', servings), field('Prep minutes', prep), field('Cook minutes', cook)),
  h('fieldset', h('legend', 'Meals'), h('div.row.wrap', courses)),
  h('div.two-col', field('Ingredients, one per line', ings), field('Steps, one per line', steps)),
  h('p.muted.small', 'A line ending in ":" starts a section, like "For the sauce:".'),
  field('Your notes', notes), field('Tags', tags),
  src.sourceUrl ? h('p.muted.small', 'From ', h('a', { href: src.sourceUrl, target: '_blank', rel: 'noopener noreferrer' }, src.sourceName || src.sourceUrl)) : null,
  h('div.row.end', h('a.btn.ghost', { href: '#/box' }, 'Cancel'), save));
}

/** [params]: to = the box to add to (else the box the Recipes screen showed last), from = link | paste | type | file
 *  (the + menu's choice: that part of the page comes first into view). */
export function renderAdd(main, params = null) {
  const to = params?.get('to') || null;
  const wanted = to || shownBox();
  if (ui.to !== wanted) { ui.to = wanted; ui.dest = wanted; }
  const from = params?.get('from') || null;
  const link = h('input', { type: 'url', placeholder: 'https://… a recipe page', value: ui.url, 'aria-label': 'Recipe link', 'data-keep': 'add-url' });
  const status = h('p.muted', { role: 'status' });
  const go = h('button.btn', { type: 'submit' }, 'Get recipe');
  const holder = h('div', { id: 'add-type' });
  destHolder = h('div', destRow());

  const showDraft = (src) => { holder.replaceChildren(draftForm(main, src)); };

  const pasteBox = h('textarea', { rows: 8, value: ui.paste, 'aria-label': 'The whole recipe', 'data-keep': 'add-paste',
    placeholder: "Paste the whole recipe: title, ingredients and steps. We'll split it up.", oninput: (e) => { ui.paste = e.target.value; } });
  const pasteStatus = h('p.muted', { role: 'status' });
  const pastePanel = h('section.panel.wide', { id: 'add-paste' },
    h('h2', 'Paste the whole recipe'),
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
        pasteStatus.textContent = "We couldn't split that up. Type it in below instead.";
      }
    } }, 'Split it up')));

  const linkPanel = h('section.panel.wide', { id: 'add-link' },
      h('h2', 'From a website'),
      h('p.muted', 'Paste the link to a recipe page. Coquina reads the recipe from the page and lets you check it before saving.'),
      h('form.addbar', {
        onsubmit: async (e) => {
          e.preventDefault();
          const v = link.value.trim();
          if (!v) return;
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
      }, link, go),
      status);
  const typePanel = h('section.panel.wide',
    h('h2', ui.draft ? 'Check and save' : 'Or type it in'),
    holder);
  const filePart = filePanel(() => destination());
  // The + menu's choice comes first, right under "Adding to" (the rest stay below, in the usual order).
  const parts = { link: linkPanel, paste: pastePanel, file: filePart, type: typePanel };
  const order = ['link', 'paste', 'file', 'type'];
  const first = parts[from] ? from : 'link';
  add(main,
    h('p.crumb', h('a', { href: boxHref(destination().target) }, '← Recipes')),
    h('div.page-head', h('h1', 'Add a recipe')),
    destHolder,
    parts[first], ...order.filter((k) => k !== first).map((k) => parts[k]));
  showDraft(ui.draft || {});
  if (!state.loaded.recipes) status.textContent = '';
  if (from) {
    queueMicrotask(() => {
      const el = from === 'link' ? link : from === 'paste' ? pasteBox : from === 'type' ? main.querySelector('#add-type input') : null;
      el?.focus({ preventScroll: true });
    });
  }
}

/** "Edit ingredients and steps" text for the recipe page's editor. */
export { ingredientsToText, stepsToText };
