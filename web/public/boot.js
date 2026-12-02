// The home page and the web app share one address, "/" (the public site, 2026-12-02; site/build_site.js). This runs in
// the page's <head>, before anything is drawn, and decides which one this visit is:
//   - the app, for any "#/..." address (every link into the app: /#/plan, /#/digest, the manifest's start_url), for the
//     app's own paths the Worker answers with this page (/share, /family/CODE, /join/CODE), when the site runs as an
//     installed app (display-mode standalone), and in a browser that has signed in to Coquina before (app.js keeps
//     localStorage "coquina.web.signedIn" while someone is signed in);
//   - otherwise the home page, which is plain HTML and needs none of this (without JavaScript it is always the home page).
// Starting the app: <html class="app-mode"> hides the home page, the app's stylesheets and script come out of
// <template id="app-head">, the home page's stylesheet and markup are removed. A visitor who follows a "#/..." link on
// the home page starts the app the same way, without a reload.
(function () {
  var KEY = 'coquina.web.signedIn';
  var APP_PATH = /^\/(share\/?|(family|join)\/[A-Za-z0-9-]{8,9}\/?)$/;

  /** Pure: should this address start the app? [signedIn]: the flag; [standalone]: running as an installed app. */
  function decide(pathname, hash, signedIn, standalone) {
    var path = pathname || '/';
    if (APP_PATH.test(path)) return true;
    if (path !== '/' && path !== '/index.html') return false;
    if (/^#\//.test(hash || '')) return true;
    return Boolean(signedIn || standalone);
  }

  function flag() {
    try { return localStorage.getItem(KEY) === '1'; } catch (e) { return false; }
  }
  function standalone() {
    try { return matchMedia('(display-mode: standalone)').matches || navigator.standalone === true; } catch (e) { return false; }
  }

  var started = false;
  function dropSite() {
    var site = document.getElementById('site');
    if (site) site.remove();
  }
  function start() {
    if (started) return;
    started = true;
    var root = document.documentElement;
    root.classList.add('app-mode');
    document.title = 'Coquina';
    var css = document.getElementById('site-css');
    if (css) css.remove();
    var tpl = document.getElementById('app-head');
    if (tpl && tpl.content) {
      var nodes = tpl.content.children;
      for (var i = 0; i < nodes.length; i++) {
        var n = nodes[i];
        var el;
        if (n.tagName === 'SCRIPT') {
          // A script cloned out of a template must be made afresh to run.
          el = document.createElement('script');
          for (var a = 0; a < n.attributes.length; a++) el.setAttribute(n.attributes[a].name, n.attributes[a].value);
        } else {
          el = document.importNode(n, true);
        }
        document.head.appendChild(el);
      }
    }
    if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', dropSite);
    else dropSite();
  }

  // For tests (test/site.test.js runs this file in a sandbox).
  if (typeof window !== 'undefined') window.__coquinaBoot = { decide: decide, KEY: KEY };

  if (decide(location.pathname, location.hash, flag(), standalone())) start();
  else {
    addEventListener('hashchange', function () {
      if (decide(location.pathname, location.hash, false, false)) start();
    });
  }
})();
