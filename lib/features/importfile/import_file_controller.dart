// Port of ui/importfile/ImportFileViewModel.kt.
//
// Dart differences: Kotlin copies and reads the file on Dispatchers.IO. RecipeFileImporter.open is synchronous and its
// session holds open files, so it cannot cross to another isolate; here the copy and the read run as their own event
// on the main isolate, after the constructor (or the tap) has returned, the way Library search runs (HANDOVER "Phase
// 5a" deviation 4). Cancelling is a generation counter checked between steps and by the importer's `cancelled`.
// Kotlin's SavedStateHandle is [ImportSavedState]: a map the screen keeps; process-death restore itself is not wired
// (see HANDOVER "Phase 5c").
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../../data/recipe_photo_files.dart';
import '../../domain/cloud_contracts.dart';
import '../../domain/grocery/store_book.dart';
import '../../domain/model/course.dart';
import '../../domain/model/models.dart';
import '../../importer/file/import_model.dart';
import '../../importer/file/imported_recipe_mapper.dart';
import '../../importer/file/recipe_file_importer.dart';
import '../../importer/learned/learned_format.dart';
import '../../importer/recipekeeper/recipe_keeper_importer.dart';
import '../../importer/recipekeeper/recipe_keeper_mapper.dart';
import '../../importer/recipekeeper/recipe_keeper_photo_matcher.dart';
import '../../services/cloud_services.dart';
import '../../services/importfile/coquina_import.dart';
import '../../services/importfile/file_imports.dart';
import '../../services/importfile/learned_formats.dart';
import '../grocery/grocery_controller.dart' show StoreBookFile;
import 'file_intake.dart';

/// One recipe in the preview. A [duplicate] starts unticked.
@immutable
class ImportRow {
  const ImportRow(this.recipe, this.duplicate, this.tags);

  final ImportedRecipe recipe;
  final ImportDuplicate? duplicate;
  final List<String> tags;

  String get key => recipe.key;
}

/// Counted once. [fresh] = the rows that are not duplicates.
class ImportFacts {
  const ImportFacts({
    required this.inBox,
    required this.inFile,
    required this.fresh,
    required this.photos,
    required this.extraPhotos,
  });

  final int inBox;
  final int inFile;
  final Set<String> fresh;
  final int photos;
  final bool extraPhotos;
}

const PhotoRestorePlan _noRestore = PhotoRestorePlan(<PhotoRestore>[], <String>[]);

/// Kotlin `sealed interface ImportFileState`.
sealed class ImportFileState {
  const ImportFileState();
}

/// No file yet.
final class ImportFileStart extends ImportFileState {
  const ImportFileStart([this.message]);

  final String? message;

  @override
  bool operator ==(Object other) => other is ImportFileStart && other.message == message;

  @override
  int get hashCode => message.hashCode;

  @override
  String toString() => 'Start(message=$message)';
}

/// [found] = recipes read so far; null = still copying.
final class ImportFileReading extends ImportFileState {
  const ImportFileReading(this.found);

  final int? found;

  @override
  bool operator ==(Object other) => other is ImportFileReading && other.found == found;

  @override
  int get hashCode => found.hashCode;
}

final class ImportFileRefused extends ImportFileState {
  const ImportFileRefused(this.message, this.detail, this.canTreatAsText, {this.chosen = false, this.canLearn = false});

  final String message;
  final String? detail;
  final bool canTreatAsText;
  final bool chosen;

  /// Todd's change (1.0.11): a readable file no reader knows: advanced features can work its format out once.
  final bool canLearn;
}

final class ImportFilePreview extends ImportFileState {
  const ImportFilePreview({
    required this.headline,
    required this.unsure,
    required this.testedNote,
    required this.format,
    required this.rows,
    required this.checked,
    required this.open,
    required this.warnings,
    required this.skipped,
    required this.alternatives,
    required this.chosen,
    required this.facts,
    this.restore = _noRestore,
    this.restoring = false,
    this.restored,
    this.restoreFailed = const <String>[],
  });

  final String headline;
  final bool unsure;

