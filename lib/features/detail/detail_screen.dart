// Port of ui/detail/DetailScreen.kt.
import 'dart:async';

import 'package:flutter/material.dart' hide Step;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../family/family_screen.dart';
import '../../services/family/family_service.dart';
import '../../data/sample_recipes.dart';
import '../../design/colors.dart';
import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../design/type.dart' show upper;
import '../../domain/advanced_feature.dart';
import '../cooking/made_it.dart' show EaseRow;
import '../../domain/search/library_filters.dart' show ProteinGuess;
import '../../domain/contracts.dart';
import '../../domain/cooking/make_time.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/model/models.dart';
import '../../domain/search/diet_tags.dart';
import '../../domain/tidy/adapt.dart' show AdaptLogic;
import '../../importer/recipekeeper/recipe_keeper_mapper.dart';
import '../../services/ai/functions_ai_gateway.dart';
import '../../services/cloud_services.dart';
import '../common/reading_text_scale.dart';
import '../common/advanced_features.dart';
import '../common/ai_quota_line.dart';
import '../common/feature_flags.dart';
import '../common/messages.dart';
import '../common/minutes.dart';
import '../common/platform_actions.dart';
import '../common/safety_ui.dart';
import '../shell/providers.dart';
import '../suggest/suggestions_row.dart';
import 'adapt_controller.dart' show AdaptWords;
import 'detail_controller.dart';
import 'recipe_text.dart';

/// The line under the Simplify card once simplified steps show: "6 steps, down from 11" only when the count really
/// went down, otherwise "Clearer steps" (never "3 steps, down from 3", and never a claim that steps were kept 1:1).
/// Also covers simplifications saved by older versions, which may have the same count as the original.
String simplifiedStepsLine(int simplified, int original) {
  final String head = simplified >= 1 && simplified < original
      ? '$simplified ${simplified == 1 ? 'step' : 'steps'}, down from $original'
      : 'Clearer steps';
  return '$head · Original is one tap away';
}

/// Simplify card subtitle while a request is in flight.
const String simplifyWorking = FunctionsAiGateway.workingMessage;

class DetailScreen extends ConsumerStatefulWidget {
  const DetailScreen({
    super.key,
    required this.recipeId,
    required this.onBack,
    required this.onStartCooking,
    this.onOpenPlus,
    this.onEdit,
    this.onOpenRecipe,
    this.onOpenGroupRecipe,
    this.onAdapt,
  });

  /// Todd's change (1.0.21): "Adapt to my preferences" (no button without it; hidden while Advanced features are off).
  final VoidCallback? onAdapt;

  /// Todd's change (1.0.7): "You might also like" opens these (no row without them).
  final ValueChanged<String>? onOpenRecipe;
  final void Function(String groupId, String recipeId)? onOpenGroupRecipe;

  final String recipeId;
  final VoidCallback onBack;

  /// The servings picked (0 = the recipe's own), and whether the simplified steps are showing (Todd 1.0.3: Start
  /// cooking opens the same view).
  final void Function(int servings, bool simplified) onStartCooking;
  final VoidCallback? onOpenPlus;

  /// Reopens the check form pre-filled with this recipe; Save writes back under the same id.
  final ValueChanged<Recipe>? onEdit;

  @override
  ConsumerState<DetailScreen> createState() => _DetailScreenState();
}

class _DetailScreenState extends ConsumerState<DetailScreen> {
  late final CloudServices _cloud = ref.read(cloudServicesProvider);
  late final DetailController _vm = DetailController(_cloud, widget.recipeId);
  int _shownMessage = 0;

  @override
  void initState() {
    super.initState();
    _vm.state.addListener(_onState);
  }

  void _onState() {
    final DetailUiState s = _vm.state.value;
    final String? msg = s.message;
    if (msg == null || s.messageId == _shownMessage) return;
    _shownMessage = s.messageId;
    final bool offerAgain = s.offerAddAgain;
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(context);
    _vm.messageShown();
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(coquinaSnackBar(
      context,
      msg,
      actionLabel: offerAgain ? 'Add again' : null,
      onAction: offerAgain ? () => _vm.addToList(force: true) : null,
      showClose: offerAgain,
    ));
  }

