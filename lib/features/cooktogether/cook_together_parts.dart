// Port of ui/cooktogether/CookTogetherParts.kt (CookTogetherHooks itself lives with Cook mode, in
// features/cooking/cooking_screen.dart).
import 'dart:async';

import 'package:flutter/material.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../data/sync_outbox_writer.dart' show Clock;
import '../../domain/cooktogether/cook_together.dart';
import '../../domain/groups/groups.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/model/models.dart';
import '../../services/cloud_services.dart';
import '../../services/cooktogether/cook_together_repository.dart';

/// Every wording on the Cook Together screens. Kept together so the wording test reads one place.
abstract final class CookTogetherText {
  static const String start = 'Cook Together';
  static const String openHost = 'Open Cook Together';
  static const String join = 'Join cooking';
  static const String badge = 'Cooking now';
  static const String pickTitle = 'Cook which recipe together?';
  static const String pickHelp = "Everyone in the group cooks from a copy of it. You'll see which step each cook is on.";
  static const String noRecipes = 'Add a recipe to your box first.';
  static const String keepTitle = 'Keep this recipe?';
  static const String save = 'Save to my recipes';
  static const String saved = 'Saved to your recipes';
  static const String notNow = 'Not now';
  static const String end = 'End session';
  static const String endForEveryone = 'End for everyone';
  static const String endConfirm = 'End Cook Together for everyone?';
  static const String endHelp = 'Cooks keep the recipe on their screen and can still save it. Their progress stops updating.';
  static const String cookAlong = 'Cook along';
  static const String nobodyYet = 'Nobody has joined yet. Your cooks see "Join cooking" in the group.';
  static const String stuck = 'No change for 5 minutes';
  static const String ended = 'This session has ended.';
  static const String hostOnlyView = "Only the host sees everyone's progress.";

  /// Null name (host not found in the member list): "when the host starts one", never "the host (the host)".
  static String waiting(String? hostName) => hostName == null || hostName.kotlinIsBlank
      ? 'Cook Together: when the host starts one, you can join here.'
      : 'Cook Together: when $hostName (the host) starts one, you can join here.';

  static String cookingNow(String title) => '$badge: $title';
  static String keepHelp(String title) => 'Save "$title" to your recipes so you can cook it again.';
  static String bannerCook(String hostName) => "Cooking together with $hostName. Your host sees which step you're on.";
  static const String bannerHost = "You're cooking along. You show up in your own list too.";
  static String bannerEnded(String hostName) => '$hostName ended this session. You can still finish and save the recipe.';
}

/// Kotlin `rememberNow(clock, periodMs)`: [builder] gets [clock]'s time, re-read every [period] (the card and the host
/// screen re-check expiry and "stuck" with it).
class NowTicker extends StatefulWidget {
  const NowTicker({super.key, required this.clock, this.period = const Duration(seconds: 30), required this.builder});

  final Clock clock;
  final Duration period;
  final Widget Function(BuildContext context, int now) builder;

  @override
  State<NowTicker> createState() => _NowTickerState();
}

class _NowTickerState extends State<NowTicker> {
  late int _now = widget.clock();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(widget.period, (_) {
      if (mounted) setState(() => _now = widget.clock());
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _now);
}

/// Listens to [stream] while shown (Kotlin collectAsStateWithLifecycle(initial)).
class StreamValue<T> extends StatefulWidget {
  const StreamValue({super.key, required this.stream, required this.initial, required this.builder});

  final Stream<T> Function() stream;
  final T initial;
  final Widget Function(BuildContext context, T value) builder;

  @override
  State<StreamValue<T>> createState() => _StreamValueState<T>();
}

class _StreamValueState<T> extends State<StreamValue<T>> {
  late T _value = widget.initial;
  StreamSubscription<T>? _sub;

  @override
  void initState() {
    super.initState();
    _sub = widget.stream().listen((T v) {
      if (mounted) setState(() => _value = v);
    }, onError: (Object _) {});
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _value);
}

/// On a group card on the Groups tab: only a "Cooking now: (recipe)" badge while a session runs, never a button.
/// Starting and joining happen in the group itself (group > Cook Together > recipe).
class CookingNowBadge extends StatelessWidget {
  const CookingNowBadge({super.key, required this.cloud, required this.group});

  final CloudServices cloud;
  final Group group;

  @override
  Widget build(BuildContext context) => StreamValue<CookSession?>(
        key: ValueKey<String>('cooking-now-${group.id}'),
        stream: () => cloud.cookTogether.openSession(group.id),
        initial: null,
        builder: (BuildContext context, CookSession? open) => NowTicker(
          clock: cloud.data.clock,
          builder: (BuildContext context, int now) {
            if (open == null || !open.isOpen(now)) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.only(top: 4),
              child: _Badge(CookTogetherText.cookingNow(open.recipe.title)),
            );
          },
        ),
      );
}

/// Near the top of the group screen. The host (the group's owner, who invites people) gets "Cook Together", which
/// opens the recipe picker; tapping a recipe starts the session and opens the host's progress screen. While one runs,
/// the host gets "Open Cook Together" and cooks get a badge and "Join cooking".
class CookTogetherGroupSection extends StatefulWidget {
  const CookTogetherGroupSection({
    super.key,
    required this.cloud,
    required this.group,
    required this.myUid,
    required this.onOpenHost,
    required this.onJoin,
  });

  final CloudServices cloud;
  final Group group;
  final String? myUid;
  final void Function(String groupId, String sessionId) onOpenHost;
  final void Function(String groupId, String sessionId) onJoin;

  @override
  State<CookTogetherGroupSection> createState() => _CookTogetherGroupSectionState();
}

