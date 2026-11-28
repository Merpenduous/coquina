// Port of ui/groups/GroupsScreen.kt: the Groups tab. Signed out: what groups are, "Continue with Google", a waiting
// invite. Signed in: create / join with a code, your groups (with a "Cooking now" badge), meal trains.
//
// Fable-pass fix (Todd: "fix all leftovers"): the copy uses the app's US spelling ("favorites", "Organize"); Kotlin
// mixed in "favourites" and "Organise".
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../design/type.dart';
import '../../domain/cloud_contracts.dart';
import '../../domain/family/family.dart';
import '../../domain/groups/groups.dart';
import '../../domain/mealtrain/meal_train.dart';
import '../../domain/safety/content_filter.dart';
import '../../services/cloud_services.dart';
import '../../services/family/family_service.dart';
import '../common/apple_sign_in_button.dart';
import '../common/feature_flags.dart';
import '../common/google_sign_in_button.dart';
import '../common/safety_ui.dart';
import '../common/state_flow_builder.dart';
import '../cooktogether/cook_together_parts.dart';
import '../family/family_screen.dart';
import '../shell/providers.dart';
import '../shell/routes.dart';
import 'group_parts.dart';

class GroupsScreen extends ConsumerStatefulWidget {
  const GroupsScreen({super.key, this.onOpenMealTrains, this.onOpenAccount, this.onOpenGroup});

  /// Meal train list (start one, see who's bringing what).
  final VoidCallback? onOpenMealTrains;

  /// The account icon in the top bar.
  final VoidCallback? onOpenAccount;

  /// One group's page (invite, members, rename, leave).
  final ValueChanged<String>? onOpenGroup;

  @override
  ConsumerState<GroupsScreen> createState() => _GroupsScreenState();
}

class _GroupsScreenState extends ConsumerState<GroupsScreen> {
  late final CloudServices _cloud = ref.read(cloudServicesProvider);
  final List<StreamSubscription<Object?>> _subs = <StreamSubscription<Object?>>[];

  bool _creating = false;

  /// Todd's change (1.0.32): "Create a group" first asks which kind (Family, Cooking Class, Meal Train).
  bool _choosingKind = false;
  GroupKind _kind = GroupKind.cookingClass;
  bool _joining = false;
  String _joinInitial = '';
  int _formSerial = 0;
  bool _busy = false;
  String? _dialogError;
  String? _message;

  /// App 1.0.43: in-app invites to me (feedback rn6tEHKwllnbVmHG5yrd), kept here (one subscription for the screen).
  List<GroupInvite> _invites = const <GroupInvite>[];

  @override
  void initState() {
    super.initState();
    // An invite link opened the app: offer to join with its code. Signed out: the code waits until they sign in here.
    _subs.add(_cloud.groups.pendingJoinCode.stream.listen((_) => _takeJoinCode()));
    _subs.add(_cloud.auth.signedInUser.stream.listen((_) => _takeJoinCode()));
    _subs.add(_cloud.groups.invites().listen((List<GroupInvite> l) {
      if (mounted) setState(() => _invites = l);
    }));
    WidgetsBinding.instance.addPostFrameCallback((_) => _takeJoinCode());
  }

  void _takeJoinCode() {
    if (!mounted || _cloud.groups.pendingJoinCode.value == null || _cloud.auth.signedInUser.value == null) return;
    final String? code = _cloud.groups.consumeJoinCode();
    if (code == null) return;
    setState(() {
      _joinInitial = InviteCodes.display(code);
      _formSerial++;
      _dialogError = null;
      _creating = false;
      _joining = true;
    });
  }

  @override
  void dispose() {
    for (final StreamSubscription<Object?> s in _subs) {
      unawaited(s.cancel());
    }
    super.dispose();
  }

  void _openJoin() => setState(() {
        _dialogError = null;
        _joinInitial = '';
        _formSerial++;
        _creating = false;
        _joining = true;
      });

