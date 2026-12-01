// ESLint for the Cloud Functions and their tests (audit item 13, 2026-12-01). Run from the repo root: see README.md.
// A relaxed start: the recommended rules, with the ones existing code breaks set to "warn" so CI fails on new errors only.
import js from '@eslint/js';
import globals from 'globals';

export default [
  { ignores: ['**/node_modules/**', 'web/**', 'hosting/**', 'docs/**'] },
  js.configs.recommended,
  {
    files: ['**/*.js'],
    languageOptions: { sourceType: 'commonjs', ecmaVersion: 'latest', globals: { ...globals.node } },
    // Broken by existing code on 2026-12-01: warnings until each is cleaned up.
    rules: { 'no-unused-vars': 'warn', 'no-useless-assignment': 'warn', 'no-irregular-whitespace': 'warn', 'no-regex-spaces': 'warn', 'no-control-regex': 'warn' },
  },
];