  /// "Not tested with a real export yet", or null.
  final String? testedNote;
  final ImportFormat format;
  final List<ImportRow> rows;
  final Set<String> checked;
  final Set<String> open;
  final List<String> warnings;
  final List<SkippedRecipe> skipped;

  /// Other ways to read the same file.
  final List<ImportFormat> alternatives;

  /// It was read as something the person chose.
  final bool chosen;
  final ImportFacts facts;

  /// Recipe Keeper: recipes in the box whose photo is missing and is in this file.
  final PhotoRestorePlan restore;
  final bool restoring;
  final int? restored;
  final List<String> restoreFailed;

  Set<String> get fresh => facts.fresh;

  ImportFilePreview copyWith({
    Set<String>? checked,
    Set<String>? open,
    PhotoRestorePlan? restore,
    bool? restoring,
    int? restored,
    List<String>? restoreFailed,
  }) =>
      ImportFilePreview(
        headline: headline,
        unsure: unsure,
        testedNote: testedNote,
        format: format,
        rows: rows,
        checked: checked ?? this.checked,
        open: open ?? this.open,
        warnings: warnings,
        skipped: skipped,
        alternatives: alternatives,
        chosen: chosen,
        facts: facts,
        restore: restore ?? this.restore,
        restoring: restoring ?? this.restoring,
        restored: restored ?? this.restored,
        restoreFailed: restoreFailed ?? this.restoreFailed,
      );
}

/// Confirmed: FileImports has it from here (its `run`).
final class ImportFileHandedOver extends ImportFileState {
  const ImportFileHandedOver();

  @override
  bool operator ==(Object other) => other is ImportFileHandedOver;

  @override
  int get hashCode => 0x48616e64;
}

/// Kotlin's SavedStateHandle for this screen: a small map. A key set to null still "exists" (Kotlin `contains`).
typedef ImportSavedState = Map<String, Object?>;

class _Cancelled implements Exception {}

/// One file: copied into private storage, recognised by content, shown, and (only when confirmed) handed to
/// [FileImports]. Nothing is written to the box here, except photos put back on request (Recipe Keeper). With the same
/// [saved] map a new controller reads the file again and puts the ticks back (Kotlin: after process death).
class ImportFileController {
  ImportFileController(
    this._cloud, {
    required this._cacheDir,
    required this._filesDir,
    ImportSavedState? saved,
    String? initialUri,
    RecipeFileImporter? importer,
    LearnedFormatBook? learned,
    StoreBookFile? stores,
  })  : saved = saved ?? <String, Object?>{},
        _importer = importer ?? RecipeFileImporter(),
        _stores = stores, // ignore: prefer_initializing_formals
        _learned = learned { // ignore: prefer_initializing_formals
    unawaited(_cloud.fileImports.load().then((_) {}, onError: (Object _) {}));
    if (!this.saved.containsKey(_uriKey)) _uri = initialUri;
    final String? u = _uri;
    // Confirmed before the app was closed: whatever came of that is in the history, not a second import.
    if (u != null && this.saved[_handedKey] != true) {
      final Object? t = this.saved[_treatAsKey];
      _read(u, t is String ? ImportFormat.fromWire(t) : null);
    }
  }

  final CloudServices _cloud;
  final Directory _cacheDir;
  final Directory _filesDir;
  final RecipeFileImporter _importer;

  /// Todd's change (1.0.11): formats learned before (this phone's and everyone's), tried after the built-in readers.
  final LearnedFormatBook? _learned;

  /// Todd's change (1.0.15): a Coquina export's stores are added to this phone's.
  final StoreBookFile? _stores;

  /// Learned formats read files up to this size (they read the whole text at once).
  static const int learnedMaxBytes = 8 << 20;

  /// What survives the controller (Kotlin SavedStateHandle).
  final ImportSavedState saved;

  final ValueNotifier<ImportFileState> state = ValueNotifier<ImportFileState>(const ImportFileStart());

  ImportFileCopy? _copy;
  ImportSession? _session;
  int _job = 0;
  bool _disposed = false;

  String? get _uri => saved[_uriKey] as String?;
  set _uri(String? v) => saved[_uriKey] = v;

