// Tidy up's entries and Tidy everything's pantry step on the website, worked out from the app's own words and rules
// (coquina-app#177: core tidy/tidyUpWords.ts TidyUpWords, tidy/tidyPantry.ts everythingPantryStep / Due /
// EverythingPantryWords, through tidy_core.js). Pure: views/tidy.js draws what these return, and node --test checks them.
//
// The website keeps three of its own words on purpose, as small overrides of the app's: "In this browser" for "On this
// phone", "Free" for "Free, works offline" (a website needs the connection to open), and "Account" for "Settings".

/** The app's words the website says differently (exact strings, so nothing else is touched). */
export const WEB_WORDS = Object.freeze({
  'On this phone': 'In this browser',
  'Free, works offline': 'Free',
  Settings: 'Account',
});

/** One of the app's words as the website says it. */
export const forWeb = (text) => (Object.prototype.hasOwnProperty.call(WEB_WORDS, text) ? WEB_WORDS[text] : text);

/** A TidyUpWords option ({title, body, cost}) as the website shows it. */
export const webOption = (o) => ({ title: forWeb(o.title), body: forWeb(o.body), cost: forWeb(o.cost) });

/**
 * Tidy up's entries, in the app's order (TidyScreens.tsx TidyUpScreen): under Advanced features, Tidy everything,
 * Organize recipes, Clean up recipes, then Tidy pantry directly below Clean up recipes; under On this phone (In this
 * browser), Find duplicates, with Tidy pantry above it when the Advanced features section isn't shown. A family or
 * group box has no pantry and no Find duplicates.
 *
 * [W] the core's TidyUpWords. [mine] My box (not a family or group box). [advanced] advanced features on; [boxReady]
 * a shared box has been read and has recipes this person can change.
 * Returns [{ heading, items: [{ key, title, body, cost }] }], key one of everything, organize, cleanUp, pantry, duplicates.
 */
export function tidyUpSections(W, { mine, advanced, boxReady }) {
  const item = (key, words) => ({ key, ...webOption(words) });
  const sections = [];
  const showAdvanced = advanced && boxReady;
  if (showAdvanced) {
    sections.push({
      heading: 'Advanced features',
      items: [
        item('everything', W.everything(mine)),
        item('organize', W.organize),
        item('cleanUp', W.cleanUp),
        ...(mine ? [item('pantry', W.pantry)] : []),
      ],
    });
  }
  if (mine) {
    sections.push({
      heading: forWeb('On this phone'),
      items: [...(showAdvanced ? [] : [item('pantry', W.pantry)]), item('duplicates', W.duplicates)],
    });
  }
  return sections;
}

/**
 * Tidy everything's pantry step (the app's EverythingPantryStep): what to show for the pantry on screen, or null for
 * nothing at all. [c] tidy_core.js; [s] the Tidy everything state; [items] the pantry shown (yours, or the family's) as
 * the app's PantryItems, null on a family or group box (no pantry) or before the pantry is read. [applied] the step's
 * last result this run ({ n, undone }) or null: once applied, the step stays to offer its Undo.
 * Returns { heading, line, note, review, undo, n, plan } (plan null once nothing is left to change).
 */
export function everythingPantry(c, s, items, applied = null) {
  if (items === null || !c.everythingPantryStepDue(s)) return null;
  const plan = c.everythingPantryStep(items);
  if (plan === null && applied === null) return null;
  const W = c.EverythingPantryWords;
  const n = plan === null ? 0 : plan.edits.length + plan.merges.length;
  return { heading: W.heading, line: plan === null ? null : W.line(n), note: W.note, review: W.review, undo: W.undo, n, plan };
}

/** Tidy everything's first line, with the app's pantry sentence when there is a pantry step ([mine]). */
export const everythingIntro = (mine) => ({
  bold: 'Fix the text, courses and tags, and simpler steps in one go.',
  text: " It runs all three on every recipe not tidied yet (an edit doesn't make a recipe new again), in the background, then you see every change in one review. Nothing changes until you apply it, and you can undo it."
    + (mine ? ' Last, it offers the same clean-up for your pantry, free.' : ''),
});
