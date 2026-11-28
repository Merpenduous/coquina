// Family (2026-11-27): Settings > Family. Start one or join with a code; then the members (anyone can remove anyone,
// Todd: "everyone can do it all"), Invite, Leave. Plus the screen for a family recipe you don't have in your own box,
// the "Sounds good" wishes strip for the Plan, and the join-time "add my plan and list?" question.
//
// Nothing here says who pays: the family simply syncs once any member has a pack (FamilySync).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../domain/cloud_contracts.dart';
import '../../domain/family/family.dart';
import '../../domain/groups/groups.dart' show InviteCodes;
import '../../domain/model/models.dart';
import '../../data/settings/settings_store.dart';
import '../../services/notify/family_notify.dart';
import '../../services/cloud_services.dart';
import '../../services/family/family_service.dart';
import '../common/feature_flags.dart';
import '../common/state_flow_builder.dart';
import '../shell/providers.dart';
import '../shell/routes.dart';

/// Shown while the family is not syncing (no member has a pack yet).
const String familyNeedsPack = 'Your family shares one plan and one grocery list once anyone in it has an Advanced '
    'features pack. Until then everyone keeps their own.';

/// A plan entry's recipe: your own copy if you have it, else the family's copy (Family recipe), else the recipe page
/// (which says it was deleted).
Future<void> openPlanRecipe(BuildContext context, String id) async {
  final CloudServices cloud = ProviderScope.containerOf(context).read(cloudServicesProvider);
  final Recipe? own = await cloud.data.recipes.get(id);
  if (!context.mounted) return;
  if (own == null && (cloud.family?.snapshots.value.containsKey(id) ?? false)) {
    unawaited(context.push(Routes.familyRecipe(id)));
    return;
  }
  unawaited(context.push(Routes.detail(id)));
}

/// "Add my plan and list to the family's?" (once, right after joining or starting a family).
Future<void> askToMergeMine(BuildContext context, FamilyService family) async {
  final bool? add = await showDialog<bool>(
    context: context,
    builder: (BuildContext context) => AlertDialog(
      title: const Text('Your own plan and list'),
      content: const Text("Add your meal plan and grocery list to the family's? If you keep them for later, they "
          'come back when you leave the family.'),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Keep for later')),
        TextButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Add them')),
      ],
    ),
  );
  if (add == true) {
    await family.mergeMine();
  } else {
    family.keepForLater();
  }
}

class FamilyScreen extends ConsumerStatefulWidget {
  const FamilyScreen({super.key, required this.onBack, this.code});

  final VoidCallback onBack;

  /// From an invite link: offered for joining at once.
  final String? code;

  @override
  ConsumerState<FamilyScreen> createState() => _FamilyScreenState();
}

class _FamilyScreenState extends ConsumerState<FamilyScreen> {
  late final CloudServices _cloud = ref.read(cloudServicesProvider);
  late final TextEditingController _code = TextEditingController(text: widget.code ?? '');
  bool _busy = false;
  String? _problem;
  StreamSubscription<bool>? _offerSub;

  FamilyService? get _family => _cloud.family;

  @override
  void initState() {
    super.initState();
    final FamilyService? f = _family;
    if (f != null) {
      _offerSub = f.mergeOffer.stream.listen((bool offer) {
        if (offer && mounted) unawaited(askToMergeMine(context, f));
      });
    }
  }

