// Kroger sign-in callback (app 1.0.45). Kroger sends the person here after they approve Coquina:
//   /kroger/callback?code=...&state=...      (or ?error=access_denied when they said no)
// This page does nothing with the code itself: it hands it straight back to the app as coquina://kroger/callback with
// the same query, and the app swaps it for tokens through the krogerToken function (the secret stays on the server).
// Served by coquina.cooking (web/; coquina.classical.coffee hands it on from there, web/legacy/) and recipe-14bb2.web.app (hosting/); no inline script, so the web's
// Content-Security-Policy (script-src 'self') allows it.
(function () {
  var q = new URLSearchParams(location.search);
  var code = q.get('code') || '';
  var state = q.get('state') || '';
  var error = q.get('error') || '';
  var ok = /^[A-Za-z0-9._~\-]{1,2048}$/.test(code) && /^[A-Za-z0-9._~\-]{1,200}$/.test(state);
  var out = new URLSearchParams();
  if (ok) { out.set('code', code); out.set('state', state); } else { out.set('error', error || 'missing'); if (state) out.set('state', state.slice(0, 200)); }
  var appLink = 'coquina://kroger/callback?' + out.toString();
  // The code is in this page's address: take it out of the history once read (a back press must not replay it).
  try { history.replaceState(null, '', location.pathname); } catch (e) { /* old browser */ }
  // The website (2026-11-30) signs in from its own address (coquina.cooking; a tab still on coquina.classical.coffee uses that): its states start with "web-". Hand the answer
  // to the website's tab on this same origin (BroadcastChannel; nothing leaves the browser) instead of the phone app.
  if (state.indexOf('web-') === 0) {
    var msg = ok ? { kroger: 'callback', code: code, state: state } : { kroger: 'callback', error: error || 'missing', state: state };
    try { var ch = new BroadcastChannel('coquina-kroger'); ch.postMessage(msg); ch.close(); } catch (e) { /* very old browser */ }
    var web = document.getElementById('web');
    if (web) {
      web.hidden = false;
      web.querySelector('p').textContent = ok ? 'Kroger said yes. You can close this tab: Coquina finishes connecting in your other tab.'
        : "Kroger didn't connect. Close this tab and try again from your grocery list.";
    }
    setTimeout(function () { try { window.close(); } catch (e) { /* not ours to close */ } }, 600);
    return;
  }
  document.getElementById(ok ? 'ok' : 'bad').hidden = false;
  var a = document.getElementById(ok ? 'open' : 'back');
  a.setAttribute('href', appLink);
  if (ok) setTimeout(function () { location.href = appLink; }, 200);
})();