  void _set(ImportFileState s) {
    if (!_disposed) state.value = s;
  }

  void pick(String newUri) {
    _discard(newUri);
    saved[_handedKey] = false;
    _forgetTicks();
    _uri = newUri;
    _read(newUri, null);
  }

  /// Reads the same file again as [format]; null = work it out again.
  void treatAs(ImportFormat? format) {
    final String? u = _uri;
    if (u == null) return;
    _forgetTicks();
    _closeSession();
    _read(u, format);
  }

  void _read(String u, ImportFormat? format) {
    saved[_treatAsKey] = format?.wire;
    _set(const ImportFileReading(null));
    final int me = ++_job;
    unawaited(_readJob(u, format, () => !_disposed && _job == me));
  }

  Future<void> _readJob(String u, ImportFormat? format, bool Function() active) async {
    ImportSession? opened;
    ImportFileCopy? mine = _copy;
    try {
      // Kotlin: launched; the caller (constructor, tap) returns first.
      await Future<void>.delayed(Duration.zero);
      if (!active()) throw _Cancelled();
      ImportFileState? next;
      ImportFileCopy? c = mine;
      if (c == null) {
        switch (FileIntake.copy(_cacheDir, u, cancelled: () => !active())) {
          case CopiedOk(:final ImportFileCopy copy):
            c = mine = copy;
          case CopiedTooBig():
            next = ImportFileRefused(RefusalReason.tooBig.message, null, false);
          case CopiedFailed():
            next = const ImportFileStart(gone);
          case CopiedCancelled():
            throw _Cancelled();
        }
      }
      if (next == null) {
        FileIntake.sweep(_cacheDir);
        if (!active()) throw _Cancelled();
        final ImportOutcome outcome = _importer.open(
          c!.file,
          c.displayName,
          c.workDir,
          treatAs: format,
          cancelled: () => !active(),
          onProgress: (int n) {
            if (!active()) return;
            if (state.value is ImportFileReading) _set(ImportFileReading(n));
          },
        );
        switch (outcome) {
          case ImportOutcomeReady(:final ImportSession session):
            opened = session;
            next = await _preview(session, format != null, active);
          case ImportOutcomeRefused():
            // Todd's change (1.0.11): before saying no, a format learned before may read it.
            final (ImportSession, String)? learned = format == null ? await _tryLearned(c, outcome, active) : null;
            if (learned != null) {
              opened = learned.$1;
              next = await _preview(learned.$1, false, active, learnedName: learned.$2);
            } else {
              next = ImportFileRefused(outcome.message, outcome.detail, outcome.canTreatAsText,
                  chosen: format != null, canLearn: format == null && _learnable(outcome) && _learned != null);
            }
          case ImportOutcomeCancelled():
            throw _Cancelled();
        }
      }
      if (!active()) throw _Cancelled();
      _copy = mine;
      _session = opened;
      opened = null;
      mine = null;
      _set(next);
    } on _Cancelled {
      // nothing was written
    } on Object {
      // The importer never throws; the box or the file system might.
      if (active()) _set(const ImportFileStart(gone));
    } finally {
      final ImportSession? s = opened;
      final ImportFileCopy? c = mine;
      if (s != null || c != null) {
        if (c != null && identical(_copy, c)) _copy = null;
        s?.close();
        c?.release();
      }
    }
  }

  static const Set<RefusalReason> _learnableReasons = <RefusalReason>{RefusalReason.unknown, RefusalReason.noRecipes};

  bool _learnable(ImportOutcomeRefused o) => o.canTreatAsText && _learnableReasons.contains(o.reason);

  /// The file's text, or null when it is too big or not text.
  static Future<String?> _textOf(File f) async {
    try {
      if (await f.length() > learnedMaxBytes) return null;
      String t = utf8.decode(await f.readAsBytes(), allowMalformed: true);
      if (t.startsWith('\uFEFF')) t = t.substring(1);
      return t;
    } on Object {
      return null;
    }
  }

