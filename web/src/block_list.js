// The signed-in person's block list (users/{uid}/blocked/{other} {name, at}): ONE list for the whole website. The
// recipe pages, Cooking Class boxes and group cookbooks (safety.js isBlocked) and the Ideas board (views/ideas.js)
// all read it, and Account > Blocked people shows it, so a block or an Unblock anywhere shows everywhere at once.
// Pure (no Firebase here): [watch](uid, onValue) -> stop is the Firestore listener, given by safety.js, so tests can
// drive it.

/** A block list that follows one person at a time through [watch]. uid -> the name shown when they were blocked. */
export function createBlockList(watch) {
  return {
    uid: null,
    map: new Map(),
    stop: null,
    listeners: new Set(),
    /** Follows [uid]'s list (again only when the person changes; null = signed out, empty). */
    follow(uid) {
      const who = uid ?? null;
      if (who === this.uid) return;
      this.stop?.();
      this.stop = null;
      this.uid = who;
      this.map = new Map();
      if (!who) return;
      this.stop = watch(who, (m) => {
        if (this.uid !== who) return;
        this.map = new Map(m);
        this.tell();
      }) || null;
    },
    /** Hidden at once after a block, before the listener catches up (as core Safety.block). */
    add(uid, name) {
      this.map = new Map([...this.map, [uid, name]]);
      this.tell();
    },
    remove(uid) {
      const m = new Map(this.map);
      m.delete(uid);
      this.map = m;
      this.tell();
    },
    has(uid) { return uid != null && this.map.has(uid); },
    onChange(fn) { this.listeners.add(fn); return () => this.listeners.delete(fn); },
    tell() { for (const f of [...this.listeners]) f(this.map); },
  };
}

/** Account > Blocked people's line: how many, and what is hidden. */
export function blockedSummary(n) {
  return n === 0 ? "You haven't blocked anyone."
    : n === 1 ? '1 person. Their ideas and shared recipes are hidden.'
      : `${n} people. Their ideas and shared recipes are hidden.`;
}
