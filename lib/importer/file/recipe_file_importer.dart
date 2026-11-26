// Port of importer/file/RecipeFileImporter.kt: opens any file, works out what it is from its CONTENT (the name only
// chooses words in a refusal), and reads the recipes.
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import '../../domain/kotlin_compat.dart';
import 'coquina_box.dart';
import 'html_formats.dart';
import 'import_model.dart';
import 'java_io.dart';
import 'json_formats.dart';
import 'json_pull.dart';
import 'mealie_backup.dart';
import 'photos.dart';
import 'plan_to_eat.dart';
import 'recipe_builder.dart';
import 'safe_text.dart';
import 'safe_zip.dart';
import 'safety.dart';
import 'text_formats.dart';
import 'xml_formats.dart';

final class _Candidate {
  _Candidate(this.format, this.read, {this.unsure = false});

  final ImportFormat format;
  final bool unsure;
  final ImportFormat? Function(Sink) read;
}

/// Kotlin `RecipeFileImporter`.
///
/// Blocking: call it off the main isolate. Never throws, never touches the network, writes only inside a private
/// folder it makes under `workDir` and deletes with the session. Candidates are tried in a fixed order; one that
/// yields no recipes hands over to the next, so an empty match never hides the right one.
final class RecipeFileImporter {
  RecipeFileImporter([this._limits = const ImportLimits()]);

  final ImportLimits _limits;

  static const Set<RefusalReason> _textual = <RefusalReason>{
    RefusalReason.noRecipes,
    RefusalReason.unknown,
    RefusalReason.damaged,
    RefusalReason.mastercookMac,
  };

  /// [file] a private copy ([ImportCopy]); it must stay in place until the session is closed. [displayName] the picked
  /// file's name, only for wording. [treatAs] read it as this instead of detecting (from [ImportSession.alternatives],
  /// or [ImportFormat.plainText]). [onProgress] recipes read so far; called on the calling isolate.
  ImportOutcome open(
    File file,
    String displayName,
    Directory workDir, {
    ImportFormat? treatAs,
    bool Function()? cancelled,
    void Function(int)? onProgress,
  }) {
    final Staging staging = Staging(workDir, _limits);
    final _Run run = _Run(this, file, displayName, staging, treatAs, cancelled ?? () => false, onProgress ?? (_) {});
    bool keep = false;
    try {
      final ImportOutcome o = run.go();
      keep = o is ImportOutcomeReady;
      return o;
    } on ImportCancelled {
      return const ImportOutcomeCancelled();
    } on ImportRefused catch (e) {
      return ImportOutcomeRefused(e.reason, e.detail, run.readableText && _textual.contains(e.reason));
    } on StopReading catch (e) {
      return ImportOutcomeRefused(RefusalReason.limit, e.why);
    } on ItemRejected catch (e) {
      return ImportOutcomeRefused(RefusalReason.limit, e.message);
    } on StackOverflowError {
      return const ImportOutcomeRefused(RefusalReason.limit);
    } on OutOfMemoryError {
      // The limits are there so this never happens; if a small phone proves them wrong, say so instead of crashing.
      return const ImportOutcomeRefused(RefusalReason.limit, 'memory');
    } on Object {
      // IOException, RuntimeException
      return const ImportOutcomeRefused(RefusalReason.damaged);
    } finally {
      if (!keep) run.discard();
    }
  }
}

final class _Run {
  _Run(RecipeFileImporter owner, this._file, this._name, this._staging, this._treatAs, bool Function() cancelled,
      void Function(int) onProgress)
      : _limits = owner._limits,
        _budget = Budget(owner._limits, cancelled) {
    _ctx = Ctx(_limits, _budget, _staging, onProgress);
    _ext = _name.substringAfterLast('.', '').kotlinLowercase();
  }

  final File _file;
  final String _name;
  final Staging _staging;
  final ImportFormat? _treatAs;
  final ImportLimits _limits;
  final Budget _budget;
  late final Ctx _ctx;
  SafeZip? _zip;
  bool readableText = false;
  final List<String> _fileWarnings = <String>[];

  /// Files of a zip that could not even be looked at: they stand in for nothing, so they are named.
  final LinkedHashMap<String, String> _unread = LinkedHashMap<String, String>();
  ImportRefused? _unsafe;
  late final String _ext;