  @override
  void dispose() {
    _vm.state.removeListener(_onState);
    _vm.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    // Todd's change (1.0.16): "Simplify and standardize should go away with advanced features off". Switching them off
    // while the simplified steps show goes back to the original (the saved simplified steps are kept).
    ref.listen<AsyncValue<bool>>(advancedFeaturesProvider, (AsyncValue<bool>? before, AsyncValue<bool> now) {
      if (now.value == false && _vm.state.value.simplifyOn) _vm.setSimplify(false);
    });
    // Todd's change (1.0.39): the same when only Simplify is switched off.
    ref.listen<AsyncValue<Set<AdvancedFeature>>>(advancedOffProvider,
        (AsyncValue<Set<AdvancedFeature>>? before, AsyncValue<Set<AdvancedFeature>> now) {
      if ((now.value?.contains(AdvancedFeature.simplify) ?? false) && _vm.state.value.simplifyOn) _vm.setSimplify(false);
    });
    final bool advanced = advancedFeaturesOn(ref);
    return ValueListenableBuilder<DetailUiState>(
      valueListenable: _vm.state,
      builder: (BuildContext context, DetailUiState state, _) {
        final Recipe? recipe = state.recipe;
        if (!state.loaded) return ColoredBox(color: scheme.surface, child: const SizedBox.expand());
        if (recipe == null) return _DeletedRecipe(onBack: widget.onBack);
        return Scaffold(
          backgroundColor: scheme.surface,
          floatingActionButton: FloatingActionButton.extended(
            heroTag: null,
            onPressed: () => widget.onStartCooking(
              state.baseCount != null ? (state.count ?? 0) : 0,
              // Todd's change (1.0.16): with Advanced features off, cooking always uses the original steps.
              advanced && state.simplifyOn && recipe.simplifiedSteps != null,
            ),
            icon: const Icon(Icons.soup_kitchen_rounded),
            label: Text('Start cooking', style: Theme.of(context).textTheme.labelLarge!.copyWith(color: scheme.onPrimary)),
            shape: const RoundedRectangleBorder(borderRadius: Radii.fab),
            backgroundColor: scheme.primary,
            foregroundColor: scheme.onPrimary,
          ),
          body: _DetailContent(
            recipe: recipe,
            state: state,
            vm: _vm,
            onBack: widget.onBack,
            onEdit: widget.onEdit,
            onAdapt: widget.onAdapt,
            // Todd's change (1.0.16): the row is parked behind kYouMightAlsoLikeEnabled (off).
            suggestions: !kYouMightAlsoLikeEnabled || widget.onOpenRecipe == null
                ? null
                : SuggestionsRow(
                    seed: recipe,
                    onOpenRecipe: widget.onOpenRecipe!,
                    onOpenGroupRecipe: widget.onOpenGroupRecipe ?? (String g, String r) {},
                  ),
            quotaLine: AiQuotaLine(
              gateway: _cloud.aiGateway,
              auth: _cloud.auth,
              refreshKey: state.simplifying,
              onOpenPlus: widget.onOpenPlus,
            ),
          ),
        );
      },
    );
  }
}

class _DeletedRecipe extends StatelessWidget {
  const _DeletedRecipe({required this.onBack});

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) => Material(
        color: Theme.of(context).colorScheme.surface,
        child: Padding(
          padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top) + const EdgeInsets.all(Spacing.xl),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Text(
                'This recipe was deleted.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyLarge,
              ),
              const SizedBox(height: Spacing.lg),
              OutlinePillButton('Back', onPressed: onBack, icon: Icons.arrow_back_rounded),
            ],
          ),
        ),
      );
}

class _DetailContent extends ConsumerWidget {
  const _DetailContent({
    required this.recipe,
    required this.state,
    required this.vm,
    required this.onBack,
    required this.quotaLine,
    this.onEdit,
    this.suggestions,
    this.onAdapt,
  });

  final VoidCallback? onAdapt;
  final Widget? suggestions;
  final Recipe recipe;
  final DetailUiState state;
  final DetailController vm;
  final VoidCallback onBack;
  final Widget quotaLine;
  final ValueChanged<Recipe>? onEdit;

