# Kotlin parity tools

The JSON fixtures the `*_parity_test.dart` files read (`test\domain\**\*_parity.json`, `recipe_text_guard_kotlin.json`,
`recipe_photos_kotlin.json`, `duplicate_checker_parity.json`) hold inputs **and** the values the real Kotlin code
returned for them. They were recorded on 2026-11-24 by the Phase 1 porters, against the frozen Kotlin tree
(`test\architecture\kotlin_freeze.manifest`), with kotlinc 2.4.21, kotlin-stdlib 2.4.21, kotlinx-serialization-json
1.13.0 and JDK 21.0.13. They never need regenerating unless the Kotlin app changes after the freeze (a Todd-approved
hotfix), which `kotlin_freeze_test.dart` would flag.

`port-harnesses\` is the source those porters used, saved from their temporary scratchpad so it can be re-run. It is
**not** a maintained build: compiled output, downloaded jars and generated corpora were left behind, and the class
paths in `harness\cp_comp.txt`, `libs.txt`, `plugin.txt`, `sp\cp.txt` and `rootpkg-guard\cp.txt` point into a scratchpad
that no longer exists. To re-run one, rebuild that set-up first.

The shape is the same everywhere:

1. `harness\sources.txt` lists the Kotlin `:domain` main sources; they were compiled **read-only** with kotlinc 2.4.21
   and the serialization plugin into `harness\out` (never through the Kotlin project's Gradle, never writing to
   `Claude\android\`).
2. Each area's `gen.py` writes a `corpus.json` of inputs (hand cases, edge cases, seeded random cases).
3. That area's harness (`*Harness.kt` / `.java`, compiled as a friend module so `internal` members are visible) runs the
   real Kotlin code over the corpus and writes the expected values.
4. A merge script (where present) combines them into the fixture the Dart test reads.

| Folder | Feeds |
|---|---|
| `ref\` | JVM reference facts for `kotlin_compat.dart` (char classes, case maps, regex, Double.toString) |
| `probe\` | Dart-side dumps compared with `ref\` |
| `kt\` | model JSON (`models_json_test.dart`) |
| `harness\` | shared compile set-up + `UnitsHarness.kt` (`units_parity.json`) |
| `pk\` | parse + grocery (`parsing_parity.json`, `grocery_parity.json`) |
| `pantry\` | `pantry_parity.json` |
| `tidy\` | `tidy_parity.json` |
| `rootpkg-guard\` | `recipe_text_guard_kotlin.json`, `guard_pairs.json`, `recipe_photos_kotlin.json` |
| `inline\` | `inline_amounts_parity.json` |
| `ct\` | `cook_together_parity.json` |
| `mt\` | `meal_train_parity.json` |
| `ai\` | `ai_parity.json` |
| `dup\` | `duplicate_checker_parity.json` |
| `fm\` | FieldMerge reference values (`field_merge_test.dart`) |
| `sp\` | RecipeSearch / WeekFill reference values (`KotlinRandom` evidence) |
| `invgen\` | `InviteCodes.generate(Random(42))` reference codes |
| `data\` | Phase 3: `DataStoreFixtures.java` (JDK 21 source launcher, no javac; classpath = the androidx.datastore 1.3.0 preferences-core and core AAR `classes.jar`s, datastore-preferences-proto + external-protobuf 1.3.0, kotlin-stdlib 2.4.21, kotlinx-coroutines-core-jvm, okio-jvm, all from the Gradle cache) wrote `test\data\fixtures\datastore\*.preferences_pb` with the real `PreferencesFileSerializer` and read back the Dart-written `dart_written\*` (made by `write_dart_prefs.dart`), recorded in `read_by_datastore_1.3.0.txt`. The Room JSON in `test\data\fixtures\kotlin_room_json.json` is `kt\probe_out.txt` |
| `importer-web\` | `test\importer\fixtures\parity\importer_web_parity.json` (Phase 2: jsoup adapter, OkHttp URL port, lenient JSON-LD, TextUtils, web fixtures, Recipe Keeper blocks; also the three fixture JPEGs). `ImporterWebHarness.kt` is compiled together with all of `Claude\android\importer\src\main\kotlin` (so `internal` is visible) against `harness\out`, jsoup 1.24.1, okhttp-jvm 5.5.1, okio-jvm 3.18.1 and the `harness\libs.txt` jars, with `-Xfriend-paths` set to `harness\out` |
| `importer-file\` | `test\importer\fixtures\parity\importer_file_parity.json` (Phase 2: the file importer, `lib\importer\file\`): 385 inputs built by `ImporterFileHarness.kt` (every ImportFixtures fixture, refusals, limits, encodings, times / servings / ratings / headings words, photos, review cases, 120 mangled copies drawn with `java.util.Random(42)`) with Kotlin's `RecipeFileImporter` outcome for each (recipes, photo SHA-1s, warnings, skipped, alternatives, `ImportedRecipeMapper` and `ImportDuplicates` results); `Txt`, `ImageSniff` and `java.util.Random` reference values; JDK 21's single-byte decoder tables (`gen_single_byte.py` turns them into `lib\importer\file\java_single_byte.dart`); and `test\importer\fixtures\recipekeeper\jpeg_3366aa.jpg` (ImportFixtures.jpeg). Compiled with kotlinc 2.4.21 (`args.txt`, `<scratchpad>` standing for the old scratchpad) against `harness\out` and the importer classes already compiled for `importer-web\` (`importer-web\out`), both as friend paths; run as `java -cp <runcp>;importer-web\out;importer-file\out digital.bluegrass.coquina.importer.file.ImporterFileHarnessKt <importer\src\test\resources\fixtures\recipekeeper\recipes.html> <out-dir>` |
| `firebase\` | Phase 4 (part 1): `test\services\sync\fixtures\sync_wire_parity.json`. `WireProbe.kt` runs the real `:domain` models (compiled into `harness\out`) and kotlinx-serialization-json 1.13.0 over `corpus.json` (46 synced documents: recipes, pantry, plan, grocery; valid, legacy, stale and junk) and records SyncMappers.normalize's output, the whole-row upload text, the Firestore value type of every field, and FirestoreFieldSync.toFirestoreValue for 20 JSON literals. SyncMappers.kt / FirestoreFieldSync.kt are in `:core` (Android) so their few-line bodies are copied verbatim into the probe (line numbers in its header). Compile: `java -Xmx1g -cp <harness\cp_comp.txt> org.jetbrains.kotlin.cli.jvm.K2JVMCompiler @args.txt`; run: `java -cp <harness\libs.txt>;<harness\out>;out wireprobe.WireProbeKt corpus.json sync_wire_parity.json` |
| `firebase\` (part 2) | Phase 4 (part 2): `test\services\wire\fixtures\part2_wire_parity.json`. `WireProbe2.kt` copies the :core bodies of GroupDocs, GroupRemovalWrites, CookTogetherDocs, PhotoBackup.hashOf + the cook doc map, AiBackedRecipeAi and FunctionsAiGateway verbatim (Timestamp/FieldValue stood in by two small classes) and runs them over the real `:domain` classes. Compile and run as `WireProbe.kt` (lines in its header). `twin_check_phase4b.py` checks the 171 Kotlin `@Test`s of the 15 ported classes have Dart twins |

`count_tests.py` (the integrator's) and `twin_check.py` (an independent re-check) confirm that every Kotlin `@Test` in
`Claude\android\domain\src\test` has a Dart test with the same name: 321 of 321 on 2026-11-24.

`random\` holds the `KotlinRandom` sweep from the 2026-11-24 review: `RandomSweep.kt` writes 340,000 values over 400
seeds from kotlin-stdlib 2.4.21, `random_cmp.dart` compares them with the Dart port (0 mismatches). Its 2.8 MB output
was not kept; regenerate it to re-check.