  Future<void> _create(String name) async {
    // 1.0.13 (UGC): the group name is seen by everyone invited; the Terms of Use once, first.
    if (ContentFilter.flags(name)) {
      setState(() => _dialogError = ContentFilter.message);
      return;
    }
    if (!await ensureTermsAccepted(context, _cloud) || !mounted) return;
    setState(() => _busy = true);
    final FamilyService? family = _cloud.family;
    if (_kind == GroupKind.family && family != null) {
      String? problem;
      try {
        await family.create(name);
      } on FamilyException catch (e) {
        problem = e.message;
      } on Object {
        problem = "That didn't work. Try again.";
      }
      if (!mounted) return;
      setState(() {
        _busy = false;
        if (problem == null) {
          _creating = false;
          _message = 'Your family is ready. Invite them from the family card.';
        } else {
          _dialogError = problem;
        }
      });
      return;
    }
    final GroupResult r = await _cloud.groups.create(name);
    if (!mounted) return;
    setState(() {
      switch (r) {
        case GroupResultOk(:final Group? group, :final String? message):
          _creating = false;
          _message = message;
          if (group != null) widget.onOpenGroup?.call(group.id);
        case GroupResultFailed(:final String message):
          _dialogError = message;
        case GroupResultNeedsSignIn():
          _dialogError = GroupResult.signInMessage;
      }
      _busy = false;
    });
  }

