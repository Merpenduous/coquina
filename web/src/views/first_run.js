// First run on the website, where it fits a browser: the app's first-run steps (coquina-app
// apps/mobile/src/ui/screens/WelcomeScreen.tsx) are Welcome -> sign in -> "How do you use Coquina?" -> the herb & spice
// starter -> 3 sample recipes. On the web, Welcome and sign-in are the sign-in page, the starter shows on an empty pantry
// (views/pantry.js) and the question is Account > Experience, so an empty recipe box offers the rest: the app's three
// starter samples (core SampleRecipes.starters, the same ids and fields the app seeds, so a phone never doubles them)
// and, if it was never answered, a pointer to the question.
import { h, toast } from '../dom.js';
import { state, uid, recipeList } from '../store.js';
import { pushFields } from '../firebase.js';
import { SampleRecipes } from '@coquina/core-src/data/sampleRecipes';
import { recipeToJson } from '@coquina/core-src/model/models';
import { samplesHeadlineFor } from '@coquina/core-src/firstrun/welcomePhotos';

/** A sample's Firestore fields as the app's sync writes them (every field, defaults included, minus id). */
export function sampleFields(r) {
  const { id, ...fields } = recipeToJson(r, true);
  void id;
  // Firestore takes no undefined values.
  // Added now (bug hunt 2026-12-02: the samples' placeholder time, epoch millis 1, read "Added Dec 1969" in the Time
  // machine); updatedAt stays the placeholder, as the app seeds them.
  return JSON.parse(JSON.stringify({ ...fields, createdAt: Date.now(), isDeleted: false }));
}

let adding = false;

async function addSamples(btn) {
  if (adding) return;
  // Only into an empty box (as the app).
  if (recipeList().length > 0) return;
  adding = true;
  btn.disabled = true;
  btn.textContent = 'Adding…';
  let added = 0;
  try {
    for (const r of SampleRecipes.starters()) {
      await pushFields(uid(), 'recipes', r.id, sampleFields(r));
      added += 1;
    }
  } catch {
    // counted below
  } finally {
    adding = false;
  }
  if (added === 0) {
    btn.disabled = false;
    btn.textContent = 'Add 3 sample recipes';
    toast("Couldn't add the samples just now. Check your connection and try again.");
    return;
  }
  toast(`${samplesHeadlineFor(added)}. ${added === 1 ? "It's in your recipe box now. Keep it, change it or delete it." : "They're in your recipe box now. Keep them, change them or delete them."}`, { ms: 7000 });
}

/** What an empty My box shows: [emptyText], then the samples offer. */
export function emptyBoxStart(emptyText) {
  const neverAsked = typeof state.advanced?.experience !== 'string';
  const btn = h('button.btn', { type: 'button', onclick: (e) => addSamples(e.currentTarget) }, 'Add 3 sample recipes');
  return h('div.first-run',
    h('p', emptyText),
    h('section.panel.first-run-card',
      h('h3', 'New to Coquina?'),
      h('p', 'Start with three sample recipes: a soup, a breakfast and a bake. Keep them, change them or delete them.'),
      btn,
      neverAsked ? h('p.muted.small', 'How do you use Coquina? Pick one under ', h('a', { href: '#/account' }, 'Account > Experience'),
        ' and Coquina shows only what fits.') : null));
}
