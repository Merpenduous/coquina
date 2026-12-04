// The name other people see for the signed-in person (as a group member, the sharer of a recipe, a meal train
// volunteer): the app's core PersonNames.firstName (coquina-app packages/core/src/account/personName.ts), the first
// word of the account's name from its Google or Apple sign-in, or "A Coquina cook". Never any part of the email address
// (2026-12-04; before, the part before the @ stood in when the sign-in had no name). No DOM, no Firebase: tested in
// test/person_name.test.js with the app's core.
import { PersonNames } from '@coquina/core-src/account/personName';

/** The name [user] (the Firebase user, or null) goes by in front of others. */
export const nameForOthers = (user) => PersonNames.firstName(user?.displayName);
