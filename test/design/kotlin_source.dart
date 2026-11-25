// Reads the Kotlin app's design-system sources (read only) for the parity tests. They sit beside this project in
// Recipe/Claude/android. Only when that whole Kotlin tree is absent (a standalone checkout, e.g. a CI build) do the
// parity tests skip. If the tree is here but a design file moved, they FAIL, so drift is never hidden on this PC.
import 'dart:io';

const String kotlinTreeMarker = '../android/settings.gradle.kts';
const String kotlinDesignSystemDir = '../android/core/src/main/java/digital/bluegrass/coquina/core/designsystem';

/// False only when the Kotlin project's folder is not beside this one. Deliberately the folder, not
/// [kotlinTreeMarker]: if only the marker were deleted or renamed, every Kotlin-reading test would skip green. With the
/// folder present, the freeze test reports a missing settings.gradle.kts like any other change.
bool kotlinTreePresent() => Directory('../android').existsSync();

/// The skip value for parity tests: a reason when the Kotlin tree is absent, else false (run).
Object kotlinSkip() => kotlinTreePresent() ? false : 'Kotlin tree ($kotlinTreeMarker) not beside this project';

/// The text of [fileName] in the Kotlin design system, with \r removed (Windows tools may write CRLF).
/// Throws when the tree is present but the file is not: update [kotlinDesignSystemDir] if it moved.
String readKotlinDesignFile(String fileName) {
  final File f = File('$kotlinDesignSystemDir/$fileName');
  if (!f.existsSync()) {
    throw StateError('Kotlin tree present but ${f.path} is missing: design file moved? Update kotlinDesignSystemDir');
  }
  return f.readAsStringSync().replaceAll('\r', '');
}

/// The text from [startMarker] up to the first line that is exactly [closer] (`)` for calls, `}` for objects).
String kotlinBlock(String source, String startMarker, {String closer = ')'}) {
  final int start = source.indexOf(startMarker);
  if (start < 0) throw StateError('"$startMarker" not found in the Kotlin source');
  final RegExpMatch? end = RegExp('^${RegExp.escape(closer)}\\s*\$', multiLine: true).firstMatch(source.substring(start));
  if (end == null) throw StateError('No closing "$closer" after "$startMarker"');
  return source.substring(start, start + end.start);
}

/// Parses `0xAARRGGBB`.
int argbLiteral(String hex) => int.parse(hex.substring(2), radix: 16);
