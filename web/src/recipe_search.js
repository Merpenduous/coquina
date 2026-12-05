// Search for recipes (Todd, 2026-12-05; the app's twin is coquina-app core add/browserLogic.ts searchOrLink): words
// typed in Add a recipe's box ("waffles") open a SafeSearch Google search for "waffles recipes" in a new tab; a link
// (a whole address, a bare site like "allrecipes.com/recipe/1", or text with a link in it) is read as before. A website
// can't be a share target for another tab, so the way back is copying the recipe page's address and pasting it here.

const SEARCH = 'https://www.google.com/search?safe=active&q=';

/** Pure: the Google search for [text], " recipes" added unless the words already say recipe. */
export function recipesSearchUrl(text) {
  const words = String(text || '').trim();
  const q = /recipe/i.test(words) ? words : `${words} recipes`;
  return SEARCH + encodeURIComponent(q).replace(/%20/g, '+');
}

/** Pure: what the box does with [input]: {kind: 'link' | 'search', url}, or null when empty. */
export function searchOrLink(input) {
  const text = String(input || '').trim();
  if (!text) return null;
  const inText = /https?:\/\/[^\s<>"']+/i.exec(text);
  if (inText) return { kind: 'link', url: inText[0].replace(/[.,);!?]+$/, '') };
  if (!/\s/.test(text) && !text.includes(':')) {
    const host = text.split(/[/?#]/)[0].toLowerCase();
    if (/^[a-z0-9-]+(\.[a-z0-9-]+)+$/.test(host)) return { kind: 'link', url: `https://${text}` };
  }
  return { kind: 'search', url: recipesSearchUrl(text) };
}
