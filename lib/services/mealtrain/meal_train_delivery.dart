// Todd's change (1.0.33): "the receiver adds notes about when and where to deliver". The person the meals are for (a
// group member the organizer picks: recipientUid on the train) edits the private drop-off details (address, window,
// notes) and a delivery note on any day. Volunteers see them.
//
// These fields are read and written straight on Firestore (groups/{g}/mealTrains/{t}, .../private/details,
// .../slots/{id}), not through the meal train tables: the tables are fixed columns (Room schema parity) and the sync
// layer merges per field, so it never wipes fields it does not know. Every write stamps its fields in `_ts`, like the
// sync layer, so per-field last-write-wins still holds. Rules: firestore.rules isRecipient().
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../../domain/kotlin_compat.dart';
import '../firebase/firebase_provider.dart';

final class DeliveryInfo {
  const DeliveryInfo({this.recipientUid, this.address, this.window, this.notes, this.dayNotes = const <String, String>{}});

  /// Who the meals are for (a member), or null until the organizer picks them.
  final String? recipientUid;

  /// The private details; null when not set or not readable by this person.
  final String? address;
  final String? window;
  final String? notes;

  /// Slot id -> that day's delivery note.
  final Map<String, String> dayNotes;

  DeliveryInfo copyWith({Object? recipientUid = unset, Object? address = unset, Object? window = unset,
          Object? notes = unset, Map<String, String>? dayNotes}) =>
      DeliveryInfo(
        recipientUid: copyArg<String?>(recipientUid, this.recipientUid),
        address: copyArg<String?>(address, this.address),
        window: copyArg<String?>(window, this.window),
        notes: copyArg<String?>(notes, this.notes),
        dayNotes: dayNotes ?? this.dayNotes,
      );
}

abstract interface class MealTrainDeliveryRemote {
  AutoCloseable listen(String groupId, String trainId, void Function(DeliveryInfo) onInfo);

  /// Organizer: who the meals are for (null = nobody yet).
  Future<void> setRecipient(String groupId, String trainId, String? uid);

  /// Recipient or organizer: the private when-and-where (blank = cleared).
  Future<void> saveDetails(String groupId, String trainId, {String? address, String? window, String? notes});

  /// Recipient (or organizer): one day's note (blank = cleared).
  Future<void> setDayNote(String groupId, String trainId, String slotId, String? note);
}

String? _clean(String? v) {
  final String t = (v ?? '').trim();
  return t.isEmpty ? null : (t.length > 500 ? t.substring(0, 500) : t);
}

class FirestoreMealTrainDelivery implements MealTrainDeliveryRemote {
  FirestoreMealTrainDelivery(this._firebase, {int Function()? now})
      : _now = now ?? (() => DateTime.now().millisecondsSinceEpoch);

  final FirebaseProvider _firebase;
  final int Function() _now;

  FirebaseFirestore get _db => _firebase.firestore;

  DocumentReference<Map<String, dynamic>> _train(String g, String t) => _db.doc('groups/$g/mealTrains/$t');

  @override
  AutoCloseable listen(String groupId, String trainId, void Function(DeliveryInfo) onInfo) {
    DeliveryInfo info = const DeliveryInfo();
    void emit(DeliveryInfo next) {
      info = next;
      onInfo(info);
    }

    String? str(Object? v) => v is String && v.isNotEmpty ? v : null;
    final List<StreamSubscription<Object?>> subs = <StreamSubscription<Object?>>[
      _train(groupId, trainId).snapshots().listen(
            (DocumentSnapshot<Map<String, dynamic>> d) => emit(info.copyWith(recipientUid: str(d.data()?['recipientUid']))),
            onError: (Object _) {},
          ),
      _train(groupId, trainId).collection('slots').snapshots().listen(
            (QuerySnapshot<Map<String, dynamic>> q) => emit(info.copyWith(dayNotes: <String, String>{
              for (final QueryDocumentSnapshot<Map<String, dynamic>> d in q.docs)
                if (str(d.data()['deliveryNote']) case final String n) d.id: n,
            })),
            onError: (Object _) {},
          ),
      // Readable only by the organizer, the recipient and volunteers with a day (the rules refuse the rest).
      _train(groupId, trainId).collection('private').doc('details').snapshots().listen(
            (DocumentSnapshot<Map<String, dynamic>> d) => emit(info.copyWith(
                address: str(d.data()?['address']), window: str(d.data()?['dropoffWindow']), notes: str(d.data()?['dropoffNotes']))),
            onError: (Object _) {},
          ),
    ];
    return AutoCloseable(() {
      for (final StreamSubscription<Object?> s in subs) {
        unawaited(s.cancel());
      }
    });
  }

  Future<void> _set(DocumentReference<Map<String, dynamic>> ref, Map<String, Object?> fields) {
    final int at = _now();
    return ref.set(<String, Object?>{
      ...fields,
      'updatedAt': at,
      '_ts': <String, Object?>{for (final String k in fields.keys) k: at, 'updatedAt': at},
    }, SetOptions(merge: true));
  }

  @override
  Future<void> setRecipient(String groupId, String trainId, String? uid) =>
      _set(_train(groupId, trainId), <String, Object?>{'recipientUid': uid});

  @override
  Future<void> saveDetails(String groupId, String trainId, {String? address, String? window, String? notes}) =>
      _set(_train(groupId, trainId).collection('private').doc('details'), <String, Object?>{
        'address': _clean(address),
        'dropoffWindow': _clean(window),
        'dropoffNotes': _clean(notes),
      });

  @override
  Future<void> setDayNote(String groupId, String trainId, String slotId, String? note) =>
      _set(_train(groupId, trainId).collection('slots').doc(slotId), <String, Object?>{'deliveryNote': _clean(note)});
}

/// In memory, for tests.
class FakeMealTrainDelivery implements MealTrainDeliveryRemote {
  DeliveryInfo info = const DeliveryInfo();
  final List<void Function(DeliveryInfo)> _listeners = <void Function(DeliveryInfo)>[];

  void _emit() {
    for (final void Function(DeliveryInfo) l in List<void Function(DeliveryInfo)>.of(_listeners)) {
      l(info);
    }
  }

  @override
  AutoCloseable listen(String groupId, String trainId, void Function(DeliveryInfo) onInfo) {
    _listeners.add(onInfo);
    scheduleMicrotask(() => onInfo(info));
    return AutoCloseable(() => _listeners.remove(onInfo));
  }

  @override
  Future<void> setRecipient(String groupId, String trainId, String? uid) async {
    info = info.copyWith(recipientUid: uid);
    _emit();
  }

  @override
  Future<void> saveDetails(String groupId, String trainId, {String? address, String? window, String? notes}) async {
    info = info.copyWith(address: _clean(address), window: _clean(window), notes: _clean(notes));
    _emit();
  }

  @override
  Future<void> setDayNote(String groupId, String trainId, String slotId, String? note) async {
    final Map<String, String> notes = Map<String, String>.of(info.dayNotes);
    final String? n = _clean(note);
    if (n == null) {
      notes.remove(slotId);
    } else {
      notes[slotId] = n;
    }
    info = info.copyWith(dayNotes: notes);
    _emit();
  }
}
