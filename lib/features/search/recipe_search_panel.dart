// Port of ui/search/RecipeSearchPanel.kt.
import 'package:flutter/material.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../domain/search/recipe_search.dart';
import '../common/size_reporter.dart';

/// The pinned search panel takes at most this share of the height it sits in.
const double searchPanelShare = 0.4;

/// How much of the panel fits. Each step down drops a row; the search field itself never moves (it keeps its focus).
enum PanelLayout {
  full,

  /// The two ticks move into a "Search in" chip.
  noTicks,

  /// And both filter rows become one.
  oneRow,

  /// And that row sits beside the search field.
  beside,
}

/// Kotlin `panelLayout(max, search, ticks, row)`, in logical pixels.
PanelLayout panelLayout(double max, double search, double ticks, double row) {
  if (search + ticks + row * 2 <= max) return PanelLayout.full;
  if (search + row * 2 <= max) return PanelLayout.noTicks;
  if (search + row <= max) return PanelLayout.oneRow;
  return PanelLayout.beside;
}

/// Test keys (Kotlin testTags).
abstract final class SearchPanelKeys {
  static const Key panel = ValueKey<String>('search-panel');
  static const Key searchIn = ValueKey<String>('search-in');
  static Key tick(SearchField f) => ValueKey<String>('search-in-${f.wire}');
  static Key course(String label) => ValueKey<String>('library-course-$label');
}

/// Search field, the Ingredients / Meal name ticks, and the two rows of filter chips: the recipe box and the plan's
/// add-meal picker both pin this above their list. [maxHeight] is the most it may take. [controller] holds what is in
/// the field: typed text shows at once and is never replaced by an older answer.
class RecipeSearchPanel extends StatefulWidget {
  const RecipeSearchPanel({
    super.key,
    required this.result,
    required this.controller,
    required this.onSearchText,
    required this.onToggle,
    required this.onToggleField,
    required this.maxHeight,
    this.padding = EdgeInsets.zero,
  });

  final RecipeSearchResult result;
  final TextEditingController controller;
  final ValueChanged<String> onSearchText;
  final ValueChanged<RecipeFilter> onToggle;
  final ValueChanged<SearchField> onToggleField;
  final double maxHeight;
  final EdgeInsetsGeometry padding;

  @override
  State<RecipeSearchPanel> createState() => _RecipeSearchPanelState();
}

class _RecipeSearchPanelState extends State<RecipeSearchPanel> {
  // Real heights once measured (they grow with the font size), the usual ones before that.
  double _searchPx = 48;
  double _ticksPx = 44;
  double _rowPx = 48;

  /// Held while the "Search in" menu is open: opening it hides the keyboard, and the chip it hangs from must not go.
  PanelLayout? _held;

  void _set(void Function() change) {
    if (mounted) setState(change);
  }