class _CookTogetherGroupSectionState extends State<CookTogetherGroupSection> {
  bool _busy = false;
  String? _error;

  Future<void> _pick() async {
    setState(() => _error = null);
    final Recipe? recipe = await showDialog<Recipe>(
      context: context,
      builder: (BuildContext ctx) => StreamValue<List<Recipe>>(
        stream: () => widget.cloud.data.recipes.observeBox(),
        initial: const <Recipe>[],
        builder: (BuildContext context, List<Recipe> recipes) => RecipePickerDialog(
          recipes: recipes,
          onDismiss: () => Navigator.of(ctx).pop(),
          onPick: (Recipe r) => Navigator.of(ctx).pop(r),
        ),
      ),
    );
    if (recipe == null || !mounted) return;
    setState(() => _busy = true);
    final CookTogetherResult r = await widget.cloud.cookTogether.start(widget.group.id, recipe);
    if (!mounted) return;
    setState(() => _busy = false);
    switch (r) {
      case CookTogetherResultOk(:final String? sessionId):
        if (sessionId != null) widget.onOpenHost(widget.group.id, sessionId);
      case CookTogetherResultFailed(:final String message):
        setState(() => _error = message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final Group group = widget.group;
    return StreamValue<CookSession?>(
      key: ValueKey<String>('cook-section-${group.id}'),
      stream: () => widget.cloud.cookTogether.openSession(group.id),
      initial: null,
      builder: (BuildContext context, CookSession? open) => NowTicker(
        clock: widget.cloud.data.clock,
        builder: (BuildContext context, int now) {
          final CookTogetherCard card = CookTogetherCard.of(group.isOwner(widget.myUid), open, now);
          final List<Widget> children = switch (card) {
            CookTogetherCardHostCanStart() => <Widget>[
                PrimaryPillButton(
                  CookTogetherText.start,
                  onPressed: () => unawaited(_pick()),
                  icon: Icons.restaurant_rounded,
                  enabled: !_busy,
                ),
              ],
            CookTogetherCardHostRunning(:final CookSession session) => <Widget>[
                Align(alignment: Alignment.centerLeft, child: _Badge(CookTogetherText.cookingNow(session.recipe.title))),
                PrimaryPillButton(
                  CookTogetherText.openHost,
                  onPressed: () => widget.onOpenHost(group.id, session.id),
                  icon: Icons.restaurant_rounded,
                ),
              ],
            CookTogetherCardCookCanJoin(:final CookSession session) => <Widget>[
                Align(alignment: Alignment.centerLeft, child: _Badge(CookTogetherText.cookingNow(session.recipe.title))),
                PrimaryPillButton(
                  CookTogetherText.join,
                  onPressed: () => widget.onJoin(group.id, session.id),
                  icon: Icons.restaurant_rounded,
                ),
              ],
            CookTogetherCardCookWaiting() => <Widget>[
                Text(
                  CookTogetherText.waiting(group.member(group.ownerUid)?.name),
                  style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
          };
          return Padding(
            padding: const EdgeInsets.only(top: Spacing.xs),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                for (int i = 0; i < children.length; i++) ...<Widget>[
                  if (i > 0) const SizedBox(height: Spacing.xs),
                  children[i],
                ],
                if (_error != null) ...<Widget>[
                  const SizedBox(height: Spacing.xs),
                  Text(_error!, style: text.bodySmall!.copyWith(color: scheme.error)),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: ShapeDecoration(color: scheme.primaryContainer, shape: Radii.pill),
      padding: const EdgeInsets.symmetric(horizontal: Spacing.sm, vertical: 4),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelMedium!.copyWith(fontWeight: FontWeight.bold, color: scheme.onPrimaryContainer),
      ),
    );
  }
}

/// The host picks a recipe from their own box.
class RecipePickerDialog extends StatelessWidget {
  const RecipePickerDialog({super.key, required this.recipes, required this.onDismiss, required this.onPick});

  final List<Recipe> recipes;
  final VoidCallback onDismiss;
  final ValueChanged<Recipe> onPick;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final List<Recipe> sorted = sortedBy<Recipe>(recipes, (Recipe it) => it.title.kotlinLowercase());
    return AlertDialog(
      title: Text(CookTogetherText.pickTitle, style: text.headlineSmall),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(CookTogetherText.pickHelp, style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
          const SizedBox(height: Spacing.xs),
          if (recipes.isEmpty)
            Text(CookTogetherText.noRecipes, style: text.bodyMedium!.copyWith(color: scheme.onSurface))
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 360),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    for (final Recipe r in sorted)
                      Semantics(
                        button: true,
                        child: InkWell(
                          onTap: () => onPick(r),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 48),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: <Widget>[
                                  Text(r.title, style: text.bodyMedium!.copyWith(fontWeight: FontWeight.w600, color: scheme.onSurface)),
                                  Text(
                                    '${r.steps.length} step${r.steps.length == 1 ? '' : 's'}',
                                    style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
      actions: <Widget>[TextButton(onPressed: onDismiss, child: const Text('Cancel'))],
    );
  }
}

/// After "I made this" in a session: keep the recipe? Answers true for "Save to my recipes".
Future<bool?> showKeepRecipeDialog(BuildContext context, String title) {
  final TextTheme text = Theme.of(context).textTheme;
  return showDialog<bool>(
    context: context,
    builder: (BuildContext ctx) => AlertDialog(
      title: Text(CookTogetherText.keepTitle, style: text.headlineSmall),
      content: Text(CookTogetherText.keepHelp(title), style: text.bodyMedium),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text(CookTogetherText.notNow)),
        TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text(CookTogetherText.save)),
      ],
    ),
  );
}