  static const String _damagedFile = 'The file is damaged.';

  void discard() {
    try {
      _zip?.close();
    } on Object {
      // runCatching
    }
    try {
      _staging.close();
    } on Object {
      // runCatching
    }
  }

  ImportOutcome go() {
    _budget.check();
    if (!_file.existsSync() || FileSystemEntity.typeSync(_file.path) != FileSystemEntityType.file) {
      throw const ImportRefused(RefusalReason.damaged);
    }
    final int length = _file.lengthSync();
    if (length == 0) throw const ImportRefused(RefusalReason.empty);
    if (length > _limits.maxFileBytes) throw const ImportRefused(RefusalReason.tooBig);
    final Uint8List head = useStream(FileInputStream(_file), (InputStream it) => SafeZip.readUpTo(it, 64));
    _refuseKnown(head);
    final List<_Candidate> found;
    if (_isZip(head)) {
      _zip = SafeZip.openFile(_file, _budget, _limits);
      // Todd's change (1.0.15): Coquina's own export is read natively, by its manifest (whatever the file is called).
      if (_treatAs == null || _treatAs == ImportFormat.coquina) {
        final Map<String, Object?>? manifest = CoquinaBoxReader.manifestOf(_zip!);
        if (manifest != null) return ImportOutcomeReady(CoquinaBoxReader.read(_zip!, manifest, _staging, _limits));
        if (_ext == CoquinaBox.extension) throw const ImportRefused(RefusalReason.damaged);
      }
      found = _zipCandidates(_zip!);
    } else if (_ext == CoquinaBox.extension) {
      // Named .coquina but not a zip at all: cut short or damaged.
      throw const ImportRefused(RefusalReason.damaged);
    } else if (_isGzip(head)) {
      found = _gzipCandidates();
    } else {
      found = _textCandidates(TextSource(_raw), null);
    }
    return _choose(found);
  }

  InputStream _raw() => BudgetStream(FileInputStream(_file), _budget, _limits, _limits.maxFileBytes);

  ImportOutcome _choose(List<_Candidate> all) {
    final ImportFormat? treatAs = _treatAs;
    final List<_Candidate> picked = treatAs == null
        ? all
        : all.where((_Candidate it) => it.format == treatAs || _sameFamily(it.format, treatAs)).toList();
    ImportRefused? why;
    bool damaged = false;
    List<SkippedRecipe> skipped = const <SkippedRecipe>[];
    for (int i = 0; i < picked.length; i++) {
      final _Candidate c = picked[i];
      final Sink sink = Sink(_ctx);
      ImportFormat? format;
      bool stopped = false;
      try {
        format = c.read(sink);
      } on StopReading catch (e) {
        if (sink.recipes.isEmpty) throw ImportRefused(RefusalReason.limit, e.why);
        sink.warn(e.why);
        stopped = true;
      } on ImportRefused catch (e) {
        // A limit or an unsafe file is an answer for the whole file. Damage may only mean "not this format".
        if (e.reason != RefusalReason.damaged) rethrow;
        if (sink.recipes.isNotEmpty) {
          sink.warn('The file is damaged after recipe ${sink.recipes.length}, so anything later is missing.');
          stopped = true;
        } else if (c.unsure) {
          rethrow;
        } else {
          why ??= e;
        }
      } on ImportControl {
        rethrow;
      } on ItemRejected catch (e) {
        throw ImportRefused(RefusalReason.limit, e.message);
      } on IOException catch (e) {
        if (sink.recipes.isNotEmpty) {
          sink.warn('The file is damaged after recipe ${sink.recipes.length}, so anything later is missing.');
        }
        damaged = damaged || e is! JsonDamaged;
        stopped = sink.recipes.isNotEmpty;
      }
      if (sink.recipes.isEmpty) {
        if (skipped.isEmpty) skipped = sink.skipped;
        _staging.dropBlobs();
        continue;
      }
      final ImportFormat f = format ?? (stopped ? sink.recipes.first.format : c.format);
      final bool unsure = c.unsure || f == ImportFormat.webPage || f == ImportFormat.plainText;
      final Set<String> sinkSkippedNames = sink.skipped.map((SkippedRecipe it) => it.name).toSet();
      return ImportOutcomeReady(
        ImportSession(
          format: f,
          certainty: unsure && treatAs == null ? Certainty.unsure : Certainty.sure,
          recipes: List<ImportedRecipe>.unmodifiable(sink.recipes),
          warnings: List<String>.unmodifiable(<String>[..._fileWarnings, ...sink.warnings]),
          skipped: List<SkippedRecipe>.unmodifiable(<SkippedRecipe>[
            ...sink.skipped,
            for (final MapEntry<String, String> e in _unread.entries)
              if (!sinkSkippedNames.contains(e.key)) SkippedRecipe(e.key, e.value),
          ]),
          alternatives: treatAs != null
              ? const <ImportFormat>[]
              : LinkedHashSet<ImportFormat>.of(picked
                      .skip(i + 1)
                      .where((_Candidate it) => !it.unsure || it.format == ImportFormat.plainText)
                      .map((_Candidate it) => it.format))
                  .where((ImportFormat it) => it != f && !_sameFamily(it, f))
                  .toList(),
          zip: _zip,
          staging: _staging,
          limits: _limits,
          chosen: treatAs != null,
        ),
      );
    }
    final ImportRefused? unsafe = _unsafe;
    if (unsafe != null) throw unsafe;
    if (why != null) throw why;
    // Recognised, but every recipe in it was unreadable: say the first reason.
    final SkippedRecipe? first = skipped.firstOrNull;
    if (first != null) throw ImportRefused(RefusalReason.noRecipes, '${skipped.length} left out. ${first.reason}');
    if (damaged) throw const ImportRefused(RefusalReason.damaged);
    throw ImportRefused(all.any((_Candidate it) => !it.unsure) ? RefusalReason.noRecipes : _unknownReason());
  }