  @override
  void dispose() {
    unawaited(_offerSub?.cancel());
    _code.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() task) async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      await task();
    } on FamilyException catch (e) {
      _problem = e.message;
    } on Object {
      _problem = "That didn't work. Try again.";
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<String?> _askName({String initial = ''}) => showDialog<String>(
        context: context,
        builder: (BuildContext context) {
          final TextEditingController name = TextEditingController(text: initial);
          return AlertDialog(
            title: const Text('Family name'),
            content: TextField(
              key: const ValueKey<String>('family-name'),
              controller: name,
              autofocus: true,
              maxLength: 60,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(hintText: 'The Clarks'),
            ),
            actions: <Widget>[
              TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
              TextButton(onPressed: () => Navigator.of(context).pop(name.text.trim()), child: const Text('Save')),
            ],
          );
        },
      );

  Future<void> _invite(Family f) => _run(() async {
        final FamilyInvite invite = await _family!.invite();
        if (!mounted) return;
        await showDialog<void>(
          context: context,
          builder: (BuildContext context) => AlertDialog(
            title: const Text('Invite to the family'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text('Send this link, or have them enter the code in Coquina (Settings > Family). It works '
                    'for 14 days.'),
                const SizedBox(height: Spacing.md),
                SelectableText(InviteCodes.display(invite.code),
                    key: const ValueKey<String>('family-invite-code'), style: Theme.of(context).textTheme.headlineSmall),
              ],
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => unawaited(Clipboard.setData(ClipboardData(text: invite.link))),
                child: const Text('Copy link'),
              ),
              TextButton(
                onPressed: () {
                  Navigator.of(context).pop();
                  unawaited(ref.read(platformActionsProvider).shareText(subject: 'Join ${f.name} on Coquina', text: invite.shareText(f.name)));
                },
                child: const Text('Share'),
              ),
            ],
          ),
        );
      });

  Future<bool> _confirm(String title, String body, String yes) async =>
      await showDialog<bool>(
        context: context,
        builder: (BuildContext context) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: <Widget>[
            TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
            TextButton(onPressed: () => Navigator.of(context).pop(true), child: Text(yes)),
          ],
        ),
      ) ==
      true;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final FamilyService? family = _family;
    return Material(
      color: scheme.surface,
      child: Column(
        children: <Widget>[
          SubTopBar(title: 'Family', onNav: widget.onBack),
          Expanded(
            child: family == null
                ? const _Note('Family sharing is not available in this version.')
                : StateFlowBuilder<AuthUser?>(
                    flow: _cloud.auth.signedInUser,
                    builder: (BuildContext context, AuthUser? user) => user == null
                        ? const _Note('Sign in to share a meal plan and a grocery list with your family.')
                        : StateFlowBuilder<Family?>(
                            flow: family.family,
                            builder: (BuildContext context, Family? f) =>
                                f == null ? _outside(context, family) : _inside(context, family, f, user.uid),
                          ),
                  ),
          ),
        ],
      ),
    );
  }

  /// Todd's queue (after 1.0.41): every family you are in, each with its own Leave; tap one to show its plan and list.
  /// Shown only when it says something the rest of the screen does not: two or more families, or a family while
  /// "Just me" is showing. One family and showing it = the screen as before.
  Widget _families(BuildContext context, FamilyService family, Family? current) => StateFlowBuilder<List<FamilyChoice>>(
        flow: family.choices,
        builder: (BuildContext context, List<FamilyChoice> choices) {
          if (choices.isEmpty || (choices.length == 1 && choices.first.id == current?.id)) return const SizedBox.shrink();
          final TextTheme text = Theme.of(context).textTheme;
          final ColorScheme scheme = Theme.of(context).colorScheme;
          return Column(
            key: const ValueKey<String>('family-list'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text('Your families', style: text.titleMedium),
              Text(
                current == null
                    ? 'Showing your own plan and list. Tap a family to share its plan and list again.'
                    : 'Tap a family to show its plan and list. You stay in all of them.',
                style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant),
              ),
              for (final FamilyChoice c in choices)
                ListTile(
                  key: ValueKey<String>('family-choice-${c.id}'),
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.family_restroom_rounded, color: c.id == current?.id ? scheme.primary : null),
                  title: Text(c.name),
                  subtitle: c.id == current?.id ? const Text('Showing now') : null,
                  onTap: _busy || c.id == current?.id ? null : () => unawaited(_run(() => family.switchTo(c.id))),
                  trailing: TextButton(
                    key: ValueKey<String>('family-leave-${c.id}'),
                    onPressed: _busy ? null : () => unawaited(_leave(family, c.id, c.name, current: c.id == current?.id)),
                    child: const Text('Leave'),
                  ),
                ),
              if (current != null)
                ListTile(
                  key: const ValueKey<String>('family-choice-just-me'),
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.person_rounded),
                  title: const Text('Just me'),
                  subtitle: const Text('Your own plan and list'),
                  onTap: _busy ? null : () => unawaited(_run(() => family.switchTo(null))),
                ),
              const Divider(height: Spacing.xl),
            ],
          );
        },
      );

  Future<void> _leave(FamilyService family, String familyId, String name, {required bool current}) async {
    if (!await _confirm(
        'Leave $name?',
        !current
            ? 'You stop sharing its plan and list. The family keeps them, and your other families stay as they are.'
            : family.choices.value.length > 1
                ? 'The family keeps its plan and list. One of your other families shows next (pick Just me for your own).'
                : 'Your own meal plan and grocery list come back. The family keeps its plan and list.',
        'Leave')) {
      return;
    }
    await _run(() => family.leave(familyId: familyId));
  }

  Widget _outside(BuildContext context, FamilyService family) {
    final TextTheme text = Theme.of(context).textTheme;
    return ListView(
      padding: const EdgeInsets.all(Spacing.xl),
      children: <Widget>[
        _families(context, family, null),
        Text('One meal plan and one grocery list for the whole family, while everyone keeps their own recipes.',
            style: text.bodyLarge),
        const SizedBox(height: Spacing.sm),
        Text('Pick meals that sound good, put them on days, and shop from the same list.', style: text.bodyMedium),
        const SizedBox(height: Spacing.xl),
        PrimaryPillButton(
          'Start a family',
          icon: Icons.family_restroom_rounded,
          enabled: !_busy,
          onPressed: () => unawaited(() async {
            final String? name = await _askName();
            if (name == null) return;
            await _run(() => family.create(name));
          }()),
        ),
        const SizedBox(height: Spacing.xl),
        Text('Have an invite code?', style: text.titleMedium),
        const SizedBox(height: Spacing.sm),
        TextField(
          key: const ValueKey<String>('family-code'),
          controller: _code,
          textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(hintText: 'ABCD-2345', border: OutlineInputBorder()),
        ),
        const SizedBox(height: Spacing.sm),
        OutlinePillButton(
          'Join',
          enabled: !_busy,
          onPressed: () => unawaited(_run(() async {
            final String? code = InviteCodes.normalize(_code.text) ?? FamilyLinks.codeFrom(_code.text);
            if (code == null) throw const FamilyException("That code doesn't look right.");
            await family.join(code);
          })),
        ),
        if (_problem != null) _Problem(_problem!),
      ],
    );
  }

  Widget _inside(BuildContext context, FamilyService family, Family f, String me) {
    final TextTheme text = Theme.of(context).textTheme;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.all(Spacing.xl),
      children: <Widget>[
        _families(context, family, f),
        Row(
          children: <Widget>[
            Expanded(child: Text(f.name, style: text.headlineMedium)),
            IconButton(
              tooltip: 'Rename',
              icon: const Icon(Icons.edit_rounded),
              onPressed: _busy
                  ? null
                  : () => unawaited(() async {
                        final String? name = await _askName(initial: f.name);
                        if (name == null || name.isEmpty) return;
                        await _run(() => family.rename(name));
                      }()),
            ),
          ],
        ),
        const SizedBox(height: Spacing.xs),
        Text(
          f.syncs ? 'You share one meal plan and one grocery list.' : familyNeedsPack,
          key: const ValueKey<String>('family-status'),
          style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: Spacing.lg),
        Text('People', style: text.titleMedium),
        for (final FamilyMember m in f.members)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.person_rounded),
            title: Text(m.uid == me ? '${m.name} (you)' : m.name),
            trailing: m.uid == me
                ? null
                : TextButton(
                    key: ValueKey<String>('family-remove-${m.uid}'),
                    onPressed: _busy
                        ? null
                        : () => unawaited(() async {
                              if (!await _confirm('Remove ${m.name}?',
                                  "They keep their own recipes, plan and list; they just stop sharing the family's.",
                                  'Remove')) {
                                return;
                              }
                              await _run(() => family.remove(m.uid));
                            }()),
                    child: const Text('Remove'),
                  ),
          ),
        // Todd's change (1.0.37): family shopping notify.
        if (_cloud.familyNotify != null) FamilyNotifySwitch(devices: _cloud.familyNotify!, settings: _cloud.data.settings),
        // Todd's change (1.0.39): advanced features off for every member at once.
        SwitchListTile(
          key: const ValueKey<String>('family-advanced-off'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Advanced features for the whole family'),
          subtitle: Text(f.advancedOff
              ? "Off for everyone in the family. Nothing is sent from anyone's phone."
              : "On. Turn off to hide clean up, simplify, organize and the rest on every member's phone."),
          value: !f.advancedOff,
          onChanged: _busy ? null : (bool on) => unawaited(_run(() => family.setAdvancedOff(!on))),
        ),
        const SizedBox(height: Spacing.md),
        PrimaryPillButton('Invite someone', icon: Icons.person_add_rounded, enabled: !_busy, onPressed: () => unawaited(_invite(f))),
        const SizedBox(height: Spacing.sm),
        OutlinePillButton(
          'Leave the family',
          enabled: !_busy,
          onPressed: () => unawaited(_leave(family, f.id, f.name, current: true)),
        ),
        if (_problem != null) _Problem(_problem!),
      ],
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) =>
      Padding(padding: const EdgeInsets.all(Spacing.xl), child: Text(text, style: Theme.of(context).textTheme.bodyLarge));
}

