// Port of ui/account/AccountScreen.kt. Account (titled "Settings": the privacy policy tells people to go to
// Settings > Delete account), reached from the Library avatar / gear and from Groups.
// Signed out: what sign-in unlocks + Continue with Google (everything keeps working without it).
// Signed in: initial, name, email, sync status, Plus status, Sign out.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/components.dart';
import '../../design/no_shrink.dart';
import '../../design/spacing.dart';
import '../../design/sync_badge.dart';
import '../../design/type.dart';
import '../../domain/cloud_contracts.dart';
import '../../domain/feedback/feedback_status.dart' show NoFeedbackStatus;
import '../../services/cloud_services.dart';
import '../../services/sync/cloud_sync_gate.dart';
import '../../domain/advanced_feature.dart';
import '../common/advanced_features.dart';
import '../common/apple_sign_in_button.dart';
import '../common/google_sign_in_button.dart';
import '../common/legal_links.dart';
import '../common/reviewer_sign_in.dart';
import '../common/messages.dart';
import '../common/state_flow_builder.dart';
import '../cooking/cook_voice_section.dart';
import '../cooking/voice_pack_section.dart';
import '../export/cookbook_flow.dart';
import '../export/export_flow.dart';
import '../feedback/your_feedback.dart';
import '../shell/providers.dart';
import 'account_parts.dart';
import 'delete_account.dart';
import 'photo_backup_section.dart';
import 'sign_in_details.dart';

const String fileImportLabel = 'From another app or a file';

class AccountScreen extends ConsumerStatefulWidget {
  const AccountScreen({
    super.key,
    required this.onBack,
    required this.onOpenPlus,
    this.onAccountDeleted,
    this.onImportFile,
    this.onOpenTidyUp,
    this.onOpenIdeas,
    this.onOpenFamily,
  });

  final VoidCallback onBack;
  final VoidCallback onOpenPlus;

  /// After "Delete account" / "Delete data on this phone": the app is a fresh install, show the welcome.
  final VoidCallback? onAccountDeleted;

  final VoidCallback? onImportFile;
  final VoidCallback? onOpenTidyUp;

  /// Todd's change (1.0.10): Settings > Ideas.
  final VoidCallback? onOpenIdeas;

  /// Family (2026-11-27): Settings > Family (null while kFamilyEnabled is off).
  final VoidCallback? onOpenFamily;

