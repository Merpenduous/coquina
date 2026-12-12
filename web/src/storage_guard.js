// A browser set to block site storage (Safari "Block All Cookies", Chrome "Block all cookies", some locked-down work
// browsers) throws the moment a page touches localStorage. Many files here read it as they load, so the whole site
// came up blank. This runs first (app.js imports it before anything else) and, only where reading storage throws,
// stands in a store that lasts until the tab closes. Storage that works is never replaced.

/** A stand-in with the same calls as localStorage, kept in memory. */
export function memoryStorage() {
  const m = new Map();
  return {
    get length() { return m.size; },
    key: (i) => [...m.keys()][i] ?? null,
    getItem: (k) => (m.has(String(k)) ? m.get(String(k)) : null),
    setItem: (k, v) => { m.set(String(k), String(v)); },
    removeItem: (k) => { m.delete(String(k)); },
    clear: () => { m.clear(); },
  };
}

/** Replaces localStorage / sessionStorage on [win] where reading them throws or they are missing. Returns the names replaced. */
export function guardStorage(win) {
  const replaced = [];
  for (const name of ['localStorage', 'sessionStorage']) {
    try {
      const s = win[name];
      if (!s) throw new Error('missing');
      s.getItem('coquina-storage-check');
    } catch {
      try {
        Object.defineProperty(win, name, { value: memoryStorage(), configurable: true, writable: true });
        replaced.push(name);
      } catch { /* the browser won't allow a stand-in: nothing more to do here */ }
    }
  }
  return replaced;
}

if (typeof window !== 'undefined') guardStorage(window);
