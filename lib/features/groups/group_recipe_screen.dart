// Port of ui/groups/GroupRecipeScreen.kt: a recipe in a group box (someone's shared copy): read it, vote (one vote per
// member), or save a copy into My box (then it opens in the normal recipe screen with scaling, cooking mode and so on).
//
// Fable-pass fixes (Todd: "fix all leftovers"):
//  * A missing group recipe showed "Loading…" forever. Here it says the recipe is no longer in the group's box (with
//    Back) as soon as that is known: at once when the group's box has loaded without it, otherwise after
//    [GroupRecipeScreen.missingAfter] with nothing arriving (an empty box may still be on its way from the server).
//  * The stars are your vote only and the group average is its own line (GroupVoteRow).
import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/material.dart' hide Step;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../domain/cloud_contracts.dart';
import '../../domain/groups/groups.dart';
import '../../domain/misc.dart';
import '../../domain/model/models.dart';
import '../../services/cloud_services.dart';
import '../../services/safety/safety.dart';
import '../common/messages.dart';
import '../common/safety_ui.dart';
import '../common/state_flow_builder.dart';
import '../shell/providers.dart';
import 'group_vote_row.dart';

/// Fable-pass fix: what a missing group recipe says.
const String groupRecipeGone = "This recipe isn't in the group's box any more.";

class GroupRecipeScreen extends ConsumerStatefulWidget {
  const GroupRecipeScreen({
    super.key,
    required this.groupId,
    required this.recipeId,
    required this.onBack,
    required this.onOpenOwn,
    this.missingAfter = const Duration(seconds: 3),
  });

  final String groupId;
  final String recipeId;
  final VoidCallback onBack;
  final ValueChanged<String> onOpenOwn;
  final Duration missingAfter;

  @override
  ConsumerState<GroupRecipeScreen> createState() => _GroupRecipeScreenState();
}

