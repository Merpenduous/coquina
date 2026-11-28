// Port of ui/plan/PlanViewModel.kt.
//
// Fable-pass fix (Todd: "fix all leftovers"): Kotlin took `today` once, when the view-model was made, so a Plan left
// open past midnight kept yesterday highlighted, kept its thaw reminder for the wrong day and kept "this week" on the
// old week. Here `today` rolls over at local midnight ([checkToday], run by a timer set for the next midnight): the
// highlight and the thaw reminder move, and a Plan showing the current week moves to the new current week.
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../domain/grocery/grocery.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/misc.dart';
import '../../domain/model/meal_slot.dart';
import '../../domain/model/models.dart';
import '../../domain/plan/week_fill.dart';
import '../../domain/search/recipe_search.dart';
import '../../domain/units/units.dart';
import '../../services/cloud_services.dart';
import '../library/library_controller.dart' show LibraryWork, runAsOwnEvent;

/// One row of the week: a date and whatever is planned on it.
@immutable
class PlanDay {
  const PlanDay(this.date, this.isToday, this.entries);

  final LocalDate date;
  final bool isToday;
  final List<PlanEntry> entries;

  /// Breakfast, Lunch, Dinner, Snack (only the slots that have something), each with its entries in planned order.
  List<(MealSlot, List<PlanEntry>)> get bySlot => <(MealSlot, List<PlanEntry>)>[
        for (final MealSlot slot in MealSlot.values)
          if (entries.any((PlanEntry e) => (e.course ?? MealSlot.defaultSlot) == slot))
            (slot, <PlanEntry>[
              for (final PlanEntry e in entries)
                if ((e.course ?? MealSlot.defaultSlot) == slot) e,
            ]),
      ];
}

/// "Add Lunch to this recipe's courses?" for one recipe and slot. Only ever offered; nothing changes until Add.
@immutable
class CourseOffer {
  const CourseOffer(this.recipeId, this.recipeTitle, this.slot);

  final String recipeId;
  final String recipeTitle;
  final MealSlot slot;

  String get message => "Add ${slot.course.label} to this recipe's courses?";
}

/// "Fill my week", open: choosing (no [draft]) or the preview.
@immutable
class FillUi {
  const FillUi(this.weekStart, this.nights,
      {this.draft, this.problem, this.working = false, this.favoritePercent = 50, this.openBySlot = const <MealSlot, List<int>>{},
      this.slots = const <MealSlot>{MealSlot.dinner}, this.mixed = false});

  /// Todd's change (1.0.12): the open days of every slot, and the slots chosen (remembered).
  final Map<MealSlot, List<int>> openBySlot;
  final Set<MealSlot> slots;

  /// Todd's change (1.0.20): "Mixed" is on (remembered).
  final bool mixed;

  /// Open meals in the chosen slots (what the slider counts).
  int get openMeals => openBySlot.isEmpty ? nights.length : slots.fold(0, (int n, MealSlot s) => n + (openBySlot[s]?.length ?? 0));

  /// Todd's change (1.0.7): the slider, 0 (all new) .. 100 (all favorites), as it was last left.
  final int favoritePercent;

  final LocalDate weekStart;

  /// Nights with no dinner, as epoch days.
  final List<int> nights;
  final WeekDraft? draft;

  /// Why there is nothing to preview.
  final String? problem;
  final bool working;

  FillUi copyWith({Object? draft = unset, Object? problem = unset, bool? working, int? favoritePercent, Set<MealSlot>? slots, bool? mixed}) =>
      FillUi(
        weekStart,
        nights,
        openBySlot: openBySlot,
        slots: slots ?? this.slots,
        mixed: mixed ?? this.mixed,
        draft: copyArg<WeekDraft?>(draft, this.draft),
        problem: copyArg<String?>(problem, this.problem),
        working: working ?? this.working,
        favoritePercent: favoritePercent ?? this.favoritePercent,
      );
}

/// Saved by "Fill my week"; [PlanController.undoFill] takes it back.
class FilledWeek {
  const FilledWeek(this.entries, this.message);

  final List<PlanEntry> entries;
  final String message;
}

/// "Tonight: take the chicken out of the freezer for Wednesday."
@immutable
class ThawReminder {
  const ThawReminder(this.ingredient, this.weekday);

  final String ingredient;
  final String weekday;

  @override
  bool operator ==(Object other) => other is ThawReminder && other.ingredient == ingredient && other.weekday == weekday;