  Future<void> _confirmDelete(BuildContext context) async {
    if (await confirmDeleteRecipe(context, recipe.title)) await vm.delete(onBack);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final TextTheme text = theme.textTheme;
    const EdgeInsets side = EdgeInsets.symmetric(horizontal: Spacing.lg);
    // Todd's change (1.0.16): Advanced features off = no Simplify card and only the original steps, even for a beat
    // before the screen's listener has switched the simplified view off.
    final bool advanced = advancedFeaturesOn(ref);
    final bool simplifyOn = featureOn(ref, AdvancedFeature.simplify) && state.simplifyOn;
    final List<Step> steps =
        simplifyOn && recipe.simplifiedSteps != null ? recipe.simplifiedSteps! : recipe.steps;
    final PlatformActions platform = ref.read(platformActionsProvider);
    final Widget Function(BuildContext, Recipe)? shareToGroup = ref.watch(shareToGroupProvider);
    final SamplePhotoCredit? credit = SamplePhotos.creditFor(recipe.photo);
    final List<Step>? simplified = recipe.simplifiedSteps;
    final (String, String)? sub = state.substitution;

    // Todd's change (1.0.22): read here, outside the list's removePadding (inside it the top inset reads 0, which is
    // what put the header buttons under the status bar).
    final EdgeInsets insets = MediaQuery.paddingOf(context);
    void share() => _shareRecipe(platform, recipe);
    final List<Widget> children = <Widget>[
      _Hero(
        recipe: recipe,
        insets: insets,
        onBack: onBack,
        onShare: share,
        onFavorite: vm.toggleFavorite,
      ),
      Padding(
        padding: side + const EdgeInsets.only(top: Spacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            // Todd's change (1.0.22): an adapted copy (its notes start with the marker line) shows the banner first.
            if (AdaptLogic.hasBanner(recipe.notes))
              const Padding(
                padding: EdgeInsets.only(bottom: Spacing.sm),
                child: NoteCard(
                  key: ValueKey<String>('adapted-banner'),
                  icon: Icons.warning_amber_rounded,
                  bold: AdaptLogic.bannerBold,
                  text: AdaptLogic.bannerRest,
                  tone: NoteTone.warn,
                ),
              ),
            Text(recipe.title, style: text.headlineMedium!.copyWith(color: scheme.onSurface)),
            _SourceLine(recipe: recipe, platform: platform),
            if (credit != null)
              Text(credit.line, style: text.labelSmall!.copyWith(color: scheme.onSurfaceVariant)),
            Padding(
              padding: const EdgeInsets.only(top: Spacing.xs),
              child: Row(
                children: <Widget>[
                  FaceRating(rating: recipe.rating, size: 22, onRate: vm.rate),
                  const SizedBox(width: Spacing.sm),
                  Flexible(
                    child: Text(
                      recipe.rating != null ? 'You: ${ratingWord(recipe.rating!)}' : 'Tap to rate',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ),
                  // Todd's change (1.0.2): a rating can be taken back (also by tapping the given face again).
                  if (recipe.rating != null)
                    TextButton(
                      key: const ValueKey<String>('clear-rating'),
                      onPressed: vm.clearRating,
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: Spacing.sm),
                        minimumSize: const Size(48, 48),
                      ),
                      child: Semantics(
                        label: 'Clear your rating',
                        excludeSemantics: true,
                        child: Text('Clear', style: text.labelMedium!.copyWith(color: scheme.primary)),
                      ),
                    ),
                ],
              ),
            ),
            // Todd's change (1.0.39): how easy it was to make, the same three faces as "You made it!" (all in colour
            // until one is picked).
            Padding(
              padding: const EdgeInsets.only(top: Spacing.xs),
              child: Row(
                children: <Widget>[
                  Text('How easy', style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
                  const SizedBox(width: Spacing.sm),
                  Flexible(child: EaseRow(ease: recipe.easeRating, onPick: vm.setEase)),
                ],
              ),
            ),
            // Todd's change (1.0.39): the main protein, for the Library's Protein filter. Shows the guess (marked so)
            // until the cook picks one.
            Padding(
              padding: const EdgeInsets.only(top: Spacing.xs),
              child: Row(
                children: <Widget>[
                  Text('Protein', style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
                  const SizedBox(width: Spacing.sm),
                  Flexible(
                    child: PopupMenuButton<String>(
                    key: const ValueKey<String>('detail-protein'),
                    tooltip: 'Change the main protein',
                    initialValue: ProteinGuess.of(recipe),
                    onSelected: vm.setProtein,
                    itemBuilder: (BuildContext context) => <PopupMenuEntry<String>>[
                      for (final String n in ProteinGuess.names) PopupMenuItem<String>(value: n, child: Text(n)),
                    ],
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Flexible(
                            child: Text(
                              recipe.protein == null ? '${ProteinGuess.of(recipe)} (guessed)' : ProteinGuess.of(recipe),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.labelLarge!.copyWith(color: scheme.primary),
                            ),
                          ),
                          Icon(Icons.arrow_drop_down_rounded, color: scheme.primary),
                        ],
                      ),
                    ),
                  )),
                ],
              ),
            ),
            // Todd's change (1.0.29): your average time to make it, from the cooks timed in Cook mode.
            if (MakeTime.summary(recipe) case final String made)
              Padding(
                padding: const EdgeInsets.only(bottom: Spacing.xs),
                child: Text(
                  made,
                  key: const ValueKey<String>('make-time-average'),
                  style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant),
                ),
              ),
            _StatRow(recipe: recipe),
            // Phase 5d: the button pads itself (Spacing.sm above), so a signed-out page has no gap.
            if (shareToGroup != null) shareToGroup(context, recipe),
            // Family (2026-11-27): "Sounds good" puts it on the family's wishes (only while the family shares).
            if (ref.read(cloudServicesProvider).family case final FamilyService family)
              SoundsGoodButton(family: family, recipe: recipe),
          ],
        ),
      ),
      Padding(
        padding: side,
        child: Column(
          children: <Widget>[
            SectionHeader(
              'Ingredients',
              trailing: state.count == null
                  ? null
                  : _ServingsStepper(count: state.count!, usesYield: state.usesYield, onChange: vm.setCount),
            ),
            Padding(
              padding: const EdgeInsets.only(top: Spacing.xs),
              child: Row(
                children: <Widget>[
                  if (state.isScaled) ...<Widget>[
                    Text(
                      'Scaled from ${state.baseCount} ·',
                      style: text.labelSmall!.copyWith(color: scheme.onSurfaceVariant),
                    ),
                    TextButton(onPressed: vm.resetCount, child: Text('Reset', style: text.labelMedium)),
                  ],
                  const Spacer(),
                  SizedBox(
                    width: 120,
                    child: Segmented(
                      options: const <String>['US', 'Metric'],
                      selected: state.unitSystem == UnitSystem.metric ? 1 : 0,
                      onSelect: (int i) => vm.setUnitSystem(i == 1 ? UnitSystem.metric : UnitSystem.us),
                      small: true,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      ..._ingredientRows(context),
      if (recipe.ingredients.isNotEmpty)
        Padding(
          padding: side + const EdgeInsets.only(top: Spacing.md),
          child: OutlinePillButton('Add to shopping list', onPressed: vm.addToList, icon: Icons.playlist_add_rounded),
        ),
      Padding(
        padding: side,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            const SectionHeader('Steps'),
            // Todd's change (1.0.16): the Simplify and standardize card only while Advanced features are on.
            if (advanced) ...<Widget>[
              const SizedBox(height: Spacing.sm),
              if (featureOn(ref, AdvancedFeature.simplify))
                _SimplifyCard(on: state.simplifyOn, busy: state.simplifying, onToggle: vm.setSimplify),
              // Todd's change (1.0.26): up to two bolder passes, 1 advanced feature use each.
              if (state.canGoFurther && featureOn(ref, AdvancedFeature.simplify))
                Padding(
                  padding: const EdgeInsets.only(top: Spacing.sm),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinePillButton(
                      key: const ValueKey<String>('simplify-further'),
                      'Go further (${maxFurtherPasses - state.furtherPasses} left, 1 use each)',
                      icon: Icons.compress_rounded,
                      onPressed: vm.goFurther,
                    ),
                  ),
                ),
              // Todd's change (1.0.21): "Adapt to my preferences", beside Simplify; only with Advanced features on.
              if (onAdapt != null && featureOn(ref, AdvancedFeature.adapt))
                Padding(
                  padding: const EdgeInsets.only(top: Spacing.sm),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinePillButton(
                      AdaptWords.button,
                      key: const ValueKey<String>('adapt-open'),
                      onPressed: onAdapt!,
                      icon: Icons.tune_rounded,
                    ),
                  ),
                ),
            ],
            // Todd's change (1.0.15): no use count while Advanced features are off.
            AdvancedOnly(child: Padding(padding: const EdgeInsets.only(top: Spacing.sm), child: quotaLine)),
            if (simplifyOn && simplified != null)
              Padding(
                padding: const EdgeInsets.only(top: Spacing.sm),
                child: Row(
                  children: <Widget>[
                    Icon(Icons.history_rounded, color: scheme.onSurfaceVariant, size: 16),
                    const SizedBox(width: Spacing.xs + Spacing.xxs),
                    Expanded(
                      child: Text(
                        simplifiedStepsLine(simplified.length, recipe.steps.length),
                        style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ),
                  ],
                ),
              ),
            // 1.0.13 (App Store 5.1.2): the simplified steps can be reported.
            if (simplifyOn && simplified != null)
              ReportAnswerButton(
                kind: 'simplify',
                answer: () => <String>[for (final Step s in simplified) s.text].join('\n'),
              ),
          ],
        ),
      ),
      for (int i = 0; i < steps.length; i++)
        Padding(
          key: ValueKey<String>('step-${simplifyOn ? 's' : 'o'}-$i'),
          padding: side,
          child: _StepRow(number: i + 1, step: steps[i], last: i == steps.length - 1),
        ),
      if (sub != null)
        Padding(
          padding: side + const EdgeInsets.only(top: Spacing.md),
          child: NoteCard(icon: Icons.swap_horiz_rounded, bold: 'Out of ${sub.$1}?', text: sub.$2),
        ),
      // Todd's change (1.0.22): the banner line already shows at the top, so the notes leave it out.
      if (AdaptLogic.notesWithoutBanner(recipe.notes).kotlinIsNotBlank)
        Padding(
          padding: side,
          // Todd's change (1.0.28): "Notes collapsed by default": one tap opens them.
          child: _CollapsedNotes(text: AdaptLogic.notesWithoutBanner(recipe.notes)),
        ),
      if (recipe.description.kotlinIsNotBlank)
        Padding(
          padding: side,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader('About'),
              Padding(
                padding: const EdgeInsets.only(top: Spacing.xs),
                child: Text(recipe.description, style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant)),
              ),
            ],
          ),
        ),
      Padding(padding: side, child: _DietRow(recipe: recipe, onToggle: vm.toggleDiet)),
      if (suggestions != null) Padding(padding: side, child: suggestions),
      Padding(
        padding: const EdgeInsets.only(top: Spacing.xl),
        child: Column(
          children: <Widget>[
            if (onEdit != null) OutlinePillButton('Edit recipe', onPressed: () => onEdit!(recipe), icon: Icons.edit_rounded),
            TextButton(
              onPressed: () => _confirmDelete(context),
              child: Text('Delete recipe', style: text.labelLarge!.copyWith(color: scheme.onSurfaceVariant)),
            ),
          ],
        ),
      ),
    ];

    // Todd's change (1.0.22): once the photo's buttons would slide under the status bar, a compact bar takes over.
    return _CollapsingHeader(
      collapseAt: _Hero.photoHeight - _Hero.rowHeight - _CompactBar.height,
      bar: _CompactBar(recipe: recipe, onBack: onBack, onShare: share, onFavorite: vm.toggleFavorite),
      child: MediaQuery.removePadding(
        context: context,
        removeTop: true,
        // Todd's change (1.0.25): pinch the ingredients and steps bigger or smaller (kept for Cook mode too).
        child: PinchTextScale(
          child: ListView(
            key: const ValueKey<String>('detail-list'),
            padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + Spacing.fabClearance),
            children: children,
          ),
        ),
      ),
    );
  }

  List<Widget> _ingredientRows(BuildContext context) {
    const EdgeInsets side = EdgeInsets.symmetric(horizontal: Spacing.lg);
    final List<Widget> out = <Widget>[];
    String? lastSection;
    for (final IngredientRow row in state.rows) {
      if (state.hasSections && row.section != lastSection && row.section != null) {
        out.add(Padding(key: ValueKey<String>('sec-${row.index}'), padding: side, child: CategoryHeading(row.section!)));
      }
      lastSection = row.section;
      out.add(Padding(
        key: ValueKey<String>('ing-${row.index}'),
        padding: side,
        child: _IngredientLine(
          row: row,
          checked: state.checked.contains(row.index),
          onToggle: () => vm.toggleChecked(row.index),
          onAddToList: () => unawaited(vm.addIngredientToList(row.index)),
        ),
      ));
    }
    return out;
  }
}

