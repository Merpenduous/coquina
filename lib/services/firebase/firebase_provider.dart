// Port of core/firebase/FirebaseProvider.kt (+ the debug/release AppCheckInstaller): the one place Firebase is
// initialised. Nothing touches the network until a client is first read.
//
// - Emulators (--dart-define=USE_EMULATORS=true, debug only): a NAMED app 'coquina-emulator' with [FirebaseConfig.
//   demoOptions] (project demo-coquina) pointed at the Local Emulator Suite on [FirebaseConfig.emulatorHost]. No App
//   Check. Debug traffic can never reach a real project from this app.
// - Otherwise (debug, profile and release phone builds): the DEFAULT app from the platform config, i.e. the real
//   recipe-14bb2. Android: the google-services Gradle plugin turns android\app\google-services.json (a git-ignored
//   copy of the Kotlin app's, holding both digital.bluegrass.coquina and .dev) into resources that
//   `Firebase.initializeApp()` reads, exactly as the Kotlin app's FirebaseApp did (Phase 6). The Google sign-in web
//   client id comes from `--dart-define-from-file=android-dart-defines.json` (git-ignored). A build without the file
//   (fresh clone) has no config: initialisation fails, [app] is null and the app runs signed out and offline on its
//   fakes, as a Kotlin build without google-services.json did (a release build refuses to build without it). Never
//   `flutterfire configure` (it can register apps). iOS needs GoogleService-Info.plist from a registered iOS app
//   (Todd's OK, Phase 7).
// - Host tests (`flutter test`): [app] is null unless allowUnderTests (Kotlin: never under Robolectric).
//
// Dart differences: initialisation is asynchronous, so call [init] once at start; after that [isAvailable] and the
// client getters are synchronous as in Kotlin. Storage (photo backup, Phase 4 part 2) is [storage]: null when the app
// has no bucket in its options (Kotlin: `firebase.storage` null), with Kotlin's retry limits (upload 30 s, download and
// other operations 20 s) and the Storage emulator (port 9199) when emulators are on.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';

import '../auth/app_check_diagnostics.dart';

/// Build-time Firebase settings (Kotlin: core BuildConfig from local.properties; here --dart-define).
/// [webClientId] blank means Google sign-in is not set up in this build.
@immutable
final class FirebaseConfig {
  const FirebaseConfig({required this.useEmulators, required this.emulatorHost, required this.webClientId});

  /// `--dart-define=USE_EMULATORS=true`, `EMULATOR_HOST=<pc lan ip>` (default 10.0.2.2, the PC from an Android
  /// emulator), `WEB_CLIENT_ID=<oauth web client id>` (never committed: Kotlin kept it in local.properties).
  factory FirebaseConfig.fromEnvironment() => const FirebaseConfig(
        useEmulators: bool.fromEnvironment('USE_EMULATORS'),
        emulatorHost: String.fromEnvironment('EMULATOR_HOST', defaultValue: '10.0.2.2'),
        webClientId: String.fromEnvironment('WEB_CLIENT_ID'),
      );

  final bool useEmulators;
  final String emulatorHost;
  final String webClientId;

  /// Must match Claude/firebase/firebase.json.
  static const int authPort = 9099;
  static const int firestorePort = 8080;
  static const int functionsPort = 5001;
  static const int storagePort = 9199;
  static const String functionsRegion = 'us-central1';
  static const String demoProjectId = 'demo-coquina';

  /// Named app for the emulator, so debug traffic can never reach a real project.
  static const String emulatorAppName = 'coquina-emulator';

  /// Hand-made options for the emulator. The "demo-" project prefix makes the Emulator Suite run fully offline; the
  /// api key and app id are dummies (not secrets) that the emulators accept.
  static const FirebaseOptions demoOptions = FirebaseOptions(
    apiKey: 'demo-coquina-not-a-real-key',
    appId: '1:000000000000:android:0000000000000000',
    messagingSenderId: '000000000000',
    projectId: demoProjectId,
    storageBucket: 'demo-coquina.appspot.com',
  );
}