  /// A learned format (or [fresh], just learned) reads the file; its recipes go through the built-in schema.org reader
  /// so the preview, duplicates and import are the usual ones. Null = no learned format reads it.
  Future<(ImportSession, String)?> _tryLearned(ImportFileCopy c, ImportOutcomeRefused o, bool Function() active,
      {LearnedFormat? fresh}) async {
    final LearnedFormatBook? book = _learned;
    if (book == null || (fresh == null && !_learnable(o))) return null;
    final String? text = await _textOf(c.file);
    if (text == null || !active()) return null;
    final LearnedFormat? m = fresh ?? await book.match(c.displayName, text);
    if (m == null) return null;
    final List<LearnedRecipe> got = await readLearnedBounded(m, text);
    if (got.isEmpty || !active()) return null;
    final File json = File('${c.workDir.path}${Platform.pathSeparator}learned-${DateTime.now().microsecondsSinceEpoch}.json');
    await c.workDir.create(recursive: true);
    await json.writeAsString(LearnedFormat.schemaOrgFile(got));
    final ImportOutcome again = _importer.open(json, '${c.displayName}.json', c.workDir,
        treatAs: ImportFormat.schemaOrg, cancelled: () => !active());
    return again is ImportOutcomeReady ? (again.session, m.formatName) : null;
  }

  /// Todd's change (1.0.11): "Work it out with advanced features". The answer is a mapping, checked here against the
  /// recipes advanced features found; kept (on this phone and for everyone) only when it reads them the same way.
  void learn() {
    final ImportFileState s = state.value;
    final ImportFileCopy? c = _copy;
    if (s is! ImportFileRefused || c == null) return;
    _set(const ImportFileReading(null));
    final int me = ++_job;
    unawaited(_learnJob(c, s, () => !_disposed && _job == me));
  }

  static const String learnFailed =
      "Couldn't work out this file's layout. Try exporting it another way (JSON or CSV), or read it as plain text.";

  Future<void> _learnJob(ImportFileCopy c, ImportFileRefused was, bool Function() active) async {
    ImportSession? opened;
    try {
      final String? text = await _textOf(c.file);
      if (text == null) return _set(ImportFileRefused(learnFailed, null, was.canTreatAsText));
      final String payload = jsonEncode(<String, Object?>{
        'fileName': c.displayName,
        'sample': text.length > 30000 ? text.substring(0, 30000) : text,
      });
      final AiResult r = await _cloud.aiGateway.ask(AiKind.learnFormat, payload);
      if (!active()) return;
      switch (r) {
        case AiResultLimitReached(:final String message):
          return _set(ImportFileRefused(message, null, was.canTreatAsText));
        case AiResultError(:final String message):
          return _set(ImportFileRefused(message, null, was.canTreatAsText, canLearn: true));
        case AiResultOk(text: final String answerText):
          Object? answer;
          try {
            answer = jsonDecode(answerText);
          } on Object {
            answer = null;
          }
          final LearnedFormat? m = LearnedFormat.fromJson(answer);
          final List<LearnedRecipe> expected = LearnedFormat.answerRecipes(answer);
          final List<LearnedRecipe> read = m == null ? const <LearnedRecipe>[] : await readLearnedBounded(m, text);
          if (m == null || !LearnedFormat.agrees(read, expected)) {
            return _set(ImportFileRefused(learnFailed, null, was.canTreatAsText));
          }
          await _learned?.keep(m);
          final (ImportSession, String)? got =
              await _tryLearned(c, const ImportOutcomeRefused(RefusalReason.unknown), active, fresh: m);
          if (!active()) {
            got?.$1.close();
            return;
          }
          if (got == null) return _set(ImportFileRefused(learnFailed, null, was.canTreatAsText));
          opened = got.$1;
          final ImportFileState next = await _preview(got.$1, false, active, learnedName: got.$2);
          if (!active()) return;
          _session = opened;
          opened = null;
          _set(next);
      }
    } on Object {
      if (active()) _set(ImportFileRefused(learnFailed, null, was.canTreatAsText));
    } finally {
      opened?.close();
    }
  }

