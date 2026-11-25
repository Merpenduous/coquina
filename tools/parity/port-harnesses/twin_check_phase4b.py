"""Phase 4 (part 2) check: every Kotlin @Test of the ported :core classes has a same-name Dart test under test/services."""
import pathlib
import re
import sys

sys.stdout.reconfigure(encoding="utf-8")
KT = pathlib.Path(r"D:\VS_Claude\BluegrassDigital\Recipe\Claude\android\core\src\test\java\digital\bluegrass\coquina\core")
DART = pathlib.Path(r"D:\VS_Claude\BluegrassDigital\Recipe\Claude\coquina_flutter\test\services")
CLASSES = [
    "groups/FirestoreGroupsRemoteTest", "groups/GroupDocsTest", "groups/GroupsRepositoryTest",
    "cooktogether/CookTogetherRepositoryTest", "cooktogether/StartConfirmTest",
    "photos/CloudPhotosTest", "photos/JpegPhotoEncoderTest", "photos/PhotoBackupTest",
    "ai/AiBackedRecipeAiTest", "ai/AiTimeoutTest", "ai/FunctionsAiGatewayTest",
    "billing/PlusEntitlementServiceTest", "billing/PlayBillingOfferCheckTest",
    "tidy/TidyCoreTest", "importfile/FileImportsTest",
]
kt_test = re.compile(r"@Test(?:\([^)]*\))?\s+(?:fun\s+)?(?:`([^`]+)`|(\w+))\s*\(", re.S)
dt = re.compile(r"""\b(?:test|testWidgets)\(\s*(?:r?'((?:[^'\\]|\\.)*)'|r?"((?:[^"\\]|\\.)*)")""")
names = set()
for f in DART.rglob("*_test.dart"):
    for a, b in dt.findall(f.read_text(encoding="utf-8")):
        names.add(a or b)
total = missing = 0
for c in CLASSES:
    text = (KT / (c + ".kt")).read_text(encoding="utf-8").replace("\r", "")
    found = [a or b for a, b in kt_test.findall(text)]
    gone = [n for n in found if n not in names]
    total += len(found)
    missing += len(gone)
    print(f"{c}: Kotlin {len(found)}, Dart twins {len(found) - len(gone)}", gone or "")
print(f"TOTAL Kotlin {total}, missing {missing}")