  @override
  int get hashCode => Object.hash(ingredient, weekday);
}

@immutable
class PlanUiState {
  const PlanUiState({
    this.loaded = false,
    required this.today,
    required this.weekStart,
    this.days = const <PlanDay>[],
    this.recipesById = const <String, Recipe>{},
    this.thaw,
  });

  final bool loaded;
  final LocalDate today;
  final LocalDate weekStart;
  final List<PlanDay> days;
  final Map<String, Recipe> recipesById;
  final ThawReminder? thaw;

  bool get isCurrentWeek => weekStart == startOfWeek(today);
  bool get hasEntries => days.any((PlanDay d) => d.entries.isNotEmpty);

  /// This week's recipe meals, for "Leftovers" in the sheet.
  List<PlanEntry> get recipeEntries => <PlanEntry>[
        for (final PlanDay d in days)
          for (final PlanEntry e in d.entries)
            if (e.kind == PlanKind.recipe) e,
      ];
}

/// Kotlin `startOfWeek`: the Monday on or before [date].
LocalDate startOfWeek(LocalDate date) => date.minusDays(date.dayOfWeek.value - 1);

/// How long from [now] (local) until the next local midnight. DST-safe: the next day's midnight is built by date.
Duration untilMidnight(DateTime now) => DateTime(now.year, now.month, now.day + 1).difference(now);

/// The whole box, sorted off the main thread.
class _BoxView {
  const _BoxView(this.byId, this.mine);

  final Map<String, Recipe> byId;
  final List<Recipe> mine;
}

/// The Plan tab's state holder (Kotlin PlanViewModel). Owned by the Plan screen; [dispose] when it goes. [now] is the
/// clock `today` is read from (tests move it), [random] the fill-my-week shuffle, [work] where search and filters run.
class PlanController {
  PlanController(
    this._cloud,
    RecipeSearchIndex index, {
    DateTime Function()? now,
    KotlinRandom? random,
    LibraryWork? work,
  })  : _index = index,
        _finder = RecipeFinder(index),
        _now = now ?? DateTime.now,
        _random = random ?? KotlinRandom.defaultRandom,
        _work = work ?? runAsOwnEvent {
    _today = LocalDate.fromDateTime(_now());
    _weekStart = startOfWeek(_today);
    state = ValueNotifier<PlanUiState>(PlanUiState(today: _today, weekStart: _weekStart));
    _boxSub = _cloud.data.recipes.observeAll().listen(_onBox);
    _followWeek();
    _followTomorrow();
    _armMidnight();
  }

  final CloudServices _cloud;
  final RecipeSearchIndex _index;
  final RecipeFinder _finder;
  final DateTime Function() _now;
  final KotlinRandom _random;
  final LibraryWork _work;

  late LocalDate _today;
  late LocalDate _weekStart;

  late final ValueNotifier<PlanUiState> state;

  /// The open add-a-course offer, if any (the screen shows it with Add / Not now).
  final ValueNotifier<CourseOffer?> courseOffer = ValueNotifier<CourseOffer?>(null);

  /// "Fill my week" while it is open.
  final ValueNotifier<FillUi?> fill = ValueNotifier<FillUi?>(null);

  /// The add-a-meal picker: My box by title, through the recipe box's own search and filters.
  final ValueNotifier<RecipeSearchResult> picker = ValueNotifier<RecipeSearchResult>(const RecipeSearchResult());

  final StreamController<String> _messages = StreamController<String>();
  final StreamController<FilledWeek> _filled = StreamController<FilledWeek>();

  /// One-off snackbar text (Kotlin: a buffered Channel; held until the screen listens).
  Stream<String> get messages => _messages.stream;

  /// One-off: a week was filled; the screen offers Undo.
  Stream<FilledWeek> get filled => _filled.stream;

  StreamSubscription<List<Recipe>>? _boxSub;
  StreamSubscription<List<PlanEntry>>? _weekSub;
  StreamSubscription<List<PlanEntry>>? _tomorrowSub;
  Timer? _midnight;

  _BoxView? _box;
  final List<Completer<_BoxView>> _boxWaiters = <Completer<_BoxView>>[];
  List<PlanEntry>? _week;
  List<PlanEntry>? _tomorrow;
  RecipeSearchQuery _pickerQuery = const RecipeSearchQuery();
  bool _pickerUsed = false;
  bool _pickerRunning = false;
  bool _pickerDirty = false;
  bool _repeatBusy = false;
  bool _listBusy = false;
  bool _disposed = false;

