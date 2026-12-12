// Code a page loads only when it is needed (Tidy up, the pantry's logic for Tidy up). The page asks for it each time
// it draws, and the load redraws the page when it settles. A failed load used to be started again by that redraw,
// which failed and redrew again, without end, for as long as the page stayed open (offline, or just after a new
// version went out). Here a load is tried once: after a failure get() keeps returning null and failed() is true.

/**
 * @param load      starts the load; resolves to the value
 * @param onSettled called once when the load ends, either way (redraw the page)
 */
export function loadOnce(load, onSettled) {
  let value = null;
  let loading = null;
  let failed = false;
  return {
    /** The value, or null while it is loading or after it failed. The first call starts the load. */
    get() {
      if (value || loading || failed) return value;
      loading = Promise.resolve().then(load)
        .then((v) => { value = v; })
        .catch((e) => { console.error(e); failed = true; })
        .finally(() => { loading = null; onSettled(); });
      return null;
    },
    failed: () => failed,
  };
}
