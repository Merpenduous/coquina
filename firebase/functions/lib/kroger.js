// Kroger (app 1.0.45): the server half of "send the whole list to my Kroger cart" (Todd's feedback, 1.0.9).
//
// The Kroger client secret lives ONLY in Secret Manager (KROGER_CLIENT_SECRET, set by Todd from the PC's DPAPI store;
// never in a file, a repo or a chat). The apps never see it. This callable gives them:
//  - status:     is Kroger on for this account (the remote flag both apps read), the public client id and redirect
//                addresses, whether the account is connected, and its chosen store;
//  - app:        a client-credentials token (scope product.compact) for product search and store lookup;
//  - exchange:   swaps the sign-in code from Kroger's callback for the customer's tokens. The refresh token is kept
//                HERE (krogerTokens/{uid}, which no app can read: firestore.rules has no match for it) and only a
//                short-lived access token goes back;
//  - customer:   a fresh customer access token from the stored refresh token (cart.basic:write);
//  - setStore:   remembers the person's Kroger store (prices and aisles are per store), on every device;
//  - disconnect: forgets the tokens.
//  - search, locations, addToCart (web, 2026-11-30): the same Kroger calls the phone makes, run here because
//                api.kroger.com refuses browsers (no CORS). Only ever for the signed-in caller's own account.
// Kroger's cart API can only ADD (PUT /v1/cart/add); nothing here can remove from a cart or check out.
'use strict';

const API = 'https://api.kroger.com/v1';
const TOKEN_URL = `${API}/connect/oauth2/token`;
const COLLECTION = 'krogerTokens';

/**
 * Who sees Kroger. Todd, 2026-11-29: on for him only until he says "turn it on for everyone"; then set everyone: true
 * Todd, 2026-11-30 14:47Z: "turn on for everyone" (done). Back to the email list only = everyone: false + a functions
 * deploy. Sign-in is still required either way.
 * and redeploy (both apps read this through `status`, so no app release is needed).
 */
const KROGER = Object.freeze({
  everyone: true,
  emails: Object.freeze(['todd@bluegrass.digital']),
  /** Exactly the addresses registered for the app on developer.kroger.com (Kroger compares them character for character).
   * coquina.cooking (2026-12-03) must be registered there BEFORE this deploys; the old ones stay for builds that send them. */
  redirectUris: Object.freeze([
    'https://coquina.cooking/kroger/callback',
    'https://coquina.classical.coffee/kroger/callback',
    'https://recipe-14bb2.web.app/kroger/callback',
    'coquina://kroger/callback',
  ]),
  appScope: 'product.compact',
  customerScope: 'cart.basic:write product.compact profile.compact',
  /** Hand a cached token out only while it has at least this long left. */
  marginMs: 120000,
});

class KrogerFailure extends Error {
  constructor(message, { needsSignIn = false, status = 0 } = {}) {
    super(message);
    this.needsSignIn = needsSignIn;
    this.status = status;
  }
}

/** Kroger is on for this signed-in person (verified email on the list, or everyone). */
function allowed(auth, conf = KROGER) {
  if (conf.everyone) return Boolean(auth && auth.uid);
  const t = (auth && auth.token) || {};
  return t.email_verified === true && typeof t.email === 'string' && conf.emails.includes(t.email.toLowerCase());
}

function basicAuth(id, secret) {
  return `Basic ${Buffer.from(`${id}:${secret}`).toString('base64')}`;
}

