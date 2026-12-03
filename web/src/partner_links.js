// "Shopping partner links" on the website (Todd 2026-12-03: "build another 'Advanced Features' option that turns all
// the affiliate stuff off. For people that want their privacy, they can turn it off"). The app's switch (Settings >
// Experience > Advanced features), here on Account > Advanced features. Default on.
//
// Signed in, it follows the account: users/{uid}/settings/advanced `partnerLinks`, the same field the app's
// PartnerLinkSync writes (core shop/partnerLinkSync.ts), so a change on one shows on the other. It is written on its
// own ({partnerLinks, updatedAt}, merged), never with the other switches. This browser keeps a copy too, used while
// signed out or while the account has no choice yet (or can't save it). shopping.js turns it into plain links.
import { state } from './store.js';
import { savePartnerLinks } from './firebase.js';
import { partnerLinksFrom } from './shopping.js';

export const PARTNER_KEY = 'coquina.partnerLinks';
let here = true; // storage blocked: this visit only

/** This browser's choice (default on). */
export function localPartnerLinks(storage = globalThis.localStorage) {
  try {
    const v = storage?.getItem(PARTNER_KEY);
    if (v != null) return v !== 'off';
  } catch {
    // blocked storage
  }
  return here;
}

function setLocal(on, storage = globalThis.localStorage) {
  here = !!on;
  try {
    storage?.setItem(PARTNER_KEY, on ? 'on' : 'off');
  } catch {
    // a private window: this visit only
  }
}

/** The switch as the links use it now. */
export const partnerLinksOn = () => partnerLinksFrom(state.advanced, !!state.user, localPartnerLinks());

/** Flips the switch: this browser at once, and the account while signed in. Resolves false when the account didn't
 *  take it (then it holds in this browser only). */
export async function setPartnerLinks(on) {
  setLocal(on);
  const u = state.user;
  if (!u) return true;
  // Show it at once, as the account's listener will.
  state.advanced = { ...(state.advanced || {}), partnerLinks: !!on };
  try {
    await savePartnerLinks(u.uid, !!on);
    return true;
  } catch {
    if (state.advanced && state.advanced.partnerLinks === !!on) {
      const { partnerLinks: _drop, ...rest } = state.advanced;
      state.advanced = rest;
    }
    return false;
  }
}