  void _onBox(List<Recipe> recipes) {
    final List<Recipe> mine = <Recipe>[
      for (final Recipe r in recipes)
        if (r.boxId == myBox) r,
    ]..sort((Recipe a, Recipe b) => a.title.kotlinLowercase().compareTo(b.title.kotlinLowercase()));
    final _BoxView b = _BoxView(<String, Recipe>{for (final Recipe r in recipes) r.id: r}, mine);
    unawaited(_work<void>(() => _index.warm(b.mine)));
    _box = b;
    for (final Completer<_BoxView> w in _boxWaiters) {
      w.complete(b);
    }
    _boxWaiters.clear();
    _emit();
    _schedulePicker();
  }

  Future<_BoxView> _firstBox() {
    final _BoxView? b = _box;
    if (b != null) return Future<_BoxView>.value(b);
    final Completer<_BoxView> c = Completer<_BoxView>();
    _boxWaiters.add(c);
    return c.future;
  }

  void _followWeek() {
    _weekSub?.cancel();
    _week = null;
    final int start = _weekStart.toEpochDay();
    final LocalDate shown = _weekStart;
    _weekSub = _cloud.data.plan.observeRange(start, start + 6).listen((List<PlanEntry> entries) {
      if (_disposed || shown != _weekStart) return;
      _week = entries;
      _emit();
    });
  }

  void _followTomorrow() {
    _tomorrowSub?.cancel();
    _tomorrow = null;
    final int day = _today.plusDays(1).toEpochDay();
    _tomorrowSub = _cloud.data.plan.observeRange(day, day).listen((List<PlanEntry> entries) {
      if (_disposed) return;
      _tomorrow = entries;
      _emit();
    });
  }

  /// Kotlin `combine(weekStart, weekEntries, tomorrowEntries, box)`: a state once all four have a value.
  void _emit() {
    if (_disposed) return;
    final _BoxView? b = _box;
    final List<PlanEntry>? entries = _week;
    final List<PlanEntry>? tomorrow = _tomorrow;
    if (b == null || entries == null || tomorrow == null) return;
    final Map<int, List<PlanEntry>> byDay = <int, List<PlanEntry>>{};
    for (final PlanEntry e in entries) {
      byDay.putIfAbsent(e.epochDay, () => <PlanEntry>[]).add(e);
    }
    state.value = PlanUiState(
      loaded: true,
      today: _today,
      weekStart: _weekStart,
      days: <PlanDay>[
        for (int offset = 0; offset <= 6; offset++)
          () {
            final LocalDate date = _weekStart.plusDays(offset);
            return PlanDay(date, date == _today, byDay[date.toEpochDay()] ?? const <PlanEntry>[]);
          }(),
      ],
      recipesById: b.byId,
      thaw: _thawReminder(tomorrow, b.byId),
    );
  }

  // ---- today rolls over (Fable-pass fix) ---------------------------------------------------------------------------

  void _armMidnight() {
    _midnight?.cancel();
    if (_disposed) return;
    // A second past midnight, so the new day has surely begun on the wall clock.
    _midnight = Timer(untilMidnight(_now()) + const Duration(seconds: 1), () {
      checkToday();
      _armMidnight();
    });
  }

  /// Re-reads the date. A new day moves the highlight and the thaw reminder, and a Plan showing the current week
  /// follows it to the new current week; any other week stays shown.
  @visibleForTesting
  void checkToday() {
    if (_disposed) return;
    final LocalDate now = LocalDate.fromDateTime(_now());
    if (now == _today) return;
    final bool onCurrentWeek = _weekStart == startOfWeek(_today);
    _today = now;
    if (onCurrentWeek && _weekStart != startOfWeek(now)) {
      _weekStart = startOfWeek(now);
      _followWeek();
    }
    _followTomorrow();
    _emit();
  }

  // ---- the picker --------------------------------------------------------------------------------------------------

  void _schedulePicker() {
    if (_disposed || !_pickerUsed) return;
    if (_pickerRunning) {
      _pickerDirty = true;
      return;
    }
    final _BoxView? b = _box;
    if (b == null) return;
    _pickerRunning = true;
    final RecipeSearchQuery q = _pickerQuery;
    _work<RecipeSearchResult>(() => _finder.find(b.mine, q)).then(
      (RecipeSearchResult r) {
        if (_disposed) return;
        picker.value = r;
        _pickerDone();
      },
      onError: (Object _) => _pickerDone(),
    );
  }