class _GroupRecipeScreenState extends ConsumerState<GroupRecipeScreen> {
  late final CloudServices _cloud = ref.read(cloudServicesProvider);
  StreamSubscription<List<GroupRecipe>>? _sub;
  Timer? _wait;
  GroupRecipe? _shared;
  bool _missing = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _wait = Timer(widget.missingAfter, () {
      if (mounted && _shared == null) setState(() => _missing = true);
    });
    _sub = _cloud.groups.recipes(widget.groupId).listen((List<GroupRecipe> list) {
      if (!mounted) return;
      final GroupRecipe? r = list.firstWhereOrNull((GroupRecipe it) => it.id == widget.recipeId);
      setState(() {
        _shared = r;
        // The box has loaded and this one is not in it: say so now. An empty box may still be loading (the timer).
        if (r == null && list.isNotEmpty) _missing = true;
        if (r != null) _missing = false;
      });
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _wait?.cancel();
    super.dispose();
  }

  /// Todd's change (1.0.3): needs the network; when it fails the vote stays and the person is told why. A short line
  /// in the root overlay (this screen has no Scaffold for a snackbar to sit in).
  Future<void> _clearVote() async {
    final GroupResult r = await _cloud.groups.clearVote(widget.groupId, widget.recipeId);
    if (!mounted) return;
    final String? problem = switch (r) {
      GroupResultOk() => null,
      GroupResultFailed(:final String message) => message,
      GroupResultNeedsSignIn() => GroupResult.signInMessage,
    };
    if (problem != null) showToast(context, problem);
  }

  Future<void> _saveCopy(Recipe r) async {
    setState(() => _saving = true);
    final Recipe copy = await _cloud.data.recipes.save(
      r.copyWith(id: Ids.newId(), boxId: myBox, favorite: false, rating: null, createdAt: 0, updatedAt: 0),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    widget.onOpenOwn(copy.id);
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Group? group = _cloud.groups.group(widget.groupId);
    return StateFlowBuilder<AuthUser?>(
      flow: _cloud.auth.signedInUser,
      builder: (BuildContext context, AuthUser? user) => Material(
        color: scheme.surface,
        child: Column(
          children: <Widget>[
            SubTopBar(title: group?.name ?? 'Group recipe', onNav: widget.onBack),
            Expanded(child: _body(context, user)),
          ],
        ),
      ),
    );
  }

  Widget _body(BuildContext context, AuthUser? user) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final GroupRecipe? gr = _shared;
    if (gr == null) {
      if (!_missing) {
        return Padding(
          padding: const EdgeInsets.all(Spacing.xl),
          child: Text('Loading…', style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant)),
        );
      }
      return Padding(
        padding: const EdgeInsets.all(Spacing.xl),
        child: Column(
          children: <Widget>[
            Text(groupRecipeGone, style: text.bodyLarge!.copyWith(color: scheme.onSurface), textAlign: TextAlign.center),
            const SizedBox(height: Spacing.sm),
            Text(
              'Whoever shared it may have taken it out.',
              style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: Spacing.lg),
            OutlinePillButton('Back', onPressed: widget.onBack),
          ],
        ),
      );
    }
    final Recipe r = gr.recipe;
    final bool mine = gr.ownerUid == user?.uid;
    final TextStyle body = text.bodyMedium!.copyWith(color: scheme.onSurface);
    return ListView(
      padding: const EdgeInsets.only(left: Spacing.lg, right: Spacing.lg, bottom: Spacing.xl),
      children: <Widget>[
        AspectRatio(aspectRatio: 1.6, child: RecipeImage(photo: r.photo, title: r.title)),
        Padding(
          padding: const EdgeInsets.only(top: Spacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Semantics(header: true, child: Text(r.title, style: text.headlineMedium!.copyWith(color: scheme.onSurface))),
              const SizedBox(height: Spacing.xs),
              Text(
                mine ? 'You shared this' : 'Shared by ${gr.ownerName ?? 'a member'}',
                style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant),
              ),
              GroupVoteRow(
                recipe: gr,
                myUid: user?.uid,
                starSize: 22,
                onVote: (int stars) => unawaited(_cloud.groups.vote(widget.groupId, widget.recipeId, stars)),
                // Todd's change (1.0.3): the star you gave, tapped again, takes the vote back.
                onClear: () => unawaited(_clearVote()),
              ),
              if (!mine)
                Padding(
                  padding: const EdgeInsets.only(top: Spacing.sm),
                  child: SizedBox(
                    width: double.infinity,
                    child: OutlinePillButton(
                      _saving ? 'Saving…' : 'Save a copy to My box',
                      enabled: !_saving,
                      icon: Icons.move_to_inbox_rounded,
                      onPressed: () => unawaited(_saveCopy(r)),
                    ),
                  ),
                ),
              // 1.0.13 (UGC): report someone else's shared recipe, or block them (their recipes are hidden then).
              if (!mine && user != null)
                Wrap(
                  spacing: Spacing.sm,
                  children: <Widget>[
                    TextButton.icon(
                      key: const ValueKey<String>('group-recipe-report'),
                      onPressed: () => unawaited(showReportSheet(
                        context,
                        _cloud.safety,
                        ContentReport(
                          target: ReportTarget.groupRecipe,
                          targetPath: 'groups/${widget.groupId}/recipes/${widget.recipeId}',
                          targetOwnerUid: gr.ownerUid,
                          excerpt: r.title,
                        ),
                        title: 'Report this recipe',
                      )),
                      icon: const Icon(Icons.flag_outlined, size: 18),
                      label: const Text('Report'),
                    ),
                    TextButton.icon(
                      key: const ValueKey<String>('group-recipe-block'),
                      onPressed: () async {
                        final bool done = await confirmBlock(context, _cloud.safety, gr.ownerUid, gr.ownerName ?? '');
                        if (done && mounted) widget.onBack();
                      },
                      icon: const Icon(Icons.block_rounded, size: 18),
                      label: Text('Block ${gr.ownerName ?? 'them'}'),
                    ),
                  ],
                ),
            ],
          ),
        ),
        if (r.ingredients.isNotEmpty) ...<Widget>[
          const SectionHeader('Ingredients'),
          for (int i = 0; i < r.ingredients.length; i++) ...<Widget>[
            if (r.ingredients[i].section != null && (i == 0 || r.ingredients[i - 1].section != r.ingredients[i].section))
              Padding(
                padding: const EdgeInsets.only(top: Spacing.sm),
                child: Text(r.ingredients[i].section!, style: body.copyWith(fontWeight: FontWeight.bold)),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Text('•  ${r.ingredients[i].raw}', style: body),
            ),
          ],
        ],
        if (r.steps.isNotEmpty) ...<Widget>[
          const SectionHeader('Steps'),
          for (int i = 0; i < r.steps.length; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  SizedBox(
                    width: 28,
                    child: Text('${i + 1}', style: text.titleMedium!.copyWith(color: scheme.primary)),
                  ),
                  Expanded(child: Text(r.steps[i].text, style: body)),
                ],
              ),
            ),
        ],
      ],
    );
  }
}
