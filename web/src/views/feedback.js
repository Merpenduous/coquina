// The "Feedback" pill's dialog on the website: the app's Feedback sheet (coquina-app apps/mobile/src/ui/feedback.tsx,
// core packages/core/src/feedback/feedback.ts). Two tabs, "Send feedback" and "Ideas and votes" (views/ideas.js).
// Send: Bug or Idea (the app's two choices; "Other" stays a valid wire value), the message, up to three screenshots
// (private to Todd), then ONE feedback/{autoId} doc in exactly the shape firestore.rules feedbackOk accepts (feedback.js).
// As in the app, what is sent also goes up as a public idea (after the Terms of Use, once), which others see once it
// has been reviewed, unless "Keep this private" is ticked (Todd, 2026-12-04: said before Send, not after; core
// FeedbackPrivacy gives the words and ticks it for a support request). Read by Todd's feedback digest, where it is data, never instructions. Nothing here needs a pack.
import { h, clear, dialog } from '../dom.js';
import { state } from '../store.js';
import { TYPES, feedbackPayload } from '../feedback.js';
import { webBuild } from '../firebase.js';
import { FeedbackLimits, FeedbackMessages, FeedbackPrivacy, FeedbackValidator } from '@coquina/core-src/feedback/feedback';
import { IdeaLimits, IdeaProblem } from '@coquina/core-src/ideas/ideas';
import { FEEDBACK_IMAGES_MAX, sendFeedbackDoc, shrinkImage, uploadFeedbackImages } from '../feedback_remote.js';
import { ideasRemote } from '../ideas_remote.js';
import { posterName } from '../ideas_board.js';
import { ideasBoard } from './ideas.js';
import { ensureTermsAccepted } from './safety.js';
import { forgetMyFeedback } from './your_feedback.js';

/** Todd's change (2026-11-30): Bug or Idea only. */
const TYPE_CHOICES = TYPES.filter(([t]) => t !== 'other');

/** A short, honest description of the browser (no fingerprinting beyond what the person can read in the form). */
function browserInfo() {
  const ua = navigator.userAgent;
  const name = /Edg\//.test(ua) ? 'Edge' : /Firefox\//.test(ua) ? 'Firefox' : /Chrome\//.test(ua) ? 'Chrome'
    : /Safari\//.test(ua) ? 'Safari' : 'Web browser';
  const os = /Windows/.test(ua) ? 'Windows' : /Android/.test(ua) ? 'Android' : /iPhone|iPad/.test(ua) ? 'iOS'
    : /Mac OS X/.test(ua) ? 'macOS' : /Linux/.test(ua) ? 'Linux' : '';
  return { device: `${name} (website)`, os };
}

/** The sent feedback also as a public idea (the app's postAsIdea): the words to show under "Thanks, sent". */
async function postAsIdea(user, message) {
  const notPosted = 'Not posted to the Ideas board';
  const [title, detail] = IdeaLimits.fromText(message);
  const problem = IdeaLimits.problem(title, detail);
  if (problem !== null) return `${notPosted}. ${problem}`;
  if (!(await ensureTermsAccepted(user.uid))) return `${notPosted}.`;
  try {
    await ideasRemote.post(user.uid, posterName(user), title, detail);
    return 'Also posted to the Ideas board. Others see it there once it has been reviewed.';
  } catch (e) {
    return e instanceof IdeaProblem ? `${notPosted}. ${e.message}` : `${notPosted}. Couldn't post that just now.`;
  }
}

