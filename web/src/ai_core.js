// The website's advanced features on one recipe (Todd, 2026-12-02: "AI features should come to the website"):
// Simplify (and its Aggressive / Ruthless strengths), Standardize ingredients and Adapt to my preferences, as the app's
// recipe screen has them. Everything here is the app's own core (coquina-app packages/core at web/coquina-core.ref),
// put together the way the app's services/cloud.ts does it:
//   FunctionsAiGateway (the `aiRequest` callable, same kinds, payloads and requestId) -> AiGate (no actions left,
//   then the one-time AI consent, kept per account) -> AiBackedRecipeAi (Simplify, Standardize).
// So the server meters it exactly as the app's asks: the ledger, the tester cap, the daily limits, the family owner's
// per-member switch and the spend caps are all decided there. No Firebase and no page here, so it is unit-tested with
// the server mocked (test/ai_core.test.js); views/recipe_ai.js and views/adapt.js are the page.
import { FunctionsAiGateway, AiCallException, AiCallErrors } from '@coquina/core-src/ai/functionsAiGateway';
import { AiGate, AccountAgreements } from '@coquina/core-src/ai/aiGate';
import { AiBackedRecipeAi, SimplifyPrep } from '@coquina/core-src/ai/aiBackedRecipeAi';
import { StandardizeIngredients } from '@coquina/core-src/ai/standardizeIngredients';
import { SimplifiedBy, strengthShort } from '@coquina/core-src/ai/simplifiedBy';
import { AdaptConsentStore } from '@coquina/core-src/ai/adaptConsent';
import { AdaptLogic, AdaptPreCheck, paysOnSave } from '@coquina/core-src/tidy/adapt';
import { SIMPLIFY_STRENGTHS, strengthLabel, strengthOf, passFor, isStaleSimplification } from '@coquina/core-src/tidy/tidyEverything';
import { recipeFromJson, recipeToJson, stepToJson, ingredientToJson, ingredientFromJson } from '@coquina/core-src/model/models';
import { AdvancedFeatures } from '@coquina/core-src/cloud/advancedFeature';
import { FamilyOwners } from '@coquina/core-src/cloud/advancedAccount';
import { AiQuotas, ActionCosts } from '@coquina/core-src/cloud/cloudContracts';
import { usesLeft } from '@coquina/core-src/ai/tidyAi';
import { kotlinJsonEncode } from '@coquina/core-src/kotlin/json';

export {
  FunctionsAiGateway, StandardizeIngredients, SimplifiedBy, strengthShort, AdaptLogic, AdaptPreCheck, paysOnSave,
  SIMPLIFY_STRENGTHS, strengthLabel, strengthOf, AdaptConsentStore, ActionCosts,
};

/**
 * The app's AI consent sheet (apps/mobile/src/ui/aiConsent.ts, App Store 5.1.2(i)), word for word: it names the AI
 * provider and says what is sent. Asked once per account (AccountAgreements: users/{uid} aiConsentVersion), before the
 * first request; "Not now" sends nothing. The words live in the app, not its core, so they are repeated here.
 */
export const AI_CONSENT = {
  title: 'Before you use Advanced features',
  provider: 'Advanced features use Claude, an AI service from Anthropic.',
  sent: "To make each answer, the recipe text you are working on, and any photos you choose, are sent through Coquina's server to Anthropic.",
  training: 'Anthropic does not use them to train its AI models.',
  ask: 'Nothing is sent until you tap Allow. You can change your mind by not using these features.',
};

/** The app's words around the three tools (RecipeScreen.tsx, SimplifyMenu.tsx, AdaptScreen.tsx AdaptWords). */
export const AiWords = {
  card: 'Make it simpler',
  cardIdle: 'Fewest steps, same result',
  compare: 'Compare with original',
  menuNote: 'Pick how hard to cut. Each uses 1 AI help. Your original steps are kept.',
  showSaved: 'Show the last simplified steps',
  showSavedNote: 'No AI help used.',
  remember: 'Remember my preference',
  failed: "Couldn't simplify this recipe right now. No AI help was used.",
  keepFirst: 'Keep the simplified steps?',
  keepAgain: 'Keep the new steps, or go back to the last ones?',
  standardize: 'Even out the amounts · 1 use',
  standardizeHint: 'Uses 1 AI help; you see the new list before it is saved',
  undoStandardize: 'Undo standardize',
  getActions: 'Get more advanced feature actions',
};

