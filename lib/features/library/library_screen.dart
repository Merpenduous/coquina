// Port of ui/library/LibraryScreen.kt.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/colors.dart';
import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../design/sync_badge.dart';
import '../../design/type.dart';
import '../../domain/cloud_contracts.dart';
import '../../domain/groups/groups.dart';
import '../../domain/model/models.dart';
import '../../domain/search/library_sort.dart';
import '../../domain/search/recipe_search.dart';
import '../../services/cloud_services.dart';
import '../../domain/advanced_feature.dart';
import '../common/advanced_features.dart';
import '../common/feature_flags.dart';
import '../common/messages.dart';
import '../common/state_flow_builder.dart';
import '../groups/group_vote_row.dart';
import '../search/recipe_search_panel.dart';
import '../shell/providers.dart';
import '../suggest/suggestions_row.dart';
import 'library_controller.dart';
import 'quick_actions.dart';

/// Test keys (Kotlin testTags).
abstract final class LibraryKeys {
  static const Key grid = ValueKey<String>('library-grid');
}

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({
    super.key,
    required this.onOpenRecipe,
    required this.onImportLink,
    required this.onWriteOwn,
    this.onOpenAccount,
    this.onOpenGroupRecipe,
    this.onImportFile,
    this.onOpenTidyUp,
    this.work,
    this.onSnap,
  });

  final ValueChanged<String> onOpenRecipe;
  final VoidCallback onImportLink;
  final VoidCallback onWriteOwn;
  final VoidCallback? onOpenAccount;

  /// M2-groups: a recipe in a group box (groupId, recipeId).
  final void Function(String groupId, String recipeId)? onOpenGroupRecipe;


  /// The + sheet's "Import from another app".
  final VoidCallback? onImportFile;
  final VoidCallback? onOpenTidyUp;

  /// Todd's change (1.0.10): Snap a recipe, 'cookbook' or 'handwritten'.
  final ValueChanged<String>? onSnap;

  /// Kotlin LibraryViewModel's `work` dispatcher (tests only).
  final LibraryWork? work;

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  late final CloudServices _cloud = ref.read(cloudServicesProvider);
  late final LibraryController _vm = LibraryController(_cloud, ref.read(recipeSearchIndexProvider), work: widget.work);

  /// The field's own text: what is typed shows at once and is never replaced by an older answer from the list.
  final TextEditingController _search = TextEditingController();

  @override
  void dispose() {
    _vm.dispose();
    _search.dispose();
    super.dispose();
  }

  /// Todd's change (1.0.3): a vote that could not be taken back says why (root overlay line, as the tab has no
  /// Scaffold of its own for a snackbar).
  Future<void> _clearVote(String groupId, String recipeId) async {
    final GroupResult r = await _vm.clearVote(groupId, recipeId);
    if (!mounted) return;
    final String? problem = switch (r) {
      GroupResultOk() => null,
      GroupResultFailed(:final String message) => message,
      GroupResultNeedsSignIn() => GroupResult.signInMessage,
    };
    if (problem != null) showToast(context, problem);
  }

  Future<void> _openAddSheet() async {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final VoidCallback? action = await showModalBottomSheet<VoidCallback>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useRootNavigator: true,
      backgroundColor: scheme.surfaceContainerLow,
      // Compose BottomSheetDefaults.ScrimColor: scrim at 32% (Flutter's default is darker).
      barrierColor: scheme.scrim.withValues(alpha: 0.32),
      shape: const RoundedRectangleBorder(borderRadius: Radii.sheet),
      builder: (BuildContext ctx) => _AddRecipeSheet(
        onImportLink: widget.onImportLink,
        onWriteOwn: widget.onWriteOwn,
        onImportFile: widget.onImportFile ?? () {},
        onSnap: widget.onSnap,
      ),
    );
    action?.call();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    // Todd's change (1.0.6): a Scaffold (no resize, same colour) so the long-press menu's Undo snackbar has a home.
    return ScaffoldMessenger(
      child: Scaffold(
      backgroundColor: scheme.surface,
      resizeToAvoidBottomInset: false,
      body: Stack(
        children: <Widget>[
          Column(
            children: <Widget>[
              BrandTopBar(
                'Recipes',
                actions: <Widget>[
                  // Settings (= the Account screen): where "Delete account" lives, as the privacy policy says.
                  IconButton(
                    onPressed: widget.onOpenAccount ?? () {},
                    icon: const Icon(Icons.settings_outlined, semanticLabel: 'Settings'),
                  ),
                  StateFlowBuilder<AuthUser?>(
                    flow: _cloud.auth.signedInUser,
                    builder: (BuildContext context, AuthUser? user) =>
                        _Avatar(name: user?.displayName ?? user?.email, onPressed: widget.onOpenAccount ?? () {}),
                  ),
                ],
              ),
              Expanded(
                child: StateFlowBuilder<SyncStatus>(
                  flow: _cloud.sync.status,
                  builder: (BuildContext context, SyncStatus sync) => ValueListenableBuilder<LibraryUiState>(
                    valueListenable: _vm.state,
                    builder: (BuildContext context, LibraryUiState state, Widget? _) => LibraryContent(
                      state: state,
                      search: _search,
                      onSelectBox: _vm.selectBox,
                      // Todd's change (1.0.6): long-press a recipe for the shopping list or a day.
                      onHoldRecipe: (Recipe r) => unawaited(showRecipeQuickActions(context, _cloud, r)),
                      // Todd's change (1.0.16): the row is parked behind kYouMightAlsoLikeEnabled (off).
                      footer: kYouMightAlsoLikeEnabled
                          ? SuggestionsRow(
                              onOpenRecipe: widget.onOpenRecipe,
                              onOpenGroupRecipe: widget.onOpenGroupRecipe ?? (String g, String r) {},
                            )
                          : null,
                      onQuery: _vm.setQuery,
                      onToggle: _vm.toggle,
                      onToggleField: _vm.toggleField,
                      onClearFilters: _vm.clearFilters,
                      onClearSearch: () {
                        _search.clear();
                        _vm.clearSearch();
                      },
                      onOpenRecipe: widget.onOpenRecipe,
                      onImportLink: widget.onImportLink,
                      onWriteOwn: widget.onWriteOwn,
                      syncStatus: sync,
                      onOpenGroupRecipe: widget.onOpenGroupRecipe ?? (String g, String r) {},
                      onVote: _vm.vote,
                      onClearVote: _clearVote,
                      onOpenTidyUp: widget.onOpenTidyUp ?? () {},
                      onSort: _vm.setSort,
                    ),
                  ),
                ),
              ),
            ],
          ),
          PositionedDirectional(
            end: Spacing.lg,
            bottom: Spacing.lg,
            child: SizedBox(
              width: 56,
              height: 56,
              child: FloatingActionButton(
                heroTag: null,
                onPressed: _openAddSheet,
                shape: const RoundedRectangleBorder(borderRadius: Radii.fab),
                backgroundColor: scheme.primary,
                foregroundColor: scheme.onPrimary,
                child: const Icon(Icons.add_rounded, semanticLabel: 'Add a recipe'),
              ),
            ),
          ),
        ],
      ),
    ),
    );
  }
}

