# lib layout

| Folder | Holds | Ported from (Kotlin) | Rule |
|---|---|---|---|
| `domain/` | Pure logic: models, ingredient parser, fractions/scaling/units, timers, grocery merge, pantry, Simplifier, InlineAmounts, tidy rules, search, plan, FieldMerge | `:domain` | **Pure Dart.** No `package:flutter`, no `dart:ui` (checked by `test/architecture/pure_dart_test.dart`) |
| `importer/` | Web extractors, file formats, safe zip, work budget | `:importer` | **Pure Dart**, same check. Runs in an isolate |
| `data/` | drift database (Room v6 schema), repositories, settings, Kotlin-data migration | `:core` data | May use Flutter plugins |
| `services/` | Firebase (auth, sync, groups, Cook Together, AI gateway, photos), timers, background work | `:core` | May use Flutter plugins |
| `design/` | Colours, type scale, spacing, theme, shared components | `:core` designsystem | Values must match the Kotlin files (parity tests) |
| `features/<area>/` | Screens: recipes, plan, pantry, list, groups, cooking, add, tidy, account | `:app` | |

Phase 1 fills `domain/`, Phase 2 `importer/`, Phase 3 `data/`, Phase 4 `services/`, Phase 5 `features/`.
See `../HANDOVER.md`.