/** The app's SnapWords (SnapScreen.tsx), word for word: the price before the click is the server's (getQuota `costs`,
 *  ActionCosts.snapWords): "2 actions (3 for three photos)" while Snap runs on Opus. */
export const SnapWords = {
  handwritten: (price) => `Claude reads the handwriting: ${price}. Up to 3 photos: front and back.`,
  cookbook: (price) => `Claude reads the page and lays out the recipe: ${price}. Up to 3 photos: two pages is fine.`,
};

/** The app's AdaptWords (AdaptScreen.tsx), word for word. */
export const AdaptWords = {
  button: 'Adapt to my preferences',
  title: 'Adapt to my preferences',
  // AI economics review (Todd 2026-12-02): the price before the click, from getQuota `costs` (ActionCosts.of(quota,
  // 'adapt')): 2 actions while Adapt runs on Opus, 1 on Sonnet.
  intro: (cost) =>
    'Pick what to change, or type your own. Coquina rewrites the ingredients and steps and saves a new copy. ' +
    `The original stays as it is. Adapt: ${ActionCosts.words(cost)}, none if it can't be adapted.`,
  typeHint: 'Something else, e.g. no onions',
  ask: 'Adapt this recipe',
  pickOne: 'Pick or type at least one preference.',
  tooLong: 'This recipe is too long to adapt.',
  nothing: 'This recipe has no ingredients or steps to adapt.',
  unsafe: "Advanced features couldn't adapt this one safely, so nothing was saved.",
  reviewHead: 'Nothing is saved until you tap Save.',
  savesCopy: 'Saves a new recipe. The original stays as it is.',
  save: 'Save as a new recipe',
  again: 'Try other preferences',
  couldNotSave: "Couldn't save the new recipe. Try again.",
  off: 'Advanced features are off. Turn them on in Settings > Advanced features.',
  gone: 'This recipe was deleted.',
  disclaimerTitle: 'Before you adapt a recipe',
  understand: 'I understand',
  disclaimerNotSaved: "Couldn't save your answer. Check your connection and try again. Nothing was sent.",
  probablyNot: 'Probably not adaptable. Try anyway?',
  probablyNotWhy: (preference) => `"${preference}" takes out what this dish is made of.`,
  tryAnyway: 'Try anyway',
  cancel: 'Cancel',
  notAdaptable: "This recipe can't be adapted for that",
  noUse: 'No advanced feature use was counted.',
  partlyHead: 'Not everything could be changed.',
  notChanged: (unmet) => `Not changed: ${unmet.join(', ')}`,
  paysOnSave: (cost) => `Saving uses ${ActionCosts.words(cost)}. Cancel costs nothing.`,
  consentAgain: 'Please read the note about adapted recipes again, then tap Adapt this recipe.',
};

// ------------------------------------------------------------------------------------------------ the gateway

/** The app's FirebaseAiCallable (services/cloud.ts `callable`) over the web SDK: [raw](name, data, timeoutMs) calls the
 *  callable; a failure becomes the core's AiCallException with the same mapping (code, then the 1.0.12 details). */
export function aiCallable(raw) {
  return async (name, data, timeoutSeconds) => {
    try {
      return await raw(name, data, timeoutSeconds * 1000);
    } catch (e) {
      if (typeof e?.code === 'string') throw new AiCallException(AiCallErrors.withDetails(AiCallErrors.mapCode(e.code), e.details));
      throw new AiCallException('UNAVAILABLE');
    }
  };
}

/** Where the "files" the core keeps on a phone live in a browser (browserFiles): agreements.json, adapt-consent.json. */
export const FILES_DIR = '/coquina';

/**
 * The advanced features as the app wires them (services/cloud.ts): [raw] the callable, [uid] who is signed in, [files]
 * a FilePort for the per-device copies (browserFiles), [agreementsRemote] / [consentRemote] the account's records,
 * [askConsent] the AI consent sheet (true = Allow), [onOutOfActions] when the ledger has none left.
 * [bulk] see below. Answers { gate, recipeAi, consent }.
 */