/// Kotlin's debug/release AppCheckInstaller: Debug provider in debug builds (its token must be registered in the
/// Firebase console by Todd), Play Integrity in release on Android, App Attest in release on iOS (Phase 7: needs the
/// `com.apple.developer.devicecheck.appattest-environment = production` entitlement in ios/Runner/Runner.entitlements
/// and the iOS app's App Attest registration in the Firebase console, Todd's step). Profile builds count as release.
abstract final class AppCheckInstaller {
  /// Shown in Settings > Sign-in details.
  static String get provider => providerFor(debug: kDebugMode, ios: !kIsWeb && Platform.isIOS);

  @visibleForTesting
  static String providerFor({required bool debug, required bool ios}) =>
      debug ? 'Debug' : (ios ? 'App Attest' : 'Play Integrity');

  /// Optional App Check debug token for .dev builds, from the gitignored android-dart-defines.json
  /// ("APP_CHECK_DEBUG_TOKEN"). Todd creates it in the Firebase console (App Check > Manage debug tokens), so a
  /// sideloaded .dev build works without reading the phone's log over adb. Empty = the provider makes its own token.
  static const String _debugToken = String.fromEnvironment('APP_CHECK_DEBUG_TOKEN');

  static Future<void> install(FirebaseApp app) => FirebaseAppCheck.instanceFor(app: app).activate(
        providerAndroid: kDebugMode
            ? AndroidDebugProvider(debugToken: _debugToken.isEmpty ? null : _debugToken)
            : const AndroidPlayIntegrityProvider(),
        providerApple: kDebugMode
            ? AppleDebugProvider(debugToken: _debugToken.isEmpty ? null : _debugToken)
            : const AppleAppAttestProvider(),
      );
}

class FirebaseProvider {
  FirebaseProvider({FirebaseConfig? config, this.allowUnderTests = false})
      : config = config ?? FirebaseConfig.fromEnvironment(),
        _firestoreFactory = null,
        _availableForTests = false;

  /// Host tests of the client cache: no FirebaseApp (the plugins cannot run on the host); [firestore] makes a client.
  @visibleForTesting
  FirebaseProvider.withClients({required FirebaseFirestore Function() firestore, FirebaseConfig? config})
      : config = config ?? FirebaseConfig.fromEnvironment(),
        allowUnderTests = true,
        _firestoreFactory = firestore,
        _availableForTests = true;

  final FirebaseFirestore Function()? _firestoreFactory;
  final bool _availableForTests;

  final FirebaseConfig config;
  final bool allowUnderTests;

  /// True once [app] resolved to the hand-made demo-coquina emulator app.
  bool get usingEmulators => _usingEmulators;
  bool _usingEmulators = false;

  FirebaseApp? _app;
  Future<FirebaseApp?>? _init;

  /// Null when Firebase can't be used here (no platform config yet, or under tests). Valid after [init].
  FirebaseApp? get app => _app;

  bool get isAvailable => _app != null || _availableForTests;

  /// Initialises once; later calls return the same answer.
  Future<FirebaseApp?> init() => _init ??= _initialise();

  FirebaseAuth? _auth;
  FirebaseFirestore? _firestore;
  FirebaseFunctions? _functions;
  FirebaseStorage? _storage;
  bool _storageMade = false;

  FirebaseAuth get auth => _auth ??= () {
        final FirebaseAuth a = FirebaseAuth.instanceFor(app: _requireApp());
        if (_usingEmulators) a.useAuthEmulator(config.emulatorHost, FirebaseConfig.authPort);
        return a;
      }();

  /// Created (settings + emulator wiring) on first read and cached until [reset]: after `terminate()` the next read
  /// hands out a working client again. Always the persistent offline cache.
  FirebaseFirestore get firestore => _firestore ??= () {
        final FirebaseFirestore Function()? make = _firestoreFactory;
        if (make != null) return make();
        final FirebaseFirestore f = FirebaseFirestore.instanceFor(app: _requireApp());
        f.settings = const Settings(persistenceEnabled: true);
        if (_usingEmulators) f.useFirestoreEmulator(config.emulatorHost, FirebaseConfig.firestorePort);
        return f;
      }();