  @override
  ConsumerState<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends ConsumerState<AccountScreen> {
  late final CloudServices _cloud = ref.read(cloudServicesProvider);
  late final Stream<int?> _lastSync = _cloud.data.settings.lastSyncAt;
  bool _signingOut = false;

  Future<void> _signOut() async {
    setState(() => _signingOut = true);
    try {
      // Todd's change (1.0.37): this phone stops getting the account's family notifications first.
      await _cloud.familyNotify?.forget();
      await _cloud.auth.signOut();
    } finally {
      if (mounted) setState(() => _signingOut = false);
    }
  }

  Future<void> _askSignOut(int n) async {
    final TextTheme t = Theme.of(context).textTheme;
    final bool? go = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text("$n change${n == 1 ? '' : 's'} haven't uploaded yet", style: t.headlineSmall),
        content: Text(
          // Phase 6 prep, Fable-pass fix (Kotlin P2): another account signing in no longer loses them.
          'They upload the next time you sign in on this phone. If someone else signs in here first, they wait on '
          "this phone for you and are never sent to that person's account. Sign out anyway?",
          style: t.bodyMedium,
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Stay signed in')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Sign out')),
        ],
      ),
    );
    if ((go ?? false) && mounted) await _signOut();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final bool advanced = advancedFeaturesOn(ref);
    return DeletionWorkingBuilder(
      builder: (BuildContext context, bool deleting) => StateFlowBuilder<AuthUser?>(
        flow: _cloud.auth.signedInUser,
        builder: (BuildContext context, AuthUser? user) => StateFlowBuilder<SyncStatus>(
          flow: _cloud.sync.status,
          builder: (BuildContext context, SyncStatus sync) => StateFlowBuilder<Entitlement>(
            flow: _cloud.entitlements.plus,
            builder: (BuildContext context, Entitlement plus) => Material(
              color: scheme.surface,
              child: Padding(
                padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
                child: Column(
                  children: <Widget>[
                    SubTopBar(title: 'Settings', onNav: deleting ? null : widget.onBack),
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(horizontal: Spacing.lg, vertical: Spacing.md),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: _gap(<Widget>[
                            if (user == null)
                              const _SignedOutCard()
                            else ...<Widget>[
                              _ProfileCard(user),
                              // Todd's change (1.0.39): Settings in clear groups.
                            Semantics(header: true, child: const CategoryHeading('Account and sync')),
                              // Todd's change (1.0.38): rows that change height by themselves never shrink back
                              // while Settings is open (NoShrink), so the page doesn't jump while you scroll.
                              NoShrink(child: StreamBuilder<int?>(
                                stream: _lastSync,
                                builder: (BuildContext context, AsyncSnapshot<int?> last) => _StatusRow(
                                  icon: sync is SyncStatusIdle ? Icons.cloud_done_rounded : Icons.phone_android_rounded,
                                  title: syncStatusLabel(sync),
                                  body: last.data == null
                                      ? null
                                      : 'Last synced ${relativeTimeSpan(last.data!, _cloud.data.clock())}',
                                ),
                              )),
                              NoShrink(child: SyncBadge(sync)), // M2-sync: quiet indicator
                              // Todd's change (1.0.27): "Cloud sync needs a pack". Shown while it is paused for that.
                              if (_cloud.syncGate case final CloudSyncGate gate)
                                NoShrink(child: StateFlowBuilder<bool>(
                                  flow: gate.needsPack,
                                  builder: (BuildContext context, bool needsPack) => needsPack
                                      ? _StatusRow(
                                          key: const ValueKey<String>('settings-sync-needs-pack'),
                                          icon: Icons.cloud_off_rounded,
                                          title: cloudSyncNeedsPack,
                                          body: cloudSyncNeedsPackDetail,
                                          onPressed: widget.onOpenPlus,
                                        )
                                      : const SizedBox.shrink(),
                                )),
                            ],
                            if (user != null) ...<Widget>[
                              OutlinePillButton(
                                'Sign out',
                                icon: Icons.logout_rounded,
                                enabled: !_signingOut && !deleting,
                                onPressed: () {
                                  final int waiting = sync is SyncStatusPending ? sync.count : 0;
                                  unawaited(waiting > 0 ? _askSignOut(waiting) : _signOut());
                                },
                              ),
                              Text(
                                'Signing out keeps your recipes on this phone. Another account signing in here replaces '
                                'them (yours stay in your account).',
                                style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant),
                              ),
                            ],
                            // 1.0.13: Plus became Advanced features (packs of actions; the family allowlist stays).
                            Semantics(header: true, child: const CategoryHeading('Advanced features')),
                            // Todd's change (1.0.15): the switch; off hides the packs, the example and every AI button.
                            AdvancedFeaturesSwitch(enabled: !deleting),
                            // Todd's change (1.0.39): and each feature on its own.
                            AdvancedFeatureSwitches(enabled: !deleting),
                            if (advanced)
                              _StatusRow(
                                icon: Icons.auto_awesome_rounded,
                                title: entitlementLabel(plus),
                                body: plus.source == EntitlementSource.family
                                    ? 'Unlimited on this account.'
                                    : 'Clean up, simplify, organize and read handwritten cards. See an example and the '
                                        'packs.',
                                onPressed: widget.onOpenPlus,
                              ),
                            if (ref.watch(voicePackProvider) != null || (_cloud.naturalVoice != null && featureOn(ref, AdvancedFeature.voice)))
                              Semantics(header: true, child: const CategoryHeading('Cooking and voice')),
                            // Todd's change (1.0.22): the offline voice pack for hands-free (Android only).
                            if (ref.watch(voicePackProvider) != null) VoicePackSection(enabled: !deleting),
                            // Todd's change (1.0.39): natural voices for Cook mode.
                            CookVoiceSection(enabled: !deleting),
                            // Settings > Import: the system file picker (no storage permission needed).
                            Semantics(header: true, child: const CategoryHeading('Recipes')),
                            _StatusRow(
                              icon: Icons.archive_rounded,
                              title: fileImportLabel,
                              // Todd's change (1.0.5): one import for every app, Recipe Keeper included.
                              body: 'Recipe Keeper, Paprika, Mealie, MasterCook and more. Coquina works out which. Recent '
                                  'imports can be undone here.',
                              onPressed: deleting ? null : widget.onImportFile,
                            ),
                            // Todd's change (1.0.15): "Make a Coquina export." One .coquina file (export_flow.dart).
                            _StatusRow(
                              key: const ValueKey<String>('settings-export'),
                              icon: Icons.ios_share_rounded,
                              title: exportLabel,
                              body: exportBody,
                              onPressed: deleting ? null : () => unawaited(startCoquinaExport(context)),
                            ),
                            // Todd's change (1.0.37): Print a cookbook as a PDF.
                            _StatusRow(
                              key: const ValueKey<String>('settings-cookbook'),
                              icon: Icons.menu_book_rounded,
                              title: cookbookLabel,
                              body: cookbookBody,
                              onPressed: deleting ? null : () => unawaited(startCookbook(context, ref)),
                            ),
                            NoShrink(child: PhotoBackupSection(enabled: !deleting)),
                            _StatusRow(
                              icon: Icons.auto_fix_high_rounded,
                              title: 'Tidy up recipes and pantry',
                              body: advanced
                                  ? 'Organize, clean up, find duplicates, restore photos. You approve every change.'
                                  : 'Find duplicates, tidy the pantry, restore photos. You approve every change.',
                              onPressed: deleting ? null : widget.onOpenTidyUp,
                            ),
                            if (widget.onOpenFamily != null && _cloud.family != null) ...<Widget>[
                              Semantics(header: true, child: const CategoryHeading('Family')),
                              _StatusRow(
                                icon: Icons.family_restroom_rounded,
                                title: 'Family',
                                body: 'One meal plan and one grocery list for the whole family.',
                                onPressed: deleting ? null : widget.onOpenFamily,
                              ),
                            ],
                            if (widget.onOpenIdeas != null) ...<Widget>[
                              Semantics(header: true, child: const CategoryHeading('Ideas and feedback')),
                              _StatusRow(
                                icon: Icons.lightbulb_outline_rounded,
                                title: 'Ideas board',
                                body: 'See what others would like Coquina to do, vote, and share your own.',
                                onPressed: deleting ? null : widget.onOpenIdeas,
                              ),
                            ],
                            // Todd's change (1.0.20): what became of the feedback you sent ("Shipped in 1.0.x"). Not
                            // shown at all in a build with no Firebase (nothing could ever be read).
                            if (user != null && ref.watch(feedbackStatusProvider) is! NoFeedbackStatus) ...<Widget>[
                              if (widget.onOpenIdeas == null)
                                Semantics(header: true, child: const CategoryHeading('Ideas and feedback')),
                              // Todd's change (1.0.22): with an "Ideas from everyone" link at the top.
                              YourFeedbackSection(uid: user.uid, onOpenIdeas: deleting ? null : widget.onOpenIdeas),
                            ],
                            // 1.0.13 (UGC): people blocked on the ideas board or in a group, with Unblock.
                            if (user != null)
                              StateFlowBuilder<Map<String, String>>(
                                flow: _cloud.safety.blocked,
                                builder: (BuildContext context, Map<String, String> blocked) => _StatusRow(
                                  icon: Icons.block_rounded,
                                  title: 'Blocked people',
                                  body: blocked.isEmpty
                                      ? "You haven't blocked anyone."
                                      : blocked.length == 1
                                          ? '1 person. Their ideas and shared recipes are hidden.'
                                          : '${blocked.length} people. Their ideas and shared recipes are hidden.',
                                  onPressed: blocked.isEmpty ? null : () => unawaited(_showBlocked()),
                                ),
                              ),
                            // Play account-deletion requirement; the privacy policy points at "Settings > Delete account".
                            DeleteSettingsSection(
                              signedIn: user != null,
                              onDeleted: () => widget.onAccountDeleted?.call(),
                            ),
                            // 1.0.13 (store readiness): the public pages and how to reach Todd.
                            const _AboutSection(),
                            // Long-press opens "Sign-in details" (0.2.6 diagnostic for the Play sign-in failure).
                            SettingsVersionLine(appCheck: () => _cloud.firebase?.appCheckSource() ?? noAppCheck),
                          ]),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showBlocked() => showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        useRootNavigator: true,
        builder: (BuildContext ctx) => SafeArea(
          top: false,
          child: StateFlowBuilder<Map<String, String>>(
            flow: _cloud.safety.blocked,
            builder: (BuildContext ctx, Map<String, String> blocked) => ListView(
              shrinkWrap: true,
              children: <Widget>[
                ListTile(title: Text('Blocked people', style: Theme.of(ctx).textTheme.titleMedium)),
                if (blocked.isEmpty) const ListTile(title: Text("You haven't blocked anyone.")),
                for (final MapEntry<String, String> e in blocked.entries)
                  ListTile(
                    leading: const Icon(Icons.person_off_outlined),
                    title: Text(e.value.trim().isEmpty ? 'Someone' : e.value),
                    trailing: TextButton(
                      key: ValueKey<String>('unblock-${e.key}'),
                      onPressed: () async {
                        try {
                          await _cloud.safety.unblock(e.key);
                        } on Object {
                          if (ctx.mounted) showToast(ctx, "Couldn't unblock them just now.");
                        }
                      },
                      child: const Text('Unblock'),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );

  /// Kotlin `verticalArrangement = Arrangement.spacedBy(Spacing.lg)`.
  static List<Widget> _gap(List<Widget> children) => <Widget>[
        for (int i = 0; i < children.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(height: Spacing.lg),
          children[i],
        ],
      ];
}

/// Settings > About: Privacy policy, Terms of Use, how to delete an account, and Contact.
class _AboutSection extends ConsumerWidget {
  const _AboutSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void open(String url) => unawaited(ref.read(platformActionsProvider).openUrl(url));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Semantics(header: true, child: const CategoryHeading('About')),
        const SizedBox(height: Spacing.sm),
        _StatusRow(
            icon: Icons.privacy_tip_outlined, title: 'Privacy policy', body: null, onPressed: () => open(LegalLinks.privacy)),
        const SizedBox(height: Spacing.sm),
        _StatusRow(icon: Icons.gavel_rounded, title: 'Terms of Use', body: null, onPressed: () => open(LegalLinks.terms)),
        const SizedBox(height: Spacing.sm),
        _StatusRow(
          icon: Icons.person_remove_outlined,
          title: 'How to delete your account',
          body: 'Also from the web, without the app.',
          onPressed: () => open(LegalLinks.deleteAccount),
        ),
        const SizedBox(height: Spacing.sm),
        _StatusRow(
          icon: Icons.mail_outline_rounded,
          title: 'Contact',
          body: LegalLinks.contactEmail,
          onPressed: () => open(LegalLinks.contactUrl),
        ),
      ],
    );
  }
}

class _SignedOutCard extends ConsumerWidget {
  const _SignedOutCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Phase 7: Sign in with Apple beside Google on iOS (never on Android: appleSignInAvailable is false there).
    final bool apple = ref.read(cloudServicesProvider).auth.appleSignInAvailable;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        borderRadius: Radii.card,
        border: Border.all(color: scheme.outlineVariant),
      ),
      padding: const EdgeInsets.all(Spacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Semantics(
            header: true,
            child: Text(upper('Sign in to unlock more'), style: text.headlineSmall!.copyWith(color: scheme.primary)),
          ),
          const SizedBox(height: Spacing.md),
          Text(
            "You're not signed in. Everything works on this phone without an account.",
            style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: Spacing.md),
          const SignInBenefits(),
          const SizedBox(height: Spacing.md),
          if (apple) ...<Widget>[const AppleSignInButton(), const SizedBox(height: Spacing.sm)],
          const GoogleSignInButton(primary: true),
          // Todd's change (1.0.23): the low-key link for app store reviewers (email + password).
          const SizedBox(height: Spacing.sm),
          const ReviewerSignInLink(),
        ],
      ),
    );
  }
}

class _ProfileCard extends StatelessWidget {
  const _ProfileCard(this.user);

  final AuthUser user;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final String? name = user.displayName;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        borderRadius: Radii.card,
        border: Border.all(color: scheme.outlineVariant),
      ),
      padding: const EdgeInsets.all(Spacing.lg),
      child: Row(
        children: <Widget>[
          UserInitialBadge(user),
          const SizedBox(width: Spacing.lg),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  name != null && name.trim().isNotEmpty ? name : 'Signed in',
                  style: text.titleLarge!.copyWith(color: scheme.onSurface),
                ),
                if (user.email != null)
                  Text(user.email!, style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusRow extends StatelessWidget {
  const _StatusRow({super.key, required this.icon, required this.title, required this.body, this.onPressed});

  final IconData icon;
  final String title;
  final String? body;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    return Material(
      color: scheme.surfaceContainerLowest,
      shape: RoundedRectangleBorder(borderRadius: Radii.card, side: BorderSide(color: scheme.outlineVariant)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.all(Spacing.md),
          child: Row(
            children: <Widget>[
              Icon(icon, color: scheme.primary, size: 22),
              const SizedBox(width: Spacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(title, style: text.labelLarge!.copyWith(color: scheme.onSurface)),
                    if (body != null) Text(body!, style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
