// Several items pasted at once (bug hunt p4, 2026-12-03): the phone app's core grocery/pastedLines.ts (PastedLines),
// written out here until coquina-core.ref moves past it (then import '@coquina/core-src/grocery/pastedLines'). Both
// give the answers in test/fixtures/pasted_lines_golden.json, a byte-identical copy of the core's.
//
// A pasted list became ONE item holding every line (19 lines under one checkbox). Each line is its own item now,
// without the bullet or number it was pasted with; empty lines go. More than CONFIRM_OVER lines asks first.

// Kotlin's trim() (the core's kotlinTrim): its whitespace, at both ends.
const WS = '\\t\\n\\u000b\\f\\r\\u001c-\\u0020\\u00a0\\u1680\\u2000-\\u200a\\u2028\\u2029\\u202f\\u205f\\u3000';
const TRIM = new RegExp(`^[${WS}]+|[${WS}]+$`, 'g');
const trim = (s) => s.replace(TRIM, '');
const LINE_BREAK = new RegExp('\\r\\n|[\\r\\n\\u2028\\u2029\\u0085]');

export const PastedLines = Object.freeze({
  CONFIRM_OVER: 3,

  /** text's items, one per line: trimmed, bullets and list numbers taken off, empty ones dropped. */
  split(text) {
    const out = [];
    for (const line of String(text ?? '').split(LINE_BREAK)) {
      let l = trim(line);
      for (let i = 0; i < 3; i++) {
        const before = l;
        l = l
          .replace(/^[•·◦▪▫‣⁃●○■□☐☑☒✓✔➤►▸→]\s*/u, '')
          .replace(/^[-*+–—](?:\s+|$)/u, '')
          .replace(/^\[[ xX✓✔]?\]\s*/u, '')
          .replace(/^\(?\d{1,3}[.)]\s+/u, '');
        l = trim(l);
        if (l === before) break;
      }
      if (l !== '') out.push(l);
    }
    return out;
  },

  needsConfirm: (lines) => lines.length > PastedLines.CONFIRM_OVER,
  confirmTitle: (n) => `Add ${n} items?`,
  confirmBody: (lines) => {
    const shown = lines.slice(0, 3).join(', ');
    return lines.length > 3 ? `${shown} and ${lines.length - 3} more` : shown;
  },
  confirmButton: (n) => `Add ${n}`,
});

/** What a paste into a one-line box would make, or null when it is one line (let the browser paste it). A browser's
 *  one-line box drops line breaks, so the list is read from the clipboard text itself, with what was typed around the
 *  selection kept on the first and last lines. */
export function pastedLinesOf(input, clipboardText) {
  const text = String(clipboardText ?? '');
  if (!LINE_BREAK.test(text)) return null;
  const v = String(input?.value ?? '');
  const start = typeof input?.selectionStart === 'number' ? input.selectionStart : v.length;
  const end = typeof input?.selectionEnd === 'number' ? input.selectionEnd : v.length;
  const lines = PastedLines.split(v.slice(0, start) + text + v.slice(end));
  return lines.length > 1 ? lines : null;
}