/** One POST to Kroger's token endpoint. Never logs the body (it holds tokens) or the credentials. */
async function tokenRequest(fetchFn, creds, form) {
  let res;
  try {
    res = await fetchFn(TOKEN_URL, {
      method: 'POST',
      headers: {
        'Authorization': basicAuth(creds.id, creds.secret),
        'Content-Type': 'application/x-www-form-urlencoded',
        'Accept': 'application/json',
      },
      body: new URLSearchParams(form).toString(),
      signal: AbortSignal.timeout(15000),
    });
  } catch (e) {
    throw new KrogerFailure("Couldn't reach Kroger. Try again in a minute.");
  }
  let j = {};
  try { j = await res.json(); } catch (_) { j = {}; }
  if (!res.ok || typeof j.access_token !== 'string') {
    const grant = j && (j.error === 'invalid_grant' || j.error === 'invalid_token');
    throw new KrogerFailure(grant ? 'Kroger asked you to connect again.' : `Kroger said no (${res.status}).`,
      { needsSignIn: grant && form.grant_type !== 'client_credentials', status: res.status });
  }
  return {
    accessToken: j.access_token,
    expiresIn: Number.isFinite(j.expires_in) ? j.expires_in : 1800,
    refreshToken: typeof j.refresh_token === 'string' ? j.refresh_token : null,
  };
}

const cleanStr = (v, max) => (typeof v === 'string' ? v.trim().slice(0, max) : '');

/** A store the app picked: Kroger location ids are 8 characters today; anything odd is refused. */
function storeOf(data) {
  const locationId = cleanStr(data && data.locationId, 16);
  if (!/^[0-9A-Za-z]{1,16}$/.test(locationId)) return null;
  return { locationId, name: cleanStr(data.name, 120) || 'Kroger', address: cleanStr(data.address, 200) };
}

/**
 * The callable's body, with everything outside injected so the tests run without Kroger or Firestore.
 *   db: Firestore (or a fake with collection().doc().get/set/delete)
 *   creds(): { id, secret } (Secret Manager in production; both trimmed)
 *   fetchFn: fetch
 *   now(): epoch millis
 *   HttpsError: firebase-functions' class
 */