export function makeWebAi({ raw, uid, files = null, agreementsRemote = null, consentRemote = null, askConsent = null,
  onOutOfActions = null, retryDelays = FunctionsAiGateway.appRetryDelays, newRequestId, bulk, version = 'web' } = {}) {
  const signedIn = () => uid() != null;
  const agreements = new AccountAgreements(files, files ? AccountAgreements.fileIn(FILES_DIR) : null, agreementsRemote);
  // [bulk] 'everything': Tidy everything's own gateway (the app's everythingFunctions), every request and quota read
  // marked bulk, so a family account's run isn't stopped by the daily cap (the server's spend ceiling still is).
  const functions = new FunctionsAiGateway(aiCallable(raw), signedIn, { retryDelays, ...(newRequestId ? { newRequestId } : {}), ...(bulk ? { bulk } : {}) });
  const gate = new AiGate(functions, agreements, () => uid() ?? null);
  gate.askConsent = askConsent;
  gate.onOutOfActions = onOutOfActions;
  const recipeAi = new AiBackedRecipeAi(gate);
  // The Adapt disclaimer record: platform 'other' (firestore.rules allows android, ios, other), [version] the site's
  // build ("web · build 202612021530", feedback.js webVersionText; 'web' when not given).
  const consent = new AdaptConsentStore(files, files ? AdaptConsentStore.fileIn(FILES_DIR) : null, consentRemote, () => 'other', () => version);
  return { gate, recipeAi, consent };
}

/** A FilePort (the core's whole-file reads and writes) over this browser's localStorage, for the few small files the
 *  core keeps per device. Blocked storage reads as no file and writes nothing (the account copy still decides). */
export function browserFiles(storage = globalThis.localStorage) {
  const key = (p) => `coquina.file:${p}`;
  const get = (p) => { try { return storage?.getItem(key(p)) ?? null; } catch { return null; } };
  const set = (p, v) => { try { storage?.setItem(key(p), v); } catch { /* private window: this visit only */ } };
  const del = (p) => { try { storage?.removeItem(key(p)); } catch { /* nothing to remove */ } };
  return {
    read: (p) => { const v = get(p); return v === null ? null : new TextEncoder().encode(v); },
    write: (p, bytes) => set(p, new TextDecoder().decode(bytes)),
    exists: (p) => get(p) !== null,
    isDirectory: () => false,
    rename(from, to) { const v = get(from); if (v === null) throw new Error(`no such file: ${from}`); set(to, v); del(from); },
    copy(from, to) { const v = get(from); if (v !== null) set(to, v); },
    delete: (p) => del(p),
    mkdirs() {},
    list: () => [],
  };
}

// ------------------------------------------------------------------------------------------------ switches

/**
 * Are advanced features on for this person (the app's settings.advancedFeaturesEnabled): their own switch
 * (users/{uid}/settings/advanced `enabled`, missing = on) and no family turning them off for them (the owner's
 * per-member switch or the family-wide one, FamilyOwners.blocks, in any family they are in).
 */
export function advancedOn(advancedDoc, families, uid) {
  if (advancedDoc && advancedDoc.enabled === false) return false;
  return !(families || []).some((f) => FamilyOwners.blocks(f, uid ?? null));
}

/** The features switched off one by one (users/{uid}/settings/advanced `off`). */
export const advancedOffSet = (advancedDoc) => AdvancedFeatures.parse(typeof advancedDoc?.off === 'string' ? advancedDoc.off : '');

/** Your own recipes only, as the app's `adapt={advanced && !adaptOff && family === null ? onAdapt : null}`. */
export const adaptOffered = ({ advanced, off, own }) => !!advanced && own && !off.has('adapt');

/** The app's simplifyOn (coquina-app#176): Advanced features on and Experience > Advanced features > "Simplify and
 *  standardize" not switched off (`off` has 'simplify'). Off, the recipe page shows neither Simplify nor Standardize;
 *  saved simplified steps can still be shown with the plain Show simplified link, as with Advanced features off. */
export const simplifyOffered = ({ advanced, off }) => !!advanced && !(off && off.has('simplify'));

/** The app's Standardize link: `simplifyOn && family === null && recipe.ingredients.length > 0`. */
export const standardizeOffered = ({ advanced, off, own, doc }) => simplifyOffered({ advanced, off }) && own
  && Array.isArray(doc?.ingredients) && doc.ingredients.length > 0;

/** GetActionsButton: shown for a known quota that isn't the family allowlist's; a button when none are left. */
export function getActionsLink(quota) {
  if (!quota || (quota.plus && quota.plusSource === 'FAMILY')) return null;
  return usesLeft(quota) <= 0 ? 'button' : 'link';
}
export { AiQuotas };

