// Port of domain/sync/FieldMerge.kt.
//
// Kotlin and Dart phones merge the SAME Firestore documents, so every answer here must be byte-identical to Kotlin's.
// Field values are kotlinx JsonElements (lib/domain/kotlinx_json.dart, exported from this file): they keep a Long
// apart from a Double and compare and print exactly as kotlinx does, which the equal-stamp tie-break depends on.
// Stamps are epoch millis as Dart `int` (Kotlin Long).
//
// Map order follows Kotlin's LinkedHashMaps: merge() lists a's fields, then b's new ones; applyTo() keeps the local
// order and appends new fields. Firestore ignores field order, but toString() and nested JsonObject text do not.
import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import '../kotlin_compat.dart';
import '../kotlinx_json.dart';

export '../kotlinx_json.dart';

/// One synced document as the merge sees it: its field values plus, per field, the epoch millis when that field was
/// last written ("_ts" in Firestore). A field missing from [ts] counts as written at time 0 (oldest possible).
///
/// A null value ([JsonNull]) means "this field was cleared" and is kept, so a clear can win over an older edit.
/// Deletes are the boolean field [FieldMerge.deleted] with its own timestamp, never a removed document.
@immutable
final class StampedDoc {
  const StampedDoc({this.fields = const <String, JsonElement>{}, this.ts = const <String, int>{}});

  /// Kotlin `StampedDoc.EMPTY`.
  static const StampedDoc empty = StampedDoc();

  /// Every field in [fields] stamped with the same time (one local write).
  static StampedDoc stamped(Map<String, JsonElement> fields, int at) =>
      StampedDoc(fields: fields, ts: _stamps(<String, int>{for (final String k in fields.keys) k: at}));

  /// A delete tombstone written at [at].
  static StampedDoc deleted(int at) => stamped(<String, JsonElement>{FieldMerge.deleted: JsonPrimitive(true)}, at);

  final Map<String, JsonElement> fields;
  final Map<String, int> ts;

  int tsOf(String field) => ts[field] ?? 0;

  /// The [FieldMerge.deleted] field read with kotlinx `booleanOrNull`, so a string "true" (any case) also counts.
  bool get isDeleted {
    final JsonElement? flag = fields[FieldMerge.deleted];
    return flag is JsonPrimitive && flag.booleanOrNull == true;
  }

  /// Latest timestamp of any field, or 0. Like Kotlin it reads every [ts] entry, even one without a field.
  int get lastChange {
    int? max;
    for (final int t in ts.values) {
      if (max == null || t > max) max = t;
    }
    return max ?? 0;
  }

  bool get isEmpty => fields.isEmpty;

  /// Kotlin `copy(fields = .., ts = ..)`.
  StampedDoc copyWith({Map<String, JsonElement>? fields, Map<String, int>? ts}) =>
      StampedDoc(fields: fields ?? this.fields, ts: ts ?? this.ts);

  /// Kotlin data-class equality: both maps equal (order ignored), values compared as kotlinx JsonElements.
  @override
  bool operator ==(Object other) =>
      other is StampedDoc &&
      const MapEquality<String, JsonElement>().equals(other.fields, fields) &&
      const MapEquality<String, int>().equals(other.ts, ts);

  @override
  int get hashCode =>
      Object.hash(const MapEquality<String, JsonElement>().hash(fields), const MapEquality<String, int>().hash(ts));

  /// Kotlin's `StampedDoc(fields={title="Soup"}, ts={title=1})`, values printed as kotlinx JSON text.
  @override
  String toString() => 'StampedDoc(fields=${kotlinToString(fields)}, ts=${kotlinToString(ts)})';
}

Map<String, JsonElement> _fields(Map<String, JsonElement> m) => UnmodifiableMapView<String, JsonElement>(m);

Map<String, int> _stamps(Map<String, int> m) => UnmodifiableMapView<String, int>(m);

/// Last-write-wins **per field** (milestone 2 sync). Pure and deterministic: both phones and the server compute the
/// same answer from the same two inputs, in either order, so everybody converges.
///
/// Rules:
/// - Each field independently takes the value with the newer timestamp, so concurrent edits to different fields
///   both survive.
/// - Equal timestamps with different values: the value whose JSON text sorts higher wins (an arbitrary but shared
///   tie-break, so the merge is commutative). The text is kotlinx's `JsonElement.toString()`, compared by UTF-16 code
///   units like Kotlin's `String.compareTo`.
/// - Delete vs edit: [deleted] is just another field. After the per-field merge, if the document is deleted but some
///   other field was written *after* the delete, the edit revives it (`isDeleted = false`, stamped with that edit).
///   An edit older than the delete stays deleted.
abstract final class FieldMerge {
  /// Firestore field holding the per-field timestamps map. Kotlin `TS_FIELD`.
  static const String tsField = '_ts';

