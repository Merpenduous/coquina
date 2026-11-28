// Todd's change (1.0.19): "Slide out for filters rather than a ton of buttons. Make high level course, diet,
// ingredient". One Filters button on the search panel opens this sheet from the right: Show only (Favorites, Under 30),
// Course, Diet, Ingredient and the box's other tags. Picks apply at once; the list behind it follows.
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../design/type.dart';
import '../../domain/search/diet_tags.dart';
import '../../domain/search/recipe_search.dart';

/// Test keys for the panel.
abstract final class FiltersPanelKeys {
  static const Key panel = ValueKey<String>('filters-panel');
  static const Key clearAll = ValueKey<String>('filters-clear-all');
  static const Key close = ValueKey<String>('filters-close');
  static const Key show = ValueKey<String>('filters-show');
  static const Key ingredientSearch = ValueKey<String>('filters-ingredient-search');
  static Key diet(String name) => ValueKey<String>('filter-diet-${DietTags.key(name)}');
  static Key ingredient(String key) => ValueKey<String>('filter-ingredient-$key');
  static Key tag(String name) => ValueKey<String>('filter-tag-$name');
}

/// The words for a filter on its own (the chips under the search field).
String filterLabel(RecipeFilter f) => switch (f) {
      RecipeFilterFavorites() => 'Favorites',
      RecipeFilterUnder30() => 'Under 30',
      RecipeFilterTag(:final String name) => name,
      RecipeFilterByCourse(:final course) => course.label,
      RecipeFilterDiet(:final String name) => name,
      RecipeFilterIngredient(:final String key) => IngredientKeys.label(key),
      RecipeFilterEase(:final EaseLevel level) => level.label,
      RecipeFilterTime(:final TimeBucket bucket) => bucket.label,
      RecipeFilterProtein(:final String name) => name,
    };

/// Ingredients shown before anything is typed in the panel's ingredient box.
const int _ingredientsShown = 24;

/// Opens the panel over whatever is showing (the recipe box, or the add-meal sheet). [result] is followed while open.
/// [courseKey] gives each course chip its key (the search panel's own keys, so tests find them the same way).
Future<void> showFiltersPanel(
  BuildContext context, {
  required ValueListenable<RecipeSearchResult> result,
  required ValueChanged<RecipeFilter> onToggle,
  required VoidCallback onClearAll,
  required Key Function(String courseLabel) courseKey,
  Widget? searchIn,
}) {
  final ColorScheme scheme = Theme.of(context).colorScheme;
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close filters',
    barrierColor: scheme.scrim.withValues(alpha: 0.32),
    transitionDuration: const Duration(milliseconds: 220),
    pageBuilder: (BuildContext ctx, Animation<double> a, Animation<double> b) => Align(
      alignment: AlignmentDirectional.centerEnd,
      child: _FiltersSheet(
        result: result,
        onToggle: onToggle,
        onClearAll: onClearAll,
        courseKey: courseKey,
        searchIn: searchIn,
      ),
    ),
    transitionBuilder: (BuildContext ctx, Animation<double> a, Animation<double> b, Widget child) => SlideTransition(
      position: Tween<Offset>(
        begin: Offset(Directionality.of(ctx) == TextDirection.rtl ? -1 : 1, 0),
        end: Offset.zero,
      ).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic)),
      child: child,
    ),
  );
}

class _FiltersSheet extends StatefulWidget {
  const _FiltersSheet({
    required this.result,
    required this.onToggle,
    required this.onClearAll,
    required this.courseKey,
    this.searchIn,
  });

  final ValueListenable<RecipeSearchResult> result;
  final ValueChanged<RecipeFilter> onToggle;
  final VoidCallback onClearAll;
  final Key Function(String courseLabel) courseKey;
  final Widget? searchIn;

  @override
  State<_FiltersSheet> createState() => _FiltersSheetState();
}

class _FiltersSheetState extends State<_FiltersSheet> {
  final TextEditingController _ingredient = TextEditingController();