class _Hero extends StatelessWidget {
  const _Hero({
    required this.recipe,
    required this.insets,
    required this.onBack,
    required this.onShare,
    required this.onFavorite,
  });

  /// Todd's change (1.0.22): the photo's own height; it also runs up under the status bar ([insets].top more).
  static const double photoHeight = 240;

  /// The button row on the photo's bottom edge (48dp targets plus a little air).
  static const double rowHeight = 56;

  final Recipe recipe;
  final EdgeInsets insets;
  final VoidCallback onBack;
  final VoidCallback onShare;
  final VoidCallback onFavorite;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final bool hasTrailing = TopBarTrailing.maybeOf(context) != null;
    // Todd's change (1.0.22): "the buttons at the top of the screen in a recipe should move to the bottom of the image
    // (they overlap the battery and status stuff)". One row on the photo's bottom edge over a dark fade; nothing
    // tappable under the status bar or cutout. Under the compact bar (scrolled) the row is left out for screen readers.
    final bool collapsed = _HeaderCollapsed.of(context);
    return SizedBox(
      key: const ValueKey<String>('detail-hero'),
      height: photoHeight + insets.top,
      child: Stack(
        children: <Widget>[
          Positioned.fill(
            child: RecipeImage(
              photo: recipe.photo,
              photoRef: recipe.photoRef,
              title: recipe.title,
              borderRadius: BorderRadius.zero,
            ),
          ),
          // Todd's change (1.0.22): a paper fade behind the status bar so its icons (dark on light, light on dark,
          // as the system draws them for the theme) stay readable over a busy photo.
          if (insets.top > 0)
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              height: insets.top + Spacing.lg,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: <Color>[scheme.surface.withValues(alpha: 0.72), scheme.surface.withValues(alpha: 0)],
                    ),
                  ),
                ),
              ),
            ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: rowHeight + Spacing.xxl,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: <Color>[scheme.scrim.withValues(alpha: 0), scheme.scrim.withValues(alpha: 0.5)],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: ExcludeSemantics(
              excluding: collapsed,
              child: SizedBox(
                key: const ValueKey<String>('detail-hero-actions'),
                height: rowHeight,
                child: Padding(
                  padding: EdgeInsets.only(left: Spacing.sm + insets.left, right: Spacing.sm + insets.right),
                  child: Row(
                    children: <Widget>[
                      _PaperButton(
                        key: const ValueKey<String>('detail-back'),
                        onPressed: onBack,
                        child: const Icon(Icons.arrow_back_rounded, semanticLabel: 'Back'),
                      ),
                      const Spacer(),
                      _PaperButton(
                        key: const ValueKey<String>('detail-share'),
                        onPressed: onShare,
                        child: const Icon(Icons.ios_share_rounded, semanticLabel: 'Share recipe'),
                      ),
                      _PaperButton(
                        key: const ValueKey<String>('detail-favorite'),
                        onPressed: onFavorite,
                        child: _FavoriteIcon(favorite: recipe.favorite),
                      ),
                      // 0.2.8: the labelled Feedback button, far right, on a paper chip so it reads over any photo.
                      if (hasTrailing)
                        Padding(
                          padding: const EdgeInsets.only(left: Spacing.xxs),
                          child: Material(
                            shape: Radii.pill,
                            color: scheme.surface.withValues(alpha: 0.94),
                            child: IconTheme.merge(
                              data: IconThemeData(color: scheme.onSurface),
                              child: TopBarTrailing.here(context),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FavoriteIcon extends StatelessWidget {
  const _FavoriteIcon({required this.favorite});

  final bool favorite;

  @override
  Widget build(BuildContext context) => favorite
      ? Icon(Icons.favorite_rounded, color: Theme.of(context).colorScheme.primary, semanticLabel: 'Remove from favorites')
      : const Icon(Icons.favorite_border_rounded, semanticLabel: 'Add to favorites');
}

/// Todd's change (1.0.22): whether the recipe page has scrolled far enough for the compact bar to show.
class _HeaderCollapsed extends InheritedNotifier<ValueNotifier<bool>> {
  const _HeaderCollapsed({required super.notifier, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_HeaderCollapsed>()?.notifier?.value ?? false;
}

/// Todd's change (1.0.22): watches the page's own scroll and lays [bar] over the top once it passes [collapseAt]
/// (the point where the photo's button row would start to slide under the bar), so back stays in reach.
class _CollapsingHeader extends StatefulWidget {
  const _CollapsingHeader({required this.collapseAt, required this.bar, required this.child});

  final double collapseAt;
  final Widget bar;
  final Widget child;

  @override
  State<_CollapsingHeader> createState() => _CollapsingHeaderState();
}

class _CollapsingHeaderState extends State<_CollapsingHeader> {
  final ValueNotifier<bool> _collapsed = ValueNotifier<bool>(false);

  @override
  void dispose() {
    _collapsed.dispose();
    super.dispose();
  }

  bool _onScroll(ScrollNotification n) {
    // Only the page itself, not a sideways row inside it.
    if (n.depth == 0 && n.metrics.axis == Axis.vertical) _collapsed.value = n.metrics.pixels > widget.collapseAt;
    return false;
  }

  @override
  Widget build(BuildContext context) => _HeaderCollapsed(
        notifier: _collapsed,
        child: Stack(
          children: <Widget>[
            NotificationListener<ScrollNotification>(onNotification: _onScroll, child: widget.child),
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: ValueListenableBuilder<bool>(
                valueListenable: _collapsed,
                builder: (BuildContext context, bool collapsed, _) => AnimatedSwitcher(
                  duration: const Duration(milliseconds: 150),
                  child: collapsed ? widget.bar : const SizedBox.shrink(),
                ),
              ),
            ),
          ],
        ),
      );
}

/// Todd's change (1.0.22): the compact bar once the photo has scrolled away: paper, painted behind the status bar,
/// with back, the title, share, favourite and Feedback below it (the [SubTopBar] layout, with the page's actions).
class _CompactBar extends StatelessWidget {
  const _CompactBar({required this.recipe, required this.onBack, required this.onShare, required this.onFavorite});

  static const double height = 56;

  final Recipe recipe;
  final VoidCallback onBack;
  final VoidCallback onShare;
  final VoidCallback onFavorite;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final EdgeInsets insets = MediaQuery.paddingOf(context);
    return Material(
      key: const ValueKey<String>('detail-bar'),
      color: scheme.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 3,
      child: Padding(
        padding: EdgeInsets.only(top: insets.top, left: insets.left, right: insets.right),
        child: SizedBox(
          height: height,
          child: Padding(
            padding: const EdgeInsetsDirectional.only(start: 4, end: 6),
            child: IconTheme.merge(
              data: IconThemeData(color: scheme.onSurface),
              child: Row(
                children: <Widget>[
                  IconButton(
                    key: const ValueKey<String>('detail-bar-back'),
                    onPressed: onBack,
                    icon: const Icon(Icons.arrow_back_rounded, semanticLabel: 'Back'),
                  ),
                  Expanded(
                    child: Text(
                      upper(recipe.title),
                      style: Theme.of(context).textTheme.headlineSmall!.copyWith(color: scheme.onSurface),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    key: const ValueKey<String>('detail-bar-share'),
                    onPressed: onShare,
                    icon: const Icon(Icons.ios_share_rounded, semanticLabel: 'Share recipe'),
                  ),
                  IconButton(
                    key: const ValueKey<String>('detail-bar-favorite'),
                    onPressed: onFavorite,
                    icon: _FavoriteIcon(favorite: recipe.favorite),
                  ),
                  TopBarTrailing.here(context),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PaperButton extends StatelessWidget {
  const _PaperButton({super.key, required this.onPressed, required this.child});

  final VoidCallback onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Spacing.xxs),
      child: IconButton.filled(
        onPressed: onPressed,
        style: IconButton.styleFrom(
          backgroundColor: scheme.surface.withValues(alpha: 0.94),
          foregroundColor: scheme.onSurface,
          shape: const CircleBorder(),
        ),
        icon: child,
      ),
    );
  }
}

class _SourceLine extends StatelessWidget {
  const _SourceLine({required this.recipe, required this.platform});

  final Recipe recipe;
  final PlatformActions platform;

  @override
  Widget build(BuildContext context) {
    // A Recipe Keeper import keeps its id in sourceUrl: "recipekeeper:<id>" is not a link (only the name shows), and a
    // real link drops its "#recipekeeper=<id>" fragment before it is opened.
    final String? link = RecipeKeeperMapper.linkOf(recipe.sourceUrl);
    // Security review (1.0.38): only a web link is tappable; anything else shows as plain text.
    final String? url = link != null && openableLink(link) && !link.toLowerCase().startsWith('tel') &&
            !link.toLowerCase().startsWith('mailto')
        ? link
        : null;
    final String? sourceName = recipe.sourceName;
    String? name = (sourceName != null && sourceName.kotlinIsNotBlank) ? sourceName : null;
    if (name == null && url != null) {
      final String? host = Uri.tryParse(url)?.host;
      name = host == null || host.isEmpty ? null : (host.startsWith('www.') ? host.substring(4) : host);
    }
    if (name == null) return const SizedBox.shrink();
    final ThemeData theme = Theme.of(context);
    final Widget label = Text(
      'From $name',
      style: theme.textTheme.bodyMedium!.copyWith(fontWeight: FontWeight.w600, color: theme.colorScheme.primary),
    );
    if (url == null) return Padding(padding: const EdgeInsets.only(top: Spacing.xxs), child: label);
    return Padding(
      padding: const EdgeInsets.only(top: Spacing.xxs),
      child: Semantics(
        button: true,
        onTapHint: 'Open the source',
        child: InkWell(
          onTap: () => platform.openUrl(url),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
              child: Align(alignment: AlignmentDirectional.centerStart, widthFactor: 1, child: label),
            ),
          ),
        ),
      ),
    );
  }
}

/// Todd's change (1.0.19): the diets this recipe is tagged with. A tap adds or removes the tag in the recipe's own
/// `tags` (no new synced field); the recipe box's Diet filter finds only recipes tagged here, by import or Tidy up.
class _DietRow extends StatelessWidget {
  const _DietRow({required this.recipe, required this.onToggle});

  final Recipe recipe;
  final ValueChanged<String> onToggle;

  static Key chipKey(String diet) => ValueKey<String>('detail-diet-${DietTags.key(diet)}');

  @override
  Widget build(BuildContext context) {
    final Set<String> builtIn = <String>{for (final String d in DietTags.builtIn) DietTags.key(d)};
    final Set<String> seen = <String>{};
    final List<String> own = <String>[
      for (final String t in recipe.tags)
        if (DietTags.isDiet(t) && !builtIn.contains(DietTags.key(t)) && seen.add(DietTags.key(t))) t.trim(),
    ];
    final ThemeData theme = Theme.of(context);
    return Column(
      key: const ValueKey<String>('detail-diet'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const SectionHeader('Lifestyle'), // Todd's change (1.0.22): "lifestyle" (the stored tags are unchanged)
        Padding(
          padding: const EdgeInsets.only(top: Spacing.xxs),
          child: Text(
            'Tag it so the Diet filter finds it',
            style: theme.textTheme.bodySmall!.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
        Wrap(
          spacing: 6,
          children: <Widget>[
            for (final String d in <String>[...DietTags.builtIn, ...own])
              TagChip(
                key: chipKey(d),
                text: d,
                selected: DietTags.has(recipe.tags, d),
                onPressed: () => onToggle(d),
              ),
          ],
        ),
      ],
    );
  }
}

class _StatRow extends StatelessWidget {
  const _StatRow({required this.recipe});

  final Recipe recipe;

  @override
  Widget build(BuildContext context) {
    final List<(String, int)> stats = <(String, int)>[
      if (recipe.prepMinutes != null) ('Prep', recipe.prepMinutes!),
      if (recipe.cookMinutes != null) ('Cook', recipe.cookMinutes!),
      if (recipe.effectiveTotalMinutes != null) ('Total', recipe.effectiveTotalMinutes!),
    ];
    if (stats.isEmpty) return const SizedBox.shrink();
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: Spacing.md),
      child: IntrinsicHeight(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            for (int i = 0; i < stats.length; i++) ...<Widget>[
              if (i > 0)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Spacing.md),
                  child: VerticalDivider(width: 1, thickness: 1, color: scheme.outlineVariant),
                ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(stats[i].$1, style: theme.textTheme.labelSmall!.copyWith(color: scheme.onSurfaceVariant)),
                  Text(
                    formatMinutes(stats[i].$2, minuteUnit: true),
                    style: theme.textTheme.labelLarge!.copyWith(color: scheme.onSurface),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ServingsStepper extends StatelessWidget {
  const _ServingsStepper({required this.count, required this.usesYield, required this.onChange});

  final int count;
  final bool usesYield;
  final ValueChanged<int> onChange;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    // Compose's OutlinedIconButton (BOM 2026.09) draws its 1dp ring in onSurface (sampled from 04-detail-light).
    final ButtonStyle style = IconButton.styleFrom(
      foregroundColor: scheme.onSurface,
      shape: const CircleBorder(),
    ).copyWith(
      side: WidgetStateProperty.resolveWith(
        (Set<WidgetState> st) => BorderSide(
          color: st.contains(WidgetState.disabled) ? scheme.onSurface.withValues(alpha: 0.12) : scheme.onSurface,
        ),
      ),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        IconButton.outlined(
          style: style,
          onPressed: count > 1 ? () => onChange(count - 1) : null,
          icon: Icon(Icons.remove_rounded, semanticLabel: usesYield ? 'Make fewer' : 'Fewer servings'),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Spacing.xs),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 64),
            child: Text(
              usesYield ? 'Makes $count' : 'Serves $count',
              textAlign: TextAlign.center,
              style: theme.textTheme.labelLarge!.copyWith(color: scheme.onSurface),
            ),
          ),
        ),
        IconButton.outlined(
          style: style,
          onPressed: count < 99 ? () => onChange(count + 1) : null,
          icon: Icon(Icons.add_rounded, semanticLabel: usesYield ? 'Make more' : 'More servings'),
        ),
      ],
    );
  }
}

class _IngredientLine extends StatelessWidget {
  const _IngredientLine({required this.row, required this.checked, required this.onToggle, required this.onAddToList});

  final IngredientRow row;
  final bool checked;
  final VoidCallback onToggle;

  /// Todd's change (1.0.2): a long press puts this one ingredient on the grocery list (a tap still ticks it off).
  final VoidCallback onAddToList;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final Color muted = scheme.onSurfaceVariant;
    final DisplayIngredient d = row.display;
    return ReadingText(
        child: Semantics(
      checked: checked,
      onLongPressHint: 'Add to your shopping list',
      child: InkWell(
        onTap: onToggle,
        onLongPress: onAddToList,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: <Widget>[
              // Compose Checkbox with onCheckedChange = null: no touch target of its own (the whole row toggles).
              CoquinaCheckbox(checked: checked),
              const SizedBox(width: Spacing.md),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
                  child: Text.rich(
                    TextSpan(
                      children: <InlineSpan>[
                        if (d.amountText.kotlinIsNotBlank) ...<InlineSpan>[
                          TextSpan(text: d.amountText, style: const TextStyle(fontWeight: FontWeight.w700)),
                          if (d.rest.kotlinIsNotBlank) const TextSpan(text: ' '),
                        ],
                        TextSpan(text: d.rest),
                      ],
                    ),
                    style: theme.textTheme.bodyMedium!.copyWith(
                      color: checked ? muted : scheme.onSurface,
                      decoration: checked ? TextDecoration.lineThrough : TextDecoration.none,
                      decorationColor: checked ? muted : null,
                    ),
                  ),
                ),
              ),
              _PantryMarker(mark: row.mark),
            ],
          ),
        ),
      ),
    ));
  }
}

/// Todd's change (1.0.28): the recipe's notes, closed until tapped.
class _CollapsedNotes extends StatefulWidget {
  const _CollapsedNotes({required this.text});

  final String text;

  @override
  State<_CollapsedNotes> createState() => _CollapsedNotesState();
}

class _CollapsedNotesState extends State<_CollapsedNotes> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Semantics(
          button: true,
          expanded: _open,
          child: InkWell(
            key: const ValueKey<String>('detail-notes-toggle'),
            onTap: () => setState(() => _open = !_open),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                children: <Widget>[
                  const Expanded(child: SectionHeader('Notes')),
                  Icon(_open ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: scheme.onSurfaceVariant),
                ],
              ),
            ),
          ),
        ),
        if (_open)
          Padding(
            padding: const EdgeInsets.only(top: Spacing.xs),
            child: Text(widget.text, style: theme.textTheme.bodyMedium!.copyWith(color: scheme.onSurface)),
          ),
      ],
    );
  }
}

class _PantryMarker extends StatelessWidget {
  const _PantryMarker({required this.mark});

  final PantryMark mark;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final CoquinaColors extra = CoquinaColors.of(context);
    final (IconData?, String, Color)? look = switch (mark) {
      PantryMark.haveIt => (Icons.home_rounded, 'Have it', scheme.primary),
      PantryMark.low => (null, 'Low', extra.amber),
      // Todd's change (1.0.28): "Drop need from recipe": a missing ingredient shows nothing (Have it / Low stay).
      PantryMark.need => null,
      PantryMark.unknown => null,
    };
    if (look == null) return const SizedBox.shrink();
    final (IconData? icon, String label, Color color) = look;
    return Padding(
      padding: const EdgeInsets.only(left: Spacing.sm),
      child: Semantics(
        label: 'Pantry: $label',
        excludeSemantics: true,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (icon != null) ...<Widget>[Icon(icon, color: color, size: 14), const SizedBox(width: Spacing.xxs)],
            Text(label, style: Theme.of(context).textTheme.labelSmall!.copyWith(color: color)),
          ],
        ),
      ),
    );
  }
}

