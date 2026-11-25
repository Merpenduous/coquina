// Parity sweep for units.dart against the real Kotlin Units.kt (not a port of a Kotlin test class).
//
// units_parity.json was written on 2026-11-24 by a small harness that called Fractions, UnitConverter, FreeUnits,
// Scaler, IngredientFormatter and String.toLongOrNull in Units.kt / kotlin-stdlib 2.4.21 (the domain sources compiled
// read-only with kotlinc 2.4.21 + the serialization plugin, run on JDK 21.0.13). Doubles are written with Kotlin's
// `Double.toString()` so they read back bit-exact; "!" means Kotlin threw. Inputs: a value grid and random values for
// format/roundFriendly/decimal (incl. NaN, infinities, -0.0, 1e19, ties like 1.005 and 2.675), number texts joined with
// assorted separators (NBSP, EM SPACE, '⁄', Arabic-Indic and full-width digits), every unit spelling with case, dot
// and whitespace variants, every free unit, conversions of every unit both ways, and formatter combinations.
//
// This file holds 3,605 cases. The same harness also wrote a 70x larger sweep (254,451 cases, 18 MB, not committed:
// finer value grids, 22,000 random values, 4,500 random amounts converted both ways, 65,000 formatter calls), which
// passed as well. Run any such file by pointing the UNITS_PARITY_FILE environment variable at it.
import 'dart:convert';
import 'dart:io';

import 'package:coquina/domain/contracts.dart' show DisplayIngredient;
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/model/models.dart';
import 'package:coquina/domain/units/units.dart';
import 'package:test/test.dart';

double? _d(Object? s) => s == null ? null : double.parse(s as String);

String _guard(String Function() f) {
  try {
    return f();
  } on Object {
    return '!';
  }
}

bool _same(double? a, double? b) => kotlinDoubleEquals(a, b);

void main() {
  final String path = Platform.environment['UNITS_PARITY_FILE'] ?? 'test/domain/units/units_parity.json';
  final Map<String, Object?> data = jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;
  List<List<Object?>> rows(String key) =>
      (data[key]! as List<Object?>).map((Object? r) => (r! as List<Object?>).toList()).toList();

  /// Collects mismatches so one failure lists the first few instead of stopping at the first.
  void check(String key, String? Function(List<Object?> row) mismatch) {
    final List<List<Object?>> all = rows(key);
    expect(all, isNotEmpty);
    final List<String> bad = <String>[];
    for (final List<Object?> row in all) {
      final String? m = mismatch(row);
      if (m != null) bad.add(m);
    }
    expect(bad.take(30).toList(), isEmpty, reason: '$key: ${bad.length} of ${all.length} differ from Kotlin');
  }

  test('format, roundFriendly and decimal match Kotlin', () {
    check('format', (List<Object?> r) {
      final double v = _d(r[0])!;
      final String format = Fractions.format(v);
      final double friendly = Fractions.roundFriendly(v);
      final String decimal = _guard(() => Fractions.decimal(v));
      final String decimal3 = _guard(() => Fractions.decimal(v, 3));
      if (format == r[1] && _same(friendly, _d(r[2])) && decimal == r[3] && decimal3 == r[4]) return null;
      return '${r[0]}: Kotlin ${r.sublist(1)}, Dart [$format, ${kotlinDoubleToString(friendly)}, $decimal, $decimal3]';
    });
  });

  test('Fractions.parse matches Kotlin', () {
    check('parse', (List<Object?> r) {
      final double? got = Fractions.parse(r[0]! as String);
      return _same(got, _d(r[1])) ? null : '${jsonEncode(r[0])}: Kotlin ${r[1]}, Dart $got';
    });
  });

  test('kotlinToLongOrNull matches String.toLongOrNull', () {
    check('toLongOrNull', (List<Object?> r) {
      final String? got = kotlinToLongOrNull(r[0]! as String)?.toString();
      return got == r[1] ? null : '${jsonEncode(r[0])}: Kotlin ${r[1]}, Dart $got';
    });
  });

  test('UnitConverter.parseUnit matches Kotlin', () {
    check('parseUnit', (List<Object?> r) {
      final String? got = UnitConverter.parseUnit(r[0]! as String)?.wire;
      return got == r[1] ? null : '${jsonEncode(r[0])}: Kotlin ${r[1]}, Dart $got';
    });
  });

  test('FreeUnits matches Kotlin', () {
    check('freeUnits', (List<Object?> r) {
      final String w = r[0]! as String;
      final List<Object?> got = <Object?>[
        FreeUnits.isFreeUnit(w),
        FreeUnits.singular(w),
        FreeUnits.inflect(w, false),
        FreeUnits.inflect(w, true),
      ];
      final List<Object?> want = r.sublist(1);
      for (int i = 0; i < got.length; i++) {
        if (got[i] != want[i]) return '${jsonEncode(w)}: Kotlin $want, Dart $got';
      }
      return null;
    });
  });

  test('UnitConverter.convert matches Kotlin', () {
    check('convert', (List<Object?> r) {
      final Amount amount = Amount(_d(r[0])!, _d(r[1]));
      final MeasureUnit unit = MeasureUnit.fromWire(r[2]! as String)!;
      final UnitSystem system = UnitSystem.fromWire(r[3]! as String)!;
      (Amount, MeasureUnit)? got;
      try {
        got = UnitConverter.convert(amount, unit, system);
      } on Object {
        got = null;
      }
      final Object? want = r[4];
      if (want == '!') return got == null ? null : '$r: Kotlin threw, Dart $got';
      if (got == null) return '$r: Dart threw';
      final List<Object?> w = want! as List<Object?>;
      final bool ok = _same(got.$1.min, _d(w[0])) && _same(got.$1.max, _d(w[1])) && got.$2.wire == w[2];
      return ok ? null : '$r: Dart $got';
    });
  });

  test('Scaler.factor matches Kotlin', () {
    check('factor', (List<Object?> r) {
      final double got = Scaler.factor(r[0] as int?, r[1]! as int);
      return _same(got, _d(r[2])) ? null : '$r: Dart ${kotlinDoubleToString(got)}';
    });
  });

  test('IngredientFormatter.display matches Kotlin', () {
    check('display', (List<Object?> r) {
      final double? min = _d(r[0]);
      final Ingredient ing = Ingredient(
        'x',
        amount: min == null ? null : Amount(min, _d(r[1])),
        unit: r[2] == null ? null : MeasureUnit.fromWire(r[2]! as String),
        unitText: r[3] as String?,
        name: r[4]! as String,
        note: r[5] as String?,
      );
      final double factor = _d(r[6])!;
      final UnitSystem system = UnitSystem.fromWire(r[7]! as String)!;
      DisplayIngredient? got;
      try {
        got = IngredientFormatter.display(ing, factor, system);
      } on Object {
        got = null;
      }
      final Object? want = r[8];
      if (want == '!') return got == null ? null : '$r: Kotlin threw, Dart $got';
      if (got == null) return '$r: Dart threw';
      final List<Object?> w = want! as List<Object?>;
      final bool ok = got.amountText == w[0] && got.rest == w[1] && got.full == w[2];
      return ok ? null : '$r: Dart [${got.amountText}, ${got.rest}, ${got.full}]';
    });
  });
}
