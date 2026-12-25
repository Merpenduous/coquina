// The + on the Recipes screen (Todd, 2026-12-02: "I don't see a + button on recipes in the web"; "when you hit the +
// button from a group recipe box, recipes should get added there"). A round + at the bottom right, as in the app, on
// every box: My box, the family's, each Friend Group's and each Cooking Class group's. Its menu mirrors the app's +:
// the ways to add a recipe (each lands in the box showing), plus what only that box has (the family owner's approval
// list, picking recipes from My box for a shared box).
import { h, dialog, toast } from '../dom.js';
import { boxesNow, resolveBox } from '../box_choice.js';
import { snapOn } from './add_snap.js';

/** The ways in, as the app's Add a recipe lists them (Browse is the app's in-app browser: a website can't show
 *  another site inside it, so on the web it is "Search for recipes": Google in a new tab, then paste the link). */
// Todd (2026-12-07, "simplify" #2, as the app): From the web, From a photo, Write my own (one box, typed or pasted,
// split into the form below it), Import from another app.
export const ADD_WAYS = [
  ['link', 'From the web', 'Search for a recipe, or paste a link'],
  ['paste', 'Write my own', 'Type it or paste it in one box'],
  // Todd (2026-12-24): "type the name of the recipe and don't do ingredients or anything".
  ['memory', 'Meals from memory', 'Just the name, for a meal you know by heart'],
  ['file', 'Import from another app', 'Any file with recipes in it'],
];

/** The app's Snap rows (EditRecipeScreen Choose), after Search for recipes. "Scan a handwritten card" needs
 *  Advanced features; on the website reading any photo does (add_snap.js), so off, the cookbook row says so on the page. */
export function snapWays(on) {
  return [['snap-cookbook', 'From a photo', on ? 'A cookbook page or a handwritten card; keeps the photo' : 'Needs Advanced features on the website']];
}

/** #/add for box [key], opened on [way]. */
export const addHref = (key, way) => `#/add?to=${encodeURIComponent(key)}&from=${way}`;

/**
 * @param key the box showing
 * @param o.waiting the family owner's "Waiting for approval (N)" (0 = not offered); [o.onWaiting] shows the list
 */
export function addFab(key, o = {}) {
  // A class the person doesn't teach resolves to My recipes, with why (Todd, 2026-12-02: only the teacher adds).
  const { target, fallback } = resolveBox(key, boxesNow());
  const name = target ? target.label : 'My recipes';
  const open = async () => {
    const shared = target && target.kind !== 'me';
    const picked = await dialog(`Add to ${name}`, (close) => h('div.copy-to',
      fallback ? h('p.note.warn', fallback) : null,
      h('div.pick-list.add-ways',
        [ADD_WAYS[0], ...snapWays(snapOn()), ...ADD_WAYS.slice(1)].map(([way, label, note]) => h('button.pick', { type: 'button', onclick: () => close(way) },
          h('strong', label), h('span.muted.small', note))),
        shared && target.kind !== 'class' ? h('button.pick', { type: 'button', onclick: () => close('mine') },
          h('strong', 'Pick from My box'), h('span.muted.small', `Ctrl-click recipes in My box, then Add to ${target.kind === 'family' ? 'family' : name}`)) : null,
        o.waiting > 0 ? h('button.pick', { type: 'button', onclick: () => close('waiting') },
          h('strong', `Waiting for approval (${o.waiting})`), h('span.muted.small', 'Recipes members sent to the family box')) : null)));
    if (!picked) return;
    if (picked === 'waiting') return o.onWaiting?.();
    if (picked === 'mine') {
      location.hash = '#/box';
      toast(`Ctrl-click (Cmd on a Mac) the recipes you want, then choose Add to ${target.kind === 'family' ? 'family' : name}.`, { ms: 8000 });
      return;
    }
    location.hash = addHref(key, picked);
  };
  return h('button.fab', { type: 'button', onclick: open, 'aria-label': `Add a recipe to ${name}`, title: `Add a recipe to ${name}` },
    h('span.fab-plus', { 'aria-hidden': 'true' }, '+'), h('span.fab-text', 'Add a recipe'));
}