  static bool _sameFamily(ImportFormat a, ImportFormat b) {
    const Set<ImportFormat> json = <ImportFormat>{ImportFormat.schemaOrg, ImportFormat.recipeSage, ImportFormat.webPage};
    return a == b || (json.contains(a) && json.contains(b));
  }

  // ---- what it cannot be --------------------------------------------------------------------------------

  static bool _isZip(Uint8List h) => h.length > 4 && h[0] == 0x50 && h[1] == 0x4B && (h[2] == 3 || h[2] == 5 || h[2] == 7);

  static bool _isGzip(Uint8List h) => h.length > 2 && h[0] == 0x1F && h[1] == 0x8B;

  void _refuseKnown(Uint8List h) {
    final String s = String.fromCharCodes(h); // ISO-8859-1
    Never no(RefusalReason r) => throw ImportRefused(r);
    if (s.startsWith('SQLite format 3')) no(RefusalReason.database);
    if (s.length > 19 && (s.startsWith('Standard Jet DB', 4) || s.startsWith('Standard ACE DB', 4))) {
      no(_ext == 'lcb' ? RefusalReason.livingCookbookBackup : RefusalReason.database);
    }
    if (s.startsWith('%PDF') ||
        ImageSniff.isImage(h) ||
        s.startsWith('ÐÏ\u0011à') ||
        s.startsWith('7z¼¯') ||
        s.startsWith('Rar!') ||
        s.startsWith('MZ\u0090') ||
        s.startsWith('\u007FELF') ||
        s.startsWith('ID3')) {
      switch (_ext) {
        case 'mz2':
          no(RefusalReason.mz2);
        case 'lcb':
          no(RefusalReason.livingCookbookBackup);
        case 'crb':
          no(RefusalReason.bigOven);
        default:
          no(RefusalReason.notRecipes);
      }
    }
  }

  RefusalReason _unknownReason() => switch (_ext) {
        'mz2' => RefusalReason.mz2,
        'lcb' => RefusalReason.livingCookbookBackup,
        'crb' => RefusalReason.bigOven,
        _ => RefusalReason.unknown,
      };

  // ---- zip ----------------------------------------------------------------------------------------------

  static int _depth(String n) => '/'.allMatches(n).length;

  static String _base(String n) => n.substringAfterLast('/').kotlinLowercase();

