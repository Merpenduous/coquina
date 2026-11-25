"""Independent check: every Kotlin :domain @Test has a Dart test with the same name, under test/domain."""
import pathlib
import re
import sys

sys.stdout.reconfigure(encoding="utf-8")
KT = pathlib.Path(r"D:\VS_Claude\BluegrassDigital\Recipe\Claude\android\domain\src\test")
DART = pathlib.Path(r"D:\VS_Claude\BluegrassDigital\Recipe\Claude\coquina_flutter\test\domain")

kt_test = re.compile(r"@Test(?:\([^)]*\))?\s+(?:fun\s+)?(?:`([^`]+)`|(\w+))\s*\(", re.S)
ignored = re.compile(r"@Ignore")
kotlin = {}
for f in sorted(KT.rglob("*.kt")):
    text = f.read_text(encoding="utf-8").replace("\r", "")
    names = [a or b for a, b in kt_test.findall(text)]
    if names:
        kotlin[f.relative_to(KT).as_posix()] = names
    if ignored.search(text):
        print("NOTE @Ignore in", f.name)

dart_names = {}
dt = re.compile(r"""\b(?:test|testWidgets)\(\s*(?:r?'((?:[^'\\]|\\.)*)'|r?"((?:[^"\\]|\\.)*)")""")
for f in DART.rglob("*_test.dart"):
    text = f.read_text(encoding="utf-8").replace("\r", "")
    for a, b in dt.findall(text):
        dart_names.setdefault((a or b).replace("\\'", "'").replace('\\"', '"').replace("\\$", "$"), []).append(f.name)

total = sum(len(v) for v in kotlin.values())
missing = [(k, n) for k, v in kotlin.items() for n in v if n not in dart_names]
dupes = {n for v in kotlin.values() for n in v if sum(n in vv for vv in kotlin.values()) > 1}
print(f"Kotlin files with tests: {len(kotlin)}; Kotlin @Test: {total}; Dart test names: {sum(len(v) for v in dart_names.values())}")
print(f"Kotlin tests with no same-name Dart test: {len(missing)}")
for k, n in missing[:40]:
    print("  MISSING", k, "::", n)
print("Kotlin names used in more than one file:", sorted(dupes)[:20])
# Dart tests with interpolation ($) can hide names; list them for a manual look.
interp = [n for n in dart_names if "$" in n]
print("Dart test names containing $ (interpolated, unmatched by design):", len(interp))