  FirebaseFunctions get functions => _functions ??= () {
        final FirebaseFunctions f = FirebaseFunctions.instanceFor(app: _requireApp(), region: FirebaseConfig.functionsRegion);
        if (_usingEmulators) f.useFunctionsEmulator(config.emulatorHost, FirebaseConfig.functionsPort);
        return f;
      }();

  /// Photo backup's Storage client, or null when this build's Firebase app has no storage bucket (or no app at all).
  FirebaseStorage? get storage {
    if (_storageMade) return _storage;
    _storageMade = true;
    final FirebaseApp? a = _app;
    final String? bucket = a?.options.storageBucket;
    if (a == null || bucket == null || bucket.isEmpty) return _storage = null;
    try {
      final FirebaseStorage s = FirebaseStorage.instanceFor(app: a, bucket: 'gs://$bucket');
      s.setMaxUploadRetryTime(const Duration(seconds: 30));
      s.setMaxDownloadRetryTime(const Duration(seconds: 20));
      s.setMaxOperationRetryTime(const Duration(seconds: 20));
      if (_usingEmulators) unawaited(s.useStorageEmulator(config.emulatorHost, FirebaseConfig.storagePort));
      return _storage = s;
    } on Object {
      return _storage = null;
    }
  }

  /// True when [firestore] has been created and not [reset] since.
  bool get hasFirestoreInstance => _firestore != null;

  /// Drops the cached Firestore and Functions clients so the next read creates them again (after the local data
  /// wipe's terminate). The app and auth stay.
  void reset() {
    _firestore = null;
    _functions = null;
  }

  /// Settings > Sign-in details: the App Check provider and a probe that asks for a token (no forced refresh) and
  /// hands back only its expiry (read from the token's own `exp` claim; the token itself never leaves the probe).
  AppCheckSource appCheckSource() {
    final FirebaseApp? a = _app;
    if (a == null) return const AppCheckSource('none', null, 'Firebase is not available in this build');
    if (_usingEmulators) return const AppCheckSource('none (emulators)', null, 'the emulators do not use App Check');
    return AppCheckSource(AppCheckInstaller.provider, () async {
      final String? token = await FirebaseAppCheck.instanceFor(app: a).getToken(false);
      final int? exp = jwtExpiryMillis(token);
      if (exp == null) throw StateError('App Check returned no token');
      return exp;
    });
  }

  /// The `exp` claim of a JWT, in epoch millis, or null.
  static int? jwtExpiryMillis(String? jwt) {
    if (jwt == null) return null;
    final List<String> parts = jwt.split('.');
    if (parts.length < 2) return null;
    try {
      final Object? claims = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
      final Object? exp = claims is Map<String, Object?> ? claims['exp'] : null;
      return exp is num ? (exp * 1000).toInt() : null;
    } on Object {
      return null;
    }
  }

  FirebaseApp _requireApp() =>
      _app ?? (throw StateError('Firebase is not available in this build (no platform config and emulators off)'));

  /// Kotlin `isRobolectric()`: true inside `flutter test`.
  static bool get isUnderTests => !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');

  Future<FirebaseApp?> _initialise() async {
    if (isUnderTests && !allowUnderTests) return null;
    try {
      if (config.useEmulators && kDebugMode) {
        _usingEmulators = true;
        for (final FirebaseApp a in Firebase.apps) {
          if (a.name == FirebaseConfig.emulatorAppName) return _app = a;
        }
        return _app = await Firebase.initializeApp(name: FirebaseConfig.emulatorAppName, options: FirebaseConfig.demoOptions);
      }
      // The real project from the platform config: google-services.json through the Gradle plugin on Android (see the
      // header). No options are passed, so nothing project-specific is compiled into Dart.
      final FirebaseApp a = await Firebase.initializeApp();
      await AppCheckInstaller.install(a);
      return _app = a;
    } on Object {
      // Kotlin logs "Firebase unavailable" and keeps the fakes.
      _usingEmulators = false;
      return _app = null;
    }
  }
}
