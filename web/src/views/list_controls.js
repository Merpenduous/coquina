// The one search + Sort + Filters control the list pages share, as in the app (coquina-app apps/mobile/src/ui/
// listControls.tsx; Todd 2026-12-02: "recipes, plan, and pantry should all behave identically (just different
// locations)"). Recipes had it first (recipe_filters.js: the search box, the Filters button with its count, the panel
// with Clear all, the count line with the sort); Pantry's sort pills and the List's store pills folded into the same
// control. The words are the app's core (packages/core/src/misc/listControls.ts), so both say the same.
//
// Layout, top to bottom, inside one .finder block: the text box (search, or the List's add box), the control row
// (Filters or the Store choice, then the page's own extras), the Filters panel while open, and the count line (how many,
// then the Sort choice, then the page's own buttons).
import { h } from '../dom.js';
import { ControlWords } from '@coquina/core-src/misc/listControls';

export { ControlWords };

/** A pick-one-or-more chip (aria-pressed says whether it is on). */
export const chip = (label, on, onclick) => h('button.chip', { type: 'button', class: on ? 'on' : '', 'aria-pressed': on ? 'true' : 'false', onclick }, label);

/** The Filters button: opens and closes the panel; the badge counts what is on. */
export function filtersButton({ count, open, onToggle }) {
  return h('button.chip.filters-btn', {
    type: 'button', class: open ? 'on' : '', 'aria-expanded': open ? 'true' : 'false',
    'aria-label': ControlWords.filtersButton(count),
    onclick: onToggle,
  }, ControlWords.filters, count ? h('span.badge', String(count)) : null);
}

/**
 * A Filters section: its heading folds it ("CATEGORY · 2" says how many are on, folded or not). [folded] / [onFold]
 * hold the fold; [chips]: chip nodes (class "on" when picked); [empty]: the words when there are none.
 */
export function filterSection({ title, chips, empty = 'Nothing to pick yet', folded = false, onFold }) {
  const on = chips.filter((c) => c.classList.contains('on')).length;
  return h('div.fsec',
    h('button.fsec-head', {
      type: 'button', 'aria-expanded': folded ? 'false' : 'true', 'aria-label': ControlWords.sectionLabel(title, on),
      onclick: onFold,
    }, h('span', ControlWords.sectionHead(title, on)), h('span.caret', { 'aria-hidden': 'true' }, folded ? '▸' : '▾')),
    folded ? null : (chips.length ? h('div.chips.small', chips) : h('p.muted.small', empty)));
}

/** The Filters panel: "Filters" and Clear all (shown while anything is on), then the sections. */
export function filterPanel({ showClear, onClear, sections }) {
  return h('div.fpanel', { role: 'region', 'aria-label': ControlWords.filters },
    h('div.fpanel-head', h('strong', ControlWords.filters), h('span.spacer'),
      showClear ? h('button.btn.ghost.small', { type: 'button', onclick: onClear }, ControlWords.clearAll) : null),
    ...sections.filter(Boolean));
}

/** A one-of choice as the browser's own drop-down (Sort, the List's Store): options are [value, label] pairs. The value
 *  '' stands for null. */
export function choiceSelect({ label, options, value, onChange, cls = '' }) {
  return h(`select.small${cls ? `.${cls}` : ''}`, {
    'aria-label': label,
    onchange: (e) => onChange(e.target.value),
  }, options.map(([v, l]) => h('option', { value: v ?? '', selected: (value ?? '') === (v ?? '') ? true : null }, l)));
}

/** The Sort choice on the count line. */
export const sortSelect = ({ options, value, onChange }) => choiceSelect({ label: 'Sort', options, value, onChange });

/** The control row under the text box: the Filters button or the Store choice first, then the page's extras. */
export const controlRow = (...nodes) => h('div.finder-row', ...nodes.flat().filter(Boolean));

/** The count line: how many show, then the Sort choice and the page's own buttons at the right. */
export const countLine = (text, ...nodes) => h('div.finder-count', h('span.muted.small', text), h('span.spacer'), ...nodes.flat().filter(Boolean));
