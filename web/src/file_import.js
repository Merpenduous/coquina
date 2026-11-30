// Import a file: the phone app's own importer (coquina-app packages/core, resolved by build.mjs), in a chunk that loads
// only when someone picks a file. It reads Paprika, Recipe Keeper, RecipeSage, schema.org, Tandoor, Mealie, Plan to Eat,
// Meal-Master, MasterCook, Copy Me That, Living Cookbook, Coquina exports and plain text, all in this browser: nothing
// is uploaded, and no AI is involved.
import { RecipeFileImporter } from '@coquina/core-src/importer/file/recipeFileImporter';
import { memoryFiles } from '@coquina/core-src/data/filePort';
import { ImportFormats, REFUSAL_MESSAGES } from '@coquina/core-src/importer/file/importModel';

/** The most the website reads in one file (the phone's own cap is 250 MB; a browser tab holds it all in memory). */
export const WEB_MAX_BYTES = 50 * 2 ** 20;

/**
 * Reads [bytes] of a file called [name]. Returns {format, formatLabel, untested, recipes} or throws an Error whose
 * message is the app's plain words for why not.
 */
export function readRecipeFile(name, bytes, { treatAsText = false } = {}) {
  if (bytes.length > WEB_MAX_BYTES) throw new Error('That file is too big for the website (the most is 50 MB). The phone app takes up to 250 MB.');
  const files = memoryFiles();
  const safe = String(name || 'file').replace(/[\\/]/g, '_').slice(-120);
  files.write(`/in/${safe}`, bytes);
  const out = new RecipeFileImporter(files).open(`/in/${safe}`, safe, '/work', { treatAs: treatAsText ? 'PLAIN_TEXT' : null });
  if (out.kind === 'Ready') {
    const s = out.session;
    const recipes = (s.recipes || []).map((r) => ({ ...r, photos: [] }));
    try { s.close?.(); } catch { /* memory only */ }
    return { format: s.format, formatLabel: ImportFormats.label(s.format), untested: !ImportFormats.tested(s.format), recipes };
  }
  if (out.kind === 'Cancelled') throw new Error('Stopped.');
  const err = new Error(REFUSAL_MESSAGES[out.reason] || "We couldn't read that file.");
  err.canTreatAsText = !!out.canTreatAsText;
  throw err;
}
