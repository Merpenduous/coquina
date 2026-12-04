// The morning brief page's entry (public/admin/brief.html; built by build.mjs into dist/admin/brief.js, apart from the
// app so it loads fast on a phone): Firebase App, Auth (the site's sign-in, shared with the app on this address, so
// Todd signs in on coquina.cooking as usual and then opens /admin/brief), App Check and Functions, nothing else. The
// model and the view are admin_brief_view.js. Signed out: the "Not available" page, without calling anything.
import { initializeApp } from 'firebase/app';
import { initializeAuth, connectAuthEmulator, onAuthStateChanged, browserLocalPersistence, indexedDBLocalPersistence } from 'firebase/auth';
import { getFunctions, connectFunctionsEmulator, httpsCallable } from 'firebase/functions';
import { initializeAppCheck, ReCaptchaEnterpriseProvider, ReCaptchaV3Provider } from 'firebase/app-check';
import { h, clear } from './dom.js';
import { withClient } from './update_gate.js';
import { makeBriefModel, pageView, counter, WORDS } from './admin_brief_view.js';

/* global __COQUINA_CONFIG__ */
const CONFIG = __COQUINA_CONFIG__;
const app = initializeApp(CONFIG.firebase);
// The same App Check set-up as the app's (firebase.js): only with a site key, never in the emulator build.
if (!CONFIG.emulator && CONFIG.appCheck && CONFIG.appCheck.siteKey) {
  try {
    const ac = CONFIG.appCheck;
    const provider = ac.provider === 'v3' ? new ReCaptchaV3Provider(ac.siteKey) : new ReCaptchaEnterpriseProvider(ac.siteKey);
    initializeAppCheck(app, { provider, isTokenAutoRefreshEnabled: true });
  } catch (e) {
    console.warn('App Check did not start', e);
  }
}
// The app keeps the signed-in account in localStorage (firebase.js setPersistence browserLocalPersistence).
const auth = initializeAuth(app, { persistence: [browserLocalPersistence, indexedDBLocalPersistence] });
const functions = getFunctions(app, 'us-central1');
if (CONFIG.emulator) {
  const host = location.hostname;
  const p = CONFIG.ports || {};
  connectAuthEmulator(auth, `http://${host}:${p.auth || 9099}`, { disableWarnings: true });
  connectFunctionsEmulator(functions, host, p.functions || 5001);
}
const webBuild = Number.isSafeInteger(CONFIG.webBuild) && CONFIG.webBuild > 0 ? CONFIG.webBuild : null;

const call = async (name, data) => (await httpsCallable(functions, name, { timeout: 70000 })(withClient(data, webBuild))).data;

const root = document.getElementById('page');
const model = makeBriefModel(call);

const on = {
  async act(id, action) {
    const pending = model.act(id, action);
    draw();
    await pending;
    draw();
  },
  typed(id, text) {
    const c = model.typed(id, text);
    const el = document.getElementById(`count-${encodeURIComponent(id)}`);
    if (el) {
      el.textContent = c.text;
      el.classList.toggle('over', c.over);
    }
  },
  askAuto() { model.askAuto(); draw(); },
  cancelAuto() { model.cancelAuto(); draw(); },
  async setAuto() {
    const pending = model.setAuto();
    draw();
    await pending;
    draw();
  },
  async retry() { await load(); },
};

function draw() {
  const y = scrollY;
  clear(root, pageView(h, model, on));
  document.title = model.status === 'ready' ? `${WORDS.title} · Coquina` : model.status === 'loading' ? 'Coquina' : `${WORDS.notAvailableTitle} · Coquina`;
  scrollTo(0, y);
}

async function load() {
  model.status = 'loading';
  draw();
  await model.load();
  draw();
}

let started = false;
onAuthStateChanged(auth, (user) => {
  if (!user) {
    started = false;
    model.status = 'notavailable';
    model.brief = null;
    draw();
    return;
  }
  if (started) return;
  started = true;
  load();
});

// Keep the counter right after the browser restores a draft (back/forward cache).
addEventListener('pageshow', () => {
  for (const [id, c] of Object.entries(model.cards)) {
    const el = document.getElementById(`count-${encodeURIComponent(id)}`);
    if (el) el.textContent = counter(c.text).text;
  }
});