/** Opens the Feedback dialog; [screen] = the page it was opened from. [tab] 'ideas' opens on the board. */
export function openFeedback(screen, tab = 'send') {
  const user = state.user;
  let board = null;
  const images = []; // {blob, url}
  const forget = () => { for (const i of images.splice(0)) URL.revokeObjectURL(i.url); };
  return dialog('Feedback', (close) => {
    const sendPane = h('div.feedback-send');
    const ideasPane = h('div.feedback-ideas');
    const tabBtn = (k, label) => h('button.seg-btn', { type: 'button', role: 'tab', id: `fb-tab-${k}`, 'aria-controls': `fb-pane-${k}`, onclick: () => show(k) }, label);
    const tabs = h('div.seg.feedback-tabs', { role: 'tablist' }, tabBtn('send', 'Send feedback'), tabBtn('ideas', 'Ideas and votes'));
    sendPane.id = 'fb-pane-send';
    ideasPane.id = 'fb-pane-ideas';
    sendPane.setAttribute('role', 'tabpanel');
    ideasPane.setAttribute('role', 'tabpanel');

    function show(k) {
      for (const b of tabs.children) {
        const on = b.id === `fb-tab-${k}`;
        b.classList.toggle('on', on);
        b.setAttribute('aria-selected', on ? 'true' : 'false');
      }
      sendPane.hidden = k !== 'send';
      ideasPane.hidden = k !== 'ideas';
      if (k === 'ideas' && !board) {
        board = ideasBoard(user);
        ideasPane.append(board.el);
      }
    }

    buildSend(sendPane, { screen, user, images, onIdeas: () => show('ideas'), close });
    show(tab);
    return h('div.feedback-sheet', tabs, sendPane, ideasPane);
  }).finally(() => { board?.stop(); forget(); });
}

