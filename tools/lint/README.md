# Lint (audit item 13, 2026-12-01)

ESLint for firebase/ (functions and tests), with its own package.json and lock.

    npm ci --prefix tools/lint
    npx --prefix tools/lint eslint -c tools/lint/eslint.config.mjs firebase

Relaxed start: recommended rules; the five rules existing code breaks are warnings (44 on 2026-12-01, 0 errors).
CI fails on errors only. Tighten one rule at a time.
