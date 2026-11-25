// java.time.Instant.toString() for the diagnostics text (ISO_INSTANT): UTC, seconds always, a fraction only when it
// is not zero (milliseconds here, so ".SSS"), years 0000..9999 as four digits and later years with a '+' sign.
String javaInstantToString(int epochMillis) {
  final DateTime t = DateTime.fromMillisecondsSinceEpoch(epochMillis, isUtc: true);
  String two(int v) => v.toString().padLeft(2, '0');
  final int y = t.year;
  final String year = y > 9999 ? '+$y' : (y < 0 ? '-${(-y).toString().padLeft(4, '0')}' : y.toString().padLeft(4, '0'));
  final int ms = t.millisecond;
  final String fraction = ms == 0 ? '' : '.${ms.toString().padLeft(3, '0')}';
  return '$year-${two(t.month)}-${two(t.day)}T${two(t.hour)}:${two(t.minute)}:${two(t.second)}${fraction}Z';
}