  Future<void> _join(String code) async {
    // 1.0.13 (UGC): the Terms of Use once, before joining anyone's group.
    if (!await ensureTermsAccepted(context, _cloud) || !mounted) return;
    setState(() => _busy = true);
    // Todd's change (1.0.32): one "Join with a code" for every kind: a family invite first, else a group's.
    final FamilyService? family = _cloud.family;
    final String? normalized = InviteCodes.normalize(code) ?? FamilyLinks.codeFrom(code);
    if (family != null && normalized != null && _cloud.auth.signedInUser.value != null) {
      try {
        final String name = await family.join(normalized);
        if (!mounted) return;
        setState(() {
          _busy = false;
          _joining = false;
          _message = 'You joined $name.';
        });
        return;
      } on FamilyException catch (e) {
        if (e.code != 'not-found' && e.code != 'invalid-argument') {
          if (!mounted) return;
          setState(() {
            _busy = false;
            _dialogError = e.message;
          });
          return;
        }
        // not a family code: try it as a group's
      } on Object {
        // fall through to the group join
      }
    }
    final GroupResult r = await _cloud.groups.join(code);
    if (!mounted) return;
    setState(() {
      switch (r) {
        case GroupResultOk(:final String? message):
          _joining = false;
          _message = message;
        case GroupResultFailed(:final String message):
          _dialogError = message;
        case GroupResultNeedsSignIn():
          _dialogError = GroupResult.signInMessage;
      }
      _busy = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return StateFlowBuilder<AuthUser?>(
      flow: _cloud.auth.signedInUser,
      builder: (BuildContext context, AuthUser? user) => StateFlowBuilder<List<Group>>(
        flow: _cloud.groups.groups,
        builder: (BuildContext context, List<Group> groups) => StateFlowBuilder<String?>(
          flow: _cloud.groups.pendingJoinCode,
          builder: (BuildContext context, String? pendingJoin) => Material(
            color: scheme.surface,
            child: Column(
              children: <Widget>[
                BrandTopBar(
                  'Groups',
                  actions: <Widget>[
                    if (user != null)
                      IconButton(
                        onPressed: _openJoin,
                        icon: const Icon(Icons.key_rounded, semanticLabel: 'Join with a code'),
                      ),
                    IconButton(
                      onPressed: widget.onOpenAccount ?? () {},
                      icon: const Icon(Icons.account_circle_rounded, semanticLabel: 'Account'),
                    ),
                  ],
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.xl, Spacing.lg, Spacing.xl),
                    children: <Widget>[
                      if (user != null) _invitations(context),
                      _intro(context, user, pendingJoin),
                      if (user != null) ..._signedIn(context, user, groups),
                      // Todd's change (1.0.2): meal trains are parked behind one flag (feature_flags.dart).
                      if (kMealTrainsEnabled) _mealTrains(context),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// "Ann invited you to Supper Club": Join (the invite's code through joinGroup) or No thanks.
  Widget _invitations(BuildContext context) => Builder(
        builder: (BuildContext context) {
          final List<GroupInvite> list = _invites;
          if (list.isEmpty) return const SizedBox.shrink();
          final TextTheme text = Theme.of(context).textTheme;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              for (final GroupInvite i in list)
                Card(
                  key: ValueKey<String>('group-invite-${i.id}'),
                  margin: const EdgeInsets.only(bottom: Spacing.md),
                  child: Padding(
                    padding: const EdgeInsets.all(Spacing.md),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Text('${i.fromName} invited you to ${i.groupName}', style: text.titleMedium),
                        const SizedBox(height: Spacing.sm),
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: PrimaryPillButton(
                                'Join',
                                key: ValueKey<String>('group-invite-join-${i.id}'),
                                enabled: !_busy,
                                onPressed: () => unawaited(_acceptInvite(i)),
                              ),
                            ),
                            const SizedBox(width: Spacing.sm),
                            TextButton(
                              key: ValueKey<String>('group-invite-no-${i.id}'),
                              onPressed: _busy ? null : () => unawaited(_cloud.groups.dismissInvite(i)),
                              child: const Text('No thanks'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      );

  Future<void> _acceptInvite(GroupInvite invite) async {
    setState(() => _busy = true);
    final GroupResult r = await _cloud.groups.acceptInvite(invite);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = switch (r) {
        GroupResultOk(:final String? message) => message,
        GroupResultFailed(:final String message) => message,
        GroupResultNeedsSignIn() => GroupResult.signInMessage,
      };
    });
  }

  Widget _intro(BuildContext context, AuthUser? user, String? pendingJoin) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final List<Widget> items = <Widget>[
      Center(
        child: Container(
          width: 88,
          height: 88,
          decoration: BoxDecoration(color: scheme.primaryContainer, shape: BoxShape.circle),
          child: Icon(Icons.groups_rounded, color: scheme.primary, size: 48),
        ),
      ),
      Semantics(
        header: true,
        child: Text(upper('Cook together'), style: text.headlineMedium!.copyWith(color: scheme.onSurface), textAlign: TextAlign.center),
      ),
      Text(
        user == null
            ? 'Share a recipe box with family or friends and vote on favorites. '
                'Groups need you to sign in, so everyone sees the same box. Everything else works without it.'
            : 'Share a recipe box with family or friends and vote on favorites.',
        style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant),
        textAlign: TextAlign.center,
      ),
      if (user == null && pendingJoin != null)
        NoteCard(
          icon: Icons.key_rounded,
          bold: 'Sign in to join ${InviteCodes.display(pendingJoin)}.',
          text: 'Your invite is waiting.',
          trailing: TextButton(onPressed: () => _cloud.groups.consumeJoinCode(), child: const Text('Dismiss')),
        ),
      // Phase 7: Sign in with Apple first on iOS (App Review 4.8); never on Android.
      if (user == null && _cloud.auth.appleSignInAvailable) const AppleSignInButton(),
      if (user == null) const GoogleSignInButton(primary: true, showLastProblem: false),
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: Spacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          for (int i = 0; i < items.length; i++) ...<Widget>[if (i > 0) const SizedBox(height: Spacing.md), items[i]],
        ],
      ),
    );
  }

  List<Widget> _signedIn(BuildContext context, AuthUser user, List<Group> groups) => <Widget>[
        Padding(
          padding: const EdgeInsets.only(bottom: Spacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (_message != null) ...<Widget>[
                NoteCard(icon: Icons.groups_rounded, bold: '', text: _message!),
                const SizedBox(height: Spacing.sm),
              ],
              Row(
                children: <Widget>[
                  Expanded(
                    child: PrimaryPillButton(
                      'Create a group',
                      onPressed: () => setState(() {
                        _dialogError = null;
                        _joining = false;
                        _creating = false;
                        _choosingKind = true;
                      }),
                      icon: Icons.add_rounded,
                    ),
                  ),
                  const SizedBox(width: Spacing.sm),
                  Expanded(child: OutlinePillButton('Join with a code', onPressed: _openJoin)),
                ],
              ),
            ],
          ),
        ),
        if (_choosingKind)
          GroupKindChooser(
            inFamily: _cloud.family?.family.value != null,
            familyAvailable: _cloud.family != null,
            onPick: (GroupKind k) {
              if (k == GroupKind.mealTrain) {
                // A meal train is its own sign-up calendar (pick a day to bring a meal); it has its own start screen.
                setState(() => _choosingKind = false);
                unawaited(context.push(Routes.mealTrainCreate()));
                return;
              }
              setState(() {
                _kind = k;
                _choosingKind = false;
                _creating = true;
                _formSerial++;
              });
            },
            onDismiss: () => setState(() => _choosingKind = false),
          ),
        if (_creating)
          TextFieldForm(
            key: ValueKey<String>('create-$_formSerial'),
            title: _kind == GroupKind.family ? 'New family' : 'New cooking class',
            label: _kind == GroupKind.family ? 'Family name' : 'Group name',
            confirm: 'Create',
            help: _kind == GroupKind.family
                ? 'Like "The Clarks". One meal plan and one grocery list for all of you.'
                : 'Like "Supper Club". Share recipes, vote, and cook together.',
            error: _dialogError,
            busy: _busy,
            onConfirm: (String name) => unawaited(_create(name)),
            onDismiss: () => setState(() => _creating = false),
          ),
        if (_joining)
          TextFieldForm(
            key: ValueKey<String>('join-$_formSerial'),
            title: 'Join a group',
            label: 'Invite code',
            confirm: 'Join',
            initial: _joinInitial,
            help: 'Type the 8-character code from the invite, like ABCD 2345.',
            error: _dialogError,
            busy: _busy,
            capitalization: TextCapitalization.characters,
            onConfirm: (String code) => unawaited(_join(code)),
            onDismiss: () => setState(() => _joining = false),
          ),
        // Todd's change (1.0.32): the family lives in Groups.
        if (_cloud.family case final FamilyService family) FamilyCard(family: family, me: user.uid),
        if (groups.isNotEmpty) ...<Widget>[
          Semantics(header: true, child: const CategoryHeading('Your groups')),
          // Cook Together lives in the group (group > Cook Together > recipe). The card only says one is running.
          for (final Group group in groups)
            GroupRow(
              key: ValueKey<String>('group-${group.id}'),
              group: group,
              myUid: user.uid,
              onPressed: () => widget.onOpenGroup?.call(group.id),
              badge: CookingNowBadge(cloud: _cloud, group: group),
            ),
          const SizedBox(height: Spacing.md),
        ],
      ];

  Widget _mealTrains(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    return StreamValue<List<MealTrain>>(
      stream: () => _cloud.data.mealTrains.observeAll(),
      initial: const <MealTrain>[],
      builder: (BuildContext context, List<MealTrain> trains) => Padding(
        padding: const EdgeInsets.only(bottom: Spacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Semantics(header: true, child: const CategoryHeading('Meal trains')),
            const SizedBox(height: Spacing.sm),
            Text(
              switch (trains.length) {
                0 => 'Organize dinners for someone who needs a hand. Sign in and pick a group to share it; otherwise it '
                    'stays on this phone.',
                1 => '1 meal train: ${trains.first.recipientName}',
                _ => '${trains.length} meal trains: ${trains.take(3).map((MealTrain it) => it.recipientName).join(', ')}',
              },
              style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: Spacing.sm),
            PrimaryPillButton(
              trains.isEmpty ? 'Start a meal train' : 'Meal trains',
              onPressed: widget.onOpenMealTrains ?? () {},
              icon: Icons.restaurant_rounded,
            ),
          ],
        ),
      ),
    );
  }
}