/// The account circle: a 48dp IconButton (a button) around a 30dp circle.
class _Avatar extends StatelessWidget {
  const _Avatar({required this.name, required this.onPressed});

  final String? name;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final CoquinaColors colors = CoquinaColors.of(context);
    final String? trimmed = name?.trim();
    final String? initial = (trimmed == null || trimmed.isEmpty) ? null : trimmed.substring(0, 1).toUpperCase();
    return Semantics(
      label: name != null ? 'Signed in as $name' : 'Not signed in',
      button: true,
      excludeSemantics: true,
      onTap: onPressed,
      child: IconButton(
        onPressed: onPressed,
        icon: Container(
          width: 30,
          height: 30,
          alignment: Alignment.center,
          // Fable-pass fix: Kotlin's white-22% circle left the white initial at 2.8:1 on tomato. Black at 20% over the
          // brand red gives the white initial / icon 5.4:1 (WCAG AA for text).
          decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.black.withValues(alpha: 0.20)),
          child: initial != null
              ? Text(initial, style: Theme.of(context).textTheme.labelMedium!.copyWith(color: colors.onBrand))
              : Icon(Icons.person_rounded, color: colors.onBrand, size: 18),
        ),
      ),
    );
  }
}

/// The search panel and the grid under the top bar.
class LibraryContent extends StatefulWidget {
  const LibraryContent({
    super.key,
    required this.state,
    required this.search,
    required this.onSelectBox,
    required this.onQuery,
    required this.onToggle,
    required this.onToggleField,
    required this.onClearSearch,
    required this.onOpenRecipe,
    required this.onImportLink,
    required this.onWriteOwn,
    this.syncStatus = const SyncStatusSignedOut(),
    required this.onOpenGroupRecipe,
    required this.onVote,
    required this.onOpenTidyUp,
    this.onSort,
    this.onClearVote,
    this.onHoldRecipe,
    this.footer,
    this.onClearFilters,
  });