class _Problem extends StatelessWidget {
  const _Problem(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: Spacing.md),
        child: Text(text,
            key: const ValueKey<String>('family-problem'),
            style: Theme.of(context).textTheme.bodyMedium!.copyWith(color: Theme.of(context).colorScheme.error)),
      );
}

/// A family recipe you don't have in your own box: read it, or save a copy (then cook it from your box).
class FamilyRecipeScreen extends ConsumerStatefulWidget {
  const FamilyRecipeScreen({super.key, required this.recipeId, required this.onBack, required this.onOpenOwn});

  final String recipeId;
  final VoidCallback onBack;
  final ValueChanged<String> onOpenOwn;

  @override
  ConsumerState<FamilyRecipeScreen> createState() => _FamilyRecipeScreenState();
}

class _FamilyRecipeScreenState extends ConsumerState<FamilyRecipeScreen> {
  late final CloudServices _cloud = ref.read(cloudServicesProvider);
  bool _saving = false;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final FamilyService? family = _cloud.family;
    return Material(
      color: scheme.surface,
      child: Column(
        children: <Widget>[
          SubTopBar(title: 'Family recipe', onNav: widget.onBack),
          Expanded(
            child: family == null
                ? const _Note('This recipe is not available.')
                : StateFlowBuilder<Map<String, FamilyRecipe>>(
                    flow: family.snapshots,
                    builder: (BuildContext context, Map<String, FamilyRecipe> all) {
                      final FamilyRecipe? s = all[widget.recipeId];
                      if (s == null) return const _Note('Loading…');
                      final Recipe r = s.toRecipe();
                      return ListView(
                        padding: const EdgeInsets.all(Spacing.lg),
                        children: <Widget>[
                          if (r.photo != null) AspectRatio(aspectRatio: 1.6, child: RecipeImage(photo: r.photo, title: r.title)),
                          const SizedBox(height: Spacing.md),
                          Semantics(header: true, child: Text(r.title, style: text.headlineMedium)),
                          const SizedBox(height: Spacing.md),
                          SizedBox(
                            width: double.infinity,
                            child: PrimaryPillButton(
                              _saving ? 'Saving…' : 'Save a copy to My box',
                              key: const ValueKey<String>('family-recipe-save'),
                              icon: Icons.move_to_inbox_rounded,
                              enabled: !_saving,
                              onPressed: () => unawaited(() async {
                                setState(() => _saving = true);
                                final Recipe? copy = await family.saveToMyBox(widget.recipeId);
                                if (!mounted) return;
                                setState(() => _saving = false);
                                if (copy != null) widget.onOpenOwn(copy.id);
                              }()),
                            ),
                          ),
                          const SizedBox(height: Spacing.lg),
                          Text('Ingredients', style: text.titleMedium),
                          for (final String i in s.ingredients) Padding(padding: const EdgeInsets.only(top: 4), child: Text('• $i')),
                          const SizedBox(height: Spacing.lg),
                          Text('Steps', style: text.titleMedium),
                          for (int i = 0; i < s.steps.length; i++)
                            Padding(padding: const EdgeInsets.only(top: Spacing.sm), child: Text('${i + 1}. ${s.steps[i]}')),
                        ],
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

/// The Plan's "Sounds good" strip: wishes nobody has put on a day yet, each with Add to a day and a way to drop it.
class FamilyWishesStrip extends StatelessWidget {
  const FamilyWishesStrip({super.key, required this.family, required this.onPlan});

  final FamilyService family;

  /// Pick a day for the wish (the Plan's own day picker), then plan it.
  final Future<void> Function(MealWish wish) onPlan;

  @override
  Widget build(BuildContext context) => StateFlowBuilder<List<MealWish>>(
        flow: family.wishes,
        builder: (BuildContext context, List<MealWish> all) {
          final List<MealWish> open = <MealWish>[for (final MealWish w in all) if (!w.planned) w];
          if (open.isEmpty) return const SizedBox.shrink();
          final TextTheme text = Theme.of(context).textTheme;
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: Spacing.lg, vertical: Spacing.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('Sounds good', style: text.titleMedium),
                for (final MealWish w in open)
                  ListTile(
                    key: ValueKey<String>('wish-${w.id}'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(w.title),
                    subtitle: w.wishedByName.isEmpty ? null : Text(w.wishedByName),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        TextButton(onPressed: () => unawaited(onPlan(w)), child: const Text('Add to a day')),
                        IconButton(
                          tooltip: 'Not this time',
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () => unawaited(family.dropWish(w)),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          );
        },
      );
}

/// "Sounds good" on a recipe page (only while in a family that shares).
class SoundsGoodButton extends StatefulWidget {
  const SoundsGoodButton({super.key, required this.family, required this.recipe});

  final FamilyService family;
  final Recipe recipe;

  @override
  State<SoundsGoodButton> createState() => _SoundsGoodButtonState();
}

class _SoundsGoodButtonState extends State<SoundsGoodButton> {
  bool _sent = false;

  @override
  Widget build(BuildContext context) => StateFlowBuilder<String?>(
        flow: widget.family.routed,
        builder: (BuildContext context, String? fid) => fid == null
            ? const SizedBox.shrink()
            : Padding(
                padding: const EdgeInsets.only(top: Spacing.sm),
                child: OutlinePillButton(
                  _sent ? 'Added to Sounds good' : 'Sounds good',
                  key: const ValueKey<String>('sounds-good'),
                  icon: Icons.thumb_up_alt_outlined,
                  enabled: !_sent,
                  onPressed: () => unawaited(() async {
                    await widget.family.wish(widget.recipe);
                    if (mounted) setState(() => _sent = true);
                  }()),
                ),
              ),
      );
}

/// Todd's change (1.0.32): "Create a group (Family, Cooking Class, Meal Train)".
enum GroupKind { family, cookingClass, mealTrain }

/// The first step of "Create a group": which kind.
class GroupKindChooser extends StatelessWidget {
  const GroupKindChooser({
    super.key,
    required this.onPick,
    required this.onDismiss,
    required this.inFamily,
    required this.familyAvailable,
  });

  final ValueChanged<GroupKind> onPick;
  final VoidCallback onDismiss;

  /// Already in a family (you can be in only one).
  final bool inFamily;
  final bool familyAvailable;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    Widget tile(GroupKind kind, IconData icon, String title, String body, {bool enabled = true, String? note}) => Card(
          key: ValueKey<String>('group-kind-${kind.name}'),
          margin: const EdgeInsets.only(bottom: Spacing.sm),
          child: ListTile(
            enabled: enabled,
            leading: Icon(icon, color: enabled ? scheme.primary : scheme.outline),
            title: Text(title),
            subtitle: Text(note ?? body),
            onTap: enabled ? () => onPick(kind) : null,
          ),
        );
    return Padding(
      padding: const EdgeInsets.only(bottom: Spacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(child: Text('What kind of group?', style: text.titleMedium)),
              IconButton(onPressed: onDismiss, icon: const Icon(Icons.close_rounded, semanticLabel: 'Cancel')),
            ],
          ),
          if (familyAvailable)
            tile(GroupKind.family, Icons.family_restroom_rounded, 'Family',
                'One meal plan and one grocery list for everyone at home. Everyone keeps their own recipes.',
                enabled: !inFamily, note: inFamily ? "You're already in a family." : null),
          tile(GroupKind.cookingClass, Icons.groups_rounded, 'Cooking Class',
              'Share recipes with friends, vote on favorites, and cook together.'),
          tile(GroupKind.mealTrain, Icons.volunteer_activism_rounded, 'Meal Train',
              'A sign-up calendar: people pick a day to bring someone a meal.',
              enabled: kMealTrainsEnabled, note: kMealTrainsEnabled ? null : 'Coming soon'),
        ],
      ),
    );
  }
}

/// Groups: your family, at the top (opens the family page: people, Invite, Leave).
class FamilyCard extends StatelessWidget {
  const FamilyCard({super.key, required this.family, required this.me});

  final FamilyService family;
  final String me;

  @override
  Widget build(BuildContext context) => StateFlowBuilder<Family?>(
        flow: family.family,
        builder: (BuildContext context, Family? f) {
          if (f == null) return const SizedBox.shrink();
          final TextTheme text = Theme.of(context).textTheme;
          final ColorScheme scheme = Theme.of(context).colorScheme;
          final String people = <String>[for (final FamilyMember m in f.members) m.uid == me ? 'you' : m.name].join(', ');
          return Padding(
            padding: const EdgeInsets.only(bottom: Spacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Semantics(header: true, child: Text('Your family', style: text.titleMedium)),
                const SizedBox(height: Spacing.xs),
                Card(
                  key: const ValueKey<String>('family-card'),
                  margin: EdgeInsets.zero,
                  child: ListTile(
                    leading: Icon(Icons.family_restroom_rounded, color: scheme.primary),
                    title: Text(f.name),
                    subtitle: Text(f.syncs ? '$people\nShared meal plan and grocery list' : '$people\n$familyNeedsPack'),
                    isThreeLine: true,
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => unawaited(context.push(Routes.family())),
                  ),
                ),
              ],
            ),
          );
        },
      );
}

/// Todd's change (1.0.37): "Tell me when someone adds to the list" (family shopping notify).
class FamilyNotifySwitch extends StatefulWidget {
  const FamilyNotifySwitch({super.key, required this.devices, required this.settings});

  final FamilyNotifyDevices devices;
  final SettingsStore settings;

  @override
  State<FamilyNotifySwitch> createState() => _FamilyNotifySwitchState();
}

class _FamilyNotifySwitchState extends State<FamilyNotifySwitch> {
  bool? _on;

  @override
  void initState() {
    super.initState();
    unawaited(widget.settings.familyNotifyOn().then((bool on) {
      if (mounted) setState(() => _on = on);
    }));
  }

  @override
  Widget build(BuildContext context) => SwitchListTile(
        key: const ValueKey<String>('family-notify'),
        contentPadding: EdgeInsets.zero,
        title: const Text('Tell me when someone adds to the list'),
        subtitle: const Text('One notification per shopping-list update'),
        value: _on ?? true,
        onChanged: _on == null
            ? null
            : (bool v) {
                setState(() => _on = v);
                unawaited(widget.devices.setOn(v));
              },
      );
}

/// Todd's change (1.0.41, family switcher): which plan and list this phone shows, on Plan and List. Shown once the
/// account is in a family: each family, plus "Just me" (your own plan and list, still in your families). The choice is
/// per account, so your other phones follow; other members are never moved.
class FamilySwitcher extends StatefulWidget {
  const FamilySwitcher({super.key, required this.family});

  final FamilyService family;

  @override
  State<FamilySwitcher> createState() => _FamilySwitcherState();
}

class _FamilySwitcherState extends State<FamilySwitcher> {
  bool _busy = false;

  static const String _justMe = '';

  Future<void> _pick(String id) async {
    setState(() => _busy = true);
    try {
      await widget.family.switchTo(id == _justMe ? null : id);
    } on FamilyException catch (e) {
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(e.message)));
    } on Object {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text("That didn't work. Try again.")));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Todd's change (1.0.43): "a toggle to go between family and me, basically moving in and out of a profile".
  /// Me | `family`: one tap moves between your own plan and list and the family's. In several families the family
  /// side shows the one you were last in (or the current one) with a ▾ to pick another.
  @override
  Widget build(BuildContext context) => StateFlowBuilder<List<FamilyChoice>>(
        flow: widget.family.choices,
        builder: (BuildContext context, List<FamilyChoice> choices) => StateFlowBuilder<Family?>(
          flow: widget.family.family,
          builder: (BuildContext context, Family? current) {
            if (choices.isEmpty) return const SizedBox.shrink();
            final ColorScheme scheme = Theme.of(context).colorScheme;
            final TextTheme text = Theme.of(context).textTheme;
            final FamilyChoice side = current != null
                ? choices.firstWhere((FamilyChoice c) => c.id == current.id, orElse: () => FamilyChoice(current.id, current.name))
                : choices.firstWhere((FamilyChoice c) => c.id == widget.family.lastFamilyId, orElse: () => choices.first);
            final bool many = choices.length > 1;

            Widget segment({required bool selected, required IconData icon, required String label, Key? key,
                VoidCallback? onTap, bool arrow = false}) =>
                Expanded(
                  child: Semantics(
                    button: true,
                    selected: selected,
                    child: Material(
                      color: selected ? scheme.primary : Colors.transparent,
                      borderRadius: BorderRadius.circular(999),
                      child: InkWell(
                        key: key,
                        borderRadius: BorderRadius.circular(999),
                        onTap: _busy ? null : onTap,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 40),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: Spacing.sm),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: <Widget>[
                                Icon(icon, size: 18, color: selected ? scheme.onPrimary : scheme.primary),
                                const SizedBox(width: Spacing.xs),
                                Flexible(
                                  child: Text(label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: text.labelLarge!.copyWith(color: selected ? scheme.onPrimary : scheme.primary)),
                                ),
                                if (arrow) Icon(Icons.arrow_drop_down_rounded, color: selected ? scheme.onPrimary : scheme.primary),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );

            Future<void> pickFamily(BuildContext anchor) async {
              final RenderBox box = anchor.findRenderObject()! as RenderBox;
              final Offset at = box.localToGlobal(Offset(0, box.size.height));
              final String? id = await showMenu<String>(
                context: anchor,
                position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx + box.size.width, at.dy),
                items: <PopupMenuEntry<String>>[
                  for (final FamilyChoice c in choices) PopupMenuItem<String>(value: c.id, child: Text(c.name)),
                ],
              );
              if (id != null) await _pick(id);
            }

            return Padding(
              padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
              child: Stack(
                alignment: Alignment.center,
                children: <Widget>[
                  Container(
                    key: const ValueKey<String>('family-switcher'),
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: scheme.primary),
                    ),
                    child: Builder(
                      builder: (BuildContext anchor) => Row(
                        children: <Widget>[
                          segment(
                            key: const ValueKey<String>('family-toggle-me'),
                            selected: current == null,
                            icon: Icons.person_rounded,
                            label: 'Me',
                            onTap: current == null ? null : () => unawaited(_pick(_justMe)),
                          ),
                          segment(
                            key: const ValueKey<String>('family-toggle-family'),
                            selected: current != null,
                            icon: Icons.family_restroom_rounded,
                            label: side.name,
                            arrow: many,
                            onTap: () => current != null
                                ? (many ? unawaited(pickFamily(anchor)) : null)
                                : unawaited(_pick(side.id)),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_busy) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                ],
              ),
            );
          },
        ),
      );
}
