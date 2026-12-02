// A recipe shared into Coquina on the web (Todd, 2026-12-02: "shared recipe open in the last box you used"), the
// website's twin of the phone's share sheet: the installed site is a share target (public/manifest.webmanifest
// share_target: GET /share?title=&text=&url=), and an import link (#/add?url=<recipe page>) opens Add a recipe with the
// link read at once. Either way it lands on Add a recipe, adding to the box last used (box_choice.js startBox), which
// says so in its "Adding to" line and can be changed before saving.

/** Pure: everything a share brought ([search]: the /share query), as one text to find the link in: the url first, as
 *  apps that share a page put it there, then the text (Chrome on Android puts the address there), then the title. */
export function sharedText(search) {
  const p = new URLSearchParams(search || '');
  return ['url', 'text', 'title'].map((k) => (p.get(k) || '').trim()).filter(Boolean).join(' ');
}

/** Pure: where a share goes ([path], [search]: the address it came in on): Add a recipe with what was shared, or null
 *  when it isn't a share. */
export function shareHref(path, search) {
  if (!/^\/share\/?$/.test(path || '')) return null;
  const t = sharedText(search).slice(0, 4000);
  return t ? `/#/add?from=link&shared=${encodeURIComponent(t)}` : '/#/add?from=link';
}

/** Pure: what Add a recipe was handed to read ([params]: its query): shared text, or an import link's url; null for none. */
export function handedLink(params) {
  const v = params?.get('shared') || params?.get('url') || '';
  return v.trim() ? v.trim() : null;
}