// ------------------------------------------------------------------------------------------------ recipes

/** A synced recipe doc (the app's toJson plus _ts / _m / isDeleted / tidy) as the core's Recipe; throws when the core
 *  can't read it. */
export function coreRecipe(doc, id = doc?.id) {
  const { _ts, _m, isDeleted, tidy, ...rest } = doc || {}; // eslint-disable-line no-unused-vars
  return recipeFromJson({ ...rest, id: String(id ?? '') });
}

/** The core's JSON (amounts as Kotlin doubles) as plain values for Firestore. */
const plain = (x) => JSON.parse(kotlinJsonEncode(x));

/** Steps and ingredients as the app's sync writes them (every field, as recipeToJson(r, true)). */
export const stepsJson = (steps) => (steps === null ? null : plain(steps.map((s) => stepToJson(s, true))));
export const ingredientsJson = (ings) => plain(ings.map((i) => ingredientToJson(i, true)));

/** The app's isStaleSimplification: a saved simplification with as many steps as the original is redone once. */
export function savedUsable(doc) {
  const saved = Array.isArray(doc?.simplifiedSteps) ? doc.simplifiedSteps : null;
  const n = Array.isArray(doc?.steps) ? doc.steps.length : 0;
  return saved !== null && saved.length > 0 && !isStaleSimplification(saved.length, n);
}

/** RecipeScreen's simplifiedStepsLine: "6 steps, down from 11" only when the count really went down. */
export function simplifiedStepsLine(simplified, original) {
  const head = simplified >= 1 && simplified < original ? `${simplified} ${simplified === 1 ? 'step' : 'steps'}, down from ${original}` : 'Clearer steps';
  return `${head} · Original is one tap away`;
}

/** The card's second line (RecipeScreen): working, the saved steps with the strength that made them, or the idle words. */
export function simplifyCardLine({ simplifying, simplified, doc, madeBy }) {
  if (simplifying) return FunctionsAiGateway.workingMessage;
  const saved = Array.isArray(doc?.simplifiedSteps) ? doc.simplifiedSteps : null;
  if (simplified && saved !== null) {
    const n = Array.isArray(doc?.steps) ? doc.steps.length : 0;
    return `${madeBy !== null ? `${strengthShort(madeBy)} · ` : ''}${simplifiedStepsLine(saved.length, n)}`;
  }
  return AiWords.cardIdle;
}

/** The compare sheet's title: "Ruthless Simplify · 4 steps, from 11". */
export function compareTitle(doc, madeBy) {
  const s = doc.simplifiedSteps.length;
  return `${madeBy !== null ? `${strengthLabel(madeBy)} · ` : ''}${s} ${s === 1 ? 'step' : 'steps'}, from ${(doc.steps || []).length}`;
}

/** Which strength made these steps ([json] the per-browser SimplifiedBy setting), or null. */
export function madeByOf(json, doc) {
  try {
    const steps = Array.isArray(doc?.simplifiedSteps) ? coreRecipe({ title: '', simplifiedSteps: doc.simplifiedSteps }).simplifiedSteps : null;
    return SimplifiedBy.strengthFor(json || null, String(doc?.id ?? ''), steps);
  } catch {
    return null;
  }
}

/**
 * One Simplify at [strength], exactly as RecipeScreen.runSimplify asks: the imported junk taken out of the copy sent
 * (SimplifyPrep, free), the ordinary Simplify (kind `simplify`) or the server's pass 2 / 3 for Aggressive / Ruthless,
 * the answer linked back to the recipe's own ingredients. Resolves to the steps as synced JSON, or null when nothing
 * usable came back (Aggressive / Ruthless only: the ordinary Simplify falls back to the kitchen rules, as in the app).
 */
export async function simplifyRecipe(recipeAi, doc, strength) {
  const r = coreRecipe(doc);
  const pass = passFor(strength);
  const forAi = SimplifyPrep.forAi(r);
  const st = pass === 1 ? await recipeAi.simplify(forAi) : await recipeAi.simplifyFurther(forAi, forAi.steps, pass);
  return st === null ? null : stepsJson(SimplifyPrep.relink(r, st));
}

/** The per-browser "which strength made it" setting with this recipe's entry (SimplifiedBy.withEntry). */
export function withSimplifiedBy(json, id, strength, stepsJsonList) {
  const steps = stepsJsonList === null ? null : coreRecipe({ title: '', simplifiedSteps: stepsJsonList }).simplifiedSteps;
  return SimplifiedBy.withEntry(json || null, String(id), strength, steps);
}