  void _pickerDone() {
    _pickerRunning = false;
    if (_pickerDirty) {
      _pickerDirty = false;
      _schedulePicker();
    }
  }

  void _setPicker(RecipeSearchQuery q) {
    _pickerQuery = q;
    _schedulePicker();
  }

  /// A fresh picker: no search, no ticks, no filters.
  void openPicker() {
    _pickerUsed = true;
    _setPicker(const RecipeSearchQuery());
  }

  void setPickerText(String text) => _setPicker(_pickerQuery.copyWith(text: text));
  void togglePicker(RecipeFilter filter) => _setPicker(_pickerQuery.toggle(filter));
  void togglePickerField(SearchField field) => _setPicker(_pickerQuery.toggleField(field));
  void clearPicker() => _setPicker(RecipeSearchQuery(fields: _pickerQuery.fields));

  /// Todd's change (1.0.19): the Filters panel's "Clear all" (the typed search stays).
  void clearPickerFilters() => _setPicker(_pickerQuery.copyWith(filters: const <RecipeFilter>{}));

  // ---- the week ----------------------------------------------------------------------------------------------------

  void _showWeek(LocalDate start) {
    if (start == _weekStart) return;
    _weekStart = start;
    _followWeek();
    // Kotlin: the state follows weekStart at once, with the new week's entries once they arrive.
    _emit();
  }

  void previousWeek() => _showWeek(_weekStart.minusDays(7));
  void nextWeek() => _showWeek(_weekStart.plusDays(7));
  void thisWeek() => _showWeek(startOfWeek(_today));

  void _send(String text) {
    if (!_disposed) _messages.add(text);
  }

  /// Copies last week onto the shown week. The screen confirms first when this week already has meals.
  void repeatLastWeek() {
    final LocalDate start = _weekStart;
    final LocalDate prev = start.minusDays(7);
    if (_repeatBusy) return;
    _repeatBusy = true;
    unawaited(() async {
      try {
        final List<PlanEntry> source = await _cloud.data.plan.range(prev.toEpochDay(), prev.toEpochDay() + 6);
        if (source.isEmpty) {
          _send('Last week has nothing planned to repeat.');
          return;
        }
        await _cloud.data.plan.copyWeek(prev.toEpochDay(), start.toEpochDay());
        _send('Copied ${source.length} meal${_plural(source.length)} from last week.');
      } finally {
        _repeatBusy = false;
      }
    }());
  }

  /// Plans [recipe] on [date] in [slot] (default: the recipe's first course when it is a slot, else Dinner). Placing it
  /// in a slot that is not one of its courses offers to add that course (never automatic).
  void addRecipe(LocalDate date, Recipe recipe, [MealSlot? slot]) {
    final MealSlot s = slot ?? PlanCourses.defaultSlot(recipe);
    _save(PlanEntry(Ids.newId(), date.toEpochDay(), PlanKind.recipe, recipe.title, recipeId: recipe.id, course: s));
    _maybeOffer(recipe, s);
  }

  /// Leftovers go in the same slot as the meal they come from unless [slot] says otherwise.
  void addLeftovers(LocalDate date, PlanEntry from, [MealSlot? slot]) => _save(PlanEntry(
        Ids.newId(),
        date.toEpochDay(),
        PlanKind.leftovers,
        'Leftover ${from.title}',
        recipeId: from.recipeId,
        course: slot ?? from.course ?? MealSlot.defaultSlot,
      ));

  void addNote(LocalDate date, String text, [MealSlot slot = MealSlot.defaultSlot]) {
    final String clean = text.kotlinTrim();
    if (clean.isEmpty) return;
    _save(PlanEntry(Ids.newId(), date.toEpochDay(), PlanKind.note, clean, course: slot));
  }

  /// Moves an entry to another slot of its day. A recipe moved outside its courses gets the same offer as adding.
  void moveTo(PlanEntry entry, MealSlot slot) {
    if (entry.course == slot) return;
    _save(entry.copyWith(course: slot));
    if (entry.kind == PlanKind.recipe) {
      final String? id = entry.recipeId;
      _maybeOffer(id == null ? null : state.value.recipesById[id], slot);
    }
  }

