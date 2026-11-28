// Todd's change (1.0.37): the Firebase side of FamilyNotifyDevices (firebase_messaging + Firestore).
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_messaging/firebase_messaging.dart';

import '../firebase/firebase_provider.dart';
import 'family_notify.dart';

class FirebasePushTokens implements PushTokens {
  FirebasePushTokens();

  FirebaseMessaging get _m => FirebaseMessaging.instance;

  @override
  Future<bool> askPermission() async {
    final NotificationSettings s = await _m.requestPermission();
    return s.authorizationStatus == AuthorizationStatus.authorized ||
        s.authorizationStatus == AuthorizationStatus.provisional;
  }

  @override
  // ignore: deprecated_member_use (register()/onRegistered need a web-style flow; getToken works on both phones)
  Future<String?> token() => _m.getToken();

  @override
  // ignore: deprecated_member_use
  Stream<String> get tokenRefresh => _m.onTokenRefresh;

  @override
  Stream<(String, String)> get foreground => FirebaseMessaging.onMessage
      .where((RemoteMessage m) => m.notification != null)
      .map((RemoteMessage m) => (m.notification!.title ?? '', m.notification!.body ?? ''));
}

class FirestoreDeviceDocs implements DeviceDocs {
  FirestoreDeviceDocs(this._fb);

  final FirebaseProvider _fb;

  DocumentReference<Map<String, dynamic>> _ref(String uid, String id) =>
      _fb.firestore.collection('users').doc(uid).collection('devices').doc(id);

  @override
  Future<void> put(String uid, String id, Map<String, Object?> data) =>
      _ref(uid, id).set(<String, Object?>{...data, 'updatedAt': FieldValue.serverTimestamp()});

  @override
  Future<void> remove(String uid, String id) => _ref(uid, id).delete();
}
