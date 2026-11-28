// Port of ui/plan/PlanScreen.kt: the week calendar with Breakfast / Lunch / Dinner / Snack, double tap a date to add a
// meal, the add-meal picker (sharing the recipe box's search index), Move to, the add-a-course bar, Fill my week,
// leftovers and notes.
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show PathMetric;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/family/family.dart';
import '../../services/family/family_service.dart';
import '../family/family_screen.dart';
import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../design/type.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/model/meal_slot.dart';
import '../../domain/model/models.dart';
import '../../domain/search/recipe_search.dart';
import '../add/form_fields.dart';
import '../common/messages.dart';
import '../common/size_reporter.dart';
import '../library/library_controller.dart' show LibraryWork;
import '../search/recipe_search_panel.dart';
import '../shell/providers.dart';
import 'fill_week_sheet.dart';
import 'meal_day_picker.dart';
import 'plan_controller.dart';

/// Test keys (Kotlin testTags).
abstract final class PlanKeys {
  static const Key pickerList = ValueKey<String>('picker-list');
}

/// "Nov 24 – 30", or "Dec 29 – Jan 4" across a month (Kotlin `weekLabel`, English month names).
String weekLabel(LocalDate start) {
  final LocalDate end = start.plusDays(6);
  final String from = '${start.monthShortName} ${start.dayOfMonth}';
  return start.month == end.month ? '$from – ${end.dayOfMonth}' : '$from – ${end.monthShortName} ${end.dayOfMonth}';
}

/// The search panel's share of the sheet as it is without the keyboard, so nothing moves when typing starts; it may be
/// more than that share while the keyboard is up, but never more than [_panelWithKeyboard] of what is left.
double pickerPanelRoom(double now, double tallest, double title) => now >= tallest
    ? now * searchPanelShare - title
    : math.min(tallest * searchPanelShare, now * _panelWithKeyboard) - title;

const double _panelWithKeyboard = 0.6;

class PlanScreen extends ConsumerStatefulWidget {
  const PlanScreen({super.key, required this.onOpenRecipe, required this.onOpenList, this.now, this.work});

  final ValueChanged<String> onOpenRecipe;
  final VoidCallback onOpenList;

  /// Test seams: the clock `today` is read from, and where search runs.
  final DateTime Function()? now;
  final LibraryWork? work;

  @override
  ConsumerState<PlanScreen> createState() => _PlanScreenState();
}

class _PlanScreenState extends ConsumerState<PlanScreen> {
  late final PlanController _vm;
  final GlobalKey<ScaffoldMessengerState> _messenger = GlobalKey<ScaffoldMessengerState>();
  StreamSubscription<String>? _messages;
  StreamSubscription<FilledWeek>? _filled;
  bool _fillOpen = false;

  @override
  void initState() {
    super.initState();
    _vm = PlanController(
      ref.read(cloudServicesProvider),
      ref.read(recipeSearchIndexProvider),
      now: widget.now ?? ref.read(clockProvider),
      work: widget.work,
    );
    _messages = _vm.messages.listen((String text) {
      if (mounted) _show(coquinaSnackBar(context, text));
    });
    _filled = _vm.filled.listen((FilledWeek filled) {
      if (!mounted) return;
      _show(coquinaSnackBar(
        context,
        filled.message,
        actionLabel: 'Undo',
        onAction: () => _vm.undoFill(filled),
        // Kotlin SnackbarDuration.Long, timed out like any other bar.
        duration: const Duration(seconds: 10),
        persist: false,
      ));
    });
    _vm.fill.addListener(_onFill);
  }

  void _show(SnackBar bar) {
    if (!mounted) return;
    _messenger.currentState?.showSnackBar(bar);
  }

  @override
  void dispose() {
    _messages?.cancel();
    _filled?.cancel();
    _vm.fill.removeListener(_onFill);
    _vm.dispose();
    super.dispose();
  }