class _SimplifyCard extends ConsumerWidget {
  const _SimplifyCard({required this.on, required this.busy, required this.onToggle});

  final bool on;
  final bool busy;
  final ValueChanged<bool> onToggle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final Color fg = scheme.onPrimaryContainer;
    // Todd's change (1.0.15): with Advanced features off only the kitchen rules on this phone answer.
    final bool advanced = advancedFeaturesOn(ref);
    return Semantics(
      toggled: on,
      enabled: !busy,
      child: Material(
        color: scheme.primaryContainer,
        borderRadius: Radii.card,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: busy ? null : () => onToggle(!on),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm),
            child: Row(
              children: <Widget>[
                Icon(Icons.compress_rounded, color: fg),
                const SizedBox(width: Spacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text('Simplify and standardize', style: theme.textTheme.labelLarge!.copyWith(color: fg)),
                      // While AI help works (up to a minute) say so; on a timeout the offline rules answer instead,
                      // so the card always settles.
                      Text(
                        busy ? (advanced ? simplifyWorking : 'Simplifying…') : 'Fewest steps, same result',
                        style: theme.textTheme.bodySmall!.copyWith(color: fg),
                      ),
                    ],
                  ),
                ),
                if (busy) ...<Widget>[
                  Semantics(
                    container: true,
                    label: 'Simplifying',
                    child: const ExcludeSemantics(
                      child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                    ),
                  ),
                  const SizedBox(width: Spacing.sm),
                ],
                ExcludeSemantics(child: Switch(value: on, onChanged: busy ? null : onToggle)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({required this.number, required this.step, required this.last});

  final int number;
  final Step step;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final TextStyle highlight = TextStyle(
      backgroundColor: scheme.primaryContainer,
      color: scheme.onPrimaryContainer,
      fontWeight: FontWeight.w600,
    );
    final String? section = step.section;
    final String? detail = step.detail;
    return ReadingText(
        child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (section != null && section.kotlinIsNotBlank) CategoryHeading(section),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 22),
                child: Text('$number', style: theme.textTheme.titleSmall!.copyWith(color: scheme.primary)),
              ),
              const SizedBox(width: Spacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text.rich(
                      TextSpan(children: <InlineSpan>[
                        for (final StepRun r in stepRuns(step))
                          TextSpan(text: r.text, style: r.highlight ? highlight : null),
                      ]),
                      style: theme.textTheme.bodyMedium!.copyWith(color: scheme.onSurface),
                    ),
                    if (detail != null && detail.kotlinIsNotBlank)
                      Padding(
                        padding: const EdgeInsets.only(top: Spacing.xxs),
                        child: Text(detail, style: theme.textTheme.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (!last) Divider(height: 1, thickness: 1, color: scheme.outlineVariant),
      ],
    ));
  }
}

/// Todd's change (1.0.24): the recipe page's delete confirmation, shared with the box's long-press "Delete recipe" so
/// both ask in the same words. True when Delete was tapped.
Future<bool> confirmDeleteRecipe(BuildContext context, String title) async {
  final TextTheme t = Theme.of(context).textTheme;
  final bool? yes = await showDialog<bool>(
    context: context,
    builder: (BuildContext ctx) => AlertDialog(
      title: Text('Delete this recipe?', style: t.headlineSmall),
      content: Text('"$title" will be removed from your box.', style: t.bodyMedium),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Delete')),
      ],
    ),
  );
  return yes ?? false;
}

void _shareRecipe(PlatformActions platform, Recipe recipe) {
  final String? url = RecipeKeeperMapper.linkOf(recipe.sourceUrl);
  final String text = url != null ? '${recipe.title}\n$url' : shareTextOf(recipe);
  platform.shareText(subject: recipe.title, text: text);
}
