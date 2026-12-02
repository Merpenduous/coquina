// The website's update prompts (update_gate.js decides; this draws). Same words as the app's UpdateGate:
//  - recommended: a sheet with Reload and Not now (Esc and a click outside are Not now);
//  - required: a sheet over a solid backdrop that nothing closes; only Reload. Nothing saved is touched.
import { h } from '../dom.js';
import { WORDS } from '../update_gate.js';

let open = null;

/** update_gate.js's show(need, cfg, onLater). */
export function showUpdatePrompt(need, cfg, onLater) {
  if (open) {
    open.close();
    open.remove();
    open = null;
  }
  if (need !== 'recommended' && need !== 'required') return;
  const required = need === 'required';
  const later = () => {
    if (!open) return;
    open.close();
    open.remove();
    open = null;
    onLater();
  };
  const d = h('dialog.sheet.update-gate', { class: required ? 'required' : '', 'aria-labelledby': 'update-gate-title' });
  d.addEventListener('cancel', (e) => {
    e.preventDefault();
    if (!required) later();
  });
  if (!required) d.addEventListener('click', (e) => { if (e.target === d) later(); });
  const message = cfg && cfg.message;
  d.append(h('div.sheet-body',
    h('h2#update-gate-title', required ? WORDS.requiredTitle : WORDS.readyTitle),
    message ? h('p', message) : null,
    h('p.muted', required ? WORDS.webRequiredBody : WORDS.webReadyBody),
    h('div.row.end',
      required ? null : h('button.btn.ghost', { type: 'button', onclick: later }, WORDS.later),
      h('button.btn', { type: 'button', autofocus: true, onclick: () => location.reload() }, WORDS.reload))));
  document.body.append(d);
  d.showModal();
  open = d;
}