  List<_Candidate> _zipCandidates(SafeZip zip) {
    final List<String> names = zip.names;
    final List<_Candidate> out = <_Candidate>[];
    final Map<String, Uint8List> heads = <String, Uint8List>{};
    bool isPaprikaName(String n) => _base(n).endsWith('.paprikarecipe');
    Uint8List head(String n) => heads.putIfAbsent(n, () {
          final Uint8List? h = zip.head(n, 8);
          if (h != null) return h;
          if (!isPaprikaName(n)) _unreadOf(n, _damagedFile);
          return Uint8List(0);
        });
    TextSource src(String n) => TextSource(() => zip.open(n));

    // 1. Mealie backup
    final String? db = names.where((String it) => _base(it) == 'database.json' && _depth(it) <= 1).firstOrNull;
    if (db != null) {
      out.add(_Candidate(ImportFormat.mealie, (Sink it) => MealieBackup.read(zip, db, it) ? ImportFormat.mealie : null));
    }
    // 2. Paprika
    final List<String> gz = names.where((String it) => !_mediaName(it) && (_isGzip(head(it)) || isPaprikaName(it))).toList();
    if (gz.isNotEmpty) {
      out.add(_Candidate(ImportFormat.paprika, (Sink sink) {
        for (final String n in gz) {
          JsonFormats.paprikaGzip(() => zip.open(n, _limits.maxPaprikaEntryBytes), sink, n);
        }
        return ImportFormat.paprika;
      }));
    }
    // 3. Tandoor
    final List<String> inner = names.where((String it) {
      if (_mediaName(it) || !_isZip(head(it))) return false;
      final String b = _base(it);
      return !(b.endsWith('.docx') || b.endsWith('.xlsx') || b.endsWith('.jar'));
    }).toList();
    if (inner.isNotEmpty || names.any((String it) => _base(it) == 'recipe.json')) {
      out.add(_Candidate(ImportFormat.tandoor, (Sink it) {
        JsonFormats.tandoorZip(zip, inner, it);
        return ImportFormat.tandoor;
      }));
    }
    // 4. FDXZ
    final String? data = names.where((String it) => _base(it) == 'data.xml' && _depth(it) <= 1).firstOrNull;
    if (data != null) {
      out.add(_Candidate(
          ImportFormat.livingCookbook, (Sink it) => XmlFormats.fdx(src(data), zip, it) ? ImportFormat.livingCookbook : null));
    }
    // 5, 6. Recipe Keeper, Copy Me That: the same file name, so only the markup tells them apart.
    final List<String> html =
        names.where((String it) => _base(it).endsWith('.html') || _base(it).endsWith('.htm')).toList();
    final List<String> near = sortedWith<String>(
      html.where((String it) => _depth(it) <= 1),
      compareBy<String>(<Comparable<Object?>? Function(String)>[
        (String it) => _depth(it),
        (String it) => _base(it) == 'recipes.html' ? 0 : 1,
      ]),
    ).take(50).toList();
    final Map<String, HtmlFormatsMarks> marks = <String, HtmlFormatsMarks>{
      for (final String it in near)
        it: _probe(it, const HtmlFormatsMarks(false, false, false, false), () => HtmlFormats.marks(src(it), _ctx)),
    };
    final List<String> rk = near.where((String it) => marks[it]!.recipeKeeper).toList();
    if (rk.isNotEmpty) {
      out.add(_Candidate(ImportFormat.recipeKeeper, (Sink sink) {
        for (final String n in rk) {
          _each(sink, n, () => HtmlFormats.recipeKeeper(src(n), zip, n, sink));
        }
        return ImportFormat.recipeKeeper;
      }));
    }
    final List<String> cmt = near.where((String it) => marks[it]!.copyMeThat).toList();
    if (cmt.isNotEmpty) {
      out.add(_Candidate(ImportFormat.copyMeThat, (Sink sink) {
        for (final String n in cmt) {
          _each(sink, n, () => HtmlFormats.copyMeThat(src(n), zip, n, sink));
        }
        return ImportFormat.copyMeThat;
      }));
    }
    // 7. Mealie recipe export
    final List<String> mealie = JsonFormats.mealieEntries(zip);
    if (mealie.isNotEmpty) {
      out.add(_Candidate(ImportFormat.mealie, (Sink it) {
        JsonFormats.mealieZip(zip, mealie, it);
        return ImportFormat.mealie;
      }));
    }
    // 8. MasterCook (an MZ2 that really is a zip of MX2)
    final List<String> xml = names
        .where((String n) => const <String>['.mx2', '.mz2', '.xml'].any((String it) => _base(n).endsWith(it)) && !_isZip(head(n)))
        .take(200)
        .toList();
    final List<String> mx2 = xml.where((String n) => _probe(n, false, () => XmlFormats.root(src(n), _ctx) == 'mx2')).toList();
    if (mx2.isNotEmpty) {
      out.add(_Candidate(ImportFormat.mastercookMx2, (Sink sink) {
        for (final String n in mx2) {
          _each(sink, n, () => XmlFormats.mx2(src(n), sink));
        }
        return ImportFormat.mastercookMx2;
      }));
    }
    // Loose FDX files in a zip
    final List<String> fdx = names.where((String it) => _base(it).endsWith('.fdx')).toList();
    if (fdx.isNotEmpty) {
      out.add(_Candidate(ImportFormat.livingCookbook, (Sink sink) {
        for (final String n in fdx) {
          _each(sink, n, () => XmlFormats.fdx(src(n), zip, sink));
        }
        return ImportFormat.livingCookbook;
      }));
    }
    // 9. Plan to Eat
    final List<String> csv = names.where((String it) => _base(it).endsWith('.csv') || _base(it).endsWith('.txt')).toList();
    final List<String> pte = csv.where((String n) => _probe(n, false, () => PlanToEat.delimiter(src(n).head()) != null)).toList();
    if (pte.isNotEmpty) {
      out.add(_Candidate(ImportFormat.planToEat, (Sink sink) {
        for (final String n in pte) {
          _each(sink, n, () => PlanToEat.read(src(n), sink));
        }
        return ImportFormat.planToEat;
      }));
    }
    // 10. Recipe data
    final List<String> json = names.where((String it) => _base(it).endsWith('.json') || _base(it).endsWith('.jsonld')).toList();
    if (json.isNotEmpty) {
      out.add(_Candidate(ImportFormat.schemaOrg, (Sink sink) {
        ImportFormat? f;
        for (final String n in json) {
          _each(sink, n, () {
            final ImportFormat? got = JsonFormats.file(src(n), sink);
            if (got != null) f ??= got;
          });
        }
        return f;
      }));
    }
    if (html.isNotEmpty) {
      out.add(_Candidate(ImportFormat.schemaOrg, (Sink sink) {
        ImportFormat? f;
        for (final String n in html) {
          _each(sink, n, () {
            final ImportFormat? got = HtmlFormats.page(src(n), sink, guess: false);
            if (got != null) f ??= got;
          });
        }
        return f;
      }));
    }
    if (!out.any((_Candidate it) => it.format != ImportFormat.schemaOrg && it.format != ImportFormat.tandoor)) {
      // 11, 12. Known and not readable
      if (names.any((String it) => _base(it).endsWith('.mdb'))) throw const ImportRefused(RefusalReason.livingCookbookBackup);
      if (names.any((String it) =>
          it == '[Content_Types].xml' ||
          it == 'AndroidManifest.xml' ||
          it == 'mimetype' ||
          it == 'META-INF/container.xml' ||
          it == 'META-INF/MANIFEST.MF')) {
        throw const ImportRefused(RefusalReason.notRecipes);
      }
    }
    // 13. Text files: archives of recipes, then plain text
    final List<String> text = names
        .where((String n) => const <String>['.txt', '.mmf', '.mxp', '.mm', '.text', '.md'].any((String it) => _base(n).endsWith(it)))
        .toList();
    if (text.isNotEmpty) {
      out.add(_Candidate(ImportFormat.mealMaster, (Sink sink) {
        ImportFormat? f;
        for (final String n in text) {
          _each(sink, n, () {
            final TextSource s = src(n);
            final TextFormatsFound scan = TextFormats.scan(s, _ctx);
            if (scan.mealMaster || scan.mxp || scan.headerless) {
              final ImportFormat? got = TextFormats.records(s, sink, scan.headerless).firstOrNull;
              if (got != null) f ??= got;
            }
          });
        }
        return f;
      }));
      out.add(_Candidate(ImportFormat.plainText, (Sink sink) {
        for (final String n in text) {
          _each(sink, n, () {
            final TextSource s = src(n);
            if (!s.looksBinary) TextFormats.plain(s, sink, n.substringAfterLast('/'));
          });
        }
        return ImportFormat.plainText;
      }, unsure: true));
    }
    return out;
  }

