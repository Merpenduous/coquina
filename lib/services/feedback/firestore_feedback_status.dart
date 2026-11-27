// Todd's change (1.0.20): the signed-in person's own `feedback/{id}` docs, for Settings > Feedback > "Your feedback".
// The query asks for uid == theirs (the 1.0.20 rule only allows that list). No orderBy, so no composite index is
// needed: sorted here. Anything that goes wrong (rules not live yet, offline with nothing cached, a timeout) answers
// null, never an error.
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../../domain/feedback/feedback.dart' show FeedbackLimits;
import '../../domain/feedback/feedback_status.dart';
import '../firebase/firebase_provider.dart';

/// One page of docs: (id, fields) per doc. Throwing = could not read.
typedef FeedbackQuery = Future<List<(String, Map<String, Object?>)>> Function(String uid);

class FirestoreFeedbackStatus implements FeedbackStatusReader {
  FirestoreFeedbackStatus({required this._isAvailable, required this._query, this.timeout = const Duration(seconds: 10)});

  factory FirestoreFeedbackStatus.of(FirebaseProvider firebase) =>
      FirestoreFeedbackStatus(isAvailable: () => firebase.isAvailable, query: firestoreQuery(() => firebase.firestore));

  final bool Function() _isAvailable;
  final FeedbackQuery _query;
  final Duration timeout;

  /// The most shown (a tester's whole history fits; the oldest beyond this are not worth a scroll).
  static const int limit = 50;

  @override
  Future<List<MyFeedback>?> mine(String uid) async {
    if (!_isAvailable() || uid.isEmpty) return null;
    try {
      final List<(String, Map<String, Object?>)> docs = await _query(uid).timeout(timeout);
      return MyFeedback.newestFirst(<MyFeedback>[
        for (final (String id, Map<String, Object?> f) in docs)
          MyFeedback.fromFields(id, f, createdAtMillis: _millis(f['createdAt'])),
      ]);
    } on Object {
      // permission-denied while the 1.0.20 rule is not deployed, unavailable, timeout: quietly unavailable.
      return null;
    }
  }

  static int? _millis(Object? v) => switch (v) {
        Timestamp() => v.millisecondsSinceEpoch,
        DateTime() => v.millisecondsSinceEpoch,
        int() => v,
        _ => null,
      };

  static FeedbackQuery firestoreQuery(FirebaseFirestore Function() firestore) => (String uid) async {
        final QuerySnapshot<Map<String, dynamic>> snap = await firestore()
            .collection(FeedbackLimits.collection)
            .where('uid', isEqualTo: uid)
            .limit(limit)
            .get();
        return <(String, Map<String, Object?>)>[
          for (final QueryDocumentSnapshot<Map<String, dynamic>> d in snap.docs) (d.id, d.data()),
        ];
      };
}