/** Standardize ingredients (kind `standardize`): the review answer ({kind: 'ok', lines, changes} | 'unchanged' | 'failed'). */
export function standardizeRecipe(recipeAi, doc) {
  return recipeAi.standardizeIngredients(coreRecipe(doc));
}

/** The reviewed list saved, as the app's data.recipes.update(id, StandardizeIngredients.apply): the fields to write. */
export function standardizedFields(doc, lines) {
  const out = StandardizeIngredients.apply(coreRecipe(doc), lines);
  return { ingredients: ingredientsJson(out.ingredients), steps: stepsJson(out.steps), simplifiedSteps: stepsJson(out.simplifiedSteps) };
}

/** Undo standardize (StandardizeIngredients.restore) to the [before] ingredient list (synced JSON). */
export function restoredFields(doc, before) {
  const out = StandardizeIngredients.restore(coreRecipe(doc), before.map((i) => ingredientFromJson(i)));
  return { ingredients: ingredientsJson(out.ingredients), steps: stepsJson(out.steps), simplifiedSteps: stepsJson(out.simplifiedSteps) };
}

// ------------------------------------------------------------------------------------------------ Adapt

/**
 * One Adapt ask, the app's AdaptScreen.ask after its own checks: answers one of
 *   {kind: 'review', answer, sent} | {kind: 'notAdaptable', why} | {kind: 'message', text} | {kind: 'consentAgain'}.
 */
export async function adaptAsk(gate, doc, prefs) {
  const r = coreRecipe(doc);
  let res;
  try {
    res = await gate.ask('ADAPT', AdaptLogic.payload(r, prefs));
  } catch {
    res = { kind: 'Error', message: FunctionsAiGateway.genericMessage, reason: null, detail: null };
  }
  if (res.kind === 'Ok') {
    const a = AdaptLogic.parse(r, res.text);
    if (a.kind === 'ok' && a.value.verdict === 'not') return { kind: 'notAdaptable', why: a.value.reason };
    if (a.kind === 'ok') return { kind: 'review', answer: a.value, sent: prefs };
    if (a.kind === 'stub') return { kind: 'message', text: FunctionsAiGateway.notOnYetMessage };
    return { kind: 'message', text: AdaptWords.unsafe };
  }
  if (res.kind === 'LimitReached') return { kind: 'message', text: res.message };
  if (res.reason === 'notAdaptable') return { kind: 'notAdaptable', why: res.detail ?? '' };
  if (res.reason === 'consent') return { kind: 'consentAgain' };
  return { kind: 'message', text: res.message };
}

/** Save of a "partly" answer pays first (kind `adaptsave`, its saveToken); null = paid (or nothing to pay), else why not. */
export async function adaptPay(gate, answer) {
  if (!paysOnSave(answer)) return null;
  let paid;
  try {
    paid = await gate.ask('ADAPT_SAVE', AdaptLogic.savePayload(answer.saveToken ?? ''));
  } catch {
    paid = { kind: 'Error', message: FunctionsAiGateway.genericMessage };
  }
  return paid.kind === 'Ok' ? null : paid.message;
}

/** The NEW recipe Adapt saves (AdaptLogic.copy: "<title> (adapted)", never the original), as every field of a new
 *  synced recipe (recipeToJson(r, true) minus id, as the app's sync uploads it) stamped [now]. */
export function adaptCopyFields(doc, sent, answer, now) {
  const copy = AdaptLogic.copy(coreRecipe(doc), sent, answer.text, answer.unmet);
  const { id, ...fields } = plain(recipeToJson({ ...copy, createdAt: now, updatedAt: now }, true)); // eslint-disable-line no-unused-vars
  return { ...fields, isDeleted: false };
}

/** The review's before / after lines (AdaptLogic.diff), and the pre-check's flag (AdaptPreCheck.flag). */
export const adaptDiff = (doc, answer) => AdaptLogic.diff(coreRecipe(doc), answer.text);
export const adaptPreFlag = (doc, prefs) => AdaptPreCheck.flag(coreRecipe(doc), prefs);
export const adaptHasText = (doc) => AdaptLogic.hasText(coreRecipe(doc));
export const adaptTooLong = (doc, prefs) => AdaptLogic.tooLong(coreRecipe(doc), prefs);