  Future<ImportFileState> _preview(ImportSession s, bool chosen, bool Function() active, {String? learnedName}) async {
    final List<Recipe> box = await _cloud.data.recipes.all();
    if (!active()) throw _Cancelled();
    final Map<String, ImportDuplicate> dups = ImportDuplicates.find(s.recipes, box, () {
      if (!active()) throw _Cancelled();
    });
    final List<ImportRow> rows = <ImportRow>[
      for (final ImportedRecipe r in s.recipes)
        ImportRow(
          r,
          dups[r.key],
          r.recipeKeeper != null
              ? <String>[
                  for (final Course c in RecipeKeeperMapper.coursesOf(r.recipeKeeper!)) c.label,
                  ...RecipeKeeperMapper.tagsOf(r.recipeKeeper!),
                ]
              : r.tags,
        ),
    ];
    final List<RecipeKeeperRecipe> rks = <RecipeKeeperRecipe>[
      for (final ImportedRecipe r in s.recipes)
        if (r.recipeKeeper != null) r.recipeKeeper!,
    ];
    final Set<String> fresh = <String>{
      for (final ImportRow it in rows)
        if (it.duplicate == null) it.key,
    };
    final Set<String> start = Set<String>.of(fresh);
    // Two lists, not "changed": a recipe that became a duplicate meanwhile must not be ticked because it was unticked
    // before.
    final Object? unticked = saved[_untickedKey];
    if (unticked is List<String>) start.removeAll(unticked);
    final Object? ticked = saved[_tickedKey];
    if (ticked is List<String>) {
      final Set<String> t = ticked.toSet();
      for (final ImportRow it in rows) {
        if (t.contains(it.key)) start.add(it.key);
      }
    }
    String? tested = s.format.testedNote;
    if (tested == null) {
      for (final ImportedRecipe r in s.recipes) {
        tested = r.format.testedNote;
        if (tested != null) break;
      }
    }
    final List<ImportFormat> alternatives = <ImportFormat>[];
    for (final ImportFormat f in <ImportFormat>[
      ...s.alternatives,
      if (s.certainty == Certainty.unsure && !chosen) ImportFormat.plainText,
    ]) {
      if (f != s.format && !alternatives.contains(f)) alternatives.add(f);
    }
    final String n = s.recipes.length == 1 ? '1 recipe' : '${s.recipes.length} recipes';
    return ImportFilePreview(
      // Todd's change (1.0.11): "Recognized as <format> (learned)".
      headline: learnedName != null ? 'Recognized as $learnedName (learned), $n' : s.headline,
      unsure: learnedName == null && s.certainty == Certainty.unsure,
      testedNote: tested,
      format: s.format,
      rows: rows,
      checked: start,
      // A guess is shown in full: it can't be judged by its name.
      open: <String>{
        for (final ImportRow it in rows)
          if (it.recipe.needsReview) it.key,
      },
      warnings: s.warnings,
      skipped: s.skipped,
      alternatives: learnedName != null ? const <ImportFormat>[] : alternatives,
      chosen: chosen,
      facts: ImportFacts(
        inBox: rows.where((ImportRow it) => it.duplicate is ImportDuplicateInBox).length,
        inFile: rows.where((ImportRow it) => it.duplicate is ImportDuplicateInFile).length,
        fresh: fresh,
        photos: s.photoCount,
        extraPhotos: rows.any((ImportRow it) => it.recipe.photos.length > 1),
      ),
      restore: rks.isEmpty ? _noRestore : RecipeKeeperPhotoMatcher.plan(rks, box),
    );
  }

  /// Stops reading; nothing was written.
  void cancelReading() {
    _job++;
    _discard();
    _uri = null;
    _set(const ImportFileStart());
  }

  void toggle(String key) =>
      _check((ImportFilePreview s) => s.checked.contains(key) ? (Set<String>.of(s.checked)..remove(key)) : <String>{...s.checked, key});

  /// Duplicates are only ever ticked one by one.
  void selectNew() => _check((ImportFilePreview s) => Set<String>.of(s.fresh));
  void selectNone() => _check((ImportFilePreview s) => <String>{});

