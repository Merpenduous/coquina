import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Adds the bundled fonts' SIL Open Font License texts to the app's licence page (showLicensePage).
void registerFontLicenses() {
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(<String>['Anton'], await _licenseText('assets/licenses/Anton-OFL.txt'));
    yield LicenseEntryWithLineBreaks(<String>['Nunito Sans'], await _licenseText('assets/licenses/NunitoSans-OFL.txt'));
    // Todd's change (1.0.22): the offline voice engine in the Android app (hands-free without a speech recognizer).
    yield const LicenseEntryWithLineBreaks(<String>['Vosk', 'JNA'], voskLicense);
  });
}

/// Todd's change (1.0.22): the offline voice engine's notice.
const String voskLicense = 'Vosk speech recognition (Android library, and the vosk-model-small-en-us-0.15 voice '
    'pack, which is downloaded only when you ask for it). Copyright Alpha Cephei Inc. Licensed under the Apache License, Version '
    '2.0: https://www.apache.org/licenses/LICENSE-2.0\n\n'
    'Java Native Access (JNA). Licensed under the Apache License, Version 2.0 (or LGPL 2.1): '
    'https://github.com/java-native-access/jna\n\n'
    'Unless required by applicable law or agreed to in writing, software distributed under the License is '
    'distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.';

/// Anton-OFL.txt is CRLF (as copied from the Kotlin app); a stray \r would show as extra breaks on the licence page.
Future<String> _licenseText(String asset) async => (await rootBundle.loadString(asset)).replaceAll('\r\n', '\n');
