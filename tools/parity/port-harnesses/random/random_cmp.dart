// Compares lib/domain/kotlin_compat.dart's KotlinRandom with random_kotlin.json (kotlin-stdlib 2.4.21, JDK 21).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:coquina/domain/kotlin_compat.dart';

const List<int> bounds = <int>[1, 2, 3, 5, 7, 10, 16, 31, 32, 37, 64, 100, 255, 256, 1000, 1 << 20, (1 << 20) + 1,
    1000000007, 1 << 30, (1 << 30) + 1, intMaxValue, intMaxValue - 1, 1431655766, 123456789];
const List<List<int>> ranges = <List<int>>[
  <int>[-3, 17], <int>[intMinValue, intMaxValue], <int>[intMinValue, 0], <int>[-1, intMaxValue],
  <int>[-2, intMaxValue], <int>[0, 1], <int>[5, 6], <int>[-1000, 1000], <int>[intMinValue, intMinValue + 1],
  <int>[intMaxValue - 1, intMaxValue], <int>[-2000000000, 2000000000], <int>[-1073741824, 1073741824],
  <int>[-1073741825, 1073741824], <int>[100, 164], <int>[intMinValue + 5, 10],
];

String dbits(double d) => (ByteData(8)..setFloat64(0, d)).getInt64(0).toString();

Map<String, List<String>> block(KotlinRandom Function() r0) {
  final Map<String, List<String>> out = <String, List<String>>{};
  void arr(String name, String Function(KotlinRandom, int) f) {
    final KotlinRandom r = r0();
    out[name] = <String>[for (int i = 0; i < 50; i++) f(r, i)];
  }

  arr('nextInt', (KotlinRandom r, _) => '${r.nextInt()}');
  arr('nextIntUntil', (KotlinRandom r, int i) => '${r.nextInt(bounds[i % bounds.length])}');
  arr('nextIntRange', (KotlinRandom r, int i) {
    final List<int> p = ranges[i % ranges.length];
    return '${r.nextInt(p[0], p[1])}';
  });
  arr('nextLong', (KotlinRandom r, _) => '${r.nextLong()}');
  arr('nextDouble', (KotlinRandom r, _) => dbits(r.nextDouble()));
  arr('nextBoolean', (KotlinRandom r, _) => r.nextBoolean() ? '1' : '0');
  arr('nextBits', (KotlinRandom r, int i) => '${r.nextBits(i % 33)}');
  arr('mix', (KotlinRandom r, int i) => switch (i % 7) {
        0 => '${r.nextInt()}',
        1 => '${r.nextInt(37)}',
        2 => '${r.nextLong()}',
        3 => dbits(r.nextDouble()),
        4 => r.nextBoolean() ? '1' : '0',
        5 => '${r.nextInt(-5, 5)}',
        _ => '${r.nextInt(1 << 12)}',
      });
  {
    final KotlinRandom r = r0();
    out['shuffled'] = <String>[
      for (int i = 0; i < 50; i++) '[${kotlinShuffled(List<int>.generate(i % 25, (int k) => k), r).join(',')}]',
    ];
  }
  {
    final KotlinRandom r = r0();
    out['invite'] = <String>[for (int i = 0; i < 400; i++) '${r.nextInt(31)}'];
  }
  return out;
}

List<String> kotlinList(Object? v) => <String>[
      for (final Object? e in v! as List<Object?>) e is List ? '[${e.join(',')}]' : '$e',
    ];

void main(List<String> args) {
  final Map<String, Object?> j = jsonDecode(File(args[0]).readAsStringSync()) as Map<String, Object?>;
  int checked = 0, bad = 0, seeds = 0;
  final Map<String, int> perMethod = <String, int>{};
  void compare(String label, Map<String, Object?> kt, Map<String, List<String>> dt) {
    seeds++;
    for (final String m in kt.keys) {
      final List<String> want = kotlinList(kt[m]);
      final List<String> got = dt[m]!;
      for (int i = 0; i < want.length; i++) {
        checked++;
        perMethod[m] = (perMethod[m] ?? 0) + 1;
        if (want[i] != got[i]) {
          bad++;
          if (bad <= 30) stdout.writeln('MISMATCH $label $m[$i]: kotlin=${want[i]} dart=${got[i]}');
        }
      }
    }
  }

  final Map<String, Object?> ints = j['int']! as Map<String, Object?>;
  for (final MapEntry<String, Object?> e in ints.entries) {
    final int seed = int.parse(e.key);
    compare('Random(${e.key})', e.value! as Map<String, Object?>, block(() => KotlinRandom(seed)));
  }
  final Map<String, Object?> longs = j['long']! as Map<String, Object?>;
  for (final MapEntry<String, Object?> e in longs.entries) {
    final int seed = int.parse(e.key);
    compare('Random(${e.key}L)', e.value! as Map<String, Object?>, block(() => KotlinRandom.ofLong(seed)));
  }
  stdout.writeln('seeds=$seeds values=$checked mismatches=$bad perMethod=$perMethod');
}
