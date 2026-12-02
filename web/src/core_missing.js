// Stand-in for coquina-app packages/core when a local build can't find it (build.mjs). Production builds refuse to
// use it (COQUINA_CORE_REQUIRED=1 in CI and deploy).
const MISSING = { kind: 'Refused', reason: 'MISSING', detail: null, canTreatAsText: false };
export class RecipeFileImporter { open() { return MISSING; } }
export function memoryFiles() { return { write() {} }; }
export const ImportFormats = { label: () => '', tested: () => true };
export const REFUSAL_MESSAGES = { MISSING: "Import a file isn't in this copy of the website." };
export function splitPaste() { return { error: "Paste isn't in this copy of the website. Type it in instead." }; }