  void _unreadOf(String n, String why) {
    if (_unread.length < _limits.maxWarnings) _unread.putIfAbsent(Txt.line(n.substringAfterLast('/'), 120), () => why);
  }

  /// Is [n] of this kind? A file that can't be looked at is not, and is named; only the whole zip's limits stop.
  T _probe<T>(String n, T no, T Function() block) {
    try {
      return block();
    } on ImportRefused catch (e) {
      if (!e.oneFileOnly) rethrow;
      if (e.reason == RefusalReason.unsafeXml) _unsafe ??= e;
      _unreadOf(n, _reasonOf(e));
      return no;
    } on ImportControl {
      rethrow;
    } on ItemRejected catch (e) {
      _unreadOf(n, e.message ?? Sink.unreadable);
      return no;
    } on IOException {
      _unreadOf(n, _damagedFile);
      return no;
    }
  }

  static String _reasonOf(ImportRefused e) => switch (e.reason) {
        RefusalReason.unsafeXml => 'It defines its own XML entities, so it was not opened.',
        RefusalReason.damaged => _damagedFile,
        _ => 'It is too big.',
      };

  /// One bad file in the zip does not stop the others.
  void _each(Sink sink, String name, void Function() block) {
    _budget.check();
    final int before = sink.recipes.length;
    try {
      block();
    } on ImportRefused catch (e) {
      if (!e.oneFileOnly) rethrow;
      if (e.reason == RefusalReason.unsafeXml) _unsafe ??= e;
      sink.skip(name.substringAfterLast('/'), _reasonOf(e));
    } on JsonDamaged {
      sink.skip(name.substringAfterLast('/'), _damagedFile);
    } on ItemRejected catch (e) {
      sink.skip(name.substringAfterLast('/'), e.message ?? Sink.unreadable);
    } on IOException {
      sink.skip(name.substringAfterLast('/'),
          sink.recipes.length == before ? Sink.unreadable : 'The file is damaged, so its last part is missing.');
    }
  }