  @override
  Widget build(BuildContext context) {
    final PanelLayout layout = _held ?? panelLayout(widget.maxHeight, _searchPx, _ticksPx, _rowPx);
    final Set<SearchField> fields = widget.result.query.fields;
    final RecipeSearchResult result = widget.result;

    List<Widget> searchIn() => <Widget>[
          _SearchInChip(
            fields: fields,
            onOpen: (bool open) => _set(() => _held = open ? layout : null),
            onToggleField: widget.onToggleField,
          ),
        ];
    List<Widget> chips() => _chips(result.chips, widget.onToggle, course: false);
    List<Widget> courseChips() => _chips(result.courseChips, widget.onToggle, course: true);

    return Padding(
      key: SearchPanelKeys.panel,
      padding: widget.padding,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SizeReporter(
            onSize: (Size s) {
              if (layout != PanelLayout.beside && s.height != _searchPx) _set(() => _searchPx = s.height);
            },
            child: Row(
              children: <Widget>[
                Expanded(child: _SearchField(controller: widget.controller, onChanged: widget.onSearchText)),
                if (layout == PanelLayout.beside) ...<Widget>[
                  const SizedBox(width: Spacing.sm),
                  Expanded(child: _ChipRow(children: <Widget>[...searchIn(), ...chips(), ...courseChips()])),
                ],
              ],
            ),
          ),
          if (layout == PanelLayout.full)
            SizeReporter(
              onSize: (Size s) {
                if (s.height != _ticksPx) _set(() => _ticksPx = s.height);
              },
              child: Row(
                children: <Widget>[
                  for (final SearchField f in SearchField.values) ...<Widget>[
                    if (f.index > 0) const SizedBox(width: Spacing.md),
                    Flexible(child: _Tick(field: f, on: fields.contains(f), onToggle: widget.onToggleField)),
                  ],
                ],
              ),
            ),
          if (layout == PanelLayout.full || layout == PanelLayout.noTicks) ...<Widget>[
            SizeReporter(
              onSize: (Size s) {
                if (s.height != _rowPx) _set(() => _rowPx = s.height);
              },
              child: _ChipRow(children: <Widget>[if (layout == PanelLayout.noTicks) ...searchIn(), ...chips()]),
            ),
            _ChipRow(children: courseChips()),
          ],
          if (layout == PanelLayout.oneRow)
            SizeReporter(
              onSize: (Size s) {
                if (s.height != _rowPx) _set(() => _rowPx = s.height);
              },
              child: _ChipRow(children: <Widget>[...searchIn(), ...chips(), ...courseChips()]),
            ),
        ],
      ),
    );
  }
}

List<Widget> _chips(List<FilterChipUi> chips, ValueChanged<RecipeFilter> onToggle, {required bool course}) => <Widget>[
      for (final FilterChipUi chip in chips)
        TagChip(
          key: course ? SearchPanelKeys.course(chip.label) : ValueKey<String>('chip-${chip.filter}'),
          text: chip.label,
          selected: chip.selected,
          onPressed: () => onToggle(chip.filter),
          icon: chip.filter == RecipeFilter.favorites ? Icons.favorite_rounded : null,
        ),
    ];

class _Tick extends StatelessWidget {
  const _Tick({required this.field, required this.on, required this.onToggle});

  final SearchField field;
  final bool on;
  final ValueChanged<SearchField> onToggle;

  @override
  Widget build(BuildContext context) => Semantics(
        checked: on,
        child: InkWell(
          key: SearchPanelKeys.tick(field),
          onTap: () => onToggle(field),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(
              padding: const EdgeInsetsDirectional.only(end: Spacing.sm),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  CoquinaCheckbox(checked: on),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      field.label,
                      style: Theme.of(context)
                          .textTheme
                          .bodyMedium!
                          .copyWith(color: Theme.of(context).colorScheme.onSurface),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}

/// Kotlin `ChipRow`: a horizontally scrolling row, at least 48 high, chips 6 apart.
class _ChipRow extends StatelessWidget {
  const _ChipRow({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: <Widget>[
                for (int i = 0; i < children.length; i++) ...<Widget>[
                  if (i > 0) const SizedBox(width: 6),
                  children[i],
                ],
              ],
            ),
          ),
        ),
      );
}

/// The ticks when there is no room for their row: "Search: Meal name" with a menu of the two ticks.
class _SearchInChip extends StatefulWidget {
  const _SearchInChip({required this.fields, required this.onOpen, required this.onToggleField});

  final Set<SearchField> fields;
  final ValueChanged<bool> onOpen;
  final ValueChanged<SearchField> onToggleField;

  @override
  State<_SearchInChip> createState() => _SearchInChipState();
}

class _SearchInChipState extends State<_SearchInChip> {
  final MenuController _menu = MenuController();

