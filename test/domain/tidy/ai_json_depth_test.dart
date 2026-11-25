// kotlinx 1.13 reads JSON nested 400 levels deep and refuses 401 ("Json input is too nested"); CleanUp/Organize wrap
// it in runCatching, so 401 is "unreadable". Probed on the JVM in the 2026-11-24 review (finding tidy-misc-2).
import 'package:coquina/domain/tidy/organize.dart';
import 'package:test/test.dart';

String nested(int depth, {bool lenient = false}) {
  // Outermost is an object (parseObject wants one); inside, arrays and objects alternate.
  final StringBuffer open = StringBuffer('{"a":'), close = StringBuffer();
  for (int i = 2; i <= depth; i++) {
    open.write(i.isEven ? '[' : '{"k":');
    close.write(i.isEven ? ']' : '}');
  }
  final String inner = lenient ? 'TRUE' : '1';
  return '$open$inner${close.toString().split('').reversed.join()}}';
}

void main() {
  test('400 levels read, 401 are unreadable (strict text, the jsonDecode path)', () {
    expect(AiJson.parseObject(nested(400)), isNotNull);
    expect(AiJson.parseObject(nested(401)), isNull);
  });

  test('the same limit on the kotlinx-style reader (text jsonDecode refuses)', () {
    expect(AiJson.parseObject(nested(400, lenient: true)), isNotNull);
    expect(AiJson.parseObject(nested(401, lenient: true)), isNull);
  });

  test('very deep input is unreadable, not a stack overflow', () {
    expect(AiJson.parseObject(nested(20000)), isNull);
    expect(AiJson.parseObject(nested(20000, lenient: true)), isNull);
  });
}