  void _check(Set<String> Function(ImportFilePreview) change) {
    final ImportFileState now = state.value;
    if (now is ImportFilePreview && !now.restoring) _set(now.copyWith(checked: change(now)));
    final ImportFileState after = state.value;
    if (after is ImportFilePreview) {
      final List<String> ticked = after.checked.difference(after.fresh).toList();
      final List<String> unticked = after.fresh.difference(after.checked).toList();
      final bool small = ticked.length + unticked.length <= _maxSavedTicks;
      saved[_tickedKey] = small ? ticked : null;
      saved[_untickedKey] = small ? unticked : null;
    }
  }

  void _forgetTicks() {
    saved[_tickedKey] = null;
    saved[_untickedKey] = null;
  }

  void toggleOpen(String key) {
    final ImportFileState s = state.value;
    if (s is ImportFilePreview) {
      _set(s.copyWith(open: s.open.contains(key) ? (Set<String>.of(s.open)..remove(key)) : <String>{...s.open, key}));
    }
  }

  void importChecked() {
    final ImportFileState now = state.value;
    if (now is! ImportFilePreview) return;
    final ImportSession? open = _session;
    if (open == null) return;
    final ImportFileCopy? c = _copy;
    final List<ImportRow> picked = <ImportRow>[
      for (final ImportRow it in now.rows)
        if (now.checked.contains(it.key)) it,
    ];
    if (now.restoring || picked.isEmpty) return;
    final List<ImportedRecipe> recipes = <ImportedRecipe>[for (final ImportRow it in picked) it.recipe];
    final bool started = _cloud.fileImports.start(
      ImportRequest(
        open,
        recipes,
        now.rows.length - picked.length,
        FileImports.label(now.format, picked.length),
        onFinished: () => c?.release(),
        afterSave: now.format == ImportFormat.coquina ? (Map<String, String> ids) => _coquinaAfter(open, now, recipes, ids) : null,
      ),
    );
    if (!started) return;
    _session = null;
    _copy = null;
    saved[_handedKey] = true;
    _set(const ImportFileHandedOver());
  }

  /// Todd's change (1.0.15): a Coquina export's cooks, plan, pantry, grocery list and stores, once its recipes are in.
  Future<void> _coquinaAfter(ImportSession open, ImportFilePreview now, List<ImportedRecipe> picked, Map<String, String> ids) {
    final StoreBookFile? stores = _stores;
    return CoquinaImport.apply(
      data: _cloud.data,
      filesDir: _filesDir,
      session: open,
      picked: picked,
      idsByKey: ids,
      alreadyHere: <String, String>{
        for (final ImportRow r in now.rows)
          if (r.recipe.coquina != null && r.duplicate is ImportDuplicateInBox && !ids.containsKey(r.key))
            r.recipe.coquina!.recipe.id: (r.duplicate! as ImportDuplicateInBox).recipe.id,
      },
      mergeStores: stores == null
          ? null
          : (Map<String, Object?> json) => stores.update((StoreBook b) {
                final StoreBook other = StoreBook.fromJson(json['book']);
                return b.stores.isEmpty ? other : b.withNames(other.stores);
              }),
    );
  }

  /// Recipe Keeper: the file's photos go back onto recipes that lost theirs; nothing else about them changes.
  Future<void> restorePhotos() async {
    final ImportFileState now = state.value;
    if (now is! ImportFilePreview) return;
    final ImportSession? open = _session;
    if (open == null) return;
    if (now.restoring || now.restore.matches.isEmpty) return;
    _set(now.copyWith(restoring: true));
    int restored = 0;
    final List<String> failed = <String>[];
    // One photo at a time to its end, so leaving never strands a file (Kotlin: NonCancellable).
    for (final PhotoRestore m in now.restore.matches) {
      File? file;
      try {
        final Uint8List? bytes = open.photoBytesOf(m.from);
        file = bytes == null ? null : RecipePhotoFiles.write(_filesDir, bytes);
        if (file == null) {
          failed.add(m.recipe.title);
        } else if (await _cloud.data.recipes.restorePhoto(m.recipe.id, file.absolute.path)) {
          restored++;
        } else {
          file.deleteSync();
        }
      } on Object {
        try {
          if (file != null && file.existsSync()) file.deleteSync();
        } on Object {
          // File.delete() returns false
        }
        failed.add(m.recipe.title);
      }
    }
    final PhotoRestorePlan left = RecipeKeeperPhotoMatcher.plan(
      <RecipeKeeperRecipe>[
        for (final ImportRow r in now.rows)
          if (r.recipe.recipeKeeper != null) r.recipe.recipeKeeper!,
      ],
      await _cloud.data.recipes.all(),
    );
    if (_disposed) return;
    final ImportFileState after = state.value;
    if (after is ImportFilePreview) {
      _set(after.copyWith(restoring: false, restored: (after.restored ?? 0) + restored, restoreFailed: failed, restore: left));
    }
  }

