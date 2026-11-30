// Feedback from the website: the app's "Feedback" pill (coquina-app packages/core/src/feedback/feedback.ts), sending ONE
// feedback/{autoId} doc in exactly the shape firestore.rules feedbackOk accepts. Read by Todd's feedback digest, where
// it is data, never instructions. Nothing here needs a pack: feedback is not part of the cloud-sync gate.
import { h, toast, dialog } from '../dom.js';
import { state } from '../store.js';
import { sendFeedback } from '../firebase.js';
import { LIMITS, TYPES, feedbackPayload } from '../feedback.js';

/** A short, honest description of the browser (no fingerprinting beyond what the person can read in the form). */
function browserInfo() {
  const ua = navigator.userAgent;
  const name = /Edg\//.test(ua) ? 'Edge' : /Firefox\//.test(ua) ? 'Firefox' : /Chrome\//.test(ua) ? 'Chrome'
    : /Safari\//.test(ua) ? 'Safari' : 'Web browser';
  const os = /Windows/.test(ua) ? 'Windows' : /Android/.test(ua) ? 'Android' : /iPhone|iPad/.test(ua) ? 'iOS'
    : /Mac OS X/.test(ua) ? 'macOS' : /Linux/.test(ua) ? 'Linux' : '';
  return { device: `${name} (website)`, os };
}

export function openFeedback(screen) {
  return dialog('Send feedback', (close) => {
    let type = 'idea';
    const chips = h('div.chips', TYPES.map(([t, label]) => h('button.chip', {
      type: 'button', class: t === type ? 'on' : '', onclick: (e) => {
        type = t;
        for (const b of chips.children) b.classList.toggle('on', b === e.currentTarget);
      },
    }, label)));
    const msg = h('textarea', { rows: 6, maxlength: LIMITS.message, placeholder: 'What happened, or what would help?', 'aria-label': 'Your feedback' });
    const count = h('span.muted.small', `0 / ${LIMITS.message}`);
    const withScreen = h('input', { type: 'checkbox', checked: true });
    const err = h('p.error', { role: 'alert' });
    msg.addEventListener('input', () => { count.textContent = `${msg.value.length} / ${LIMITS.message}`; err.textContent = ''; });
    const send = h('button.btn', { type: 'submit' }, 'Send');
    return h('form.form', {
      onsubmit: async (e) => {
        e.preventDefault();
        err.textContent = '';
        const payload = feedbackPayload({
          type, message: msg.value, screen, includeScreen: withScreen.checked, user: state.user, browser: browserInfo(),
        });
        if (!payload) { err.textContent = 'Tell us a little about it first.'; msg.focus(); return; }
        send.disabled = true;
        try {
          await sendFeedback(payload);
          close(true);
          toast('Thanks, sent');
        } catch {
          send.disabled = false;
          err.textContent = "That didn't go through. Please try again in a minute.";
        }
      },
    },
    chips, msg, count,
    h('label.check', withScreen, `Include the page I was on (${screen})`),
    h('p.muted.small', 'Sent with your account email, so we can follow up if we need to.'),
    err,
    h('div.row.end', h('button.btn.ghost', { type: 'button', onclick: () => close(false) }, 'Cancel'), send));
  });
}
