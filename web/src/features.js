// Switches for features that are built but not shown right now. Flip one to true to bring it back.

/** Todd (2026-12-01): "drop meal train stuff for now". Hides Meal Train in Create a group, on a group's page and its
 * train pages. The code (views/mealtrain.js), the server pieces and everyone's data stay as they are. */
export const MEAL_TRAINS_ON = false;

/** Todd (2026-12-07, "simplify" #4, as the app's ui/features.ts): fewer ways to say you like a recipe; stars and the
 * heart stay. Hidden, not deleted: every face, Sounds good and Rate answer already given stays stored and synced. */
export const EASE_FACES_ON = false;
/** Sounds good: the recipe page and right-click menu, the Recipes filter, Plan's Meal wishes and Plan my meals. */
export const SOUNDS_GOOD_ON = false;
/** Rate (thumbs on recipes with no stars yet) beside the sort on Recipes. */
export const RATE_ON = false;
