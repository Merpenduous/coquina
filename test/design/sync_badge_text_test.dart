// Port of core/src/test/.../designsystem/SyncBadgeTextTest.kt (3 tests), plus the badge widget itself.
import 'package:coquina/design/sync_badge.dart';
import 'package:coquina/design/theme.dart';
import 'package:coquina/domain/cloud_contracts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SyncBadgeTextTest', () {
    test('signedOutShowsNothing', () {
      expect(syncBadgeText(const SyncStatusSignedOut(), justSynced: false), isNull);
      expect(syncBadgeText(const SyncStatusSignedOut(), justSynced: true), isNull);
    });

    test('waitingStatesSayWillSync', () {
      for (final SyncStatus s in <SyncStatus>[
        const SyncStatusPending(3),
        const SyncStatusOffline(),
        const SyncStatusSyncing(),
        const SyncStatusError('x'),
      ]) {
        expect(syncBadgeText(s, justSynced: false), syncPendingText, reason: '$s');
      }
    });

    test('idleIsQuietExceptJustAfterSync', () {
      expect(syncBadgeText(const SyncStatusIdle(), justSynced: false), isNull);
      expect(syncBadgeText(const SyncStatusIdle(), justSynced: true), syncDoneText);
    });
  });

  testWidgets('the badge says Synced for 2.5 s after the waiting changes get through, then nothing', (
    WidgetTester tester,
  ) async {
    final ValueNotifier<SyncStatus> status = ValueNotifier<SyncStatus>(const SyncStatusPending(2));
    addTearDown(status.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: coquinaTheme(Brightness.light),
      home: Material(
        child: ValueListenableBuilder<SyncStatus>(
          valueListenable: status,
          builder: (BuildContext context, SyncStatus s, Widget? _) => SyncBadge(s),
        ),
      ),
    ));
    expect(find.text(syncPendingText), findsOneWidget);
    status.value = const SyncStatusIdle();
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text(syncDoneText), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 2600));
    await tester.pumpAndSettle();
    expect(find.text(syncDoneText), findsNothing);
    expect(find.text(syncPendingText), findsNothing);
  });
}