  /// Small LRU so a long list never holds every photo at once.
  final LinkedHashMap<String, Uint8List?> _thumbs = LinkedHashMap<String, Uint8List?>();

  /// The first photo's bytes, per visible row. Null = nothing to show (letter tile).
  Future<Uint8List?> thumbnail(ImportedRecipe r) async {
    final ImportedPhoto? photo = r.photos.firstOrNull;
    if (photo == null) return null;
    if (_thumbs.containsKey(r.key)) {
      final Uint8List? hit = _thumbs.remove(r.key);
      _thumbs[r.key] = hit;
      return hit;
    }
    final ImportSession? open = _session;
    if (open == null) return null;
    final Uint8List? bytes = open.photoBytes(photo);
    _thumbs[r.key] = bytes;
    while (_thumbs.length > _thumbCache) {
      _thumbs.remove(_thumbs.keys.first);
    }
    return bytes;
  }

  void _closeSession() {
    final ImportSession? s = _session;
    if (s == null) return;
    _session = null;
    _thumbs.clear();
    s.close();
  }

  /// Drops the preview and the copy: nothing was written.
  void _discard([String? next]) {
    _job++;
    final ImportSession? s = _session;
    final ImportFileCopy? c = _copy;
    _session = null;
    _copy = null;
    _thumbs.clear();
    s?.close();
    c?.release();
  }

  /// Kotlin `onCleared`.
  void dispose() {
    _discard();
    _disposed = true;
    state.dispose();
  }

  static const String _uriKey = 'import.uri';
  static const String _treatAsKey = 'import.treatAs';

  /// Duplicates the person ticked, and new ones they unticked.
  static const String _tickedKey = 'import.ticked';
  static const String _untickedKey = 'import.unticked';
  static const String _handedKey = 'import.handed';

  /// Saved state has to stay small; past this the ticks start over after the app was closed.
  static const int _maxSavedTicks = 500;
  static const int _thumbCache = 40;
  static const String gone = "We couldn't open that file. It may have been moved or deleted. Choose it again.";
}

/// Off the main isolate: [m] reads [text], for at most [limit]. Security review (1.0.38): a shared format is written by
/// someone else, and a pattern in it that backtracks forever would otherwise keep the import (and the phone's CPU)
/// busy until the app is killed. Past [limit] the reading isolate is killed and nothing is read (the import falls back
/// to its usual "couldn't read this" path).
Future<List<LearnedRecipe>> readLearnedBounded(LearnedFormat m, String text,
    {Duration limit = const Duration(seconds: 20)}) async {
  final ReceivePort port = ReceivePort();
  Isolate? isolate;
  try {
    isolate = await Isolate.spawn<(SendPort, LearnedFormat, String)>(_readLearnedEntry, (port.sendPort, m, text),
        onExit: port.sendPort, onError: port.sendPort);
    final Object? got = await port.first.timeout(limit);
    return got is List<LearnedRecipe> ? got : const <LearnedRecipe>[];
  } on Object {
    return const <LearnedRecipe>[];
  } finally {
    isolate?.kill(priority: Isolate.immediate);
    port.close();
  }
}

void _readLearnedEntry((SendPort, LearnedFormat, String) a) {
  List<LearnedRecipe> out;
  try {
    out = a.$2.read(a.$3);
  } on Object {
    out = const <LearnedRecipe>[];
  }
  Isolate.exit(a.$1, out);
}
