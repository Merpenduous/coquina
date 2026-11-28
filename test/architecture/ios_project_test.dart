// Phase 7 (iPhone): the iOS project cannot be built on this Windows PC, so its configuration is pinned here instead:
// Info.plist (URL scheme, document types mirroring the Android VIEW filters, usage strings), the entitlements (Sign in
// with Apple, App Group, App Attest), the privacy manifest, the Xcode project's Share Extension target, the Swift
// halves of every Android channel, codemagic.yaml's names (Todd sets them up in Codemagic) and the ignore rules for
// Apple keys. A Codemagic (macOS) build is still the real check: see HANDOVER.md "Phase 7 (iPhone code)".
import 'dart:io';

import 'package:coquina/features/common/ios_intake.dart';
import 'package:flutter_test/flutter_test.dart';

/// A small Apple plist (XML) reader: dict, array, key, string, integer, true, false.
Object? readPlist(String path) {
  final String xml = File(path).readAsStringSync().replaceAll('\r', '').replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '');
  final Iterable<RegExpMatch> tokens =
      RegExp(r'<(/?)(dict|array|key|string|integer|true|false)(/?)>([^<]*)').allMatches(xml);
  final List<RegExpMatch> t = tokens.toList();
  int i = 0;
  String unescape(String s) =>
      s.replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&quot;', '"').replaceAll('&amp;', '&');
  Object? value() {
    final RegExpMatch m = t[i++];
    final String tag = m.group(2)!;
    switch (tag) {
      case 'true':
        return true;
      case 'false':
        return false;
      case 'string':
      case 'integer':
      case 'key':
        final String text = unescape(m.group(4)!);
        i++; // the closing tag
        return tag == 'integer' ? int.parse(text) : text;
      case 'array':
        if (m.group(3) == '/') return <Object?>[];
        final List<Object?> out = <Object?>[];
        while (!(t[i].group(1) == '/' && t[i].group(2) == 'array')) {
          out.add(value());
        }
        i++;
        return out;
      case 'dict':
        if (m.group(3) == '/') return <String, Object?>{};
        final Map<String, Object?> out = <String, Object?>{};
        while (!(t[i].group(1) == '/' && t[i].group(2) == 'dict')) {
          final String k = value()! as String;
          out[k] = value();
        }
        i++;
        return out;
    }
    throw StateError('unexpected <$tag>');
  }

  return value();
}

Map<String, Object?> dict(String path) => readPlist(path)! as Map<String, Object?>;

