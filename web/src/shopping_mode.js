// Shopping mode on the List (Todd 2026-12-03: "on grocery list, can you add something similar to the ladle where it's
// basically actively shopping for stuff? if someone adds something while you are shopping (regardless of store) it
// puts a huge popup on the screen and says <family member> added X"). The rules are the phone's (coquina-app
// packages/core/src/grocery/shoppingMode.ts, app PR "Shopping mode"); until coquina-core.ref reaches that file they are
// the same here, word for word, with the same tests (test/shopping_mode.test.js). No DOM, no Firebase: the live half is
// shopping_live.js, the List's cart, bar and rows views/grocery.js.

/** Shopping mode ends by itself this long after it started. */
export const SHOPPING_MAX_MS = 2 * 60 * 60 * 1000;
/** ...or once the List has been out of sight this long (another page, or the tab hidden). */
export const SHOPPING_AWAY_MS = 30 * 60 * 1000;
/** After the List's place changes, the lines that arrive this long are its list filling in, not adds. */
export const SHOPPING_SETTLE_MS = 15 * 1000;

export const ShoppingWords = Object.freeze({
  start: 'Start shopping',
  startHint: 'Bigger rows, the screen stays on, and what your family adds pops up',
  bar: 'Shopping',
  end: 'End',
  endLabel: 'End shopping',
  gotIt: 'Got it',
  endedMax: 'Shopping mode ended after 2 hours.',
  endedAway: 'Shopping mode ended while you were away from the List.',
  someone: 'Someone',
});

/** Shopping mode right now: null = off; { startedAt, awaySince } (awaySince null = the List is in sight). */
export const Shopping = Object.freeze({
  start: (now) => ({ startedAt: now, awaySince: null }),
  away: (s, now) => (s === null || s.awaySince !== null ? s : { ...s, awaySince: now }),
  back: (s) => (s === null || s.awaySince === null ? s : { ...s, awaySince: null }),
  /** 'max' | 'away' when it should end by itself at [now], else null. */
  endsWhy(s, now) {
    if (s === null) return null;
    if (now - s.startedAt >= SHOPPING_MAX_MS) return 'max';
    if (s.awaySince !== null && now - s.awaySince >= SHOPPING_AWAY_MS) return 'away';
    return null;
  },
  msLeft(s, now) {
    if (s === null) return null;
    const end = Math.min(s.startedAt + SHOPPING_MAX_MS, s.awaySince === null ? Infinity : s.awaySince + SHOPPING_AWAY_MS);
    return Math.max(0, end - now);
  },
  endedText: (why) => (why === 'max' ? ShoppingWords.endedMax : ShoppingWords.endedAway),
});

/**
 * Which lines are new since it last looked (core AddWatch). The first look after reset() only learns; every look
 * learns, so a line that came while the rules said no never pops later. A line pops when it is new, not checked, not
 * the person's own (addedBy is their uid, or this browser added it: [mine]), while shopping, on a shared list.
 */
export class AddWatch {
  constructor() {
    this.known = null;
    this.quietUntil = 0;
  }

  reset(quietUntil = 0) {
    this.known = null;
    this.quietUntil = quietUntil;
  }

  /** lines: [{ id, name, checked, store?, addedBy? }]; c: { me, shared, shopping, mine? }. Answers [{ id, name, store, by }]. */
  see(lines, c, now = 0) {
    const before = this.known;
    this.known = new Set(lines.map((l) => l.id));
    if (before === null || now < this.quietUntil || !c.shopping || !c.shared) return [];
    const out = [];
    for (const l of lines) {
      if (before.has(l.id) || l.checked) continue;
      const by = l.addedBy ?? null;
      if (by !== null && by === c.me) continue;
      if (c.mine?.has(l.id) === true) continue;
      const name = String(l.name ?? '').trim();
      out.push({ id: l.id, name: name === '' ? 'something' : name, store: l.store ?? null, by });
    }
    return out;
  }
}

/** "Sarah Jane Smith" -> "Sarah"; blank -> null. */
export const firstName = (displayName) => {
  const w = String(displayName ?? '').trim().split(/\s+/)[0] ?? '';
  return w === '' ? null : w;
};

/** "eggs", "eggs and milk", "eggs, milk and 2 more". */
export const itemsText = (names) => {
  if (names.length === 0) return 'something';
  if (names.length === 1) return names[0];
  if (names.length === 2) return `${names[0]} and ${names[1]}`;
  return `${names[0]}, ${names[1]} and ${names.length - 2} more`;
};

/** "Sarah", "Sarah and Tom", "Sarah, Tom and others". */
export const whoText = (names) => {
  if (names.length === 0) return ShoppingWords.someone;
  if (names.length === 1) return names[0];
  if (names.length === 2) return `${names[0]} and ${names[1]}`;
  return `${names[0]}, ${names[1]} and others`;
};

export const AddPopup = Object.freeze({
  /** The popup's adds with [more] stacked on (a line already in it once). */
  stack(current, more) {
    const out = [...(current ?? [])];
    for (const a of more) if (!out.some((x) => x.id === a.id)) out.push(a);
    return out;
  },

  /** { line: "Sarah added eggs, milk and 2 more", store: the one store every line is for, or null }. */
  parts(adds, nameOf) {
    const who = [];
    for (const a of adds) {
      const n = (a.by === null ? null : firstName(nameOf(a.by))) ?? ShoppingWords.someone;
      if (!who.includes(n)) who.push(n);
    }
    const named = who.length > 1 ? who.filter((n) => n !== ShoppingWords.someone) : who;
    const stores = new Set(adds.map((a) => (typeof a.store === 'string' && a.store.trim()) || null));
    const store = stores.size === 1 ? [...stores][0] : null;
    return { line: `${whoText(named)} added ${itemsText(adds.map((a) => a.name))}`, store };
  },

  /** "Sarah added eggs · Kroger", "Sarah added eggs, milk and 2 more", "Someone added eggs". */
  text(adds, nameOf) {
    const { line, store } = AddPopup.parts(adds, nameOf);
    return store === null ? line : `${line} · ${store}`;
  },
});
