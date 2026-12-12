// What a page remembers about the signed-in person (their private marks on a shared recipe, what waits for the
// family owner, opened shared recipes) must go when someone else signs in on the same browser. A page registers
// how to forget; the store runs them all whenever the signed-in person changes (store.js setUser).
const resets = [];

/** Registers [fn], run each time the signed-in person changes (sign out, sign in, another account). */
export function onUserChange(fn) {
  resets.push(fn);
}

/** Runs every registered reset. One that throws does not stop the rest. */
export function runUserResets() {
  for (const fn of resets) {
    try { fn(); } catch (e) { console.error(e); }
  }
}