function makeHandler({ db, creds, fetchFn, now = () => Date.now(), HttpsError, conf = KROGER }) {
  let appCache = null; // { accessToken, expiresAt } shared by everyone: it only reads products and stores.

  const credsOrFail = () => {
    const c = creds();
    if (!c || !c.id || !c.secret) throw new HttpsError('failed-precondition', 'Kroger is not set up yet.');
    return c;
  };
  const fail = (e) => {
    if (e instanceof KrogerFailure) return { ok: false, needsSignIn: e.needsSignIn, message: e.message };
    throw e;
  };
  const answer = (t) => ({ ok: true, accessToken: t.accessToken, expiresAt: now() + t.expiresIn * 1000 });

  // One request at a time (2026-12-07 audit): a shopping page opening asks for every item at once, and each of those
  // used to ask Kroger for its own token while the first was still on its way.
  let appTokenWaiting = null;
  async function appToken() {
    if (appCache && appCache.expiresAt - now() > KROGER.marginMs) return appCache;
    if (!appTokenWaiting) {
      appTokenWaiting = (async () => {
        const t = await tokenRequest(fetchFn, credsOrFail(), { grant_type: 'client_credentials', scope: KROGER.appScope });
        appCache = { accessToken: t.accessToken, expiresAt: now() + t.expiresIn * 1000 };
        return appCache;
      })().finally(() => { appTokenWaiting = null; });
    }
    return appTokenWaiting;
  }

  /** A fresh customer token from the stored refresh token, or a KrogerFailure that asks to connect (again). */
  async function customerToken(ref, again = false) {
    const snap = await ref.get();
    const rt = snap.exists ? snap.get('refreshToken') : null;
    if (typeof rt !== 'string' || !rt) throw new KrogerFailure('Connect your Kroger account first.', { needsSignIn: true });
    let t;
    try {
      t = await tokenRequest(fetchFn, credsOrFail(), { grant_type: 'refresh_token', refresh_token: rt });
    } catch (e) {
      if (e instanceof KrogerFailure && e.needsSignIn) {
        // Kroger gives a new refresh token with each use. Two requests at once both send the old one: the first is
        // given the new one, the second is refused. Forgetting the token then threw the NEW one away and the person
        // had to connect again (2026-12-12). So look again: when the stored token has changed meanwhile, use that one.
        const latest = await ref.get();
        const stored = latest.exists ? latest.get('refreshToken') : null;
        if (!again && typeof stored === 'string' && stored && stored !== rt) return customerToken(ref, true);
        // A refresh token Kroger no longer accepts is useless: forget it so the app shows Connect.
        if (stored === rt) await ref.set({ refreshToken: null, updatedAt: now() }, { merge: true });
      }
      throw e;
    }
    if (t.refreshToken && t.refreshToken !== rt) await ref.set({ refreshToken: t.refreshToken, updatedAt: now() }, { merge: true });
    return t;
  }

  // Web (2026-11-30): api.kroger.com sends no CORS headers, so the website can't call it from the browser. These run
  // the same requests the phone makes, here, for the signed-in caller only. Product searches are cached briefly per
  // instance (Kroger limits lookups per day for the whole app).
  const searchCache = new Map(); // key -> { at, data }
  async function krogerGet(path, query) {
    const go = async (token) => fetchFn(`${API}${path}?${new URLSearchParams(query).toString()}`, {
      headers: { 'Authorization': `Bearer ${token}`, 'Accept': 'application/json' }, signal: AbortSignal.timeout(15000),
    });
    let res;
    try {
      res = await go((await appToken()).accessToken);
      if (res.status === 401) { appCache = null; res = await go((await appToken()).accessToken); }
    } catch (e) {
      if (e instanceof KrogerFailure || (e && e.code)) throw e;
      throw new KrogerFailure("Couldn't reach Kroger. Try again in a minute.");
    }
    if (res.status !== 200) {
      // The status and Kroger's own short error text only (never the token or the query's account data).
      let why = '';
      try { why = (await res.text()).slice(0, 300); } catch (_) { why = ''; }
      console.warn('kroger api refused', path, res.status, why);
      throw new KrogerFailure(`Kroger didn't answer (${res.status}).`);
    }
    let j = {};
    try { j = await res.json(); } catch (_) { j = {}; }
    const rows = Array.isArray(j.data) ? j.data : [];
    if (!rows.length) console.info('kroger api empty', path, Object.keys(j).join(','));
    return rows;
  }

  return async function kroger(request) {
    const auth = request.auth;
    if (!auth || !auth.uid) throw new HttpsError('unauthenticated', 'Sign in to use Kroger.');
    const data = request.data || {};
    const action = typeof data.action === 'string' ? data.action : '';
    const ref = db.collection(COLLECTION).doc(auth.uid);
    const on = allowed(auth, conf);

    if (action === 'status') {
      if (!on) return { ok: true, enabled: false };
      const snap = await ref.get();
      const d = snap.exists ? snap.data() : {};
      const c = creds() || {};
      return {
        ok: true,
        enabled: Boolean(c.id && c.secret),
        clientId: c.id || null,
        redirectUris: KROGER.redirectUris,
        scope: KROGER.customerScope,
        connected: typeof d.refreshToken === 'string' && d.refreshToken.length > 0,
        store: d.store || null,
      };
    }
    if (!on) throw new HttpsError('permission-denied', 'Kroger is not available yet.');

    try {
      switch (action) {
        case 'app':
          return { ok: true, ...(await appToken()) };
        case 'search': {
          const term = cleanStr(data.term, 100);
          if (!term) return { ok: true, data: [] };
          const locationId = cleanStr(data.locationId, 16);
          if (locationId && !/^[0-9A-Za-z]{1,16}$/.test(locationId)) throw new HttpsError('invalid-argument', 'Which store?');
          const limit = Math.min(Math.max(Number.isInteger(data.limit) ? data.limit : 10, 1), 20);
          const key = `${term.toLowerCase()}|${locationId}|${limit}`;
          const hit = searchCache.get(key);
          if (hit && now() - hit.at < 10 * 60 * 1000) return { ok: true, data: hit.data };
          const q = { 'filter.term': term, 'filter.limit': String(limit) };
          if (locationId) q['filter.locationId'] = locationId;
          const rows = await krogerGet('/products', q);
          if (searchCache.size > 500) searchCache.clear();
          // An empty answer is not kept (2026-12-07 audit): one bad moment at Kroger stayed "no matches" for ten minutes.
          if (rows.length) searchCache.set(key, { at: now(), data: rows });
          return { ok: true, data: rows };
        }
        case 'locations': {
          const zip = cleanStr(data.zip, 10);
          if (!/^\d{5}$/.test(zip)) throw new HttpsError('invalid-argument', 'Type a 5-digit ZIP code.');
          const rows = await krogerGet('/locations', { 'filter.zipCode.near': zip, 'filter.limit': '10', 'filter.chain': 'KROGER' });
          return { ok: true, data: rows.filter((d) => d && typeof d.locationId === 'string').map((d) => ({
            locationId: d.locationId,
            name: typeof d.name === 'string' ? d.name : 'Kroger',
            address: d.address && typeof d.address === 'object'
              ? [d.address.addressLine1, d.address.city].filter((s) => typeof s === 'string' && s.trim()).join(', ') : '',
          })) };
        }
        case 'addToCart': {
          const items = Array.isArray(data.items) ? data.items : [];
          const clean = items.slice(0, 100).map((it) => ({
            upc: cleanStr(it && it.upc, 20),
            quantity: Math.min(Math.max(Number.isInteger(it && it.quantity) ? it.quantity : 1, 1), 50),
          })).filter((it) => /^[0-9]{6,20}$/.test(it.upc));
          if (!clean.length) throw new HttpsError('invalid-argument', 'Nothing to send.');
          const t = await customerToken(ref);
          let res;
          try {
            res = await fetchFn(`${API}/cart/add`, {
              method: 'PUT',
              headers: { 'Authorization': `Bearer ${t.accessToken}`, 'Content-Type': 'application/json' },
              body: JSON.stringify({ items: clean.map((it) => ({ ...it, modality: 'PICKUP' })) }),
              signal: AbortSignal.timeout(20000),
            });
          } catch (_) {
            throw new KrogerFailure("Couldn't reach Kroger. Try again in a minute.");
          }
          if (res.status === 401) throw new KrogerFailure('Kroger asked you to connect again.', { needsSignIn: true });
          if (res.status !== 200 && res.status !== 204) throw new KrogerFailure(`Kroger didn't take the cart (${res.status}).`);
          return { ok: true, sent: clean.length };
        }
        case 'exchange': {
          const code = cleanStr(data.code, 2048);
          const redirectUri = cleanStr(data.redirectUri, 200);
          if (!code) throw new HttpsError('invalid-argument', 'No sign-in code.');
          if (!KROGER.redirectUris.includes(redirectUri)) throw new HttpsError('invalid-argument', 'Unknown redirect address.');
          const t = await tokenRequest(fetchFn, credsOrFail(), { grant_type: 'authorization_code', code, redirect_uri: redirectUri });
          if (!t.refreshToken) throw new KrogerFailure("Kroger didn't finish connecting. Try again.");
          await ref.set({ refreshToken: t.refreshToken, connectedAt: now(), updatedAt: now() }, { merge: true });
          return answer(t);
        }
        case 'customer':
          return answer(await customerToken(ref));
        case 'setStore': {
          const store = storeOf(data);
          if (!store) throw new HttpsError('invalid-argument', 'Which store?');
          await ref.set({ store, updatedAt: now() }, { merge: true });
          return { ok: true, store };
        }
        case 'disconnect':
          await ref.set({ refreshToken: null, updatedAt: now() }, { merge: true });
          return { ok: true };
        default:
          throw new HttpsError('invalid-argument', 'Unknown Kroger action.');
      }
    } catch (e) {
      return fail(e);
    }
  };
}

module.exports = { KROGER, COLLECTION, allowed, storeOf, tokenRequest, makeHandler, KrogerFailure };