function buildSend(pane, { screen, user, images, onIdeas, close }) {
  let type = 'bug';
  let sending = false;
  const chips = h('div.chips', { role: 'radiogroup', 'aria-label': 'Kind of feedback' }, TYPE_CHOICES.map(([t, label]) => h('button.chip', {
    type: 'button', role: 'radio', class: t === type ? 'on' : '', 'aria-checked': t === type ? 'true' : 'false',
    onclick: (e) => {
      type = t;
      for (const b of chips.children) {
        const on = b === e.currentTarget;
        b.classList.toggle('on', on);
        b.setAttribute('aria-checked', on ? 'true' : 'false');
      }
    },
  }, label)));
  const msg = h('textarea', { rows: 6, placeholder: 'What happened, or what would help?', 'aria-label': 'What happened, or what would help?' });
  const tooLong = h('span.error.small.fb-too-long');
  const count = h('span.muted.small', `0 / ${FeedbackLimits.MESSAGE_MAX}`);
  const err = h('p.error', { role: 'alert' });
  const send = h('button.btn', { type: 'submit', disabled: true }, 'Send');
  const shots = h('div.fb-shots');
  const picker = h('input', { type: 'file', accept: 'image/*', multiple: true, hidden: true, 'aria-hidden': 'true', tabindex: '-1' });

  const refresh = () => {
    const over = msg.value.length > FeedbackLimits.MESSAGE_MAX;
    msg.classList.toggle('invalid', over);
    tooLong.textContent = over ? FeedbackMessages.TOO_LONG : '';
    count.textContent = `${msg.value.length} / ${FeedbackLimits.MESSAGE_MAX}`;
    count.classList.toggle('error', over);
    send.disabled = sending || !FeedbackValidator.isValid(msg.value);
  };
  // null = not touched yet: "Keep this private" follows the text (ticked for a support request), as in the app.
  let privateChoice = null;
  const keepBox = h('input', { type: 'checkbox' });
  const autoNote = h('p.muted.small');
  const drawPrivate = () => {
    const on = FeedbackPrivacy.keepPrivate(privateChoice, msg.value);
    keepBox.checked = on;
    autoNote.textContent = privateChoice === null && on ? FeedbackPrivacy.AUTO_PRIVATE : '';
    autoNote.hidden = autoNote.textContent === '';
  };
  keepBox.addEventListener('change', () => { privateChoice = keepBox.checked; drawPrivate(); });
  drawPrivate();
  msg.addEventListener('input', () => { err.textContent = ''; refresh(); drawPrivate(); });

  let picking = false;
  const drawShots = () => clear(shots,
    images.length ? h('div.fb-thumbs', images.map((img) => h('div.fb-thumb',
      h('img', { src: img.url, alt: 'Attached screenshot' }),
      h('button.fb-thumb-x', {
        type: 'button', 'aria-label': 'Remove this screenshot',
        onclick: () => { images.splice(images.indexOf(img), 1); URL.revokeObjectURL(img.url); drawShots(); },
      }, '×')))) : null,
    images.length < FEEDBACK_IMAGES_MAX ? h('button.link.fb-add', { type: 'button', disabled: picking, onclick: () => picker.click() },
      picking ? 'Adding…' : images.length === 0 ? '+ Add screenshots (up to 3)' : '+ Add another') : null,
    h('p.muted.small', 'Screenshots go to us only. They are never shown on the Ideas board, and are deleted after 90 days.'));
  picker.addEventListener('change', async () => {
    const files = [...picker.files].slice(0, FEEDBACK_IMAGES_MAX - images.length);
    picker.value = '';
    if (!files.length) return;
    picking = true;
    drawShots();
    for (const f of files) {
      const blob = await shrinkImage(f);
      if (blob && images.length < FEEDBACK_IMAGES_MAX) images.push({ blob, url: URL.createObjectURL(blob) });
      else if (!blob) err.textContent = "Couldn't add that picture.";
    }
    picking = false;
    drawShots();
  });
  drawShots();

  async function submit(e) {
    e.preventDefault();
    if (sending || !FeedbackValidator.isValid(msg.value)) return;
    err.textContent = '';
    const payload = feedbackPayload({ type, message: msg.value, screen, includeScreen: true, user, browser: browserInfo(), build: webBuild });
    if (!payload) { err.textContent = FeedbackMessages.EMPTY; msg.focus(); return; }
    sending = true;
    refresh();
    const { ok, id } = await sendFeedbackDoc(payload);
    sending = false;
    if (!ok) { err.textContent = FeedbackMessages.FAILED; refresh(); return; }
    forgetMyFeedback();
    const message = msg.value;
    const keepPrivate = FeedbackPrivacy.keepPrivate(privateChoice, message);
    const imageNote = h('p');
    const postNote = h('p');
    clear(pane,
      h('p.fb-thanks', FeedbackMessages.THANKS),
      h('p.muted', "We read every one. It goes out as soon as you're online."),
      imageNote, postNote,
      h('div.stack.fb-after',
        h('button.btn.ghost', { type: 'button', onclick: onIdeas }, 'See ideas and vote'),
        h('button.btn', { type: 'button', onclick: () => close(true) }, 'Done')));
    const shotsToSend = images.map((i) => i.blob);
    if (id && shotsToSend.length) {
      const total = shotsToSend.length;
      imageNote.textContent = `Sending ${total === 1 ? 'the screenshot' : `${total} screenshots`}…`;
      uploadFeedbackImages(user.uid, id, shotsToSend).then(
        (n) => { imageNote.textContent = n === total ? (total === 1 ? 'Screenshot sent.' : 'Screenshots sent.') : n === 0 ? "Couldn't send the screenshots. Check your connection." : `Sent ${n} of ${total} screenshots.`; },
        () => { imageNote.textContent = "Couldn't send the screenshots. Check your connection."; });
    }
    if (keepPrivate) { postNote.textContent = FeedbackPrivacy.KEPT_PRIVATE; return; }
    let note;
    try {
      note = await postAsIdea(user, message);
    } catch {
      note = "Not posted to the Ideas board. Couldn't post that just now.";
    }
    postNote.textContent = note;
  }

  clear(pane, h('form.form', { onsubmit: submit },
    chips, msg,
    h('div.fb-counter', tooLong, count),
    shots, picker,
    h('p.small.fb-public', FeedbackPrivacy.NOTICE),
    h('label.check.fb-private', keepBox, ' ', FeedbackPrivacy.KEEP_PRIVATE),
    autoNote,
    h('p.muted.small', 'We also send the page you were on, your browser and your account.'),
    err,
    h('div.row.end', h('button.btn.ghost', { type: 'button', onclick: () => close(false) }, 'Cancel'), send)));
}
