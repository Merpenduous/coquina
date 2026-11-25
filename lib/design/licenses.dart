import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Adds the bundled fonts' SIL Open Font License texts to the app's licence page (showLicensePage).
void registerFontLicenses() {
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(<String>['Anton'], await _licenseText('assets/licenses/Anton-OFL.txt'));
    yield LicenseEntryWithLineBreaks(<String>['Nunito Sans'], await _licenseText('assets/licenses/NunitoSans-OFL.txt'));
  });
}

/// Anton-OFL.txt is CRLF (as copied from the Kotlin app); a stray \r would show as extra breaks on the licence page.
Future<String> _licenseText(String asset) async => (await rootBundle.loadString(asset)).replaceAll('\r\n', '\n');