  @override
  void dispose() {
    _ingredient.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final Size screen = MediaQuery.sizeOf(context);
    final double width = math.min(360, screen.width * 0.88);
    const Radius corner = Radius.circular(ShapeScale.extraLarge);
    return Material(
      key: FiltersPanelKeys.panel,
      color: scheme.surface,
      elevation: 1,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadiusDirectional.horizontal(start: corner),
      ),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: width,
        height: screen.height,
        child: SafeArea(
          left: Directionality.of(context) == TextDirection.rtl,
          right: Directionality.of(context) != TextDirection.rtl,
          child: ValueListenableBuilder<RecipeSearchResult>(
            valueListenable: widget.result,
            builder: (BuildContext context, RecipeSearchResult r, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _header(context, r),
                Expanded(child: _sections(context, r)),
                Padding(
                  padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.sm, Spacing.lg, Spacing.md),
                  child: PrimaryPillButton(
                    key: FiltersPanelKeys.show,
                    _showLabel(r),
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String _showLabel(RecipeSearchResult r) {
    if (r.all == null) return 'Show recipes';
    final int n = r.visible.length;
    return n == 0 ? 'No recipes match' : 'Show $n ${n == 1 ? 'recipe' : 'recipes'}';
  }

  Widget _header(BuildContext context, RecipeSearchResult r) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(Spacing.lg, Spacing.sm, Spacing.xs, 0),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Semantics(
              header: true,
              child: Text(upper('Filters'), style: theme.textTheme.headlineSmall),
            ),
          ),
          if (r.query.filterCount > 0)
            TextButton(
              key: FiltersPanelKeys.clearAll,
              onPressed: widget.onClearAll,
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              child: Text('Clear all', style: theme.textTheme.labelLarge!.copyWith(color: theme.colorScheme.primary)),
            ),
          IconButton(
            key: FiltersPanelKeys.close,
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.close_rounded, semanticLabel: 'Close filters'),
          ),
        ],
      ),
    );
  }

  Widget _chip(FilterChipUi c, {Key? key, IconData? icon}) => TagChip(
        key: key,
        text: c.label,
        selected: c.selected,
        icon: icon,
        onPressed: () => widget.onToggle(c.filter),
      );

  Widget _sections(BuildContext context, RecipeSearchResult r) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final TextStyle note = theme.textTheme.bodySmall!.copyWith(color: scheme.onSurfaceVariant);
    final List<FilterChipUi> quick = <FilterChipUi>[
      for (final FilterChipUi c in r.chips)
        if (c.filter is RecipeFilterFavorites || c.filter is RecipeFilterUnder30) c,
    ];
    final List<FilterChipUi> tags = <FilterChipUi>[
      for (final FilterChipUi c in r.chips)
        if (c.filter is RecipeFilterTag) c,
    ];
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
      children: <Widget>[
        if (widget.searchIn != null) ...<Widget>[
          const SectionHeader('Search in'),
          _wrap(<Widget>[widget.searchIn!]),
        ],
        const SectionHeader('Show only'),
        _wrap(<Widget>[
          for (final FilterChipUi c in quick)
            _chip(
              c,
              key: ValueKey<String>('chip-${c.filter}'),
              icon: c.filter == RecipeFilter.favorites ? Icons.favorite_rounded : null,
            ),
        ]),
        const SectionHeader('Course'),
        _wrap(<Widget>[for (final FilterChipUi c in r.courseChips) _chip(c, key: widget.courseKey(c.label))]),
        const SectionHeader('Lifestyle'), // Todd's change (1.0.22): "lifestyle" (the stored tags are unchanged)
        Padding(
          padding: const EdgeInsets.only(top: Spacing.xxs),
          child: Text("Matches recipes you've tagged", style: note),
        ),
        _wrap(<Widget>[
          for (final FilterChipUi c in r.dietChips) _chip(c, key: FiltersPanelKeys.diet(c.label)),
        ]),
        const SectionHeader('Ingredient'),
        ..._ingredients(context, r, note),
        if (tags.isNotEmpty) ...<Widget>[
          const SectionHeader('Tags'),
          _wrap(<Widget>[for (final FilterChipUi c in tags) _chip(c, key: FiltersPanelKeys.tag(c.label))]),
        ],
        const SizedBox(height: Spacing.md),
      ],
    );
  }

  List<Widget> _ingredients(BuildContext context, RecipeSearchResult r, TextStyle note) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextStyle body = Theme.of(context).textTheme.bodyMedium!;
    final List<FilterChipUi> all = r.ingredientChips;
    final String typed = SearchText.fold(_ingredient.text);
    final List<FilterChipUi> shown = typed.isEmpty
        ? <FilterChipUi>[
            ...all.where((FilterChipUi c) => c.selected),
            ...all.where((FilterChipUi c) => !c.selected).take(_ingredientsShown),
          ]
        : <FilterChipUi>[
            for (final FilterChipUi c in all)
              if (c.selected || SearchText.fold(c.label).contains(typed)) c,
          ];
    return <Widget>[
      if (all.isEmpty)
        Padding(
          padding: const EdgeInsets.only(top: Spacing.xs),
          child: Text('No ingredients in your recipes yet', style: note),
        )
      else ...<Widget>[
        Padding(
          padding: const EdgeInsets.only(top: Spacing.sm),
          child: TextField(
            key: FiltersPanelKeys.ingredientSearch,
            controller: _ingredient,
            onChanged: (_) => setState(() {}),
            maxLines: 1,
            style: body.copyWith(color: scheme.onSurface),
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => FocusScope.of(context).unfocus(),
            decoration: InputDecoration(
              isDense: true,
              hintText: 'Find an ingredient',
              hintStyle: body.copyWith(color: scheme.onSurfaceVariant),
              prefixIcon: Icon(Icons.search_rounded, color: scheme.onSurfaceVariant, size: 20),
              filled: true,
              fillColor: scheme.surfaceContainerHigh,
              border: const OutlineInputBorder(borderRadius: Radii.field, borderSide: BorderSide.none),
            ),
          ),
        ),
        if (shown.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: Spacing.sm),
            child: Text('None of your recipes use that', style: note),
          )
        else
          _wrap(<Widget>[
            for (final FilterChipUi c in shown)
              _chip(c, key: FiltersPanelKeys.ingredient((c.filter as RecipeFilterIngredient).key)),
          ]),
      ],
    ];
  }

  static Widget _wrap(List<Widget> children) => Padding(
        padding: const EdgeInsets.only(top: Spacing.xxs),
        child: Wrap(spacing: 6, children: children),
      );
}