  @override
  Widget build(BuildContext context) {
    final String what = SearchField.values
        .where(widget.fields.contains)
        .map((SearchField f) => f.label)
        .join(' + ');
    return MenuAnchor(
      controller: _menu,
      onOpen: () => widget.onOpen(true),
      onClose: () => widget.onOpen(false),
      menuChildren: <Widget>[
        for (final SearchField f in SearchField.values)
          Semantics(
            checked: widget.fields.contains(f),
            child: MenuItemButton(
              closeOnActivate: false,
              leadingIcon: CoquinaCheckbox(checked: widget.fields.contains(f)),
              onPressed: () => widget.onToggleField(f),
              child: Text(f.label, style: Theme.of(context).textTheme.bodyLarge),
            ),
          ),
      ],
      child: TagChip(
        key: SearchPanelKeys.searchIn,
        text: 'Search: ${what.isEmpty ? 'everything' : what}',
        selected: widget.fields.isNotEmpty,
        onPressed: () => _menu.isOpen ? _menu.close() : _menu.open(),
      ),
    );
  }
}

class _SearchField extends StatefulWidget {
  const _SearchField({required this.controller, required this.onChanged});

  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  @override
  State<_SearchField> createState() => _SearchFieldState();
}

class _SearchFieldState extends State<_SearchField> {
  final FocusNode _focus = FocusNode();

  TextEditingController get controller => widget.controller;
  ValueChanged<String> get onChanged => widget.onChanged;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
        // Fable-pass fix: the 4dp above the 44dp field is part of its touch target, so it is 48dp high (same look,
        // same panel height).
        behavior: HitTestBehavior.opaque,
        onTap: _focus.requestFocus,
        child: Padding(padding: const EdgeInsets.only(top: Spacing.xs), child: _field(context)),
      );

  Widget _field(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextStyle body = Theme.of(context).textTheme.bodyMedium!;
    final Color muted = scheme.onSurfaceVariant;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: DecoratedBox(
        decoration: ShapeDecoration(color: scheme.surfaceContainerHigh, shape: const StadiumBorder()),
        child: Padding(
          padding: const EdgeInsetsDirectional.only(start: Spacing.lg, end: Spacing.xs),
          child: ValueListenableBuilder<TextEditingValue>(
            valueListenable: controller,
            builder: (BuildContext context, TextEditingValue value, Widget? _) => Row(
              children: <Widget>[
                Icon(Icons.search_rounded, color: muted, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Semantics(
                    label: 'Search recipes',
                    child: TextField(
                      controller: controller,
                      focusNode: _focus,
                      onChanged: onChanged,
                      maxLines: 1,
                      style: body.copyWith(color: scheme.onSurface),
                      cursorColor: scheme.primary,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (_) => FocusScope.of(context).unfocus(),
                      decoration: InputDecoration.collapsed(
                        hintText: 'Search recipes',
                        hintStyle: body.copyWith(color: muted),
                      ).copyWith(hintMaxLines: 1),
                    ),
                  ),
                ),
                if (value.text.isNotEmpty)
                  // 44 dp, like the field: typing must not make the panel taller.
                  SizedBox(
                    width: 44,
                    height: 44,
                    child: IconButton(
                      padding: EdgeInsets.zero,
                      onPressed: () {
                        controller.clear();
                        onChanged('');
                      },
                      icon: Icon(Icons.close_rounded, color: muted, semanticLabel: 'Clear search'),
                    ),
                  )
                else
                  const SizedBox(width: Spacing.sm),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Kotlin `ScrollToTopOnChange`: a new search or filter starts its list at the top; coming back to the same list
/// (another tab, a recipe) leaves it where it was. Call [check] from build.
class ScrollToTopOnChange {
  String? _shownFor;

  void check(String listKey, {required bool ready, required VoidCallback scrollToTop}) {
    if (!ready) return;
    final String? before = _shownFor;
    _shownFor = listKey;
    if (before != null && before != listKey) {
      WidgetsBinding.instance.addPostFrameCallback((_) => scrollToTop());
    }
  }
}
