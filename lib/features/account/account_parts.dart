// Port of ui/account/AccountParts.kt: what signing in unlocks (first run and the signed-out Account card), the
// initial badge, and the one-line labels for sync and Plus.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/colors.dart';
import '../../design/spacing.dart';
import '../../design/type.dart';
import '../../domain/cloud_contracts.dart';
import '../../domain/kotlin_compat.dart';
import '../common/advanced_features.dart';
import '../common/feature_flags.dart';

/// What signing in unlocks. Shared by the first-run sign-in step and the signed-out Account card.
const List<(IconData, String, String)> signInBenefits = <(IconData, String, String)>[
  (
    Icons.sync_rounded,
    'Sync between phones',
    'Your recipes, plans and lists on every phone you sign in on. Photos you add are backed up to your private '
        'account storage, over Wi-Fi. You can switch that off in Settings.',
  ),
  // Todd's change (1.0.2): the meal-train half of this line goes while meal trains are parked.
  (
    Icons.groups_rounded,
    'Groups',
    kMealTrainsEnabled
        ? 'Share a recipe box with family and plan meal trains together.'
        : 'Share a recipe box with family.',
  ),
  (Icons.auto_awesome_rounded, 'Advanced features', 'Clean up imports, simplify steps and fill your week.'),
];

class SignInBenefits extends ConsumerWidget {
  const SignInBenefits({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    // Todd's change (1.0.15): no Advanced features line while they are switched off.
    final bool advanced = advancedFeaturesOn(ref);
    final List<(IconData, String, String)> shown = <(IconData, String, String)>[
      for (final (IconData, String, String) b in signInBenefits)
        if (advanced || b.$1 != Icons.auto_awesome_rounded) b,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (int i = 0; i < shown.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(height: Spacing.md),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(shape: BoxShape.circle, color: scheme.primaryContainer),
                alignment: Alignment.center,
                child: Icon(shown[i].$1, color: scheme.primary, size: 20),
              ),
              const SizedBox(width: Spacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(shown[i].$2, style: text.labelLarge!.copyWith(color: scheme.onSurface)),
                    Text(shown[i].$3, style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant)),
                  ],
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// Kotlin `AuthUser.initial()`: first letter or digit of the name (or email), upper-cased. Null when there is none.
String? initialOf(AuthUser user) {
  final String? name = user.displayName;
  final String? source = (name != null && name.kotlinIsNotBlank) ? name : user.email;
  if (source == null) return null;
  for (final int rune in source.trim().runes) {
    final String c = String.fromCharCode(rune);
    if (RegExp(r'^[\p{L}\p{N}]$', unicode: true).hasMatch(c)) return c.toUpperCase();
  }
  return null;
}

/// Tomato circle with the person's Anton initial (no photo download: offline-first, and no broken images). Hidden from
/// TalkBack (the name is read next to it).
class UserInitialBadge extends StatelessWidget {
  const UserInitialBadge(this.user, {super.key, this.size = 64});

  final AuthUser user;
  final double size;

  @override
  Widget build(BuildContext context) {
    final CoquinaColors colors = CoquinaColors.of(context);
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(shape: BoxShape.circle, color: colors.brand),
        alignment: Alignment.center,
        child: Text(
          initialOf(user) ?? 'C',
          style: TextStyle(fontFamily: antonFamily, fontSize: size * 0.45, color: colors.onBrand, height: 1.2),
        ),
      ),
    );
  }
}

/// One line for the Account screen, e.g. "Up to date".
String syncStatusLabel(SyncStatus status) => switch (status) {
      SyncStatusSignedOut() => 'Off. Sign in to sync between phones.',
      SyncStatusIdle() => 'Up to date',
      SyncStatusPending(:final int count) => count == 1 ? '1 change waiting to sync' : '$count changes waiting to sync',
      SyncStatusSyncing() => 'Syncing…',
      SyncStatusOffline() => 'Offline. Saved on this phone, will sync later.',
      SyncStatusError(:final String message) => message,
    };

/// Kotlin `Entitlement.label()`. 1.0.13: Plus became Advanced features (packs of actions; family = unlimited).
String entitlementLabel(Entitlement e) => switch (e.source) {
      EntitlementSource.none => 'Advanced features',
      EntitlementSource.play => 'Advanced features are on',
      EntitlementSource.family => 'Advanced features: unlimited (family)',
    };

/// Kotlin `DateUtils.getRelativeTimeSpanString(time, now, MINUTE_IN_MILLIS)` in English: "Last synced 5 minutes ago".
String relativeTimeSpan(int time, int now) {
  final int diff = now - time;
  if (diff < 0) return 'In the future';
  final int minutes = diff ~/ 60000;
  if (minutes < 60) return minutes == 1 ? '1 minute ago' : '$minutes minutes ago';
  final int hours = minutes ~/ 60;
  if (hours < 24) return hours == 1 ? '1 hour ago' : '$hours hours ago';
  final int days = hours ~/ 24;
  if (days == 1) return 'Yesterday';
  if (days < 7) return '$days days ago';
  final DateTime d = DateTime.fromMillisecondsSinceEpoch(time);
  const List<String> months = <String>['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final DateTime n = DateTime.fromMillisecondsSinceEpoch(now);
  return d.year == n.year ? '${months[d.month - 1]} ${d.day}' : '${months[d.month - 1]} ${d.day}, ${d.year}';
}