  void _maybeOffer(Recipe? recipe, MealSlot slot) {
    if (recipe == null || !_cloud.courseOffers.shouldOffer(recipe, slot)) return;
    courseOffer.value = CourseOffer(recipe.id, recipe.title, slot);
  }

  /// Add: appends the slot's course to the recipe, keeping the ones it has; saved (and synced) like any recipe edit.
  void acceptCourseOffer() {
    final CourseOffer? offer = courseOffer.value;
    if (offer == null) return;
    courseOffer.value = null;
    unawaited(() async {
      await _cloud.data.recipes.update(offer.recipeId, (Recipe it) => PlanCourses.withCourse(it, offer.slot));
      _send('Added ${offer.slot.course.label} to ${offer.recipeTitle}.');
    }());
  }

  /// Not now: not offered again for this recipe and slot until the app is restarted.
  void declineCourseOffer() {
    final CourseOffer? offer = courseOffer.value;
    if (offer == null) return;
    courseOffer.value = null;
    _cloud.courseOffers.decline(offer.recipeId, offer.slot);
  }

  void setMakesExtra(PlanEntry entry, bool on) => _save(entry.copyWith(makesExtra: on));

  void remove(PlanEntry entry) => unawaited(_cloud.data.plan.delete(entry.id));

  // ---- fill my week ------------------------------------------------------------------------------------------------

  /// Opens "Fill my week", or says why there is nothing to fill.
  void startFill() {
    final LocalDate start = _weekStart;
    final LocalDate now = LocalDate.fromDateTime(_now());
    if (start.plusDays(6).isBefore(now)) {
      _send(pastWeek);
      return;
    }
    unawaited(() async {
      final List<PlanEntry> week = await _weekOf(start);
      final List<int> nights = WeekFill.openNights(start.toEpochDay(), now.toEpochDay(), week);
      final Map<MealSlot, List<int>> open = <MealSlot, List<int>>{
        for (final MealSlot s in MealSlot.values) s: WeekFill.openDays(start.toEpochDay(), now.toEpochDay(), week, s),
      };
      if (_disposed) return;
      if (open.values.every((List<int> d) => d.isEmpty)) {
        _send('Every meal this week is already planned.');
      } else {
        final int percent = await _cloud.data.settings.fillFavoritePercent.first;
        final Set<MealSlot> slots = await _cloud.data.settings.fillSlots.first;
        final bool mixed = await _cloud.data.settings.fillMixed.first;
        if (_disposed) return;
        fill.value = FillUi(start, nights, favoritePercent: percent, openBySlot: open, slots: slots, mixed: mixed);
      }
    }());
  }

  /// Works out the preview for [style]. Nothing is saved.
  void chooseFill(FillStyle style) {
    final FillUi? open = fill.value;
    if (open == null || open.working) return;
    fill.value = open.copyWith(working: true, problem: null);
    unawaited(() async {
      final List<PlanEntry> entries = await _weekOf(open.weekStart);
      final List<Recipe> mine = (await _firstBox()).mine;
      final Map<String, int> cooked = await _cloud.data.recipes.lastCooked();
      final WeekDraft draft = await _work<WeekDraft>(
        () => WeekFill.draft(style, open.nights, mine, entries, cooked, _cloud.data.clock(), random: _random),
      );
      if (_disposed) return;
      final FillUi? now = fill.value;
      if (now == null) return;
      if (now.weekStart != open.weekStart) return; // closed and opened again for another week meanwhile
      fill.value = draft.picks.isEmpty
          ? now.copyWith(working: false, problem: style.none)
          : now.copyWith(working: false, draft: draft);
    }());
  }

  /// Todd's change (1.0.12): the course chips (at least one stays on); remembered.
  void toggleFillSlot(MealSlot slot) {
    final FillUi? open = fill.value;
    if (open == null || open.working) return;
    final Set<MealSlot> next = open.slots.contains(slot) ? (Set<MealSlot>.of(open.slots)..remove(slot)) : <MealSlot>{...open.slots, slot};
    if (next.isEmpty) return;
    fill.value = open.copyWith(slots: next, problem: null);
    unawaited(_cloud.data.settings.setFillSlots(next).then((_) {}, onError: (Object _) {}));
  }

