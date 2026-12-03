// Account > About, as the app's Settings > About (launch audit S2; app core misc/aboutLinks.ts): Privacy policy,
// Terms of Use, Delete my account and Contact support. The address is the one the legal pages give (site/config.js).
import { SITE } from '../site/config.js';

/** Contact support: a mail to SITE.supportEmail with the app's subject ("Coquina support") and, when known, what is
 *  running at the foot of the body, as the app sends it (core supportMailto). */
export function supportMailto(version) {
  const subject = encodeURIComponent('Coquina support');
  const v = String(version ?? '').trim();
  if (v === '') return `mailto:${SITE.supportEmail}?subject=${subject}`;
  return `mailto:${SITE.supportEmail}?subject=${subject}&body=${encodeURIComponent(`\n\n\n---\n${v}`)}`;
}