void main() {
  final Map<String, Object?> info = dict('ios/Runner/Info.plist');
  final Map<String, Object?> ext = dict('ios/ShareExtension/Info.plist');
  final String pbx = File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync().replaceAll('\r', '');
  final String swift = File('ios/Runner/CoquinaNative.swift').readAsStringSync();
  final String shareSwift = File('ios/ShareExtension/ShareViewController.swift').readAsStringSync();
  final String manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync().replaceAll('\r', '');

  /// The extensions the Android manifest opens by file name (`.*\\.ext`).
  final Set<String> androidExtensions = <String>{
    for (final RegExpMatch m in RegExp(r'android:pathPattern="\.\*\\\\\.([a-z0-9]+)"').allMatches(manifest)) m.group(1)!,
  };

  /// Imported type identifier -> its file name extensions.
  final Map<String, List<String>> imported = <String, List<String>>{
    for (final Object? d in info['UTImportedTypeDeclarations']! as List<Object?>)
      (d! as Map<String, Object?>)['UTTypeIdentifier']! as String: <String>[
        for (final Object? e
            in ((d as Map<String, Object?>)['UTTypeTagSpecification']! as Map<String, Object?>)['public.filename-extension']!
                as List<Object?>)
          e! as String,
      ],
  };

  group('Info.plist', () {
    test('nameVersionAndTheCoquinaScheme', () {
      expect(info['CFBundleDisplayName'], 'Coquina');
      expect(info['CFBundleVersion'], r'$(FLUTTER_BUILD_NUMBER)');
      expect(info['CFBundleShortVersionString'], r'$(FLUTTER_BUILD_NAME)');
      final List<Object?> types = info['CFBundleURLTypes']! as List<Object?>;
      final List<Object?> schemes = (types.first! as Map<String, Object?>)['CFBundleURLSchemes']! as List<Object?>;
      expect(schemes, <String>['coquina']);
      // The Google REVERSED_CLIENT_ID scheme is added at build time (codemagic.yaml), never committed.
      expect(types, hasLength(1));
      expect(File('ios/Runner/Info.plist').readAsStringSync(), isNot(contains('com.googleusercontent.apps')));
    });

    test('documentsAreCopiedIn_neverOpenedInPlace', () => expect(info['LSSupportsOpeningDocumentsInPlace'], isFalse));

    test('usageStringsForThePhotoPicker_andExportCompliance', () {
      expect(info['NSPhotoLibraryUsageDescription'], isA<String>());
      expect(info['NSCameraUsageDescription'], isA<String>());
      expect(info['ITSAppUsesNonExemptEncryption'], isFalse);
      expect(info['UIBackgroundModes'], isNull, reason: 'background work is deferred (Todd)');
    });

    test('documentTypes_mirrorTheAndroidViewFilters', () {
      final Map<String, Object?> doc = (info['CFBundleDocumentTypes']! as List<Object?>).single! as Map<String, Object?>;
      expect(doc['LSHandlerRank'], 'Alternate');
      final List<Object?> types = doc['LSItemContentTypes']! as List<Object?>;
      // Android VIEW by type: zip, gzip, json, csv.
      expect(types, containsAll(<String>['public.zip-archive', 'org.gnu.gnu-zip-archive', 'public.json',
          'public.comma-separated-values-text']));
      // Android VIEW by name: every extension has an imported type that the document types list.
      expect(androidExtensions, containsAll(<String>['paprikarecipes', 'mxp', 'mmf', 'fdxz']));
      for (final String e in androidExtensions.where((String e) => e != 'zip')) {
        final String? id = imported.entries.where((MapEntry<String, List<String>> it) => it.value.contains(e)).firstOrNull?.key;
        expect(id, isNotNull, reason: '.$e has no imported type');
        expect(types, contains(id), reason: '.$e is not a document type');
      }
    });
  });

  group('Share Extension', () {
    test('activationRule_offersLinksTextAndEveryExportType', () {
      final Map<String, Object?> ns = ext['NSExtension']! as Map<String, Object?>;
      expect(ns['NSExtensionPointIdentifier'], 'com.apple.share-services');
      expect(ns['NSExtensionPrincipalClass'], r'$(PRODUCT_MODULE_NAME).ShareViewController');
      final String rule = (ns['NSExtensionAttributes']! as Map<String, Object?>)['NSExtensionActivationRule']! as String;
      for (final String id in <String>[
        'public.url', 'public.plain-text', 'public.zip-archive', 'org.gnu.gnu-zip-archive', 'public.json', 'public.xml',
        'public.html', 'public.comma-separated-values-text', ...imported.keys,
      ]) {
        expect(rule, contains('"$id"'), reason: id);
      }
      for (final String id in imported.keys) {
        expect(shareSwift, contains('"$id"'), reason: 'ShareViewController.fileTypes misses $id');
      }
    });

    test('sameVersionAsTheApp', () {
      expect(ext['CFBundleVersion'], r'$(FLUTTER_BUILD_NUMBER)');
      expect(ext['CFBundleShortVersionString'], r'$(FLUTTER_BUILD_NAME)');
    });

    test('writesWhatTheAppReads', () {
      expect(shareSwift, contains('static let manifestName = "${IosShareInbox.manifestName}"'));
      expect(shareSwift, contains('static let inboxName = "ShareInbox"'));
      expect(swift, contains('static let shareInboxName = "ShareInbox"'));
      expect(shareSwift, contains('".tmp-"'));
      expect(shareSwift, contains('250 * 1024 * 1024'));
    });
  });

  group('entitlements and privacy', () {
    test('runner_signInWithApple_appGroup_appAttestProduction', () {
      final Map<String, Object?> e = dict('ios/Runner/Runner.entitlements');
      expect(e['com.apple.developer.applesignin'], <String>['Default']);
      expect(e['com.apple.security.application-groups'], <String>['group.digital.bluegrass.coquina']);
      expect(e['com.apple.developer.devicecheck.appattest-environment'], 'production');
    });

    test('shareExtension_sameAppGroup', () {
      final Map<String, Object?> e = dict('ios/ShareExtension/ShareExtension.entitlements');
      expect(e['com.apple.security.application-groups'], <String>['group.digital.bluegrass.coquina']);
      expect(swift, contains('"group.digital.bluegrass.coquina"'));
      expect(shareSwift, contains('"group.digital.bluegrass.coquina"'));
    });

    test('privacyManifest_noTracking_declaresWhatTheAppCollects', () {
      final Map<String, Object?> pm = dict('ios/Runner/PrivacyInfo.xcprivacy');
      expect(pm['NSPrivacyTracking'], isFalse);
      final List<String> collected = <String>[
        for (final Object? d in pm['NSPrivacyCollectedDataTypes']! as List<Object?>)
          (d! as Map<String, Object?>)['NSPrivacyCollectedDataType']! as String,
      ];
      expect(collected, containsAll(<String>[
        'NSPrivacyCollectedDataTypeEmailAddress', 'NSPrivacyCollectedDataTypeName', 'NSPrivacyCollectedDataTypeUserID',
        'NSPrivacyCollectedDataTypePhotosorVideos', 'NSPrivacyCollectedDataTypeOtherUserContent',
        'NSPrivacyCollectedDataTypeCustomerSupport',
      ]));
      for (final Object? d in pm['NSPrivacyCollectedDataTypes']! as List<Object?>) {
        expect((d! as Map<String, Object?>)['NSPrivacyCollectedDataTypeTracking'], isFalse);
      }
      final List<String> apis = <String>[
        for (final Object? d in pm['NSPrivacyAccessedAPITypes']! as List<Object?>)
          (d! as Map<String, Object?>)['NSPrivacyAccessedAPIType']! as String,
      ];
      expect(apis, containsAll(<String>['NSPrivacyAccessedAPICategoryFileTimestamp',
          'NSPrivacyAccessedAPICategorySystemBootTime']));
      expect(dict('ios/ShareExtension/PrivacyInfo.xcprivacy')['NSPrivacyTracking'], isFalse);
    });
  });

  group('Xcode project', () {
    test('runnerSignsWithItsEntitlements_andBundlesTheNewFiles', () {
      expect(RegExp(r'CODE_SIGN_ENTITLEMENTS = Runner/Runner\.entitlements;').allMatches(pbx), hasLength(3));
      for (final String f in <String>[
        'CoquinaNative.swift in Sources',
        'PrivacyInfo.xcprivacy in Resources',
        'GoogleService-Info.plist in Resources',
        'ShareViewController.swift in Sources',
        'ShareExtension.appex in Embed Foundation Extensions',
      ]) {
        expect(pbx, contains('/* $f */'), reason: f);
      }
    });

    test('shareExtensionTarget_bundleIdEntitlementsAndPlist', () {
      expect(pbx, contains('productType = "com.apple.product-type.app-extension";'));
      expect(RegExp(r'PRODUCT_BUNDLE_IDENTIFIER = digital\.bluegrass\.coquina\.ShareExtension;').allMatches(pbx),
          hasLength(3));
      expect(RegExp(r'CODE_SIGN_ENTITLEMENTS = ShareExtension/ShareExtension\.entitlements;').allMatches(pbx),
          hasLength(3));
      expect(RegExp(r'INFOPLIST_FILE = ShareExtension/Info\.plist;').allMatches(pbx), hasLength(3));
      // Xcode refuses to archive an extension built with NO (first Codemagic archive, 2026-11-25).
      expect(RegExp(r'APPLICATION_EXTENSION_API_ONLY = YES;').allMatches(pbx), hasLength(3));
      expect(pbx, isNot(contains('APPLICATION_EXTENSION_API_ONLY = NO;')));
      // 1.0.13 (store readiness): the extension never opens the app (no openURL by selector, which App Review treats
      // as private API, and never the extension-unavailable `UIApplication.open`); it says "Saved. Open Coquina to
      // finish." instead, and the app reads the inbox on its next open.
      expect(shareSwift, isNot(contains('NSSelectorFromString')));
      expect(shareSwift, isNot(contains('openURL')));
      expect(shareSwift, contains('Saved. Open Coquina to finish.'));
      expect(shareSwift, isNot(contains('.open(link')));
      expect(shareSwift, isNot(contains('UIApplication.shared')));
      expect(RegExp(r'PRODUCT_BUNDLE_IDENTIFIER = digital\.bluegrass\.coquina;').allMatches(pbx), hasLength(3));
    });

    // 1.0.13: iPhone only (Todd), for the app and the extension, in every configuration; no target overrides it.
  test('iPhoneOnly_targetedDeviceFamilyIs1Everywhere', () {
    final Iterable<String> families =
        RegExp(r'TARGETED_DEVICE_FAMILY = "?([0-9,]+)"?;').allMatches(pbx).map((RegExpMatch m) => m.group(1)!);
    expect(families.length, greaterThanOrEqualTo(6));
    expect(families.toSet(), <String>{'1'});
  });

  test('extensionsAreEmbeddedBeforeThinBinary', () {
      // After "Thin Binary", Xcode 15+ reports a dependency cycle for Flutter apps with an extension.
      final int start = pbx.indexOf('\t\t97C146ED1CF9000F007C117D /* Runner */ = {');
      final String target = pbx.substring(start, pbx.indexOf('\n\t\t};', start));
      final String phases = target.substring(target.indexOf('buildPhases = ('), target.indexOf('buildRules'));
      expect(phases, contains('Embed Foundation Extensions'));
      expect(phases.indexOf('Embed Foundation Extensions'), lessThan(phases.indexOf('Thin Binary')));
    });

    test('everyObjectIdIsUnique_andTheTeamIsBluegrassDigitals', () {
      final Iterable<String> defs =
          RegExp(r'^\t\t([0-9A-F]{24}) .*= \{', multiLine: true).allMatches(pbx).map((RegExpMatch m) => m.group(1)!);
      expect(defs.toSet().length, defs.length);
      // Bluegrass Digital Strategies LLC (supplied by Todd 2026-11-25): Runner and ShareExtension, all three configs.
      expect(RegExp(r'DEVELOPMENT_TEAM = (\w+);').allMatches(pbx).map((RegExpMatch m) => m.group(1)).toList(),
          List<String>.filled(6, 'M8QF559MUV'));
      expect(File('codemagic.yaml').readAsStringSync(), contains('APPLE_TEAM_ID: M8QF559MUV'));
      expect(RegExp(r'IPHONEOS_DEPLOYMENT_TARGET = ([0-9.]+);').allMatches(pbx).map((RegExpMatch m) => m.group(1)).toSet(),
          <String>{'15.0'});
    });
  });

  group('native channels', () {
    test('everyAndroidChannelHasAnIosHalf', () {
      for (final String name in <String>['diagnostics', 'screen', 'battery', 'notifications', 'intake']) {
        expect(swift, contains('"digital.bluegrass.coquina/$name"'), reason: name);
      }
      expect(File('ios/Runner/AppDelegate.swift').readAsStringSync(), contains('CoquinaNative.register(with: registrar)'));
    });

    test('theNotificationsChannelAnswersEveryMethodAndroidDoes', () {
      final String kotlin =
          File('android/app/src/main/kotlin/digital/bluegrass/coquina/NotificationsChannel.kt').readAsStringSync();
      final Set<String> methods = <String>{
        for (final RegExpMatch m in RegExp(r'^\s+"([a-zA-Z]+)" ->', multiLine: true).allMatches(kotlin)) m.group(1)!,
      };
      expect(methods, containsAll(<String>['state', 'scheduleTimer', 'scheduleReminder', 'cancelReminder']));
      for (final String m in methods) {
        expect(swift, contains('case "$m"'), reason: m);
      }
      expect(swift, contains('"timerAlarm"'));
      expect(swift, contains('static let pendingLimit = 64'));
    });
  });

  group('codemagic.yaml and ignore rules', () {
    final String yaml = File('codemagic.yaml').readAsStringSync();

    test('theNamesToddSetsUp', () {
      expect(yaml, contains('  ios-testflight:'));
      expect(yaml, contains('app_store_connect: Codemagic'));
      expect(yaml, contains('- coquina_ios'));
      expect(yaml, contains(r'$GOOGLE_SERVICE_INFO_PLIST'));
      expect(yaml, contains('ios/Runner/GoogleService-Info.plist'));
      expect(yaml, contains('distribution_type: app_store'));
      expect(yaml, contains('bundle_identifier: digital.bluegrass.coquina'));
    });

    test('testFlightOnly_neverTheAppStore_neverPlay', () {
      expect(yaml, contains('submit_to_testflight: true'));
      expect(yaml, contains('submit_to_app_store: false'));
      expect(yaml, isNot(contains('submit_to_app_store: true')));
      expect(yaml, isNot(contains('google_play')));
      // 2026-11-28 (CI/auto-deploy): ios-testflight also starts on a push to main; never on tags or other branches.
      if (yaml.contains('triggering:')) {
        expect(yaml, contains('pattern: main'));
        expect(yaml, isNot(contains('- tag')));
        expect(yaml, isNot(contains('pull_request')));
      }
    });

    test('appleKeysAndTheFirebasePlistAreIgnored', () {
      final List<String> rules = File('.gitignore').readAsStringSync().replaceAll('\r', '').split('\n');
      expect(rules, containsAll(<String>['GoogleService-Info.plist', '*.p8', '*.p12', '*.mobileprovision']));
      expect(File('ios/Runner/GoogleService-Info.plist').existsSync() && _tracked('ios/Runner/GoogleService-Info.plist'),
          isFalse);
    });
  });
}

/// True when git tracks [path] (false outside a git checkout).
bool _tracked(String path) {
  try {
    final ProcessResult r = Process.runSync('git', <String>['ls-files', '--error-unmatch', path]);
    return r.exitCode == 0;
  } on Object {
    return false;
  }
}