  /// Kotlin `DELETED`.
  static const String deleted = 'isDeleted';

  static StampedDoc merge(StampedDoc a, StampedDoc b) {
    final Map<String, JsonElement> fields = <String, JsonElement>{};
    final Map<String, int> ts = <String, int>{};
    // Kotlin `a.fields.keys + b.fields.keys`: a LinkedHashSet, a's keys first.
    for (final String key in <String>{...a.fields.keys, ...b.fields.keys}) {
      final bool inA = a.fields.containsKey(key);
      final bool inB = b.fields.containsKey(key);
      final bool takeB;
      if (!inA) {
        takeB = true;
      } else if (!inB) {
        takeB = false;
      } else {
        final int ta = a.tsOf(key);
        final int tb = b.tsOf(key);
        takeB = ta != tb ? tb > ta : b.fields[key]!.toString().compareTo(a.fields[key]!.toString()) > 0;
      }
      final StampedDoc src = takeB ? b : a;
      fields[key] = src.fields[key]!;
      ts[key] = src.tsOf(key);
    }
    return _revive(StampedDoc(fields: _fields(fields), ts: _stamps(ts)));
  }

  /// Applies the "an edit newer than the delete revives the document" rule.
  static StampedDoc _revive(StampedDoc doc) {
    if (!doc.isDeleted) return doc;
    final int deletedAt = doc.tsOf(deleted);
    int? newestOther;
    for (final MapEntry<String, int> e in doc.ts.entries) {
      if (e.key == deleted || !doc.fields.containsKey(e.key)) continue;
      if (newestOther == null || e.value > newestOther) newestOther = e.value;
    }
    if (newestOther == null) return doc;
    if (newestOther <= deletedAt) return doc;
    // Kotlin `map + pair`: a copy where an existing key keeps its place.
    return doc.copyWith(
      fields: _fields(<String, JsonElement>{...doc.fields, deleted: JsonPrimitive(false)}),
      ts: _stamps(<String, int>{...doc.ts, deleted: newestOther}),
    );
  }

  /// What [base] lacks compared with [merged]: the fields whose value or timestamp differ. Used to write only the
  /// winning local fields to the server, and to know whether a remote document changes anything locally.
  static StampedDoc changes(StampedDoc base, StampedDoc merged) {
    final List<String> keys = <String>[
      for (final String k in merged.fields.keys)
        if (!base.fields.containsKey(k) || base.fields[k] != merged.fields[k] || base.tsOf(k) != merged.tsOf(k)) k,
    ];
    return StampedDoc(
      fields: _fields(<String, JsonElement>{for (final String k in keys) k: merged.fields[k]!}),
      ts: _stamps(<String, int>{for (final String k in keys) k: merged.tsOf(k)}),
    );
  }

  /// The fields that differ between two snapshots of one object (e.g. a recipe before and after a save). A field
  /// present before and absent after was cleared and comes back as [JsonNull]. [before] null = a new object: every
  /// field of [after] counts (and [after] itself is returned, as in Kotlin).
  static Map<String, JsonElement> diff(Map<String, JsonElement>? before, Map<String, JsonElement> after) {
    if (before == null) return after;
    final Map<String, JsonElement> out = <String, JsonElement>{};
    for (final MapEntry<String, JsonElement> e in after.entries) {
      // A key missing from before reads null, which differs from every element (JsonNull included), as in Kotlin.
      if (before[e.key] != e.value) out[e.key] = e.value;
    }
    for (final String k in before.keys) {
      if (!after.containsKey(k) && before[k] is! JsonNull) out[k] = JsonNull.instance;
    }
    return _fields(out);
  }

  /// Folds queued local writes (oldest first) for one document into one stamped change. A later write of the same
  /// field replaces an earlier one; each field keeps the time of the write that set it. (At an EQUAL stamp the
  /// tie-break decides, not the order.) Kotlin `List<Pair<Map<String, JsonElement>, Long>>`.
  static StampedDoc coalesce(List<(Map<String, JsonElement>, int)> writes) => writes.fold(
        StampedDoc.empty,
        (StampedDoc acc, (Map<String, JsonElement>, int) w) => merge(acc, StampedDoc.stamped(w.$1, w.$2)),
      );

  /// Overlays the merged values onto a local object's fields: merged fields replace local ones, a [JsonNull] removes
  /// the field (so the model's default applies when it is decoded), and fields the merge doesn't know are kept.
  /// Decode the result with `Model.fromJson(applyTo(..).toDart())`.
  static JsonObject applyTo(Map<String, JsonElement> local, StampedDoc merged) {
    final Map<String, JsonElement> out = Map<String, JsonElement>.of(local);
    for (final MapEntry<String, JsonElement> e in merged.fields.entries) {
      if (e.value is JsonNull) {
        out.remove(e.key);
      } else {
        out[e.key] = e.value;
      }
    }
    return JsonObject(out);
  }
}