  static bool _mediaName(String n) => const <String>[
        '.jpg', '.jpeg', '.png', '.webp', '.gif', '.heic', '.html', '.htm', '.json', '.css', '.js', //
      ].any((String it) => _base(n).endsWith(it));

  // ---- gzip ---------------------------------------------------------------------------------------------

  List<_Candidate> _gzipCandidates() {
    final Uint8List head;
    final FileInputStream raw = FileInputStream(_file);
    try {
      head = useStream(GZIPInputStream(raw), (InputStream it) => SafeZip.readUpTo(it, 4));
    } on IOException {
      raw.close(); // a header that is not gzip throws before `use` could close it
      throw const ImportRefused(RefusalReason.damaged);
    }
    // One layer only.
    if (_isGzip(head) || (head.length > 2 && head[0] == 0x50 && head[1] == 0x4B)) {
      throw const ImportRefused(RefusalReason.unknown, 'nested archive');
    }
    return <_Candidate>[
      _Candidate(ImportFormat.paprika, (Sink sink) {
        JsonFormats.paprikaGzip(_raw, sink, _name);
        return ImportFormat.paprika;
      }),
    ];
  }

  // ---- text ---------------------------------------------------------------------------------------------

  bool _isJson(TextSource src) {
    try {
      return useReader(src.reader(), (Reader r) {
        final JsonPull p = JsonPull(r, _limits, null);
        p.skip();
        return p.peekChar() == null;
      });
    } on JsonDamaged {
      return false;
    }
  }