  /// Kotlin shows FillWeekSheet while `fill` is open; here the sheet is opened when it opens and closes itself when it
  /// closes (saved, or closed by the controller).
  void _onFill() {
    if (_vm.fill.value == null || _fillOpen || !mounted) return;
    _fillOpen = true;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      useRootNavigator: true,
      backgroundColor: scheme.surfaceContainerLow,
      barrierColor: scheme.scrim.withValues(alpha: 0.32),
      shape: const RoundedRectangleBorder(borderRadius: Radii.sheet),
      builder: (BuildContext ctx) => _FollowFill(vm: _vm),
    ).whenComplete(() {
      _fillOpen = false;
      _vm.closeFill();
    });
  }

  Future<void> _confirmRepeat() async {
    final TextTheme t = Theme.of(context).textTheme;
    final bool? yes = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text('Repeat last week?', style: t.headlineSmall),
        content: Text("This week already has meals. Last week's meals will be added alongside them.", style: t.bodyMedium),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Add them')),
        ],
      ),
    );
    if (yes ?? false) _vm.repeatLastWeek();
  }

  Future<void> _offerLeftovers(PlanEntry entry) async {
    final TextTheme t = Theme.of(context).textTheme;
    final LocalDate next = LocalDate.ofEpochDay(entry.epochDay + 1);
    final bool? yes = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text('Plan the leftovers?', style: t.headlineSmall),
        content: Text('Add "Leftover ${entry.title}" on ${next.dayOfWeek.fullName}?', style: t.bodyMedium),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Not now')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Add leftovers')),
        ],
      ),
    );
    if (yes ?? false) _vm.addLeftovers(next, entry);
  }

  Future<void> _planWish(FamilyService family, MealWish w, LocalDate today) async {
    final AddToDayChoice? choice = await showAddToDaySheet(
      context,
      title: w.title,
      preferred: MealSlot.defaultSlot,
      today: today,
      watch: ref.read(cloudServicesProvider).data.plan.observeRange,
    );
    if (choice == null) return;
    for (final PlanEntry e in choice.replacing) {
      _vm.remove(e);
    }
    await family.planWish(w, choice.date.toEpochDay(), slot: choice.slot);
  }

  Future<void> _openAddSheet(LocalDate date) async {
    _vm.openPicker();
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final List<PlanEntry> leftovers = <PlanEntry>[
      for (final PlanEntry e in _vm.state.value.recipeEntries)
        if (e.epochDay != date.toEpochDay()) e,
    ];
    // Todd's change (1.0.16): the meal chips say what the day already has (plan/meal_day_picker.dart).
    final List<PlanEntry> dayEntries = <PlanEntry>[
      for (final PlanDay d in _vm.state.value.days)
        if (d.date == date) ...d.entries,
    ];
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      useRootNavigator: true,
      backgroundColor: scheme.surfaceContainerLow,
      barrierColor: scheme.scrim.withValues(alpha: 0.32),
      shape: const RoundedRectangleBorder(borderRadius: Radii.sheet),
      builder: (BuildContext ctx) => _AddMealSheet(
        date: date,
        vm: _vm,
        leftoverSources: leftovers,
        dayEntries: dayEntries,
        onPickRecipe: (Recipe recipe, MealSlot slot, List<PlanEntry> replacing) {
          replacing.forEach(_vm.remove);
          _vm.addRecipe(date, recipe, slot);
          Navigator.of(ctx).pop();
        },
        onPickLeftovers: (PlanEntry from) {
          _vm.addLeftovers(date, from);
          Navigator.of(ctx).pop();
        },
        onNote: (String text, MealSlot slot, List<PlanEntry> replacing) {
          replacing.forEach(_vm.remove);
          _vm.addNote(date, text, slot);
          Navigator.of(ctx).pop();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return ScaffoldMessenger(
      key: _messenger,
      child: ValueListenableBuilder<PlanUiState>(
        valueListenable: _vm.state,
        builder: (BuildContext context, PlanUiState state, _) => Scaffold(
          backgroundColor: scheme.surface,
          bottomNavigationBar: ValueListenableBuilder<CourseOffer?>(
            valueListenable: _vm.courseOffer,
            builder: (BuildContext context, CourseOffer? offer, _) => offer == null
                ? const SizedBox.shrink()
                : CourseOfferBar(offer: offer, onAdd: _vm.acceptCourseOffer, onNotNow: _vm.declineCourseOffer),
          ),
          body: Column(
            children: <Widget>[
              BrandTopBar(
                'Plan',
                actions: <Widget>[
                  IconButton(
                    onPressed: () => state.hasEntries ? unawaited(_confirmRepeat()) : _vm.repeatLastWeek(),
                    icon: const Icon(Icons.event_repeat_rounded, semanticLabel: 'Repeat last week'),
                  ),
                ],
              ),
              Expanded(child: _week(context, state)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _week(BuildContext context, PlanUiState state) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final ThawReminder? thaw = state.thaw;
    return ListView(
      padding: const EdgeInsetsDirectional.only(start: Spacing.lg, end: Spacing.lg, bottom: Spacing.xl),
      children: <Widget>[
        _WeekHeader(state: state, onPrev: _vm.previousWeek, onNext: _vm.nextWeek, onToday: _vm.thisWeek),
        // Todd's change (1.0.41): whose plan this is (each family, or Just me).
        if (ref.read(cloudServicesProvider).family case final FamilyService family) FamilySwitcher(family: family),
        // Family (2026-11-27): "Sounds good" wishes from anyone in the family, to put on a day.
        if (ref.read(cloudServicesProvider).family case final FamilyService family)
          FamilyWishesStrip(family: family, onPlan: (MealWish w) => _planWish(family, w, state.today)),
        if (thaw != null)
          Padding(
            padding: const EdgeInsets.only(bottom: Spacing.sm),
            child: NoteCard(
              icon: Icons.ac_unit_rounded,
              bold: 'Tonight:',
              text: 'take the ${thaw.ingredient} out of the freezer for ${thaw.weekday}.',
              tone: NoteTone.warn,
            ),
          ),
        if (state.loaded && !state.hasEntries)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
            child: Text(
              'Nothing planned yet. Tap Add a meal, or double tap a date.',
              style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
        for (final (int index, PlanDay day) in state.days.indexed)
          _DayRow(
            key: ValueKey<int>(day.date.toEpochDay()),
            day: day,
            striped: index.isOdd,
            recipesById: state.recipesById,
            onOpenRecipe: widget.onOpenRecipe,
            onAdd: () => unawaited(_openAddSheet(day.date)),
            onToggleExtra: (PlanEntry entry) {
              final bool on = !entry.makesExtra;
              _vm.setMakesExtra(entry, on);
              if (on) unawaited(_offerLeftovers(entry));
            },
            onRemove: _vm.remove,
            onMove: _vm.moveTo,
          ),
        Padding(
          key: const ValueKey<String>('actions'),
          padding: const EdgeInsets.only(top: Spacing.md),
          child: Row(
            children: <Widget>[
              Expanded(child: OutlinePillButton('Fill my week', onPressed: _vm.startFill, icon: Icons.auto_awesome_rounded)),
              const SizedBox(width: Spacing.sm),
              Expanded(
                child: PrimaryPillButton(
                  'Make list',
                  onPressed: () => _vm.makeList(widget.onOpenList),
                  icon: Icons.shopping_basket_rounded,
                ),
              ),
            ],
          ),
        ),
        // Todd's change (1.0.28): "Mention website on plan tab for easy updates".
        Padding(
          key: const ValueKey<String>('plan-web-note'),
          padding: const EdgeInsets.only(top: Spacing.md),
          child: Text(planWebNote,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall!.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ),
      ],
    );
  }
}

/// Todd's change (1.0.28).
const String planWebNote = 'Plan from a computer too: coquina.classical.coffee, signed in with the same account.';

/// Builds the fill sheet from [PlanController.fill] and pops it when that closes.
class _FollowFill extends StatelessWidget {
  const _FollowFill({required this.vm});

  final PlanController vm;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<FillUi?>(
        valueListenable: vm.fill,
        builder: (BuildContext context, FillUi? fill, _) {
          if (fill == null) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (context.mounted && (ModalRoute.of(context)?.isActive ?? false)) Navigator.of(context).pop();
            });
            return const SizedBox.shrink();
          }
          return FillWeekSheet(
            fill: fill,
            onStyle: vm.chooseFill,
            onMix: vm.chooseFillMix,
            onSlot: vm.toggleFillSlot,
            onMixed: vm.setFillMixed,
            onSwap: vm.swapFill,
            onRemove: vm.removeFill,
            onBack: vm.backFill,
            onSave: vm.saveFill,
          );
        },
      );
}

class _WeekHeader extends StatelessWidget {
  const _WeekHeader({required this.state, required this.onPrev, required this.onNext, required this.onToday});

  final PlanUiState state;
  final VoidCallback onPrev;
  final VoidCallback onNext;
  final VoidCallback onToday;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
        child: Row(
          children: <Widget>[
            IconButton(
              onPressed: onPrev,
              icon: const Icon(Icons.chevron_left_rounded, semanticLabel: 'Previous week'),
            ),
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  upper(weekLabel(state.weekStart)),
                  style: Theme.of(context).textTheme.titleMedium,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            if (!state.isCurrentWeek) TextButton(onPressed: onToday, child: const Text('Today')),
            IconButton(
              onPressed: onNext,
              icon: const Icon(Icons.chevron_right_rounded, semanticLabel: 'Next week'),
            ),
          ],
        ),
      );
}

class _DayRow extends StatelessWidget {
  const _DayRow({
    super.key,
    required this.day,
    this.striped = false,
    required this.recipesById,
    required this.onOpenRecipe,
    required this.onAdd,
    required this.onToggleExtra,
    required this.onRemove,
    required this.onMove,
  });

  final PlanDay day;

  /// Todd's change (1.0.25): "Alternating light background on plan, by day": every other day sits on [planDayStripe].
  final bool striped;
  final Map<String, Recipe> recipesById;
  final ValueChanged<String> onOpenRecipe;
  final VoidCallback onAdd;
  final ValueChanged<PlanEntry> onToggleExtra;
  final ValueChanged<PlanEntry> onRemove;
  final void Function(PlanEntry, MealSlot) onMove;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final String weekdayShort = day.date.dayOfWeek.shortName;
    final String weekdayFull = day.date.dayOfWeek.fullName;
    final String nextDayShort = day.date.plusDays(1).dayOfWeek.shortName;
    final List<Widget> meals = <Widget>[
      if (day.entries.isEmpty)
        _EmptyMealSlot(onAdd: onAdd)
      else
        for (final (MealSlot slot, List<PlanEntry> entries) in day.bySlot) ...<Widget>[
          Semantics(
            container: true,
            header: true,
            label: '$weekdayFull ${slot.label}',
            excludeSemantics: true,
            child: Text(slot.label.kotlinUppercase(), style: text.labelSmall!.copyWith(color: scheme.onSurfaceVariant)),
          ),
          for (final PlanEntry entry in entries)
            _MealCard(
              entry: entry,
              recipe: entry.recipeId == null ? null : recipesById[entry.recipeId],
              nextDayShort: nextDayShort,
              onOpenRecipe: onOpenRecipe,
              onToggleExtra: () => onToggleExtra(entry),
              onRemove: () => onRemove(entry),
              onAddAnother: onAdd,
              onMove: (MealSlot s) => onMove(entry, s),
            ),
        ],
    ];
    return ColoredBox(
        key: ValueKey<String>(striped ? 'plan-day-striped' : 'plan-day-plain'),
        color: striped ? planDayStripe(scheme) : Colors.transparent,
        child: Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
          child: Row(
            children: <Widget>[
              // Double tap adds a meal. A single tap does nothing here, so nothing has to wait for a second one.
              Semantics(
                container: true,
                label: '$weekdayFull ${day.date.dayOfMonth}${day.isToday ? ', today' : ''}',
                excludeSemantics: true,
                customSemanticsActions: <CustomSemanticsAction, VoidCallback>{
                  const CustomSemanticsAction(label: 'Add a meal'): onAdd,
                },
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onDoubleTap: onAdd,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 52),
                    child: SizedBox(
                      width: 48,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: <Widget>[
                          Text(
                            weekdayShort.kotlinUppercase(),
                            style: text.labelSmall!.copyWith(color: scheme.onSurfaceVariant),
                            maxLines: 1,
                          ),
                          Text(
                            '${day.date.dayOfMonth}',
                            style: text.titleSmall!.copyWith(color: day.isToday ? scheme.primary : scheme.onSurface),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    for (int i = 0; i < meals.length; i++) ...<Widget>[
                      if (i > 0) const SizedBox(height: 6),
                      meals[i],
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        Divider(height: 1, thickness: 1, color: scheme.outlineVariant),
      ],
    ));
  }
}

/// Todd's change (1.0.25): the alternate day's background. A light wash of the text colour over the page, so it is a
/// faint grey on paper and a faint lift in dark mode, and text on it keeps (nearly all of) its contrast.
Color planDayStripe(ColorScheme scheme) => Color.alphaBlend(scheme.onSurface.withValues(alpha: 0.045), scheme.surface);

class _EmptyMealSlot extends StatelessWidget {
  const _EmptyMealSlot({required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    const BorderRadius shape = BorderRadius.all(Radius.circular(12));
    return SizedBox(
      height: 52,
      child: CustomPaint(
        painter: _DashedBorder(color: scheme.outline),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onAdd,
            borderRadius: shape,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Icon(Icons.add_rounded, size: 18, color: scheme.onSurfaceVariant),
                const SizedBox(width: Spacing.xs),
                Text('Add a meal', style: Theme.of(context).textTheme.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Kotlin's drawBehind: a 1dp rounded rectangle (12dp corners), dashed 6 on / 4 off, inset by half the stroke.
class _DashedBorder extends CustomPainter {
  const _DashedBorder({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const double w = 1;
    final Paint paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = w;
    final Path path = Path()
      ..addRRect(RRect.fromRectAndRadius(
        Rect.fromLTWH(w / 2, w / 2, size.width - w, size.height - w),
        const Radius.circular(12),
      ));
    for (final PathMetric m in path.computeMetrics()) {
      double d = 0;
      while (d < m.length) {
        canvas.drawPath(m.extractPath(d, math.min(d + 6, m.length)), paint);
        d += 10;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorder oldDelegate) => oldDelegate.color != color;
}

class _MealCard extends StatelessWidget {
  const _MealCard({
    required this.entry,
    required this.recipe,
    required this.nextDayShort,
    required this.onOpenRecipe,
    required this.onToggleExtra,
    required this.onRemove,
    required this.onAddAnother,
    required this.onMove,
  });

  final PlanEntry entry;
  final Recipe? recipe;
  final String nextDayShort;
  final ValueChanged<String> onOpenRecipe;
  final VoidCallback onToggleExtra;
  final VoidCallback onRemove;
  final VoidCallback onAddAnother;
  final ValueChanged<MealSlot> onMove;

  Future<void> _menu(BuildContext context) async {
    final RenderBox box = context.findRenderObject()! as RenderBox;
    final RenderBox overlay = Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    final Offset at = box.localToGlobal(Offset(0, box.size.height), ancestor: overlay);
    final TextStyle item = Theme.of(context).textTheme.bodyLarge!;
    final MealSlot current = entry.course ?? MealSlot.defaultSlot;
    final VoidCallback? chosen = await showMenu<VoidCallback>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, overlay.size.width - at.dx, overlay.size.height - at.dy),
      items: <PopupMenuEntry<VoidCallback>>[
        if (entry.kind == PlanKind.recipe)
          PopupMenuItem<VoidCallback>(
            value: onToggleExtra,
            child: Row(
              children: <Widget>[
                CoquinaCheckbox(checked: entry.makesExtra),
                const SizedBox(width: 12),
                Text('Makes extra', style: item),
              ],
            ),
          ),
        for (final MealSlot slot in MealSlot.values)
          if (slot != current)
            PopupMenuItem<VoidCallback>(value: () => onMove(slot), child: Text('Move to ${slot.label}', style: item)),
        PopupMenuItem<VoidCallback>(value: onAddAnother, child: Text('Add another meal', style: item)),
        PopupMenuItem<VoidCallback>(value: onRemove, child: Text('Remove', style: item)),
      ],
    );
    chosen?.call();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final Recipe? r = recipe;
    // Family (2026-11-27): a family member's recipe you don't have opens from the family's copy (the router decides).
    final String? openId = r?.id ?? (kFamilyEnabled ? entry.recipeId : null);
    final bool openable = entry.kind == PlanKind.recipe && openId != null;
    const BorderRadius shape = BorderRadius.all(Radius.circular(12));
    return Builder(
      builder: (BuildContext anchor) => Material(
        color: scheme.surfaceContainerLowest,
        shape: RoundedRectangleBorder(borderRadius: shape, side: BorderSide(color: scheme.outlineVariant)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => openable ? onOpenRecipe(openId) : unawaited(_menu(anchor)),
          onLongPress: () => unawaited(_menu(anchor)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Padding(
              padding: const EdgeInsetsDirectional.only(start: 6, top: 6, bottom: 6),
              child: Row(
                children: <Widget>[
                  SizedBox(
                    width: 38,
                    height: 38,
                    child: entry.kind == PlanKind.recipe && r != null
                        ? RecipeImage(photo: r.photo, title: r.title, borderRadius: Radii.thumb, photoRef: r.photoRef)
                        : DecoratedBox(
                            decoration: BoxDecoration(color: tileTintFor(context, entry.title), borderRadius: Radii.thumb),
                          ),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          entry.title,
                          style: text.bodyMedium!.copyWith(fontWeight: FontWeight.w500),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        ?_subtitle(context),
                      ],
                    ),
                  ),
                  const SizedBox(width: 9),
                  IconButton(
                    onPressed: () => unawaited(_menu(anchor)),
                    icon: Icon(
                      Icons.more_vert_rounded,
                      color: scheme.onSurfaceVariant,
                      semanticLabel: 'Options for ${entry.title}',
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

  Widget? _subtitle(BuildContext context) {
    final Color muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final TextStyle style = Theme.of(context).textTheme.bodySmall!.copyWith(color: muted);
    final String? note = entry.note;
    if (entry.makesExtra) return Text('Makes extra for $nextDayShort', style: style);
    if (entry.kind == PlanKind.leftovers) {
      return Row(
        children: <Widget>[
          Icon(Icons.recycling_rounded, size: 13, color: muted),
          const SizedBox(width: 3),
          Text('Leftovers', style: style),
        ],
      );
    }
    if (note != null && note.kotlinIsNotBlank) {
      return Text(note, style: style, maxLines: 1, overflow: TextOverflow.ellipsis);
    }
    if (entry.kind == PlanKind.note) return Text('Note', style: style);
    final int? serves = entry.servings ?? recipe?.servings;
    return serves == null ? null : Text('Serves $serves', style: style);
  }
}

/// The bar for "Add Lunch to this recipe's courses?": [Add] [Not now]. Kotlin drew it as a Snackbar whose actions were
/// plain TextButtons in `primary` (3.7:1 on the inverse surface in light); Phase 5 must-do 6: both actions draw in
/// `inversePrimary`, as every Coquina snackbar action does.
class CourseOfferBar extends StatelessWidget {
  const CourseOfferBar({super.key, required this.offer, required this.onAdd, required this.onNotNow});

  final CourseOffer offer;
  final VoidCallback onAdd;
  final VoidCallback onNotNow;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final ButtonStyle action = TextButton.styleFrom(foregroundColor: scheme.inversePrimary);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.all(Spacing.md),
        child: Material(
          color: scheme.inverseSurface,
          elevation: 6,
          shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(4))),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsetsDirectional.only(start: 16, end: 8),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      child: Text(
                        offer.message,
                        style: Theme.of(context).textTheme.bodyMedium!.copyWith(color: scheme.onInverseSurface),
                      ),
                    ),
                  ),
                  TextButton(style: action, onPressed: onAdd, child: const Text('Add')),
                  TextButton(style: action, onPressed: onNotNow, child: const Text('Not now')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// Todd's change (1.0.16): the Breakfast / Lunch / Dinner / Snack chips moved to plan/meal_day_picker.dart
// (PlanSlotPicker), shared with long-press > Add to a day; a taken slot names what is there.

enum _SheetMode { pick, slot, leftovers, note }

class _AddMealSheet extends StatefulWidget {
  const _AddMealSheet({
    required this.date,
    required this.vm,
    required this.leftoverSources,
    required this.onPickRecipe,
    required this.onPickLeftovers,
    required this.onNote,
    this.dayEntries = const <PlanEntry>[],
  });

  final LocalDate date;
  final PlanController vm;
  final List<PlanEntry> leftoverSources;

  /// What [date] already has (for the meal chips and "Add alongside" / "Replace").
  final List<PlanEntry> dayEntries;

  /// The last list = what goes off the day first ("Replace"); empty to add alongside.
  final void Function(Recipe, MealSlot, List<PlanEntry>) onPickRecipe;
  final ValueChanged<PlanEntry> onPickLeftovers;
  final void Function(String, MealSlot, List<PlanEntry>) onNote;

  @override
  State<_AddMealSheet> createState() => _AddMealSheetState();
}

class _AddMealSheetState extends State<_AddMealSheet> {
  _SheetMode _mode = _SheetMode.pick;
  Recipe? _picked;
  MealSlot _slot = MealSlot.defaultSlot;

  // Not saved: the sheet itself isn't, and each opening starts a new search.
  final TextEditingController _query = TextEditingController();
  String _note = '';
  final ScrollController _list = ScrollController();
  final ScrollToTopOnChange _scrollToTop = ScrollToTopOnChange();
  double _titleH = 0;
  double _tallest = 0;
  double? _width;

  @override
  void dispose() {
    _query.dispose();
    _list.dispose();
    super.dispose();
  }

  String get _dayName => widget.date.dayOfWeek.fullName;

  /// Todd's change (1.0.16): a taken slot asks "Add alongside" / "Replace" first; Cancel keeps the sheet open.
  Future<void> _addTo(void Function(List<PlanEntry> replacing) add) async {
    final List<PlanEntry>? replacing = await replacingFor(context, _slot, widget.dayEntries);
    if (replacing == null || !mounted) return;
    add(replacing);
  }

  Widget _title(BuildContext context) => SizeReporter(
        onSize: (Size s) {
          if (s.height != _titleH && mounted) setState(() => _titleH = s.height);
        },
        child: Padding(
          padding: const EdgeInsets.only(bottom: Spacing.sm),
          child: Semantics(
            header: true,
            child: Text(upper('Add to $_dayName'), style: Theme.of(context).textTheme.headlineSmall),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) =>
      _mode == _SheetMode.pick ? _pickMode(context) : _otherMode(context);

  Widget _pickMode(BuildContext context) => Padding(
        // Picking: the title, search and filters stay put and only the recipes scroll.
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints c) {
            final double width = MediaQuery.sizeOf(context).width;
            if (_width != width) {
              _width = width; // Kotlin: remembered per configuration
              _tallest = 0;
            }
            _tallest = math.max(_tallest, c.maxHeight);
            final double room = pickerPanelRoom(c.maxHeight, _tallest, _titleH);
            return SizedBox(
              height: c.maxHeight,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
                child: ValueListenableBuilder<RecipeSearchResult>(
                  valueListenable: widget.vm.picker,
                  builder: (BuildContext context, RecipeSearchResult picker, _) {
                    _scrollToTop.check(
                      picker.query.listKey,
                      ready: picker.all != null,
                      scrollToTop: () {
                        if (_list.hasClients) _list.jumpTo(0);
                      },
                    );
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        _title(context),
                        RecipeSearchPanel(
                          result: picker,
                          controller: _query,
                          onSearchText: widget.vm.setPickerText,
                          onToggle: widget.vm.togglePicker,
                          onToggleField: widget.vm.togglePickerField,
                          onClearFilters: widget.vm.clearPickerFilters,
                          maxHeight: room,
                        ),
                        Expanded(child: _pickList(context, picker)),
                      ],
                    );
                  },
                ),
              ),
            );
          },
        ),
      );

  Widget _pickList(BuildContext context, RecipeSearchResult picker) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    // While searching, the recipes come first: with the keyboard up there is room for only a few rows.
    final bool searching = picker.query.text.kotlinIsNotBlank || picker.query.filters.isNotEmpty;
    final Widget line = Padding(
      key: const ValueKey<String>('line'),
      padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
      child: Divider(height: 1, thickness: 1, color: scheme.outlineVariant),
    );
    final List<Widget> others = <Widget>[
      _SheetOption(
        key: const ValueKey<String>('leftovers'),
        icon: Icons.recycling_rounded,
        title: 'Leftovers',
        subtitle: 'From a meal this week',
        onTap: () => setState(() => _mode = _SheetMode.leftovers),
      ),
      _SheetOption(
        key: const ValueKey<String>('note'),
        icon: Icons.notes_rounded,
        title: 'Just a note',
        subtitle: 'Like "Pizza night"',
        onTap: () => setState(() {
          _slot = nextEmptySlot(MealSlot.defaultSlot, widget.dayEntries);
          _mode = _SheetMode.note;
        }),
      ),
    ];
    final List<Recipe>? all = picker.all;
    final String typed = picker.query.text.kotlinTrim();
    final List<Widget> items = <Widget>[
      if (!searching) ...<Widget>[...others, line],
      if (all != null && picker.visible.isEmpty)
        Column(
          key: const ValueKey<String>('none'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: Spacing.md),
              child: Text(
                all.isEmpty
                    ? 'Your box is empty. Add a recipe first.'
                    : typed.isNotEmpty
                        ? 'No recipes match "$typed".'
                        : 'No recipes match these filters.',
                style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
            if (all.isNotEmpty)
              OutlinePillButton(
                typed.isNotEmpty ? 'Clear search' : 'Clear filters',
                onPressed: () {
                  _query.clear();
                  widget.vm.clearPicker();
                },
              ),
          ],
        ),
      for (final Recipe recipe in picker.visible)
        _RecipePickRow(
          key: ValueKey<String>('r:${recipe.id}'),
          recipe: recipe,
          onTap: () => setState(() {
            _picked = recipe;
            // Todd's change (1.0.16): its own slot when free, otherwise the next empty one.
            _slot = nextEmptySlot(PlanCourses.defaultSlot(recipe), widget.dayEntries);
            _mode = _SheetMode.slot;
          }),
        ),
      if (searching) ...<Widget>[line, ...others],
    ];
    return ListView(
      key: PlanKeys.pickerList,
      controller: _list,
      padding: const EdgeInsets.only(bottom: Spacing.xl),
      children: items,
    );
  }

  Widget _otherMode(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final Recipe? recipe = _picked;
    final List<Widget> items = <Widget>[
      _title(context),
      ...switch (_mode) {
        _SheetMode.pick => const <Widget>[],
        _SheetMode.slot => <Widget>[
            Text(
              recipe?.title ?? '',
              style: text.bodyLarge!.copyWith(fontWeight: FontWeight.w600),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            Padding(
              padding: const EdgeInsets.only(top: Spacing.sm),
              child: Text('Which meal?', style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant)),
            ),
            PlanSlotPicker(
                selected: _slot, day: widget.dayEntries, onSelect: (MealSlot s) => setState(() => _slot = s)),
            Padding(
              padding: const EdgeInsets.only(top: Spacing.md),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinePillButton('Back', onPressed: () => setState(() => _mode = _SheetMode.pick)),
                  ),
                  const SizedBox(width: Spacing.sm),
                  Expanded(
                    child: PrimaryPillButton(
                      'Add to $_dayName',
                      onPressed: () {
                        if (recipe != null) {
                          unawaited(_addTo((List<PlanEntry> replacing) => widget.onPickRecipe(recipe, _slot, replacing)));
                        }
                      },
                      enabled: recipe != null,
                    ),
                  ),
                ],
              ),
            ),
          ],
        _SheetMode.leftovers => <Widget>[
            if (widget.leftoverSources.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: Spacing.md),
                child: Text(
                  'Plan a recipe on another day this week first, then its leftovers can go here.',
                  style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant),
                ),
              ),
            for (final PlanEntry entry in widget.leftoverSources)
              _SheetOption(
                key: ValueKey<String>(entry.id),
                icon: Icons.recycling_rounded,
                title: 'Leftover ${entry.title}',
                subtitle: 'From ${LocalDate.ofEpochDay(entry.epochDay).dayOfWeek.fullName}',
                onTap: () => widget.onPickLeftovers(entry),
              ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: () => setState(() => _mode = _SheetMode.pick),
                child: const Text('Back to recipes'),
              ),
            ),
          ],
        _SheetMode.note => <Widget>[
            PlanSlotPicker(
                selected: _slot, day: widget.dayEntries, onSelect: (MealSlot s) => setState(() => _slot = s)),
            SyncedTextField(
              value: _note,
              onChanged: (String v) => setState(() => _note = v),
              label: 'Note',
              placeholder: 'Pizza night',
              textInputAction: TextInputAction.done,
              onSubmitted: (_) {
                if (_note.kotlinIsNotBlank) {
                  unawaited(_addTo((List<PlanEntry> replacing) => widget.onNote(_note, _slot, replacing)));
                }
              },
            ),
            Padding(
              padding: const EdgeInsets.only(top: Spacing.md),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinePillButton('Back', onPressed: () => setState(() => _mode = _SheetMode.pick)),
                  ),
                  const SizedBox(width: Spacing.sm),
                  Expanded(
                    child: PrimaryPillButton(
                      'Add note',
                      onPressed: () =>
                          unawaited(_addTo((List<PlanEntry> replacing) => widget.onNote(_note, _slot, replacing))),
                      enabled: _note.kotlinIsNotBlank,
                    ),
                  ),
                ],
              ),
            ),
          ],
      },
      const SizedBox(height: Spacing.xl),
    ];
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: Spacing.lg, vertical: Spacing.sm),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: items),
        ),
      ),
    );
  }
}

class _SheetOption extends StatelessWidget {
  const _SheetOption({super.key, required this.icon, required this.title, required this.subtitle, required this.onTap});

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    return Semantics(
      container: true,
      button: true,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
            child: Row(
              children: <Widget>[
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(color: scheme.primaryContainer, borderRadius: Radii.thumb),
                  alignment: Alignment.center,
                  child: Icon(icon, size: 20, color: scheme.onPrimaryContainer),
                ),
                const SizedBox(width: Spacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(title, style: text.bodyMedium!.copyWith(fontWeight: FontWeight.w600)),
                      Text(subtitle, style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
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
}

class _RecipePickRow extends StatelessWidget {
  const _RecipePickRow({super.key, required this.recipe, required this.onTap});

  final Recipe recipe;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final String meta = <String>[
      if (recipe.effectiveTotalMinutes != null) '${recipe.effectiveTotalMinutes} min',
      if (recipe.servings != null) 'Serves ${recipe.servings}',
      if (recipe.favorite) 'Favorite',
    ].join(' · ');
    return Semantics(
      container: true,
      button: true,
      onTapHint: 'Plan ${recipe.title}',
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
            child: Row(
              children: <Widget>[
                SizedBox(
                  width: 38,
                  height: 38,
                  child: RecipeImage(
                    photo: recipe.photo,
                    title: recipe.title,
                    borderRadius: Radii.thumb,
                    photoRef: recipe.photoRef,
                  ),
                ),
                const SizedBox(width: Spacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        recipe.title,
                        style: text.bodyMedium!.copyWith(fontWeight: FontWeight.w600),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (meta.isNotEmpty) Text(meta, style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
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
}
