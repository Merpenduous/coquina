// Todd's change (app 1.0.11): learned import formats. A mapping is declarative (field names, dot paths, column names,
// regular expressions): the app runs it, nothing here does. This file only checks its shape before saveImportFormat
// stores it in importFormats/{id}, so a bad client cannot store junk that every phone would then try.
'use strict';

const crypto = require('node:crypto');

const CONTAINERS = ['json', 'jsonl', 'csv', 'text'];
const FIELDS = ['title', 'ingredients', 'steps', 'servings', 'totalMinutes', 'tags', 'photo', 'sourceUrl'];

function shortStr(v, max) {
  return typeof v === 'string' && v.length <= max ? v : null;
}

// Security review (1.0.38): every phone that imports a matching file runs these patterns, so one that can take
// forever (catastrophic backtracking: a repeated group that itself repeats, like (a+)+ or (\w*)*, or a backreference)
// would hang the import for everyone. Such patterns are refused; the formats the app learns never need them.
const NESTED_REPEAT = /\((?:[^()\\]|\\.)*[+*}](?:[^()\\]|\\.)*\)\s*[+*{]/;
const BACKREF = /\\[1-9]|\\k</;

function regexOk(src) {
  if (src === '') return true;
  if (src.length > 200) return false;
  if (NESTED_REPEAT.test(src) || BACKREF.test(src)) return false;
  try { new RegExp(src); return true; } catch (e) { return false; }
}

/** The mapping with only the known keys, or null when anything is off. */
function cleanMapping(m) {
  if (!m || typeof m !== 'object' || Array.isArray(m)) return null;
  const formatName = shortStr(m.formatName, 40);
  const container = CONTAINERS.includes(m.container) ? m.container : null;
  if (!formatName || !formatName.trim() || !container) return null;
  const extensions = Array.isArray(m.extensions) ? m.extensions : [];
  const mustContain = Array.isArray(m.mustContain) ? m.mustContain : [];
  if (extensions.length > 4 || extensions.some((e) => !/^[a-z0-9]{1,10}$/.test(String(e)))) return null;
  if (mustContain.length < 1 || mustContain.length > 4) return null;
  if (mustContain.some((s) => typeof s !== 'string' || s.length < 2 || s.length > 60)) return null;
  const fields = {};
  const f = m.fields && typeof m.fields === 'object' ? m.fields : {};
  for (const k of FIELDS) {
    const v = f[k] == null ? '' : shortStr(f[k], 80);
    if (v == null) return null;
    fields[k] = v;
  }
  if (!fields.title || (!fields.ingredients && container !== 'text')) return null;
  const out = {
    formatName: formatName.trim(),
    container,
    extensions: extensions.map(String),
    mustContain: mustContain.map(String),
    recordsPath: shortStr(m.recordsPath == null ? '' : m.recordsPath, 80),
    delimiter: [',', ';', '\t', ''].includes(m.delimiter == null ? '' : m.delimiter) ? (m.delimiter || '') : null,
    recordStart: shortStr(m.recordStart == null ? '' : m.recordStart, 200),
    ingredientsHeading: shortStr(m.ingredientsHeading == null ? '' : m.ingredientsHeading, 200),
    stepsHeading: shortStr(m.stepsHeading == null ? '' : m.stepsHeading, 200),
    ingredientSplit: shortStr(m.ingredientSplit == null ? '' : m.ingredientSplit, 10),
    stepSplit: shortStr(m.stepSplit == null ? '' : m.stepSplit, 10),
    fields,
    version: 1,
  };
  if (Object.values(out).some((v) => v === null)) return null;
  if (![out.recordStart, out.ingredientsHeading, out.stepsHeading].every(regexOk)) return null;
  if (container === 'text' && (!out.recordStart || !out.ingredientsHeading)) return null;
  if (container === 'text' && !regexOk(fields.title)) return null;
  return out;
}

/** One document per format: the same format learned twice lands on the same id. */
function formatId(m) {
  const key = [m.container, m.extensions.slice().sort().join(','), m.mustContain.slice().sort().join('|')].join('#');
  return crypto.createHash('sha256').update(key).digest('hex').slice(0, 24);
}

module.exports = { cleanMapping, formatId, regexOk, CONTAINERS, FIELDS };
