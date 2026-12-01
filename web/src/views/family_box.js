// Family recipe box (Todd, 2026-12-01): every other member's recipes in one place (#/familybox), one opened to look at
// (#/familybox/<owner>/<recipe id>) and "Pull into my box" for an independent copy of your own, photo included.
// Only the titles are read for the list; the one recipe comes through the familyRecipe callable, which checks that you
// are both in the family. The phones keep each member's list (the website does not write one yet).
import { h, add, letterTile, toast } from '../dom.js';
import { state, uid, changed } from '../store.js';
import { call, createDoc, pushFields, watchFamilyBoxes, backUpPulledPhoto } from '../firebase.js';
import { newRecipeFields, minutesText } from '../model.js';
import { familyBoxItems, familyBoxMembers, pulledSource } from '../family_box.js';

const ui = { q: '' };
const watching = { fid: null, unsub: null, lists: [], loaded: false };
const opened = new Map(); // key -> {fields} | {error}

function watch(fid) {
  if (watching.fid === fid) return;
  watching.unsub?.();
  Object.assign(watching, { fid, unsub: null, lists: [], loaded: false });
  opened.clear();
  if (!fid) return;
  watching.unsub = watchFamilyBoxes(fid, (lists) => {
    watching.lists = lists;
    watching.loaded = true;
    changed();
  }, () => {
    watching.lists = [];
    watching.loaded = true;
    changed();
  });
}

function errText(e) {
  const m = String(e?.message || '').replace(/^.*?:\s*/, '').replace(/\s*\[\d+\]\s*$/, '');
  if (/family|recipe|cloud|sign in/i.test(m) && m.length < 120) return m;
  return "Couldn't reach Coquina right now. Check the connection and try again.";
}

export function renderFamilyBox(main, owner, recipeId) {
  watch(state.familyId);
  if (!state.familyId || !state.family) {
    add(main, h('div.page-head', h('h1', 'Family box')),
      h('div.empty', state.loaded.family ? 'Join or start a family in Groups to see everyone\'s recipes here.' : 'Loading…'));
    return;
  }
  if (owner && recipeId) { renderOne(main, owner, recipeId); return; }
  const items = familyBoxItems(watching.lists, state.family, uid());
  const members = familyBoxMembers(watching.lists, state.family, uid());
  const grid = h('div.grid');
  const count = h('p.muted');
  const draw = () => {
    const words = ui.q.toLowerCase().split(/\s+/).filter(Boolean);
    const list = items.filter((x) => {
      const hay = `${x.entry.t} ${(x.entry.tg || []).join(' ')} ${x.ownerName}`.toLowerCase();
      return words.every((w) => hay.includes(w));
    });
    grid.replaceChildren(...list.map(card));
    count.textContent = list.length === items.length ? `${items.length} recipes` : `${list.length} of ${items.length} recipes`;
    if (!list.length) {
      grid.append(h('div.empty', items.length ? 'Nothing matches. Try another word.'
        : "Nothing in the family box yet. Each person's recipes show up once Coquina has been opened on their phone with cloud backup on."));
    }
  };
  const listed = members.filter((m) => m.count !== null);
  const away = members.filter((m) => m.count === null);
  add(main,
    h('div.page-head',
      h('h1', 'Family box'),
      h('div.tools',
        h('input.search', { type: 'search', placeholder: 'Search the family box', value: ui.q, 'aria-label': 'Search',
          oninput: (e) => { ui.q = e.target.value; draw(); } }),
        h('a.btn.ghost', { href: '#/box' }, 'My recipe box'))),
    h('p.muted',
      listed.length ? `From ${listed.map((m) => `${m.name} (${m.count})`).join(', ')}. ` : '',
      away.length ? `${away.map((m) => m.name).join(', ')}: recipes not shared yet (they need cloud backup on). ` : '',
      'Open a recipe to look, then pull a copy into your box.'),
    count, grid);
  if (!watching.loaded) grid.append(h('div.empty', 'Loading the family box…'));
  else draw();
}

function card(x) {
  const mins = x.entry.m ? minutesText(x.entry.m) : null;
  // One of your own (the family box is yours): your own recipe page.
  const href = x.owner === uid() && state.recipes.has(x.entry.i)
    ? `#/recipe/${encodeURIComponent(x.entry.i)}`
    : `#/familybox/${encodeURIComponent(x.owner)}/${encodeURIComponent(x.entry.i)}`;
  return h('div.card-wrap',
    h('a.card', { href },
      h('div.card-photo.photo-box', letterTile(x.entry.t)),
      h('div.card-text',
        h('div.card-title', { title: x.entry.t }, x.entry.t),
        h('div.card-meta', h('span', x.ownerName), mins ? h('span', mins) : null))));
}

function renderOne(main, owner, recipeId) {
  const key = `${owner}:${recipeId}`;
  const ownerName = (state.family.members?.[owner]?.name) || 'a family member';
  const head = h('div.page-head', h('h1', `From ${ownerName}'s box`), h('div.tools', h('a.btn.ghost', { href: '#/familybox' }, 'Back to the family box')));
  const got = opened.get(key);
  if (!got) {
    opened.set(key, { loading: true });
    call('familyRecipe', { familyId: state.familyId, ownerUid: owner, recipeId, photo: false })
      .then((d) => opened.set(key, { fields: d?.recipe || null }), (e) => opened.set(key, { error: errText(e) }))
      .finally(changed);
  }
  if (!got || got.loading) { add(main, head, h('div.empty', 'Loading…')); return; }
  if (got.error || !got.fields) { add(main, head, h('div.empty', got.error || 'This recipe is not available.')); return; }
  const r = got.fields;
  const same = [...state.recipes.values()].some((x) => (x.title || '').trim().toLowerCase() === String(r.title || '').trim().toLowerCase());
  const entry = familyBoxItems(watching.lists, state.family, uid()).find((x) => x.key === key)?.entry;
  const btn = h('button.btn', { type: 'button', onclick: () => pull(owner, recipeId, btn, !!entry?.ph) }, 'Pull into my box');
  add(main, head,
    h('article.recipe',
      h('h2', r.title),
      r.description ? h('p.muted', r.description) : null,
      h('p', btn),
      same ? h('p.muted', 'You already have a recipe called this. Pulling adds another copy.') : null,
      h('h3', 'Ingredients'),
      h('ul', (r.ingredients || []).map((i) => h('li', (i && (i.raw || i.name)) || ''))),
      h('h3', 'Steps'),
      h('ol', (r.steps || []).map((s) => h('li', (s && s.text) || '')))));
}

async function pull(owner, recipeId, btn, withPhoto) {
  btn.disabled = true;
  btn.textContent = 'Pulling…';
  try {
    // A photo can only be kept in the account (not "saved in this browser"), so it is asked for only then.
    const photo = withPhoto && !state.browserSaving;
    const d = await call('familyRecipe', { familyId: state.familyId, ownerUid: owner, recipeId, photo });
    const fields = newRecipeFields(pulledSource(d?.recipe), Date.now());
    const id = await createDoc(uid(), 'recipes', fields);
    if (photo && typeof d?.photo === 'string') {
      const ref = await backUpPulledPhoto(uid(), id, d.photo);
      if (ref) await pushFields(uid(), 'recipes', id, { photoRef: ref });
    }
    toast('Pulled into your recipe box.');
    location.hash = `#/recipe/${encodeURIComponent(id)}`;
  } catch (e) {
    btn.disabled = false;
    btn.textContent = 'Pull into my box';
    if (!e?.handled) toast(errText(e));
  }
}
