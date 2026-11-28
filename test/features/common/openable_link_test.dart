// Security review (1.0.38): only web, mail and phone links leave the app; a group invite code comes from a secure
// random source.
import 'package:coquina/domain/groups/groups.dart';
import 'package:coquina/features/common/platform_actions.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('web, mail and phone links open; app schemes and junk never do', () {
    for (final String ok in <String>['https://example.com/pie', 'http://x.org', 'mailto:a@b.c', 'tel:+15551234567']) {
      expect(openableLink(ok), isTrue, reason: ok);
    }
    for (final String bad in <String>[
      'intent://scan/#Intent;scheme=zxing;package=com.x;end',
      'javascript:alert(1)',
      'file:///data/data/digital.bluegrass.coquina/databases/recipes.db',
      'content://x/y',
      'market://details?id=x',
      'coquina://join/ABCD2345',
      'http://',
      '',
      'not a link',
    ]) {
      expect(openableLink(bad), isFalse, reason: bad);
    }
  });

  test('invite codes keep their shape and do not repeat', () {
    final Set<String> seen = <String>{for (int i = 0; i < 500; i++) InviteCodes.generate()};
    expect(seen.length, 500);
    expect(seen.every(InviteCodes.isValidShape), isTrue);
  });
}
