// Shared helpers of the Phase 4 (part 2) tests.
import 'dart:async';
import 'dart:io';

/// Kotlin `eventually { block() }` returning the first non-null value: polls every 10 ms for up to 5 s (real time).
Future<T> eventuallyValue<T>(FutureOr<T?> Function() block, {Duration timeout = const Duration(seconds: 5)}) async {
  final DateTime deadline = DateTime.now().add(timeout);
  while (true) {
    final T? v = await block();
    if (v != null) return v;
    if (DateTime.now().isAfter(deadline)) throw TimeoutException('no value in ${timeout.inSeconds} s');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

/// JUnit's TemporaryFolder.
Directory tempDir(String name) => Directory.systemTemp.createTempSync('coquina_$name');

void deleteQuietly(Directory d) {
  try {
    if (d.existsSync()) d.deleteSync(recursive: true);
  } on Object {
    // a file still open on Windows: left for the OS temp cleanup
  }
}
