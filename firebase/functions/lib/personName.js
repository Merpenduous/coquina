// The name other people see for a person the server writes into a family, a friend group or a Cooking Class (member
// entries from createFamily / joinFamily / joinGroup, and the "from" name on an invite). A port of the app's core
// PersonNames.firstName (coquina-app packages/core/src/account/personName.ts; test/personName.test.js checks the same
// cases, and the rule itself when an app checkout is at hand): the first word of the sign-in's name, cut to 30, or
// "A Coquina cook". Never any part of the email address (2026-12-04, Todd: "fix anything that needs fixing"; before,
// the part of the email before the @ stood in when the sign-in had no name, and every other member could read it).
'use strict';

/** Shown for a person whose sign-in has no name (the app's NO_NAME). */
const NO_NAME = 'A Coquina cook';
const MAX_LENGTH = 30;

/** Pure: the first word of a sign-in display name, cut to 30; no name, or a name with an @ in it -> [fallback]. */
function firstName(displayName, fallback = NO_NAME) {
  const n = (typeof displayName === 'string' ? displayName : '').trim().split(/\s+/)[0] || '';
  if (n === '' || n.includes('@')) return fallback;
  return n.length > MAX_LENGTH ? n.substring(0, MAX_LENGTH) : n;
}

/** Pure: the name for a verified ID token ({name, email, ...}); the email is never read. */
const nameOfToken = (token) => firstName(token && token.name);

module.exports = { NO_NAME, MAX_LENGTH, firstName, nameOfToken };