  final LibraryUiState state;
  final TextEditingController search;
  final ValueChanged<int> onSelectBox;

  /// A long press on one of your recipes (not on a group box's copies).
  final ValueChanged<Recipe>? onHoldRecipe;

  /// Todd's change (1.0.7): under the cards of your own box ("You might also like").
  final Widget? footer;
  final ValueChanged<String> onQuery;
  final ValueChanged<RecipeFilter> onToggle;
  final ValueChanged<SearchField> onToggleField;
  final VoidCallback onClearSearch;

  /// Todd's change (1.0.19): the Filters panel's "Clear all".
  final VoidCallback? onClearFilters;
  final ValueChanged<String> onOpenRecipe;
  final VoidCallback onImportLink;
  final VoidCallback onWriteOwn;
  final SyncStatus syncStatus;
  final void Function(String groupId, String recipeId) onOpenGroupRecipe;
  final void Function(String groupId, String recipeId, int stars) onVote;
  final VoidCallback onOpenTidyUp;

  /// Todd's change (1.0.2): the sort menu; null hides it.
  final ValueChanged<LibrarySort>? onSort;

  /// Todd's change (1.0.3): tapping your own star again on a group card.
  final void Function(String groupId, String recipeId)? onClearVote;

  @override
  State<LibraryContent> createState() => _LibraryContentState();
}

class _LibraryContentState extends State<LibraryContent> {
  final ScrollController _grid = ScrollController();
  final ScrollToTopOnChange _scrollToTop = ScrollToTopOnChange();

  /// Not drawn until the box has been read once: an empty grid would forget where it was.
  bool _everRead = false;