  /// Todd's change (1.0.20): the "Mixed" switch; remembered.
  void setFillMixed(bool on) {
    final FillUi? open = fill.value;
    if (open == null || open.working) return;
    fill.value = open.copyWith(mixed: on, problem: null);
    unawaited(_cloud.data.settings.setFillMixed(on).then((_) {}, onError: (Object _) {}));
  }

  /// Todd's change (1.0.7): the slider's preview ([WeekFill.draftMix]); the position is remembered.
  void chooseFillMix(int favoritePercent) {
    final FillUi? open = fill.value;
    if (open == null || open.working) return;
    fill.value = open.copyWith(working: true, problem: null, favoritePercent: favoritePercent);
    unawaited(_cloud.data.settings.setFillFavoritePercent(favoritePercent).then((_) {}, onError: (Object _) {}));
    unawaited(() async {
      final List<PlanEntry> entries = await _weekOf(open.weekStart);
      final List<Recipe> mine = (await _firstBox()).mine;
      final Map<String, int> cooked = await _cloud.data.recipes.lastCooked();
      final WeekDraft draft = await _work<WeekDraft>(
        () => open.openBySlot.isEmpty
            ? WeekFill.draftMix(favoritePercent, open.nights, mine, entries, cooked, _cloud.data.clock(), random: _random, mixed: open.mixed)
            : WeekFill.draftMixSlots(favoritePercent, <MealSlot, List<int>>{for (final MealSlot s in open.slots) s: open.openBySlot[s] ?? const <int>[]},
                mine, entries, cooked, _cloud.data.clock(), random: _random, mixed: open.mixed),
      );
      if (_disposed) return;
      final FillUi? now = fill.value;
      if (now == null || now.weekStart != open.weekStart) return;
      fill.value = draft.picks.isEmpty
          ? now.copyWith(working: false, problem: draft.style.none)
          : now.copyWith(working: false, draft: draft);
    }());
  }

  void swapFill(int epochDay) {
    final FillUi? f = fill.value;
    if (f != null) fill.value = f.copyWith(draft: f.draft?.swap(epochDay));
  }

  void removeFill(int epochDay) {
    final FillUi? f = fill.value;
    if (f != null) fill.value = f.copyWith(draft: f.draft?.remove(epochDay));
  }

  /// Back to the two choices.
  void backFill() {
    final FillUi? f = fill.value;
    if (f != null) fill.value = f.copyWith(draft: null, problem: null);
  }

  void closeFill() {
    if (!_disposed) fill.value = null;
  }

  /// Saves the preview, into nights that are still empty.
  void saveFill() {
    final FillUi? f = fill.value;
    if (f == null) return;
    final WeekDraft? draft = f.draft;
    if (draft == null) return;
    fill.value = null;
    unawaited(() async {
      final List<PlanEntry> saved = await _cloud.data.plan.addWhereFree(
        <PlanEntry>[
          for (final WeekPick it in draft.picks)
            PlanEntry(Ids.newId(), it.epochDay, PlanKind.recipe, it.recipe.title,
                recipeId: it.recipe.id, course: it.slot),
        ],
        f.weekStart.toEpochDay(),
      );
      if (_disposed) return;
      if (saved.isEmpty) {
        _send('Those nights were filled while you were choosing. Nothing was added.');
      } else {
        _filled.add(FilledWeek(saved, 'Filled ${saved.length} night${_plural(saved.length)}.'));
      }
    }());
  }

  /// Takes back what [saveFill] added, except meals moved or changed since.
  void undoFill(FilledWeek filled) => unawaited(_cloud.data.plan.removeIfUnchanged(filled.entries));

  Future<List<PlanEntry>> _weekOf(LocalDate start) =>
      _cloud.data.plan.range(start.toEpochDay(), start.toEpochDay() + 6);