  List<_Candidate> _textCandidates(TextSource src, String? entry) {
    if (src.looksBinary) throw ImportRefused(_unknownReason());
    readableText = true;
    if (src.guessed) _fileWarnings.add("This file isn't in a standard encoding. Check accents and fractions.");
    final String head = src.head();
    int firstAt = -1;
    for (int i = 0; i < head.length; i++) {
      if (!KotlinChar.isWhitespace(head.codeUnitAt(i))) {
        firstAt = i;
        break;
      }
    }
    if (firstAt < 0) throw const ImportRefused(RefusalReason.empty);
    final String first = head[firstAt];
    final List<_Candidate> out = <_Candidate>[];

    if (first == '{' || first == '[') {
      out.add(_Candidate(ImportFormat.schemaOrg, (Sink it) => JsonFormats.file(src, it)));
      // Data that holds no recipe is not a recipe in words either.
      final String firstLine = head.kotlinTrimStart().kotlinLines().firstOrNull ?? '';
      if (firstLine.startsWithIgnoreCase('{ Exported from MasterCook Mac')) throw const ImportRefused(RefusalReason.mastercookMac);
    }
    // "<3 Grandma's cake" is words.
    final String trimmed = head.kotlinTrimStart();
    final bool tag = first == '<' &&
        trimmed.length > 1 &&
        (KotlinChar.isLetter(trimmed.codeUnitAt(1)) || '!?/_'.contains(trimmed[1]));
    if (tag) {
      final String? root = XmlFormats.root(src, _ctx);
      if (root == 'mx2') {
        out.add(_Candidate(ImportFormat.mastercookMx2, (Sink it) => XmlFormats.mx2(src, it) ? ImportFormat.mastercookMx2 : null));
      } else if (root == 'fdx' || root == 'fdxz' || root == 'hixz') {
        out.add(_Candidate(
            ImportFormat.livingCookbook, (Sink it) => XmlFormats.fdx(src, null, it) ? ImportFormat.livingCookbook : null));
      } else if (root != null && root.startsWith('bigoven')) {
        throw const ImportRefused(RefusalReason.bigOven);
      }
    }
    final bool markup = tag && out.isEmpty;
    if (markup) {
      final HtmlFormatsMarks m = HtmlFormats.marks(src, _ctx);
      if (m.recipeKeeper) {
        out.add(_Candidate(ImportFormat.recipeKeeper, (Sink it) {
          HtmlFormats.recipeKeeper(src, null, entry, it);
          return ImportFormat.recipeKeeper;
        }));
      }
      if (m.copyMeThat) {
        out.add(_Candidate(ImportFormat.copyMeThat, (Sink it) {
          HtmlFormats.copyMeThat(src, null, entry, it);
          return ImportFormat.copyMeThat;
        }));
      }
      if (m.jsonLd || m.html) {
        out.add(_Candidate(ImportFormat.schemaOrg, (Sink it) => HtmlFormats.page(src, it, guess: true), unsure: !m.jsonLd));
      }
    } else if (out.isEmpty) {
      if (TextFormats.isMasterCookMac(trimmed.kotlinLines().first)) throw const ImportRefused(RefusalReason.mastercookMac);
      final TextFormatsFound scan = TextFormats.scan(src, _ctx);
      if (scan.mealMaster || scan.mxp || scan.headerless) {
        out.add(_Candidate(scan.mxp ? ImportFormat.mastercookMxp : ImportFormat.mealMaster,
            (Sink it) => TextFormats.records(src, it, scan.headerless).firstOrNull));
      }
      if (PlanToEat.delimiter(head) != null) {
        out.add(_Candidate(ImportFormat.planToEat, (Sink it) => PlanToEat.read(src, it) ? ImportFormat.planToEat : null));
      }
    }
    // Words are only ever taken as a recipe when nothing else fits, or when the person says so.
    if (_treatAs == ImportFormat.plainText ||
        (!tag && first != '{' && out.isEmpty) ||
        (!tag &&
            out.any((_Candidate it) => it.format == ImportFormat.mealMaster || it.format == ImportFormat.mastercookMxp)) ||
        first == '[') {
      out.add(_Candidate(ImportFormat.plainText, (Sink it) {
        if (_treatAs == null && first == '[' && _isJson(src)) return null;
        TextFormats.plain(src, it, _name);
        return ImportFormat.plainText;
      }, unsure: true));
    }
    if (out.isEmpty) throw ImportRefused(_unknownReason());
    return out;
  }
}
