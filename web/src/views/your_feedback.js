// Account > "Your feedback": what the person sent and where it stands (Received, Closed, Shipped in 1.0.x), newest
// first: the app's YourFeedbackSection (coquina-app apps/mobile/src/ui/feedback.tsx; core MyFeedbacks and
// FeedbackStatusText). The rules let a signed-in person read only their own feedback docs. Their text goes in as text.
import { h } from '../dom.js';
import { changed } from '../store.js';
import { FeedbackStatusText, MyFeedbacks } from '@coquina/core-src/feedback/feedback';
import { myFeedbackDocs } from '../feedback_remote.js';

const FRESH_MS = 60 * 1000;
/** value: undefined = not read yet, null = can't be read, else the list (newest first). */
const cache = { uid: null, value: undefined, at: 0, busy: false };

/** Read again on the next Account visit (just sent one). */
export function forgetMyFeedback() {
  cache.at = 0;
}

function refresh(uid) {
  if (cache.busy) return;
  if (cache.uid === uid && Date.now() - cache.at < FRESH_MS) return;
  if (cache.uid !== uid) Object.assign(cache, { uid, value: undefined });
  cache.busy = true;
  myFeedbackDocs(uid).then((docs) => {
    if (cache.uid !== uid) return;
    cache.value = docs === null ? null : MyFeedbacks.newestFirst(docs.map((d) => MyFeedbacks.fromFields(d.id, d.fields, d.createdAt)));
  }).finally(() => {
    cache.busy = false;
    cache.at = Date.now();
    changed();
  });
}

/** The Account panel (nothing until the first read answers, as the app). */
export function yourFeedbackPanel(uid) {
  refresh(uid);
  const mine = cache.uid === uid ? cache.value : undefined;
  if (mine === undefined) return null;
  return h('section.panel.your-feedback',
    h('h2', FeedbackStatusText.HEADING),
    mine === null ? h('p.muted', FeedbackStatusText.UNAVAILABLE)
      : mine.length === 0 ? h('p.muted', FeedbackStatusText.NONE)
        : h('ul.fb-mine', mine.map((f) => {
          const label = MyFeedbacks.statusLabel(f);
          const snippet = MyFeedbacks.snippet(f);
          return h('li.fb-mine-row',
            h('span.fb-mine-text', snippet === '' ? '(no text)' : snippet),
            h('span.fb-chip', { class: label.startsWith('Shipped') ? 'shipped' : '' }, label));
        })));
}