  @override
  void dispose() {
    _grid.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final LibraryUiState state = widget.state;
    _scrollToTop.check(state.listKey, ready: state.boxRecipes != null, scrollToTop: () {
      if (_grid.hasClients) _grid.jumpTo(0);
    });
    if (state.boxRecipes != null) _everRead = true;
    final List<Widget> items = <Widget>[_header(context), ..._body(context)];
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) => Column(
        children: <Widget>[
          RecipeSearchPanel(
            result: state.search,
            controller: widget.search,
            onSearchText: widget.onQuery,
            onToggle: widget.onToggle,
            onToggleField: widget.onToggleField,
            onClearFilters: widget.onClearFilters,
            maxHeight: c.maxHeight * searchPanelShare,
            padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
            // Todd's change (1.0.28): "Move sort and tidy up to filter line".
            rowTrailing: <Widget>[
              if (widget.onSort != null) _SortMenu(sort: state.sort, onSort: widget.onSort!),
              if (state.currentBox?.isGroup != true) _tidyButton(context),
            ],
          ),
          if (_everRead)
            Expanded(
              child: CustomScrollView(
                key: LibraryKeys.grid,
                controller: _grid,
                slivers: <Widget>[
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.sm, Spacing.lg, Spacing.fabClearance),
                    sliver: SliverList.separated(
                      itemCount: items.length,
                      itemBuilder: (BuildContext context, int i) => items[i],
                      separatorBuilder: (BuildContext context, int i) => const SizedBox(height: Spacing.lg),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _header(BuildContext context) {
    final LibraryUiState state = widget.state;
    return Column(
      key: const ValueKey<String>('boxes'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (state.boxes.length > 1) ...<Widget>[
          Segmented(
            options: <String>[for (final Box b in state.boxes) b.name],
            selected: state.selectedBox,
            onSelect: widget.onSelectBox,
          ),
          const SizedBox(height: Spacing.xs),
        ],
        Row(
          children: <Widget>[
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                // M2-sync: quiet indicator.
                child: widget.syncStatus is SyncStatusSignedOut ? null : SyncBadge(widget.syncStatus),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _tidyButton(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return TextButton(
      onPressed: widget.onOpenTidyUp,
      style: TextButton.styleFrom(
        foregroundColor: scheme.primary,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        minimumSize: const Size(58, 40),
        textStyle: Theme.of(context).textTheme.labelLarge,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const Icon(Icons.auto_fix_high_rounded, size: 18),
          const SizedBox(width: 6),
          Text('Tidy up', style: Theme.of(context).textTheme.labelLarge!.copyWith(color: scheme.primary)),
        ],
      ),
    );
  }

  List<Widget> _body(BuildContext context) {
    final LibraryUiState state = widget.state;
    switch (state.empty) {
      case LibraryEmpty.none:
        final List<Widget> cards = <Widget>[for (final Recipe r in state.visible) _card(r)];
        final Widget? footer = widget.footer;
        return <Widget>[
          for (int i = 0; i < cards.length; i += 2)
            Row(
              key: ValueKey<String>('row-${state.visible[i].id}'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(child: cards[i]),
                const SizedBox(width: Spacing.md),
                Expanded(child: i + 1 < cards.length ? cards[i + 1] : const SizedBox.shrink()),
              ],
            ),
          if (footer != null && state.currentBox?.isGroup != true && widget.search.text.trim().isEmpty) footer,
        ];
      case LibraryEmpty.emptyBox:
        return <Widget>[
          _EmptyState(
            key: const ValueKey<String>('empty'),
            title: 'Your box is empty',
            text: 'Paste a recipe link to get started.',
            buttons: <Widget>[
              PrimaryPillButton('Import from link', onPressed: widget.onImportLink, icon: Icons.link_rounded),
              OutlinePillButton('Write my own', onPressed: widget.onWriteOwn, icon: Icons.edit_note_rounded),
            ],
          ),
        ];
      case LibraryEmpty.groupBox:
        final String name = state.currentBox?.name ?? 'your group';
        return <Widget>[
          _EmptyState(
            key: const ValueKey<String>('group'),
            title: 'Nothing shared yet',
            text: 'Recipes shared with $name show up here. Open one of yours and tap Share with a group.',
          ),
        ];
      case LibraryEmpty.noMatches:
        final String q = state.query.trim();
        return <Widget>[
          _EmptyState(
            key: const ValueKey<String>('nomatch'),
            title: 'Nothing found',
            text: q.isNotEmpty ? 'No recipes match “$q”.' : 'No recipes match these filters.',
            buttons: <Widget>[
              OutlinePillButton(q.isNotEmpty ? 'Clear search' : 'Clear filters', onPressed: widget.onClearSearch),
            ],
          ),
        ];
    }
  }

  Widget _card(Recipe recipe) {
    final LibraryUiState state = widget.state;
    final Box? box = state.currentBox;
    final GroupRecipe? shared = state.groupRecipes[recipe.id];
    if (box != null && box.isGroup && shared != null) {
      // M2-groups: group box card = your vote as stars (tap one to vote) + the group average on its own line
      // (Phase 5d Fable-pass fix, see GroupVoteRow).
      return Column(
        key: ValueKey<String>(recipe.id),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _RecipeCard(recipe: recipe, onPressed: () => widget.onOpenGroupRecipe(box.id, recipe.id)),
          GroupVoteRow(
            recipe: shared,
            myUid: state.myUid,
            onVote: (int stars) => widget.onVote(box.id, recipe.id, stars),
            onClear: widget.onClearVote == null ? null : () => widget.onClearVote!(box.id, recipe.id),
          ),
        ],
      );
    }
    final ValueChanged<Recipe>? hold = widget.onHoldRecipe;
    return _RecipeCard(
      key: ValueKey<String>(recipe.id),
      recipe: recipe,
      onPressed: () => widget.onOpenRecipe(recipe.id),
      onLongPress: hold == null ? null : () => hold(recipe),
    );
  }
}

/// Todd's change (1.0.2): "Give ability to sort by stars or cook time or alphabetical". A small "Sort" button beside
/// Tidy up; its menu ticks the current choice.
class _SortMenu extends StatelessWidget {
  const _SortMenu({required this.sort, required this.onSort});

  final LibrarySort sort;
  final ValueChanged<LibrarySort> onSort;

  static String _short(LibrarySort s) => switch (s) {
        LibrarySort.recent => 'Sort',
        LibrarySort.alphabetical => 'A–Z',
        LibrarySort.stars => 'Stars',
        LibrarySort.cookTime => 'Time',
      };

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextStyle label = Theme.of(context).textTheme.labelLarge!.copyWith(color: scheme.primary);
    return MenuAnchor(
      menuChildren: <Widget>[
        for (final LibrarySort s in LibrarySort.values)
          MenuItemButton(
            key: ValueKey<String>('sort-${s.wire}'),
            onPressed: () => onSort(s),
            leadingIcon: Icon(s == sort ? Icons.check_rounded : null, size: 18),
            child: Text(s.label, style: Theme.of(context).textTheme.bodyMedium),
          ),
      ],
      builder: (BuildContext context, MenuController menu, Widget? child) => Semantics(
        label: 'Sort recipes: ${sort.label}',
        button: true,
        excludeSemantics: true,
        onTap: () => menu.isOpen ? menu.close() : menu.open(),
        child: TextButton(
          key: const ValueKey<String>('library-sort'),
          onPressed: () => menu.isOpen ? menu.close() : menu.open(),
          style: TextButton.styleFrom(
            foregroundColor: scheme.primary,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            minimumSize: const Size(58, 40),
            textStyle: Theme.of(context).textTheme.labelLarge,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Icon(Icons.sort_rounded, size: 18),
              const SizedBox(width: 6),
              Text(_short(sort), style: label),
            ],
          ),
        ),
      ),
    );
  }
}

class _RecipeCard extends StatelessWidget {
  const _RecipeCard({super.key, required this.recipe, required this.onPressed, this.onLongPress});

  final Recipe recipe;
  final VoidCallback onPressed;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final String meta = metaLine(recipe);
    final int? rating = recipe.rating;
    return Semantics(
      button: true,
      onTapHint: 'Open recipe',
      onLongPressHint: onLongPress == null ? null : 'Add to the list or a day',
      child: Material(
        type: MaterialType.transparency,
        borderRadius: Radii.card,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          onLongPress: onLongPress,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Stack(
                children: <Widget>[
                  AspectRatio(
                    aspectRatio: 1,
                    child: RecipeImage(photo: recipe.photo, photoRef: recipe.photoRef, title: recipe.title),
                  ),
                  if (rating != null)
                    PositionedDirectional(
                      start: 0,
                      bottom: 0,
                      child: Padding(padding: const EdgeInsets.all(Spacing.sm), child: _RatingBadge(rating)),
                    ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(top: Spacing.sm),
                child: Text(
                  recipe.title,
                  style: cardTitle.copyWith(color: scheme.onSurface),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (meta.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: Spacing.xxs),
                  // Todd's change (1.0.39): a clock before the minutes.
                  child: Row(
                    children: <Widget>[
                      if ((recipe.effectiveTotalMinutes ?? 0) > 0) ...<Widget>[
                        Icon(Icons.schedule_rounded, size: 13, color: scheme.onSurfaceVariant),
                        const SizedBox(width: 3),
                      ],
                      Flexible(
                        child: Text(
                          meta,
                          style: Theme.of(context).textTheme.labelSmall!.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ),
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

class _RatingBadge extends StatelessWidget {
  const _RatingBadge(this.rating);

  final int rating;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: 'Rated $rating out of 5',
      excludeSemantics: true,
      child: Container(
        height: 22,
        padding: const EdgeInsets.symmetric(horizontal: 7),
        decoration: BoxDecoration(
          color: scheme.surface.withValues(alpha: 0.92),
          borderRadius: const BorderRadius.all(Radius.circular(11)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          // Todd's change (1.0.39): how much you liked it, as stars.
          children: <Widget>[
            for (int i = 0; i < rating.clamp(1, 5); i++) Icon(Icons.star_rounded, color: scheme.primary, size: 13),
          ],
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({super.key, required this.title, required this.text, this.buttons = const <Widget>[]});

  final String title;
  final String text;
  final List<Widget> buttons;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.xxl),
      child: Column(
        children: <Widget>[
          Semantics(
            header: true,
            child: Text(title, style: t.titleLarge!.copyWith(color: scheme.onSurface), textAlign: TextAlign.center),
          ),
          const SizedBox(height: Spacing.md),
          Text(text, style: t.bodyMedium!.copyWith(color: scheme.onSurfaceVariant), textAlign: TextAlign.center),
          const SizedBox(height: Spacing.md),
          Column(
            children: <Widget>[
              for (int i = 0; i < buttons.length; i++) ...<Widget>[
                if (i > 0) const SizedBox(height: Spacing.sm),
                buttons[i],
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _AddOption {
  const _AddOption(this.icon, this.label, this.subtitle, this.onPressed);

  final IconData icon;
  final String label;
  final String subtitle;

  /// Null = coming soon (shown dimmed with a "Soon" tag).
  final VoidCallback? onPressed;
}

/// The + sheet. Picking an option closes the sheet first, then runs the option (the sheet pops with it).
class _AddRecipeSheet extends ConsumerWidget {
  const _AddRecipeSheet({
    this.onSnap,
    required this.onImportLink,
    required this.onWriteOwn,
    required this.onImportFile,
  });

  final ValueChanged<String>? onSnap;
  final VoidCallback onImportLink;
  final VoidCallback onWriteOwn;
  final VoidCallback onImportFile;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final List<_AddOption> options = <_AddOption>[
      _AddOption(Icons.link_rounded, 'Import from a recipe site', 'Paste a link, or tap Share in Chrome', onImportLink),
      // Todd's change (1.0.10): both now open Snap a recipe.
      _AddOption(Icons.photo_camera_rounded, 'Snap a cookbook page', 'Read on your phone; keeps the photo',
          onSnap == null ? null : () => onSnap!('cookbook')),
      // Todd's change (1.0.15): a handwritten card needs Advanced features, so it goes while they are off.
      if (featureOn(ref, AdvancedFeature.snap))
        _AddOption(Icons.draw_rounded, 'Scan a handwritten card', 'Advanced features read it; keeps the original',
            onSnap == null ? null : () => onSnap!('handwritten')),
      _AddOption(Icons.edit_note_rounded, 'Write my own', 'Type it in, or paste the whole recipe', onWriteOwn),
      // Todd's change (1.0.5): "Drop the recipe keeper import and just do the general one that figures it out." A
      // Recipe Keeper zip (photos too) comes in through this one.
      _AddOption(Icons.move_to_inbox_rounded, 'Import from another app',
          'Recipe Keeper, Paprika, Mealie and more: Coquina works out which', onImportFile),
    ];
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: Spacing.xl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(Spacing.xl, Spacing.xs, Spacing.xl, Spacing.sm),
              child: Semantics(
                header: true,
                child: Text(
                  'Add a recipe',
                  style: Theme.of(context).textTheme.titleLarge!.copyWith(color: scheme.onSurface),
                ),
              ),
            ),
            for (final _AddOption o in options)
              _AddOptionRow(
                option: o,
                onPressed: o.onPressed == null ? null : () => Navigator.of(context).pop(o.onPressed),
              ),
          ],
        ),
      ),
    );
  }
}

class _AddOptionRow extends StatelessWidget {
  const _AddOptionRow({required this.option, required this.onPressed});

  final _AddOption option;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme t = Theme.of(context).textTheme;
    final bool enabled = onPressed != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: enabled ? null : '${option.label}, coming soon. ${option.subtitle}',
      excludeSemantics: !enabled,
      child: InkWell(
        onTap: onPressed,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Spacing.xl, vertical: 9),
            child: Opacity(
              opacity: enabled ? 1 : 0.6,
              child: Row(
                children: <Widget>[
                  Container(
                    width: 40,
                    height: 40,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: scheme.primaryContainer),
                    child: Icon(option.icon, color: scheme.onPrimaryContainer, size: 24),
                  ),
                  const SizedBox(width: Spacing.lg),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Flexible(
                              child: Text(
                                option.label,
                                style: t.bodyLarge!.copyWith(fontWeight: FontWeight.w700, color: scheme.onSurface),
                              ),
                            ),
                            if (!enabled) ...<Widget>[const SizedBox(width: 6), const _SoonTag()],
                          ],
                        ),
                        Text(option.subtitle, style: t.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SoonTag extends StatelessWidget {
  const _SoonTag();

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: scheme.primaryContainer,
        borderRadius: const BorderRadius.all(Radius.circular(5)),
      ),
      child: Text(
        'Soon',
        style: Theme.of(context).textTheme.labelSmall!.copyWith(fontWeight: FontWeight.w700, color: scheme.primary),
      ),
    );
  }
}
