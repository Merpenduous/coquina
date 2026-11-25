# Porting rules for lib/domain (Phase 1)

Source of truth: the Kotlin module `Recipe\Claude\android\domain\` (READ ONLY, never edit it):
`src\main\kotlin\digital\bluegrass\coquina\domain\<pkg>\*.kt` and its tests under `src\test\kotlin\...\<pkg>\`.
Background and traps: `Recipe\.claude\notes\flutter-port-orientation-2026-11-24.md` (grep "## domain", "## sync",
"## importer"; it is large). Old Kotlin phones and new Dart phones share Firestore documents and local JSON, so
**behaviour must be identical, not just similar.**

## Layout and names

- Kotlin `domain/<pkg>/FooBar.kt` -> `lib/domain/<pkg>/foo_bar.dart`. Root-package files -> `lib/domain/<snake>.dart`.
- Tests: Kotlin `FooBarTest.kt` -> `test/domain/<pkg>/foo_bar_test.dart`. Import `package:test/test.dart` (NOT
  flutter_test) and `package:coquina/domain/...`, so `dart test test/domain` runs them on the plain VM.
- **Keep Kotlin names** for classes, functions, parameters and fields. Kotlin `object Foo { fun bar() }` ->
  `abstract final class Foo { static ... bar() }`. Top-level functions stay top-level. Kotlin `internal` -> public
  with `@visibleForTesting` (package:meta) when tests use it, otherwise public.
- Two different Kotlin `MealSlot` types: `model.MealSlot` (enum) stays `MealSlot`; `mealtrain.MealSlot` (data class)
  becomes `MealTrainSlot`.
- **Enums**: Dart constants are lowerCamelCase, and every enum that is serialized carries its exact Kotlin name:
  `enum MeasureUnit { cup('CUP'), ...; const MeasureUnit(this.wire); final String wire; }` plus a `fromWire`
  lookup that returns null (or the Kotlin fallback) for unknown names. Never serialize `.name`.
- Data classes -> immutable classes: final fields, const constructors where possible, `copyWith`, value `==` and
  `hashCode` (lists/sets/maps compared deeply with package:collection), Kotlin default parameter values as Dart
  defaults.
- Kotlin `const val` and companion constants in SCREAMING_CAPS -> lowerCamel (`FeedbackLimits.MESSAGE_MAX` ->
  `FeedbackLimits.messageMax`); the Dart lints refuse SCREAMING_CAPS.
- Nested Kotlin types are named Outer + Inner, flat: `sealed interface X { data object A; data class B(..) }` ->
  `sealed class X` with subclasses `XA`, `XB` (`GroupResult.Ok` -> `GroupResultOk`, `DuplicateMatch.Reason` ->
  `DuplicateMatchReason`, `DuplicateChecker.Print` -> `DuplicateCheckerPrint`). A data object has a const constructor
  (or a `static const` on the parent, `RecipeFilter.favorites`), compares equal to every instance of its type and
  prints its simple name ('Favorites'); a data class prints Kotlin's form ('Tag(name=x)').
- Kotlin `object X : SomeInterface` -> `final class X implements SomeInterface` with a const constructor and
  `static const X instance`.
- `require(..)` failures throw `ArgumentError` (IllegalArgumentException), `check(..)` and `error(..)` throw
  `StateError`, `getValue` on a missing key throws `StateError` (NoSuchElementException).
- Kotlin names that are Dart reserved words get a suffix: `Ids.new()` -> `Ids.newId()` (lib/domain/misc.dart).
- Kotlin default arguments of functions: optional positional when every Kotlin caller passes them positionally
  (units, parse, grocery, cooking: `IngredientFormatter.display(ing, factor, system)`), otherwise named (pantry,
  mealtrain: `MealTrainLogic.claim(train, slots, day, volunteer, now: now, today: today)`). Constructor defaults
  are always named (see the model rule under JSON). Check the existing port's signature before calling it.
- Only `lib/domain/kotlin_compat.dart`, `lib/domain/kotlinx_json.dart` (kotlinx `JsonElement`) and the model package
  may be imported by everything. A package imports only the packages its Kotlin file imports. No Flutter, no dart:ui
  (test/architecture/pure_dart_test.dart enforces it).

## JSON (a stored and synced contract)

- @Serializable models get `Map<String, Object?> toJson({bool encodeDefaults = false})` and
  `factory X.fromJson(Map<String, Object?> json)`. Room stores JSON with encodeDefaults=false (keys equal to their
  default are omitted); sync writes encodeDefaults=true with explicit nulls. fromJson applies **every Kotlin
  default exactly** (e.g. Ingredient.name defaults to raw), ignores unknown keys, and copies Kotlin's lenient rules
  (unknown course names dropped; unknown plan course -> null). Kotlin Int/Long fields are Dart `int` and must be
  written as int; Double fields are `double` (write 1.0, never 1; read num.toDouble()).
- encodeDefaults=false omits a key when it equals its default; for a **Double** default the plugin compares with
  `Double.compare`, so use `kotlinDoubleEquals` (-0.0 is not 0.0; see PantryItem.fraction).

## Accepted deviations (Phase 1 review, 2026-11-24)

The review (10 units, every finding reproduced on both sides and challenged; 46 confirmed) left these differences in
place on purpose. Anything not listed here, or in the trap table and `kotlin_compat API` notes below, is a bug.

**Deliberate fixes of Kotlin slips** (Flutter behaves better than the frozen Kotlin app):
- `MeijerSearch.queryFor` turns U+00A0 into a space first, as the Kotlin line meant (its two "spaces" were both
  U+0020). Search-URL only, never stored or synced.

**Kotlin bugs mirrored for now** (decide when the screen that triggers them is ported):
- `RecipeNumbers.of/same` throw on number words spelled with Turkish İ/ı ("FİVE"), as Kotlin does. The Flutter
  TidyAi / AI tidy view model must catch `Object` around ask/parse and keep the results already gathered; consider
  `Refused('number')` there instead of mirroring the run-wide failure.
- Kotlin's `IngredientParser.parse` and other long-text regex entry points can throw StackOverflowError on the JVM
  for very long repetitive input; Dart's regex does not recurse that way and returns a result. Not mirrored.
- `GroceryMerger.keyOf` keeps Kotlin's no-NBSP-folding behaviour: the key is persisted and synced, so it must match
  Kotlin-era data.

**Data reading** (Kotlin never writes these forms):
- kotlinx reads a whole-valued exponent literal for Int/Long (`1e3`, `"1e3"`, `10e-1`), on its tree path a
  space-padded quoted int (`" 4"`), and Room-text `-0` as -0.0. Dart refuses the first two and reads +0.0, because
  `jsonDecode` cannot see the raw literal.
- A quoted boolean folds ASCII case (`"TRUE"`) as on kotlinx's streaming path; its tree path also folds `"falſe"`,
  which Dart refuses.
- `kotlinx_json.parseToJsonElement` and `AiJson.parseObject` (tidy) are two ports of kotlinx's parser and disagree on
  some malformed inputs. Unify them when Phase 2/4 ports SyncMappers or the AI gateway.
- `LocalDate.parse` is looser than Java's ISO_LOCAL_DATE (accepts a leading '+' and 5-digit years). No caller parses
  user text with it.

**Unicode and platform** (rare text, no stored-data impact found):
- Dart's tables are Unicode 16 (char classes) and 18 (unorm_dart NFD); JDK 21 is 15.0. Eight BMP letters, U+0897 and
  some supplementary ranges classify differently; unorm_dart wrongly decomposes U+D7A4 (one past Hangul).
- Final sigma: `kotlinLowercase` uses the Unicode Final_Sigma rule; JDK 21 uses its word BreakIterator, so they differ
  next to a hyphen, colon, middle dot, U+2019, digit or underscore ("ΑΣ-Α"). Android libcore uses yet another rule.
- The ignore-case helpers compare UTF-16 units; JDK 16+ `regionMatches` also folds supplementary letters (Deseret).
- `JavaRegex.wordBoundary` differs from Java `\b` next to supplementary letters and combining marks after them.
- Java `.`, `[^..]`, `\S`, `\W` consume a whole surrogate pair; non-unicode Dart regexes see two units.
- `substringBeforeLast/AfterLast("")` differ from Kotlin for an empty delimiter. No caller passes one.
- `RecipePhotos.fileOf` turns %ED%A0..%ED%BF (UTF-8-encoded surrogates) into more U+FFFD than java.net.URI.
- The parity target is JDK 21. The shipped Kotlin app ran on Android ART (ICU regex, pre-JDK-19 `Double.toString`),
  so a handful of edge strings may have printed or matched differently on Kotlin phones.

## Kotlin/JVM behaviour that Dart does differently (use kotlin_compat.dart, which Wave 0 writes)

| Kotlin | Dart trap | Use |
|---|---|---|
| `sortedBy`, `sortedWith` are stable | `List.sort` is NOT stable | `mergeSort` (package:collection) or a compat stable sort |
| `Regex(p, RegexOption.IGNORE_CASE)` | the JVM adds UNICODE_CASE: an ASCII letter also matches ſ (s), the Kelvin sign (k), İ/ı (i), and é matches É; no Dart flag gives that set | spell letters with `JavaRegex.ignoreCase(..)` / `JavaRegex.ignoreCaseLetter` and match case-sensitively (see "Other regex traps") |
| `Regex("(?i)...")` (inline, no `u`) | no inline flags; Java folds ASCII only here | `RegExp(..., caseSensitive: false)` without `unicode`, ASCII pattern letters only; `\p{L}` needs `unicode: true` |
| Java lookbehind `(?<=\p{L})` | Java looks back ONE UTF-16 char, so a supplementary letter before the position never counts; a Dart unicode lookbehind reads the whole code point | look back at a BMP-only class, or test the code unit (see `CleanUpLogic._dropApostrophes`) |
| `runCatching {}`, `catch (e: Exception)` | they catch IllegalArgumentException, NumberFormatException, IndexOutOfBounds; the Dart equivalents (`ArgumentError`, `RangeError`, `StateError`, compat helpers on NaN) are Errors, which `on Exception` misses | `on Object` / `catch (_)` where Kotlin catches around number, string or units code (IngredientParser.parse, InlineAmounts, CookTogether) |
| kotlinx `JsonElement`, `JsonPrimitive(x)`, `JsonNull`, `JsonObject`, `JsonArray` | plain Dart values compare 1 == 1.0 and 0.0 == -0.0 and print doubles the Dart way | `lib/domain/kotlinx_json.dart`: `JsonPrimitive(x)` is a factory, `JsonNull.instance` replaces the object (never `== JsonNull`), a JsonObject is not a Map (decode with `Model.fromJson(obj.toDart())`), `booleanOrNull` ignores case, `toString()` is kotlinx's exact text |
| `Json.parseToJsonElement(text)` (lenient literals) | `jsonDecode` refuses unquoted literals kotlinx accepts | `AiJson.parseObject` in lib/domain/tidy/organize.dart is the only port so far (tidy is the only :domain user); move it next to kotlinx_json.dart when core needs it |
| `s.toLongOrNull()`, `s.toIntOrNull()` | `int.tryParse` trims whitespace, reads `0x` hex and refuses Unicode digits; Kotlin accepts any Nd digit and a leading '+' | `kotlinToLongOrNull(s)`, `kotlinToIntOrNull(s)` |
| Java `\s` is ASCII only | Dart `\s` also matches Unicode spaces | spell the class out (compat constant) |
| `Char.isLetter/isDigit/isLetterOrDigit/isWhitespace/isUpperCase` (Unicode) | none | compat helpers |
| `String.take(n)`, `drop`, `substring` beyond length | `substring` throws | compat `take`/`drop` |
| `Double.toString()` (`1.0E7`, `1.0E-4`) | `10000000.0`, `0.0001` | compat `kotlinDoubleToString` |
| `BigDecimal.valueOf(d).setScale(n, HALF_UP)` | `toStringAsFixed` rounds the binary value | compat decimal rounding on the shortest decimal string |
| `roundToInt`, `roundToLong`, `Math.round` (half up) | `round()` is half away from zero | same for positives; compat for negatives |
| `String.hashCode` (Java, 32-bit) | Dart hash differs per run | compat `javaStringHash` |
| `Int` overflow wraps at 32 bits | Dart int is 64-bit | `toSigned(32)` where Kotlin relies on it |
| `java.text.Normalizer` NFD | none | the normalization package Wave 0 adds |
| `LocalDate.toEpochDay` | DST shifts local midnights | compute from `DateTime.utc(y, m, d)` |
| `HashMap`/`HashSet` iteration order | Dart default maps are insertion-ordered | if Kotlin output order depends on hash order, say so in your report |
| `kotlin.random.Random(seed)` | different generator | compat `KotlinRandom` (verified 2026-11-24: 340,000 values over 400 seeds, 0 mismatches; `KotlinRandom.ofLong` for a Long seed) |
| coroutines `StateFlow`, `delay`, `Mutex` | | Dart `Stream`/compat state holder, `Future.delayed`, a simple async lock |

## Tests

- Port **every** `@Test` of the Kotlin test classes for your files: same name (lowerCamel), same inputs, same
  expected values. Kotlin tests that loop over input lists stay loops. Count them: your report must give Kotlin vs
  Dart test counts per class.
- Timing tests (e.g. PantrySpeedTest) become generous benchmarks, not parity tests.
- Never weaken an expected value to make a test pass. If Dart cannot match Kotlin, leave the test failing or
  `skip: 'reason'`, and report it.
- Run tests only through the shared lock (one run at a time on this PC):
  `powershell -File tools\test-locked.ps1 flutter test test/domain/<pkg>` and
  `powershell -File tools\test-locked.ps1 flutter analyze lib/domain test/domain` (must be clean for your files).
  Never run Gradle, `flutter build`, or anything in the Kotlin tree.

## kotlin_compat API

`import 'package:coquina/domain/kotlin_compat.dart';` (or `'../kotlin_compat.dart'`). Reference values in
`test/domain/kotlin_compat_test.dart` come from kotlin-stdlib 2.4.21 / kotlinx-serialization 1.13.0 on JDK 21, the JVM the
Kotlin tests run on. Plain-VM backstop: `powershell -File tools\test-locked.ps1 dart test test/domain`.

**Collections and sorting** (Kotlin sorts are stable; Dart `List.sort` is not)

| Kotlin | Dart |
|---|---|
| `sortedBy {}`, `sortedByDescending {}`, `sortedWith(c)`, `sorted()`, `sortedDescending()` | `sortedBy(xs, f)`, `sortedByDescending(xs, f)`, `sortedWith(xs, c)`, `sortedNatural(xs)`, `sortedNaturalDescending(xs)`: new list, stable, nulls first (descending: last) |
| `sortBy {}`, `sortWith(c)` (in place) | `sortBy(list, f)`, `sortWith(list, c)` |
| `compareBy(a, b)`, `compareByDescending(a)`, `.thenBy`, `.thenByDescending`, `.then`, `.reversed()`, `compareValues` | `compareBy<T>([a, b])`, `compareByDescending(a)`, the same names as extension methods on `Comparator<T>`, `compareValues(a, b)` |
| `maxByOrNull`, `minByOrNull` (first of equal keys wins), `distinctBy` | `maxByOrNull(xs, f)`, `minByOrNull(xs, f)`, `distinctBy(xs, f)` |
| `list.takeLast(n)`, `list.dropLast(n)` | same, extension on `List` |

**Strings** (extension `KotlinString` on `String`)

| Kotlin | Dart | Why |
|---|---|---|
| `take(n)`, `drop(n)`, `takeLast(n)`, `dropLast(n)` | same names | never throw past the end; throw on negative n |
| `trim()`, `trimStart()`, `trimEnd()`, `isBlank()`, `isNotBlank()` | `kotlinTrim()`, `kotlinTrimStart()`, `kotlinTrimEnd()`, `kotlinIsBlank`, `kotlinIsNotBlank` | Dart's `trim` strips U+0085/U+FEFF and keeps U+001C..U+001F |
| `trim('.', ' ')`, `trimStart(..)`, `trimEnd(..)` | `trimChars('. ')`, `trimStartChars`, `trimEndChars` | one char per code unit of the argument |
| `lowercase()`, `uppercase()` | `kotlinLowercase()`, `kotlinUppercase()` | 'İ'->"i̇", final 'Σ'->'ς', 'ß'->"SS", 'ﬁ'->"FI", plus JDK 21 mappings missing from Dart's tables (checked for every code point) |
| `equals(o, ignoreCase = true)`, `startsWith/endsWith/contains/indexOf(.., ignoreCase = true)` | `equalsIgnoreCase`, `startsWithIgnoreCase`, `endsWithIgnoreCase`, `containsIgnoreCase`, `indexOfIgnoreCase` | per-char upper-then-lower, as Kotlin |
| `replaceFirstChar { it.uppercaseChar() }` / `lowercaseChar()` | `replaceFirstCharUppercase()` / `replaceFirstCharLowercase()` | simple mapping ('ß' stays) |
| `substringBefore/After(/Last)`, `removePrefix`, `removeSuffix` | same names | whole string when the delimiter is missing |
| `lines()` | `kotlinLines()` | \r\n, \n, \r only; keeps a trailing "" |
| `split(regex)`, `split("x")`, `limit` | `kotlinSplit(pattern, limit: n)` | Dart's `split` drops empty edges ("abc".split("")) |
| `replace(regex, "$1 x")`, `replaceFirst(regex, ..)` | `kotlinReplace(re, r'$1 x')`, `kotlinReplaceFirst` | Dart's `replaceAll` is literal; this reads `$1`, `${name}`, `\$` like Java |
| `regex.matches(s)`, `regex.matchEntire(s)` | `s.kotlinMatches(re)`, `s.kotlinMatchEntire(re)` | whole-input match |

**Chars** (`KotlinChar`, on a UTF-16 code unit `int`): `isLetter`, `isDigit`, `isLetterOrDigit`, `isWhitespace` (Kotlin's
set), `isUpperCase`, `isLowerCase` (Java's, incl. Other_Uppercase/Lowercase), `uppercaseChar`, `lowercaseChar`,
`equalsIgnoreCase`. Surrogates are never letters. Use with `s.codeUnitAt(i)`.

**Regex** (`JavaRegex` string constants to interpolate into patterns)

| Java | Dart constant | Note |
|---|---|---|
| `\s`, `\S`, `[^\s,]` | `JavaRegex.whitespace`, `.nonWhitespace`, `'[^${JavaRegex.whitespaceChars},]'` | Java `\s` is ASCII only; Dart's matches U+00A0 etc. |
| Kotlin `isWhitespace` as a class | `JavaRegex.kotlinWhitespace`, `.kotlinWhitespaceChars` | |
| `$` (no MULTILINE) | `JavaRegex.dollar` | Java also matches before ONE final line terminator ("foo\n") |
| `.` (no DOTALL) | `JavaRegex.dot` | Java's excludes U+0085 |
| `\b`, `\B` | `JavaRegex.wordBoundary`, `.nonWordBoundary` (need `unicode: true`) | plain Dart `\b` is the same unless the text has combining marks (NFD) |
| `[A-Za-z]` under `RegexOption.IGNORE_CASE` | `JavaRegex.ignoreCaseLetter` | ASCII letters plus ſ, the Kelvin sign, İ, ı |
| a literal under `RegexOption.IGNORE_CASE` | `JavaRegex.ignoreCase('degrees?')` | lower-case a-z and é plus plain regex syntax (no escapes or classes); each letter becomes its class (`i` -> `[iIİı]`, `k` -> `[kKK]`, `s` -> `[sSſ]`, `é` -> `[éÉ]`, `c` -> `[cC]`); match case-sensitively |

Other regex traps: Kotlin `RegexOption.IGNORE_CASE` compiles with CASE_INSENSITIVE | UNICODE_CASE on the JVM (Kotlin
adds UNICODE_CASE itself). A literal ASCII letter then also matches ſ (s), the Kelvin sign (k) and İ/ı (i) (JDK 21
folds no other code point onto an ASCII letter), a non-ASCII literal folds both ways (é/É), and `[A-Za-z]` gains the
same four. No Dart flag reproduces that: non-unicode `caseSensitive: false` folds none of the four, `unicode: true`
folds ſ and the Kelvin sign but not İ/ı. So spell such patterns with `JavaRegex.ignoreCase`/`.ignoreCaseLetter` and
match case-sensitively; read captured text back through `kotlinLowercase()` as Kotlin does (parse/parsing.dart,
tidy/recipe_text_guard.dart, ai/fake_recipe_ai.dart are worked examples). Only an inline `(?i)` without `u` folds
ASCII only. `\p{L}` needs `unicode: true`. `\d`, `\w` are ASCII in both.

**Numbers**

| Kotlin/Java | Dart |
|---|---|
| `d.toString()`, `"$d"` for a Double (`1.0E7`, `1.0E-4`, `100.0`) | `kotlinDoubleToString(d)`; inside data-class `toString`s use `kotlinToString(v)` (also lists `[a, b]`, maps `{k=v}`) |
| `BigDecimal.valueOf(d).setScale(n, HALF_UP)` `.toPlainString()` / `.stripTrailingZeros().toPlainString()` / `.toDouble()` | `bigDecimalHalfUp(d, n)` / `bigDecimalStripTrailingZeros(bigDecimalHalfUp(d, n))` / `bigDecimalHalfUpToDouble(d, n)` |
| `Math.round(d)`, `d.roundToLong()`, `d.roundToInt()` | `javaMathRound(d)`, `kotlinRoundToLong(d)`, `kotlinRoundToInt(d)` (ties toward +inf; NaN throws for the Kotlin two) |
| `d.toLong()`, `d.toInt()` | `kotlinDoubleToLong(d)`, `kotlinDoubleToInt(d)` (NaN -> 0, clamps; Dart `toInt` throws) |
| `x.coerceIn(a, b)`, `coerceAtLeast`, `coerceAtMost` | same names on `double` and `int` (Dart `clamp` turns NaN into the max) |
| `Int` overflow, `abs(Int.MIN_VALUE)` | `toInt32(x)` (= `x.toSigned(32)`), `javaAbsInt(x)` |
| `%` on negatives | Dart `%` is Euclidean: use `a.remainder(b)` for Kotlin `%` (ints and doubles) |
| data-class equality of Double fields | `kotlinDoubleEquals(a, b)` (NaN == NaN, 0.0 != -0.0) |
| `toFloat()` | `toFloat32(d)` |
| `Long.MAX_VALUE`, `Int.MIN_VALUE`, ... | `longMaxValue`, `longMinValue`, `intMaxValue`, `intMinValue` |
| `s.toLongOrNull()`, `s.toIntOrNull()` | `kotlinToLongOrNull(s)`, `kotlinToIntOrNull(s)` (Dart's `int.tryParse` trims whitespace, reads `0x` hex and refuses Unicode digits; Kotlin accepts any Nd digit and a leading '+') |

**Text and ids**: `javaStringHash(s)` (Java `String.hashCode`, e.g. tile tints), `normalizeNfd(s)` / `normalizeNfc(s)`
(`java.text.Normalizer`, via unorm_dart), `javaUrlEncode(s)` (`URLEncoder.encode(s, UTF_8)`).

**Dates**: `LocalDate` (`of`, `ofEpochDay`, `parse`, `now`, `fromDateTime`, `toEpochDay`, `dayOfWeek`, `plusDays`,
`minusDays`, `isBefore`, `isAfter`, `lengthOfMonth`, `dayOfYear`, `monthShortName` (Locale.US), Java `toString`),
`DayOfWeek` (`value` 1..7 Monday first, `shortName` 'Mon'), `epochDayOf(y, m, d)`, `dateOfEpochDay(n)`. All via
`DateTime.utc`, so DST never moves a day.

**java.time beyond LocalDate** (whole seconds, no nanos): `LocalTime.of(h, m[, s])` / `.ofSecondOfDay`;
`LocalDateTime.of(y, mo, d, h, mi[, s])`, `.ofDateAndTime(date, time)` (Java's `of(date, time)`),
`.ofEpochSecond(s, offsetSeconds)`, `atZone(zone)`, `toEpochSecond(offset)`; `ZoneId.utc` (`ZoneId.of("UTC")`),
`ZoneId.ofOffsetSeconds(n)` (`ZoneOffset.ofTotalSeconds`), `ZoneId.systemDefault()` (the device zone via Dart's local
`DateTime`), `ZoneId.posix(id, rule)` (a POSIX TZ rule such as 'EST5EDT,M3.2.0,M11.1.0'); `ZonedDateTime.of(date,
time, zone)`, `.ofLocal(ldt, zone)` (Java's gap/overlap resolution), `toEpochSecond()`, `toEpochMilli()`, Java's
`toString()`. There is NO IANA database, so `ZoneId.of("America/New_York")` has no equivalent; every Kotlin :domain
and app caller passes `ZoneId.systemDefault()`. A later phase that needs named zones would add the `timezone`
package (and the pure-Dart allowlist entry) behind a `ZoneId` subclass, which only has to implement `offsetSecondsAt`.

**java.lang**: `AutoCloseable` (`close()`); Kotlin's SAM lambda `AutoCloseable { ... }` is `AutoCloseable(() { ... })`.

**Random**: `KotlinRandom(seed)` = `Random(seed: Int)`, `KotlinRandom.ofLong(seed)`, `KotlinRandom.defaultRandom`;
`nextInt()`, `nextInt(until)`, `nextInt(from, until)`, `nextLong()`, `nextBoolean()`, `nextDouble()`, `nextBits(n)`;
`kotlinShuffled(xs, random)`, `kotlinShuffle(list, random)`. A port of XorWowRandom, not yet swept by a parity harness
but matching the JVM wherever it has been checked: the seeds in kotlin_compat_test, every WeekFill draft pinned for
seeds 1, 42, 0, -1, 123456789 and Int.MIN_VALUE, and 500 x 8 `nextInt(31)` draws from seed 42 (groups_test). Seeded
tests that also assert exact orders must say where the expected order came from.

**Coroutines**: `MutableStateFlow<T>` (`value`, `stream` = current value then changes, `changes`, `update`,
`updateAndGet`, `compareAndSet`, `asStateFlow()`, `close()`; equal values are not re-emitted), `StateFlow<T>`;
`Mutex` (`withLock`, `lock`, `unlock`, `tryLock`, `isLocked`; FIFO, not reentrant). `delay(ms)` is
`Future<void>.delayed(Duration(milliseconds: ms))`. Tests that use kotlinx-coroutines-test (`runTest`,
`advanceTimeBy`, `runCurrent`) port onto `test/domain/virtual_time.dart` (dart:async only; unlike `fake_async`'s
`elapse`, `advanceTimeBy` leaves a timer due exactly at the target for the next `runCurrent`, as Kotlin does).

**Type inference trap**: passing `distinctBy(...)` or `sortedBy(...)` straight into `List<T>.unmodifiable(...)` infers
`dynamic` and fails analysis; write the type arguments, e.g. `distinctBy<PantryItem, String>(found, (PantryItem it) =>
it.id)`.

**JSON** (@Serializable models; the model package is the worked example)

- Decode with `KotlinJson`: `required(json, key, decode)` (no default), `optional(json, key, decode, () => dflt)`
  (non-null with a default: an explicit null throws), `nullable(json, key, decode)` (nullable, default null),
  `requiredNullable`. Value decoders: `decodeString`, `decodeInt` (32-bit), `decodeLong`, `decodeDouble`,
  `decodeBoolean`, `decodeObject`, `decodeList(v, path, element)`, `decodeEnum(v, path, X.fromWire)`. They follow
  kotlinx: 4.0 is not an Int, "4" is; unknown enum names and nulls in non-null fields throw `SerializationException`
  (a `FormatException`); unknown keys are ignored because nobody reads them.
- Encode: `toJson({bool encodeDefaults = false})` builds a map with keys in Kotlin declaration order, writing a key when
  `encodeDefaults || value != default`. Turn a map into text with `kotlinJsonEncode(map)` whenever the bytes matter
  (Room's stored JSON, sync tie-breaks): doubles as `1.0E7`, kotlinx string escaping. `jsonEncode` prints
  `10000000.0` and escapes lone surrogates.
- `copyWith`: nullable fields take `Object? x = unset` and read it with `copyArg<T?>(x, this.x)`, so `copyWith(x: null)`
  clears the field as Kotlin `copy(x = null)` does.
- Model constructors (see `model/models.dart`): Kotlin parameters without a default are positional in Kotlin order,
  every defaulted one is named with the same default. Serialized enums carry `wire` (the Kotlin name), `fromWire`,
  `decode`, and `toString()` returns the Kotlin name.
- kotlinx `JsonElement` trees (FieldMerge today; FirestoreFieldSync, SyncMappers and the outbox later) use
  `lib/domain/kotlinx_json.dart`: `JsonElement.from(plainValue)` in, `element.toDart()` out, kotlinx equality (1 == 1L,
  1 != 1.0, 0.0 != -0.0, NaN == NaN) and kotlinx's exact `toString()`. VM-only: on the web 4.0 is an int.
  `JsonElement.from` throws on non-JSON values, so turn a Firestore Timestamp into epoch millis (an int) first and any
  other non-JSON value into `'$v'` (Kotlin's `else -> JsonPrimitive(v.toString())`).