  /// Adds every recipe meal of the shown week to the grocery list, scaled to its planned servings.
  void makeList(VoidCallback onDone) {
    if (_listBusy) return;
    final PlanUiState s = state.value;
    final int todayDay = LocalDate.fromDateTime(_now()).toEpochDay();
    final bool pastShown = s.days.isNotEmpty && s.days.every((PlanDay d) => d.date.toEpochDay() < todayDay);
    final List<(PlanEntry, Recipe)> shown = <(PlanEntry, Recipe)>[
      for (final PlanEntry e in s.recipeEntries)
        if (!pastShown && e.epochDay >= todayDay && e.recipeId != null && s.recipesById[e.recipeId] != null)
          (e, s.recipesById[e.recipeId]!),
    ];
    _listBusy = true;
    unawaited(() async {
      int added = 0;
      // Todd's feedback (1.0.35, 6YRf): "Make list should work even if plan isn't full". Whatever is planned from
      // today on in the week shown goes on; with nothing left there, the next two weeks' planned meals do (a plan with
      // a few meals here and there, or this week already cooked).
      List<(PlanEntry, Recipe)> meals = shown;
      if (meals.isEmpty) {
        try {
          meals = await _upcomingMeals(todayDay);
        } on Object {
          meals = const <(PlanEntry, Recipe)>[];
        }
      }
      if (meals.isEmpty) {
        _listBusy = false;
        _send(pastShown ? pastWeek : 'Plan a recipe first, then make the list.');
        return;
      }
      try {
        for (final (PlanEntry entry, Recipe recipe) in meals) {
          final int target = entry.servings ?? recipe.servings ?? 1;
          // Each planned meal goes on once: a second Make list adds only what is new since the first.
          if (await _cloud.data.grocery
              .addRecipeOnce(recipe, Scaler.factor(recipe.servings, target), GroceryMerger.planSource(entry.id))) {
            added++;
          }
        }
      } finally {
        _listBusy = false;
      }
      final int already = meals.length - added;
      if (added == 0) {
        _send('Those meals are already on your list.');
      } else if (already > 0) {
        _send('Added $added meal${_plural(added)}. $already ${already == 1 ? 'was' : 'were'} already on your list.');
      }
      if (added > 0 && !_disposed) onDone();
    }());
  }

  /// Planned recipe meals from [todayDay] to two weeks on, with their recipes (own box only).
  Future<List<(PlanEntry, Recipe)>> _upcomingMeals(int todayDay) async {
    final List<(PlanEntry, Recipe)> out = <(PlanEntry, Recipe)>[];
    for (final PlanEntry e in await _cloud.data.plan.range(todayDay, todayDay + 13)) {
      final String? id = e.recipeId;
      if (e.kind != PlanKind.recipe || id == null) continue;
      final Recipe? r = await _cloud.data.recipes.get(id);
      if (r != null) out.add((e, r));
    }
    return out;
  }

  void _save(PlanEntry entry) => unawaited(_cloud.data.plan.upsert(entry));

  ThawReminder? _thawReminder(List<PlanEntry> tomorrow, Map<String, Recipe> byId) {
    final String weekday = _today.plusDays(1).dayOfWeek.fullName;
    for (final PlanEntry entry in tomorrow) {
      if (entry.kind != PlanKind.recipe) continue;
      final String? id = entry.recipeId;
      final Recipe? recipe = id == null ? null : byId[id];
      if (recipe == null) continue;
      final Ingredient? hit = recipe.ingredients.where((Ingredient it) => needsThaw(it.name)).firstOrNull;
      if (hit == null) continue;
      final String lower = hit.name.kotlinLowercase();
      final String name = lower.replaceFirst(_frozenPrefix, '').kotlinTrim();
      return ThawReminder(name.isEmpty ? lower : name, weekday);
    }
    return null;
  }

  static String _plural(int n) => n == 1 ? '' : 's';

  void dispose() {
    _disposed = true;
    _midnight?.cancel();
    _boxSub?.cancel();
    _weekSub?.cancel();
    _tomorrowSub?.cancel();
    unawaited(_messages.close());
    unawaited(_filled.close());
    state.dispose();
    courseOffer.dispose();
    fill.dispose();
    picker.dispose();
  }

  static const String pastWeek = 'That week is in the past.';
  static const List<String> _thawWords = <String>[
    'chicken', 'beef', 'pork', 'turkey', 'shrimp', 'fish', 'salmon', 'sausage', 'frozen', //
  ];

  /// Pantry things that share a word with a meat but never need thawing.
  static const List<String> _notThaw = <String>['broth', 'stock', 'sauce', 'bouillon', 'powder', 'seasoning', 'gravy'];

  /// Kotlin `Regex("^frozen\\s+")`: Java's `\s` is ASCII whitespace only.
  static final RegExp _frozenPrefix = RegExp('^frozen[ \t\n\u000B\f\r]+');

  static bool needsThaw(String ingredientName) {
    final String n = ingredientName.kotlinLowercase();
    return _thawWords.any(n.contains) && !_notThaw.any(n.contains);
  }
}
