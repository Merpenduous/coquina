// Add a recipe on the web: from a recipe website's link (its schema.org data, read by the Worker; no AI), or typed in.
// Either way the recipe lands in the person's own box with every field the app expects.
import { h, add, toast } from '../dom.js';
import { state, uid } from '../store.js';
import { auth, createDoc } from '../firebase.js';
import { newRecipeFields, ingredientsFromText, stepsFromText, ingredientsToText, stepsToText } from '../model.js';
import { filePanel } from './add_file.js';

const ui = { draft: null, busy: false, url: '' };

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
  const save = h('button.btn', { type: 'submit' }, 'Save to my recipe box');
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
        const id = await createDoc(uid(), 'recipes', fields);
        ui.draft = null; ui.url = '';
        toast(`Saved "${fields.title}" to your recipe box`);
        location.hash = `#/recipe/${encodeURIComponent(id)}`;
      } catch {
        save.disabled = false;
        toast("Couldn't save it. Check your connection and try again.");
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

export function renderAdd(main) {
  const link = h('input', { type: 'url', placeholder: 'https://… a recipe page', value: ui.url, 'aria-label': 'Recipe link', 'data-keep': 'add-url' });
  const status = h('p.muted', { role: 'status' });
  const go = h('button.btn', { type: 'submit' }, 'Get recipe');
  const holder = h('div');

  const showDraft = (src) => { holder.replaceChildren(draftForm(main, src)); };

  add(main,
    h('p.crumb', h('a', { href: '#/box' }, '← Recipe box')),
    h('div.page-head', h('h1', 'Add a recipe')),
    h('section.panel.wide',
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
      status),
    filePanel(),
    h('section.panel.wide',
      h('h2', ui.draft ? 'Check and save' : 'Or type it in'),
      holder));
  showDraft(ui.draft || {});
  if (!state.loaded.recipes) status.textContent = '';
}

/** "Edit ingredients and steps" text for the recipe page's editor. */
export { ingredientsToText, stepsToText };
