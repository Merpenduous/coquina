// Port of domain/src/test/.../sync/FieldMergeTest.kt (12 tests), plus kotlinx parity tests for what the merge's
// answers depend on: JsonElement.toString() (the equal-stamp tie-break), JsonElement equality (changes/diff) and
// booleanOrNull (isDeleted).
//
// Every expected value in the parity group was printed on the JVM (JDK 21.0.13, kotlin-stdlib 2.4.21,
// kotlinx-serialization-json 1.13.0) by a probe compiled against the real FieldMerge.kt, read only, on 2026-11-24.
import 'package:coquina/domain/kotlin_compat.dart';
import 'package:coquina/domain/sync/field_merge.dart';
import 'package:test/test.dart';

JsonPrimitive s(String v) => JsonPrimitive(v);

/// Kotlin `doc(vararg Triple(field, value, ts))`.
StampedDoc doc(List<(String, JsonElement, int)> f) => StampedDoc(
      fields: <String, JsonElement>{for (final (String, JsonElement, int) x in f) x.$1: x.$2},
      ts: <String, int>{for (final (String, JsonElement, int) x in f) x.$1: x.$3},
    );

final JsonNull jsonNull = JsonNull.instance;

void main() {
  group('FieldMergeTest', () {
    test('concurrentEditsToDifferentFieldsBothSurvive', () {
      final StampedDoc base = doc(<(String, JsonElement, int)>[('title', s('Soup'), 1), ('notes', s(''), 1)]);
      final StampedDoc phoneA =
          FieldMerge.merge(base, StampedDoc.stamped(<String, JsonElement>{'title': s('Tomato soup')}, 10));
      final StampedDoc phoneB =
          FieldMerge.merge(base, StampedDoc.stamped(<String, JsonElement>{'notes': s('Add basil')}, 11));
      final StampedDoc merged = FieldMerge.merge(phoneA, phoneB);
      expect(merged.fields['title'], s('Tomato soup'));
      expect(merged.fields['notes'], s('Add basil'));
      expect(merged.tsOf('title'), 10);
      expect(merged.tsOf('notes'), 11);
    });

    test('sameFieldNewerWinsInEitherOrder', () {
      final StampedDoc older = doc(<(String, JsonElement, int)>[('title', s('Old'), 5)]);
      final StampedDoc newer = doc(<(String, JsonElement, int)>[('title', s('New'), 6)]);
      expect(FieldMerge.merge(older, newer).fields['title'], s('New'));
      expect(FieldMerge.merge(newer, older).fields['title'], s('New'));
    });

    test('equalTimestampsTieBreakIsCommutative', () {
      final StampedDoc a = doc(<(String, JsonElement, int)>[('title', s('Apple'), 7)]);
      final StampedDoc b = doc(<(String, JsonElement, int)>[('title', s('Banana'), 7)]);
      expect(FieldMerge.merge(a, b), FieldMerge.merge(b, a));
    });

    test('mergeIsIdempotent', () {
      final StampedDoc a = doc(<(String, JsonElement, int)>[('title', s('A'), 3), ('rating', JsonPrimitive(4), 9)]);
      expect(FieldMerge.merge(a, a), a);
    });

    test('deleteNewerThanEditStaysDeleted', () {
      final StampedDoc edit = doc(<(String, JsonElement, int)>[('title', s('Edited'), 10)]);
      final StampedDoc del = StampedDoc.deleted(20);
      final StampedDoc merged = FieldMerge.merge(edit, del);
      expect(merged.isDeleted, isTrue);
      expect(merged.fields['title'], s('Edited')); // the edit is kept, just hidden
      expect(FieldMerge.merge(del, edit).isDeleted, isTrue);
    });

    test('editNewerThanDeleteRevives', () {
      final StampedDoc del =
          doc(<(String, JsonElement, int)>[('title', s('Soup'), 1), (FieldMerge.deleted, JsonPrimitive(true), 20)]);
      final StampedDoc edit = StampedDoc.stamped(<String, JsonElement>{'title': s('Better soup')}, 30);
      final StampedDoc merged = FieldMerge.merge(del, edit);
      expect(merged.isDeleted, isFalse);
      expect(merged.tsOf(FieldMerge.deleted), 30);
      expect(FieldMerge.merge(edit, del), merged);
    });

    test('deleteStampedSameTimeAsFieldsStaysDeleted', () {
      final StampedDoc tomb =
          StampedDoc.stamped(<String, JsonElement>{'title': s('x'), FieldMerge.deleted: JsonPrimitive(true)}, 5);
      expect(FieldMerge.merge(StampedDoc.empty, tomb).isDeleted, isTrue);
    });

    test('clearedFieldWinsWhenNewer', () {
      final StampedDoc remote = doc(<(String, JsonElement, int)>[('rating', JsonPrimitive(4), 5)]);
      final StampedDoc local = StampedDoc.stamped(<String, JsonElement>{'rating': jsonNull}, 6);
      final StampedDoc merged = FieldMerge.merge(remote, local);
      expect(merged.fields['rating'], jsonNull);
      final JsonObject applied =
          FieldMerge.applyTo(<String, JsonElement>{'rating': JsonPrimitive(4), 'title': s('t')}, merged);
      expect(applied.containsKey('rating'), isFalse);
      expect(applied['title'], s('t'));
    });

    test('missingTimestampCountsAsOldest', () {
      final StampedDoc legacy = StampedDoc(fields: <String, JsonElement>{'title': s('Legacy')}, ts: <String, int>{});
      final StampedDoc local = doc(<(String, JsonElement, int)>[('title', s('Local'), 1)]);
      expect(FieldMerge.merge(legacy, local).fields['title'], s('Local'));
    });

    test('diffReportsChangedAddedAndCleared', () {
      final Map<String, JsonElement> before = <String, JsonElement>{
        'title': s('A'),
        'rating': JsonPrimitive(3),
        'notes': s('n'),
      };
      final Map<String, JsonElement> after = <String, JsonElement>{
        'title': s('A'),
        'rating': JsonPrimitive(4),
        'tags': s('x'),
      };
      expect(
        FieldMerge.diff(before, after),
        <String, JsonElement>{'rating': JsonPrimitive(4), 'tags': s('x'), 'notes': jsonNull},
      );
      expect(FieldMerge.diff(null, after), after);
      expect(FieldMerge.diff(after, after), isEmpty);
    });

    test('coalesceKeepsLatestWritePerField', () {
      final StampedDoc c = FieldMerge.coalesce(<(Map<String, JsonElement>, int)>[
        (<String, JsonElement>{'title': s('One'), 'notes': s('a')}, 1),
        (<String, JsonElement>{'title': s('Two')}, 2),
      ]);
      expect(c.fields['title'], s('Two'));
      expect(c.tsOf('title'), 2);
      expect(c.fields['notes'], s('a'));
      expect(c.tsOf('notes'), 1);
    });

    test('changesListsOnlyWhatBaseLacks', () {
      final StampedDoc remote = doc(<(String, JsonElement, int)>[('title', s('R'), 10), ('notes', s('n'), 1)]);
      final StampedDoc local = doc(<(String, JsonElement, int)>[('title', s('L'), 5), ('notes', s('newer'), 20)]);
      final StampedDoc merged = FieldMerge.merge(remote, local);
      final StampedDoc toServer = FieldMerge.changes(remote, merged);
      expect(toServer.fields.keys.toSet(), <String>{'notes'});
      expect(toServer.tsOf('notes'), 20);
      expect(FieldMerge.changes(merged, merged).isEmpty, isTrue);
    });
  });

  group('kotlinx parity (JVM reference values)', () {
    // JsonElement.toString(): the text the equal-stamp tie-break compares.
    final List<(String, JsonElement, String)> texts = <(String, JsonElement, String)>[
      ('str', s('Apple'), '"Apple"'),
      ('empty', s(''), '""'),
      ('quote', s('a"b'), r'"a\"b"'),
      ('backslash', s(r'back\slash'), r'"back\\slash"'),
      ('controls', s('line\nbreak\ttab\r\b\f'), r'"line\nbreak\ttab\r\b\f"'),
      ('lowctl', s('\u0001\u001f\u0000'), r'"\u0001\u001f\u0000"'),
      ('raw', s('/ \u007f   é \u{1F600}'), '"/ \u007f   é \u{1F600}"'),
      ('lone', s('\uD800x'), '"\uD800x"'),
      ('int4', JsonPrimitive(4), '4'),
      ('longneg', JsonPrimitive(-7), '-7'),
      ('longmax', JsonPrimitive(longMaxValue), '9223372036854775807'),
      ('d1', JsonPrimitive(1.0), '1.0'),
      ('d1em4', JsonPrimitive(0.0001), '1.0E-4'),
      ('d0001', JsonPrimitive(0.001), '0.001'),
      ('d1e7', JsonPrimitive(1.0E7), '1.0E7'),
      ('d9999999', JsonPrimitive(9999999.0), '9999999.0'),
      ('d100', JsonPrimitive(100.0), '100.0'),
      ('dneg0', JsonPrimitive(-0.0), '-0.0'),
      ('d0', JsonPrimitive(0.0), '0.0'),
      ('d15', JsonPrimitive(1.5), '1.5'),
      ('d03', JsonPrimitive(0.1 + 0.2), '0.30000000000000004'),
      ('dmin', JsonPrimitive(double.minPositive), '4.9E-324'),
      ('dmax', JsonPrimitive(double.maxFinite), '1.7976931348623157E308'),
      ('d1e21', JsonPrimitive(1.0E21), '1.0E21'),
      ('dmixed', JsonPrimitive(123456.789), '123456.789'),
      ('dnan', JsonPrimitive(double.nan), 'NaN'),
      ('dinf', JsonPrimitive(double.negativeInfinity), '-Infinity'),
      ('true', JsonPrimitive(true), 'true'),
      ('false', JsonPrimitive(false), 'false'),
      ('null', jsonNull, 'null'),
      ('nullStr', JsonPrimitive(null), 'null'),
      (
        'arr',
        JsonArray(<JsonElement>[s('a'), JsonPrimitive(1), JsonPrimitive(2.5), jsonNull, JsonPrimitive(true)]),
        '["a",1,2.5,null,true]',
      ),
      ('obj', JsonObject(<String, JsonElement>{'min': JsonPrimitive(1.0), 'max': jsonNull}), '{"min":1.0,"max":null}'),
      (
        'nested',
        JsonObject(<String, JsonElement>{
          'k"ey': JsonArray(<JsonElement>[JsonObject(<String, JsonElement>{}), JsonArray(<JsonElement>[])]),
          'n': JsonPrimitive(1.0E-4),
        }),
        r'{"k\"ey":[{},[]],"n":1.0E-4}',
      ),
      ('emptyArr', JsonArray(<JsonElement>[]), '[]'),
      ('emptyObj', JsonObject(<String, JsonElement>{}), '{}'),
    ];
    for (final (String name, JsonElement e, String expected) in texts) {
      test('toString $name', () => expect(e.toString(), expected));
    }

    test('nullPrimitiveIsTheJsonNullInstance', () {
      expect(identical(JsonPrimitive(null), JsonNull.instance), isTrue);
      expect(jsonNull.contentOrNull, isNull);
      expect(s('null').contentOrNull, 'null');
    });

    // kotlinx equality: by string-ness and content text, so the number type counts.
    final List<(String, JsonElement, JsonElement, bool)> equalities = <(String, JsonElement, JsonElement, bool)>[
      ('int-long', JsonPrimitive(1), JsonPrimitive(1), true),
      ('int-double', JsonPrimitive(1), JsonPrimitive(1.0), false),
      ('str-int', s('1'), JsonPrimitive(1), false),
      ('zero-negzero', JsonPrimitive(0.0), JsonPrimitive(-0.0), false),
      ('nan-nan', JsonPrimitive(double.nan), JsonPrimitive(double.nan), true),
      ('null-nullStr', jsonNull, JsonPrimitive(null), true),
      ('strNull-null', s('null'), jsonNull, false),
      (
        'obj-order',
        JsonObject(<String, JsonElement>{'a': JsonPrimitive(1), 'b': JsonPrimitive(2)}),
        JsonObject(<String, JsonElement>{'b': JsonPrimitive(2), 'a': JsonPrimitive(1)}),
        true,
      ),
      (
        'arr-order',
        JsonArray(<JsonElement>[JsonPrimitive(1), JsonPrimitive(2)]),
        JsonArray(<JsonElement>[JsonPrimitive(2), JsonPrimitive(1)]),
        false,
      ),
      ('true-parsed', JsonPrimitive(true), parseToJsonElement('true'), true),
      ('double-parsed', JsonPrimitive(1.0E7), parseToJsonElement('1.0E7'), true),
      ('str-true-bool', s('true'), JsonPrimitive(true), false),
    ];
    for (final (String name, JsonElement x, JsonElement y, bool equal) in equalities) {
      test('equals $name', () {
        expect(x == y, equal);
        expect(y == x, equal);
        if (equal) expect(x.hashCode, y.hashCode);
      });
    }

    // isDeleted reads kotlinx booleanOrNull, which ignores case and reads strings too.
    final List<(String, JsonElement, bool, bool?)> flags = <(String, JsonElement, bool, bool?)>[
      ('bool-true', JsonPrimitive(true), true, true),
      ('bool-false', JsonPrimitive(false), false, false),
      ('str-true', s('true'), true, true),
      ('str-TRUE', s('TRUE'), true, true),
      ('str-True', s('True'), true, true),
      ('str-false-longs', s('falſe'), false, false),
      ('str-space-true', s(' true'), false, null),
      ('str-true-space', s('true '), false, null),
      ('str-fullwidth', s('ｔrue'), false, null),
      ('str-FALSE', s('FALSE'), false, false),
      ('str-empty', s(''), false, null),
      ('int-1', JsonPrimitive(1), false, null),
      ('null', jsonNull, false, null),
      ('obj', JsonObject(<String, JsonElement>{'x': JsonPrimitive(true)}), false, null),
      ('arr', JsonArray(<JsonElement>[JsonPrimitive(true)]), false, null),
    ];
    for (final (String name, JsonElement v, bool deleted, bool? boolean) in flags) {
      test('isDeleted $name', () {
        expect(StampedDoc(fields: <String, JsonElement>{FieldMerge.deleted: v}).isDeleted, deleted);
        expect(v is JsonPrimitive ? v.booleanOrNull : null, boolean);
      });
    }

    // Equal stamps: the higher kotlinx text wins, in either order. Several pick a different winner than a plain Dart
    // comparison would (no quotes, Dart's num.toString, unescaped control characters).
    final List<(String, JsonElement, JsonElement, String)> ties = <(String, JsonElement, JsonElement, String)>[
      ('quote-vs-bang', s('Soup'), s('Soup!'), '"Soup"'),
      ('quote-vs-space', s('Soup'), s('Soup '), '"Soup"'),
      ('plain-prefix', s('Soup'), s('Soupy'), '"Soupy"'),
      ('escquote-vs-hash', s('a"'), s('a#'), r'"a\""'),
      ('ctl-vs-A', s('\u0001'), s('A'), r'"\u0001"'),
      ('newline-vs-bang', s('line\nx'), s('line!x'), r'"line\nx"'),
      ('tab-vs-hash', s('a\tb'), s('a#b'), r'"a\tb"'),
      ('long10-vs-9.5', JsonPrimitive(10), JsonPrimitive(9.5), '9.5'),
      ('long1-vs-1.0', JsonPrimitive(1), JsonPrimitive(1.0), '1.0'),
      ('1em4-vs-0.001', JsonPrimitive(0.0001), JsonPrimitive(0.001), '1.0E-4'),
      ('1e7-vs-1.5', JsonPrimitive(1.0E7), JsonPrimitive(1.5), '1.5'),
      ('1e7-vs-9999999', JsonPrimitive(1.0E7), JsonPrimitive(9999999.0), '9999999.0'),
      ('negzero-vs-zero', JsonPrimitive(-0.0), JsonPrimitive(0.0), '0.0'),
      ('0.3-vs-0.1+0.2', JsonPrimitive(0.3), JsonPrimitive(0.1 + 0.2), '0.30000000000000004'),
      ('null-vs-str', jsonNull, s('x'), 'null'),
      ('null-vs-emptystr', jsonNull, s(''), 'null'),
      ('null-vs-long', jsonNull, JsonPrimitive(5), 'null'),
      ('null-vs-true', jsonNull, JsonPrimitive(true), 'true'),
      ('null-vs-false', jsonNull, JsonPrimitive(false), 'null'),
      ('null-vs-obj', jsonNull, JsonObject(<String, JsonElement>{'a': JsonPrimitive(1)}), '{"a":1}'),
      ('null-vs-arr', jsonNull, JsonArray(<JsonElement>[JsonPrimitive(1)]), 'null'),
      ('true-vs-strtrue', JsonPrimitive(true), s('true'), 'true'),
      ('true-vs-false', JsonPrimitive(true), JsonPrimitive(false), 'true'),
      ('str4-vs-long4', s('4'), JsonPrimitive(4), '4'),
      ('ff61-vs-emoji', s('｡'), s('\u{1F600}'), '"｡"'),
      ('eacute-vs-z', s('é'), s('z'), '"é"'),
      (
        'obj-max-null-vs-2',
        JsonObject(<String, JsonElement>{'min': JsonPrimitive(1.0), 'max': jsonNull}),
        JsonObject(<String, JsonElement>{'min': JsonPrimitive(1.0), 'max': JsonPrimitive(2.0)}),
        '{"min":1.0,"max":null}',
      ),
      (
        'obj-keyorder',
        JsonObject(<String, JsonElement>{'a': JsonPrimitive(1), 'b': JsonPrimitive(2)}),
        JsonObject(<String, JsonElement>{'b': JsonPrimitive(2), 'a': JsonPrimitive(1)}),
        '{"b":2,"a":1}',
      ),
      ('arr-longer', JsonArray(<JsonElement>[s('a'), s('b')]), JsonArray(<JsonElement>[s('a')]), '["a"]'),
      ('arr-vs-str', JsonArray(<JsonElement>[s('a')]), s('a'), '["a"]'),
    ];
    StampedDoc one(JsonElement v) => StampedDoc(fields: <String, JsonElement>{'f': v}, ts: <String, int>{'f': 7});
    for (final (String name, JsonElement x, JsonElement y, String winner) in ties) {
      test('tieBreak $name', () {
        expect(FieldMerge.merge(one(x), one(y)).fields['f'].toString(), winner);
        expect(FieldMerge.merge(one(y), one(x)).fields['f'].toString(), winner);
        expect(FieldMerge.merge(one(x), one(y)), FieldMerge.merge(one(y), one(x)));
      });
    }

    test('tieBreak deletedVsUndeletedAtTheSameStampStaysDeleted', () {
      final StampedDoc undeleted =
          StampedDoc.stamped(<String, JsonElement>{FieldMerge.deleted: JsonPrimitive(false)}, 5);
      const String expected = 'StampedDoc(fields={isDeleted=true}, ts={isDeleted=5})';
      expect(FieldMerge.merge(StampedDoc.deleted(5), undeleted).toString(), expected);
      expect(FieldMerge.merge(undeleted, StampedDoc.deleted(5)).toString(), expected);
    });

    test('docs mergeKeepsKotlinKeyOrder', () {
      final StampedDoc a = StampedDoc(
        fields: <String, JsonElement>{'title': s('A'), 'notes': s('x')},
        ts: <String, int>{'title': 1, 'notes': 2},
      );
      final StampedDoc b = StampedDoc(
        fields: <String, JsonElement>{'rating': JsonPrimitive(4), 'title': s('B')},
        ts: <String, int>{'rating': 3, 'title': 1},
      );
      expect(
        FieldMerge.merge(a, b).toString(),
        'StampedDoc(fields={title="B", notes="x", rating=4}, ts={title=1, notes=2, rating=3})',
      );
      expect(
        FieldMerge.merge(b, a).toString(),
        'StampedDoc(fields={rating=4, title="B", notes="x"}, ts={rating=3, title=1, notes=2})',
      );
    });

    test('docs stampedDeletedEmpty', () {
      expect(
        StampedDoc.stamped(<String, JsonElement>{'title': s('x'), FieldMerge.deleted: JsonPrimitive(true)}, 5)
            .toString(),
        'StampedDoc(fields={title="x", isDeleted=true}, ts={title=5, isDeleted=5})',
      );
      expect(StampedDoc.deleted(9).toString(), 'StampedDoc(fields={isDeleted=true}, ts={isDeleted=9})');
      expect(StampedDoc.empty.toString(), 'StampedDoc(fields={}, ts={})');
    });

    test('docs legacyWithoutStampsGetsZeroStamps', () {
      final StampedDoc legacy =
          StampedDoc(fields: <String, JsonElement>{'title': s('Legacy'), 'n': JsonPrimitive(2.0)});
      final StampedDoc self = FieldMerge.merge(legacy, legacy);
      expect(self.toString(), 'StampedDoc(fields={title="Legacy", n=2.0}, ts={title=0, n=0})');
      expect(self == legacy, isFalse);
    });

    test('docs lastChangeReadsEveryStamp', () {
      final StampedDoc extraTs = StampedDoc(
        fields: <String, JsonElement>{'title': s('T')},
        ts: <String, int>{'title': 4, 'ghost': 99},
      );
      expect(extraTs.lastChange, 99);
      expect(FieldMerge.merge(extraTs, extraTs).toString(), 'StampedDoc(fields={title="T"}, ts={title=4})');
      expect(StampedDoc.empty.lastChange, 0);
      expect(StampedDoc(fields: <String, JsonElement>{'a': s('x')}, ts: <String, int>{'a': -5}).lastChange, -5);
    });

    group('revive', () {
      final StampedDoc del = StampedDoc(
        fields: <String, JsonElement>{'title': s('Soup'), FieldMerge.deleted: s('true'), 'notes': s('n')},
        ts: <String, int>{'title': 1, FieldMerge.deleted: 20, 'notes': 25},
      );
      final StampedDoc edit = StampedDoc(
        fields: <String, JsonElement>{'rating': JsonPrimitive(3), 'title': s('New')},
        ts: <String, int>{'rating': 40, 'title': 30},
      );

      test('takesTheNewestOtherStamp', () {
        expect(
          FieldMerge.merge(del, edit).toString(),
          'StampedDoc(fields={title="New", isDeleted=false, notes="n", rating=3}, '
          'ts={title=30, isDeleted=40, notes=25, rating=40})',
        );
        expect(
          FieldMerge.merge(edit, del).toString(),
          'StampedDoc(fields={rating=3, title="New", isDeleted=false, notes="n"}, '
          'ts={rating=40, title=30, isDeleted=40, notes=25})',
        );
      });

      test('appliesToADocAlreadyHoldingANewerEdit', () {
        expect(
          FieldMerge.merge(del, StampedDoc.empty).toString(),
          'StampedDoc(fields={title="Soup", isDeleted=false, notes="n"}, ts={title=1, isDeleted=25, notes=25})',
        );
      });

      test('zeroStampsStayDeleted', () {
        final StampedDoc zero =
            StampedDoc(fields: <String, JsonElement>{'title': s('x'), FieldMerge.deleted: JsonPrimitive(true)});
        expect(
          FieldMerge.merge(zero, StampedDoc.empty).toString(),
          'StampedDoc(fields={title="x", isDeleted=true}, ts={title=0, isDeleted=0})',
        );
        expect(
          FieldMerge.merge(StampedDoc.deleted(3), StampedDoc.empty).toString(),
          'StampedDoc(fields={isDeleted=true}, ts={isDeleted=3})',
        );
      });

      test('newerUndeleteWins', () {
        final StampedDoc undelete = StampedDoc(
          fields: <String, JsonElement>{FieldMerge.deleted: JsonPrimitive(false)},
          ts: <String, int>{FieldMerge.deleted: 50},
        );
        expect(
          FieldMerge.merge(del, undelete).toString(),
          'StampedDoc(fields={title="Soup", isDeleted=false, notes="n"}, ts={title=1, isDeleted=50, notes=25})',
        );
      });
    });

    test('changes countsTheNumberTypeAndTheStamp', () {
      final StampedDoc base = StampedDoc(
        fields: <String, JsonElement>{'amount': JsonPrimitive(1), 'n': JsonPrimitive(4), 's': s('1')},
        ts: <String, int>{'amount': 5, 'n': 5, 's': 5},
      );
      final StampedDoc merged = StampedDoc(
        fields: <String, JsonElement>{'amount': JsonPrimitive(1.0), 'n': JsonPrimitive(4), 's': JsonPrimitive(1)},
        ts: <String, int>{'amount': 5, 'n': 5, 's': 5},
      );
      expect(FieldMerge.changes(base, merged).toString(), 'StampedDoc(fields={amount=1.0, s=1}, ts={amount=5, s=5})');
      final StampedDoc stampOnly = StampedDoc(
        fields: <String, JsonElement>{'amount': JsonPrimitive(1), 'n': JsonPrimitive(4), 's': s('1'), 'new': jsonNull},
        ts: <String, int>{'amount': 6, 'n': 5, 's': 5},
      );
      expect(
        FieldMerge.changes(base, stampOnly).toString(),
        'StampedDoc(fields={amount=1, new=null}, ts={amount=6, new=0})',
      );
    });

    test('diff countsTheNumberTypeAndSignedZero', () {
      final Map<String, JsonElement> before = <String, JsonElement>{
        'a': JsonPrimitive(1),
        'b': jsonNull,
        'c': s('x'),
        'e': JsonPrimitive(0.0),
      };
      final Map<String, JsonElement> after = <String, JsonElement>{
        'a': JsonPrimitive(1.0),
        'd': jsonNull,
        'e': JsonPrimitive(-0.0),
      };
      expect(kotlinToString(FieldMerge.diff(before, after)), '{a=1.0, d=null, e=-0.0, c=null}');
      expect(
        kotlinToString(FieldMerge.diff(<String, JsonElement>{'x': jsonNull}, <String, JsonElement>{'x': jsonNull})),
        '{}',
      );
    });

    test('applyTo keepsLocalOrderAndAppendsNewFields', () {
      final JsonObject applied = FieldMerge.applyTo(
        <String, JsonElement>{'a': s('1'), 'b': s('2'), 'c': s('3')},
        StampedDoc(fields: <String, JsonElement>{'b': jsonNull, 'd': JsonPrimitive(1), 'a': s('z'), 'zz': jsonNull}),
      );
      expect(applied.toString(), '{"a":"z","c":"3","d":1}');
    });

    test('coalesce equalStampsGoByValueNotOrder', () {
      expect(
        FieldMerge.coalesce(<(Map<String, JsonElement>, int)>[
          (<String, JsonElement>{'t': s('B')}, 1),
          (<String, JsonElement>{'t': s('A')}, 1),
        ]).toString(),
        'StampedDoc(fields={t="B"}, ts={t=1})',
      );
      expect(
        FieldMerge.coalesce(<(Map<String, JsonElement>, int)>[
          (<String, JsonElement>{'t': s('A')}, 1),
          (<String, JsonElement>{'t': s('B')}, 1),
        ]).toString(),
        'StampedDoc(fields={t="B"}, ts={t=1})',
      );
      expect(
        FieldMerge.coalesce(<(Map<String, JsonElement>, int)>[
          (<String, JsonElement>{'t': s('new'), 'u': s('1')}, 9),
          (<String, JsonElement>{'t': s('old')}, 3),
        ]).toString(),
        'StampedDoc(fields={t="new", u="1"}, ts={t=9, u=9})',
      );
      expect(FieldMerge.coalesce(<(Map<String, JsonElement>, int)>[]).toString(), 'StampedDoc(fields={}, ts={})');
    });
  });

  // Dart-only: the bridge between plain Dart JSON values and elements. Reference: kotlinJsonEncode, itself checked
  // against kotlinx on the JVM in test/domain/kotlin_compat_test.dart.
  group('JsonElement conversions', () {
    final Map<String, Object?> plain = <String, Object?>{
      'i': 4,
      'd': 4.0,
      's': '4',
      'b': true,
      'n': null,
      'l': <Object?>[1, 1.5, 'x\u0001'],
      'm': <String, Object?>{'max': null, 'min': 1.0E7},
    };

    test('fromKeepsLongApartFromDouble', () {
      final JsonElement e = JsonElement.from(plain);
      expect(e.toString(), kotlinJsonEncode(plain));
      expect(
        e.toString(),
        r'{"i":4,"d":4.0,"s":"4","b":true,"n":null,"l":[1,1.5,"x\u0001"],"m":{"max":null,"min":1.0E7}}',
      );
      expect((e as JsonObject)['i'], isNot(e['d']));
    });

    test('toDartRoundTrips', () {
      final Map<String, Object?> back = (JsonElement.from(plain) as JsonObject).toDart();
      expect(back['i'], isA<int>());
      expect(back['d'], isA<double>());
      expect(back['s'], '4');
      expect(back['b'], isTrue);
      expect(back.containsKey('n'), isTrue);
      expect(back['n'], isNull);
      expect(kotlinJsonEncode(back), kotlinJsonEncode(plain));
      expect(back.keys.toList(), plain.keys.toList());
    });

    test('toDartOfLiterals', () {
      expect(const JsonLiteral('TRUE', isString: false).toDart(), isTrue);
      expect(const JsonLiteral('-0', isString: false).toDart(), 0);
      expect(const JsonLiteral('9223372036854775808', isString: false).toDart(), isA<double>());
      expect(const JsonLiteral('1.0E-4', isString: false).toDart(), 1.0E-4);
      expect(const JsonLiteral('true', isString: true).toDart(), 'true');
      expect(jsonNull.toDart(), isNull);
    });

    test('rawLiteralKeepsItsText', () {
      // Kotlin keeps the text of a literal it parsed or was given unquoted; only an equal text is equal.
      expect(const JsonLiteral('1e3', isString: false).toString(), '1e3');
      expect(const JsonLiteral('1e3', isString: false) == JsonPrimitive(1000.0), isFalse);
      expect(const JsonLiteral('1.0', isString: false), JsonPrimitive(1.0));
    });

    test('parseToJsonElementReadsKotlinText', () {
      const String text = r'{"k\"ey":[{},[]],"n":1.0E-4,"big":1.0E21,"s":"a\u0001b","x":null,"l":9007199254740993}';
      expect(parseToJsonElement(text).toString(), text);
      // Not kotlinx text: re-printed in Kotlin's form (kotlinx's own parser would keep `1e3`).
      expect(parseToJsonElement('1e3').toString(), '1000.0');
    });

    test('fromRejectsNonJson', () {
      expect(() => JsonElement.from(DateTime.utc(2026)), throwsArgumentError);
      expect(() => JsonElement.from(<Object?, Object?>{1: 'a'}), throwsArgumentError);
      expect(() => JsonPrimitive(<String>[]), throwsArgumentError);
      expect(identical(JsonElement.from(jsonNull), jsonNull), isTrue);
    });
  });
}
