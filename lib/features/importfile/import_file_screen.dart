// Port of ui/importfile/ImportFileScreen.kt: Import from any file (0.2.13), and the ImportRunStrip on the Recipes tab.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../domain/cloud_contracts.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/model/models.dart';
import '../../importer/file/import_model.dart';
import '../../importer/file/imported_recipe_mapper.dart';
import '../../services/cloud_services.dart';
import '../../services/importfile/file_imports.dart';
import '../common/advanced_features.dart';
import '../common/state_flow_builder.dart';
import '../shell/providers.dart';
import 'file_intake.dart';
import 'import_file_controller.dart';

/// Import from any file. [uri] = a file that was picked or shared; null starts with "Choose a file". [onClose] leaves
/// (an import already confirmed goes on); [onDone] after the summary, with how many are in the box.
class ImportFileScreen extends ConsumerStatefulWidget {
  const ImportFileScreen({
    super.key,
    required this.uri,
    required this.onClose,
    required this.onDone,
    required this.onOpenTidy,
    this.saved,
  });

  final String? uri;
  final VoidCallback onClose;
  final ValueChanged<int> onDone;
  final VoidCallback onOpenTidy;

  /// Kotlin's SavedStateHandle (tests pass one to read a file again with the same ticks).
  final ImportSavedState? saved;

  @override
  ConsumerState<ImportFileScreen> createState() => _ImportFileScreenState();
}

class _ImportFileScreenState extends ConsumerState<ImportFileScreen> {
  late final CloudServices _cloud = ref.read(cloudServicesProvider);
  late final ImportFileController _vm;

  @override
  void initState() {
    super.initState();
    final Directory cache = ref.read(appCacheDirProvider) ?? Directory.systemTemp;
    final Directory files = ref.read(appFilesDirProvider) ?? Directory.systemTemp;
    _vm = ImportFileController(_cloud,
        cacheDir: cache,
        filesDir: files,
        saved: widget.saved,
        initialUri: widget.uri,
        learned: ref.read(learnedFormatBookProvider),
        stores: ref.read(storeBookProvider));
  }

  @override
  void dispose() {
    _vm.dispose();
    super.dispose();
  }

  Future<void> _choose() async {
    try {
      final String? picked = await ref.read(platformActionsProvider).pickFile(FileIntake.pickerTypes);
      if (picked != null && mounted) _vm.pick(picked);
    } on Object {
      // Kotlin: runCatching { pick.launch(...) }: no picker app, nothing happens.
    }
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    // Todd's change (1.0.15): Advanced features off = no "Learn this layout" and no "Tidy with advanced features".
    final bool advanced = advancedFeaturesOn(ref);
    return Material(
      color: scheme.surface,
      child: SafeArea(
        top: false,
        child: Column(
          children: <Widget>[
            SubTopBar(title: 'Import', navIcon: Icons.close_rounded, navDescription: 'Close', onNav: widget.onClose),
            Expanded(
              child: StateFlowBuilder<ImportRun?>(
                flow: _cloud.fileImports.run,
                builder: (BuildContext context, ImportRun? run) => ValueListenableBuilder<ImportFileState>(
                  valueListenable: _vm.state,
                  builder: (BuildContext context, ImportFileState s, _) => switch (s) {
                    ImportFileReading() => _Reading(state: s, onCancel: _vm.cancelReading),
                    ImportFileRefused() => _Refused(state: s, vm: _vm, choose: _choose, advanced: advanced),
                    ImportFilePreview() => _Preview(state: s, vm: _vm, busy: run?.active ?? false),
                    ImportFileStart() || ImportFileHandedOver() => run != null
                        ? _RunView(
                            run: run,
                            cloud: _cloud,
                            onDone: () {
                              final int left = run.undone == null ? (run.result?.imported ?? 0) : 0;
                              _cloud.fileImports.dismiss();
                              widget.onDone(left);
                            },
                            onOpenTidy: !advanced
                                ? null
                                : () {
                                    _cloud.fileImports.dismiss();
                                    widget.onOpenTidy();
                                  },
                          )
                        : _Start(message: s is ImportFileStart ? s.message : null, cloud: _cloud, choose: _choose),
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Compose's TextButton measures (min 58 x 40, 12 / 8 padding): Flutter's M3 TextButton is 64 wide at least, which
/// wraps a row's text one word earlier than Kotlin did.
final ButtonStyle composeTextButton = TextButton.styleFrom(
  minimumSize: const Size(58, 40),
  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
);

String recipesText(int n) => n == 1 ? '1 recipe' : '$n recipes';

/// Kotlin `Page`: the scrolling column every state but the preview uses.
class _Page extends StatelessWidget {
  const _Page({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: Spacing.lg, vertical: Spacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            for (int i = 0; i < children.length; i++) ...<Widget>[
              if (i > 0) const SizedBox(height: Spacing.md),
              children[i],
            ],
          ],
        ),
      );
}

/// Kotlin `Small`: bodySmall in onSurfaceVariant.
class _Small extends StatelessWidget {
  const _Small(this.text, {this.padding = EdgeInsets.zero});

  final String text;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Padding(
        padding: padding,
        child: Text(
          text,
          style: Theme.of(context).textTheme.bodySmall!.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      );
}

/// A Compose Column of children without spacing, starting at the left.
Widget _column(List<Widget> children) =>
    Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: children);

/// An OutlinePillButton that keeps its own width (Compose: no fillMaxWidth) inside a stretched column.
Widget _left(Widget child) => Align(alignment: AlignmentDirectional.centerStart, child: child);

const List<(String, ImportFormat?)> _formats = <(String, ImportFormat?)>[
  ('Recipe Keeper', null),
  ('Paprika', null),
  ('RecipeSage', null),
  ('Tandoor', null),
  ('Mealie', ImportFormat.mealie),
  ('Plan to Eat (CSV)', null),
  ('Meal-Master', null),
  ('Copy Me That', ImportFormat.copyMeThat),
  ('MasterCook (MXP, MX2)', ImportFormat.mastercookMxp),
  ('Living Cookbook (FDX)', ImportFormat.livingCookbook),
  ('Recipe web pages and data files', null),
  ('Plain text', null),
];

const String _undoFailedText = "The undo didn't work. Try again.";

/// Kotlin `DateFormat.getDateInstance(MEDIUM)` in English: "Nov 24, 2026".
String dateOf(int at) {
  final LocalDate d = LocalDate.fromDateTime(DateTime.fromMillisecondsSinceEpoch(at));
  return '${d.monthShortName} ${d.dayOfMonth}, ${d.year}';
}

String undoText(ImportUndo u) {
  final String out = u.removed == 1 ? '1 recipe was taken out again.' : '${u.removed} recipes were taken out again.';
  return u.leftAlone == 0 ? out : '$out ${recipesText(u.leftAlone)} changed since, so kept.';
}

/// Kotlin `List.few(n) { }`.
String few<T>(List<T> list, int n, String Function(T) text) =>
    list.take(n).map(text).join('\n') + (list.length > n ? '\nand ${list.length - n} more' : '');

class _Start extends StatefulWidget {
  const _Start({required this.message, required this.cloud, required this.choose});

  final String? message;
  final CloudServices cloud;
  final VoidCallback choose;

  @override
  State<_Start> createState() => _StartState();
}

class _StartState extends State<_Start> {
  bool _undoing = false;
  ImportUndo? _undone;
  bool _undoFailed = false;

  Future<void> _ask(ImportBatch b) async {
    final TextTheme t = Theme.of(context).textTheme;
    final bool? yes = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text('Take out ${recipesText(b.items.length)}?', style: t.headlineSmall),
        content: Text(
          "${b.label}, imported ${dateOf(b.at)}. The ones you changed since stay. This can't be taken back, but you "
          'can import the file again.',
          style: t.bodyMedium,
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Keep')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Take out')),
        ],
      ),
    );
    if (!(yes ?? false) || !mounted) return;
    setState(() {
      _undoing = true;
      _undoFailed = false;
    });
    ImportUndo? u;
    try {
      u = await widget.cloud.fileImports.undo(b.id);
    } on Object {
      u = null;
    }
    if (!mounted) return;
    setState(() {
      _undone = u;
      _undoFailed = u == null;
      _undoing = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final FileImports imports = widget.cloud.fileImports;
    return StateFlowBuilder<ImportHistory>(
      flow: imports.history,
      builder: (BuildContext context, ImportHistory history) => StateFlowBuilder<AuthUser?>(
        flow: widget.cloud.auth.signedInUser,
        builder: (BuildContext context, AuthUser? _) {
          final List<ImportBatch> recent = imports.undoable(history);
          final String? message = widget.message;
          final String? interrupted = history.interrupted;
          final ImportUndo? undone = _undone;
          return _Page(
            children: <Widget>[
              if (message != null) NoteCard(icon: Icons.error_outline_rounded, bold: '', text: message, tone: NoteTone.warn),
              if (interrupted != null)
                NoteCard(
                  icon: Icons.error_outline_rounded,
                  bold: "The last import didn't finish.",
                  text: '$interrupted: Coquina was closed before it was saved, so nothing was added. You can import it '
                      'again.',
                  tone: NoteTone.warn,
                ),
              Text(
                'Export your recipes from your other app and choose the file here. Coquina works out which app it came '
                "from and shows you what's inside. Nothing is added until you say so.",
                style: text.bodyLarge,
              ),
              PrimaryPillButton('Choose a file', onPressed: widget.choose, icon: Icons.folder_open_rounded),
              if (undone != null) NoteCard(icon: Icons.undo_rounded, bold: 'Undone.', text: undoText(undone)),
              if (_undoFailed) const NoteCard(icon: Icons.error_outline_rounded, bold: '', text: _undoFailedText, tone: NoteTone.warn),
              if (recent.isNotEmpty) ...<Widget>[
                Semantics(header: true, child: const CategoryHeading('Recent imports')),
                for (final ImportBatch b in recent)
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: _column(<Widget>[
                          Text(b.label, style: text.bodyMedium),
                          _Small(dateOf(b.at)),
                        ]),
                      ),
                      Semantics(
                        container: true,
                        label: 'Undo ${b.label}, ${dateOf(b.at)}',
                        button: true,
                        excludeSemantics: true,
                        child: TextButton(style: composeTextButton, onPressed: _undoing ? null : () => _ask(b), child: const Text('Undo')),
                      ),
                    ],
                  ),
              ],
              Semantics(header: true, child: const CategoryHeading('What it can read')),
              for (final (String name, ImportFormat? f) in _formats)
                _column(<Widget>[
                  Text(name, style: text.bodyMedium),
                  if (f?.testedNote != null) _Small(f!.testedNote!),
                ]),
              const _Small(
                'Sharing a file to Coquina, or opening it with Coquina, works too. Nothing is sent anywhere while a file '
                'is read.',
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Reading extends StatelessWidget {
  const _Reading({required this.state, required this.onCancel});

  final ImportFileReading state;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final int? found = state.found;
    return _Page(
      children: <Widget>[
        const LinearProgressIndicator(),
        Semantics(
          liveRegion: true,
          child: Text(
            found == null ? 'Opening the file…' : 'Reading… ${recipesText(found)} so far',
            style: Theme.of(context).textTheme.bodyLarge,
          ),
        ),
        _left(OutlinePillButton('Cancel', onPressed: onCancel)),
      ],
    );
  }
}

class _Refused extends StatelessWidget {
  const _Refused({required this.state, required this.vm, required this.choose, this.advanced = true});

  final ImportFileRefused state;
  final ImportFileController vm;
  final VoidCallback choose;

  /// Todd's change (1.0.15): the Advanced features switch.
  final bool advanced;

  @override
  Widget build(BuildContext context) {
    final String? detail = state.detail;
    return _Page(
      children: <Widget>[
        NoteCard(icon: Icons.error_outline_rounded, bold: "Can't import this.", text: state.message, tone: NoteTone.warn),
        if (detail != null) _Small(detail),
        // Todd's change (1.0.11): learn the format once; the next file like it is read on the phone.
        if (state.canLearn && advanced) ...<Widget>[
          PrimaryPillButton('Learn this layout', onPressed: vm.learn, icon: Icons.auto_awesome_rounded),
          const _Small('Advanced features work out how this file is laid out (1 use, once). Coquina remembers it, '
              'so files like this one are read on your phone after that, for everyone.'),
        ],
        if (state.canTreatAsText)
          OutlinePillButton('Read it as plain text', onPressed: () => vm.treatAs(ImportFormat.plainText)),
        if (state.chosen) OutlinePillButton('Work it out again', onPressed: () => vm.treatAs(null)),
        PrimaryPillButton('Choose another file', onPressed: choose),
      ],
    );
  }
}

class _Preview extends StatelessWidget {
  const _Preview({required this.state, required this.vm, required this.busy});

  final ImportFilePreview state;
  final ImportFileController vm;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final ImportFilePreview s = state;
    final Color divider = Theme.of(context).colorScheme.outlineVariant;
    final int n = s.checked.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Expanded(
          child: ListView.builder(
            itemCount: s.rows.length + 1,
            itemBuilder: (BuildContext context, int i) {
              if (i == 0) return _PreviewHead(state: s, vm: vm);
              final ImportRow row = s.rows[i - 1];
              return Column(
                key: ValueKey<String>('r-${row.key}'),
                children: <Widget>[
                  _RecipeRow(row: row, checked: s.checked.contains(row.key), open: s.open.contains(row.key), vm: vm),
                  Divider(height: 1, thickness: 1, color: divider),
                ],
              );
            },
          ),
        ),
        if (busy) const _Small('Another import is still going on.', padding: EdgeInsets.symmetric(horizontal: Spacing.lg)),
        Padding(
          padding: const EdgeInsets.all(Spacing.lg),
          child: PrimaryPillButton(
            'Import ${recipesText(n)}',
            onPressed: vm.importChecked,
            enabled: n > 0 && !s.restoring && !busy,
          ),
        ),
      ],
    );
  }
}

class _PreviewHead extends StatelessWidget {
  const _PreviewHead({required this.state, required this.vm});

  final ImportFilePreview state;
  final ImportFileController vm;

  @override
  Widget build(BuildContext context) {
    final ImportFilePreview s = state;
    final TextTheme text = Theme.of(context).textTheme;
    final String? tested = s.testedNote;
    final List<String> facts = <String>[
      if (s.facts.inBox > 0) '${s.facts.inBox} already in your box',
      if (s.facts.inFile > 0) '${s.facts.inFile} twice in this file',
      if (s.facts.photos > 0) s.facts.photos == 1 ? '1 photo' : '${s.facts.photos} photos',
    ];
    final bool none = s.checked.isNotEmpty;
    final List<Widget> children = <Widget>[
      if (s.unsure)
        Semantics(
          header: true,
          liveRegion: true,
          child: NoteCard(
            icon: Icons.help_outline_rounded,
            bold: '${s.headline}.',
            text: 'Check each recipe before you import it.',
            tone: NoteTone.warn,
          ),
        )
      else ...<Widget>[
        Semantics(header: true, liveRegion: true, child: Text(s.headline, style: text.titleLarge)),
        if (s.rows.any((ImportRow it) => it.recipe.needsReview))
          const NoteCard(
            icon: Icons.help_outline_rounded,
            bold: '',
            text: 'Check each recipe before you import it.',
            tone: NoteTone.warn,
          ),
      ],
      if (tested != null)
        NoteCard(
          icon: Icons.science_rounded,
          bold: '$tested.',
          text: 'Look the recipes over before you import them.',
          tone: NoteTone.warn,
        ),
      for (final ImportFormat f in s.alternatives)
        _left(OutlinePillButton(
          switch (f) {
            ImportFormat.plainText => 'Treat it as plain text',
            ImportFormat.schemaOrg => 'Read it as recipe data',
            _ => 'Read it as ${f.label}',
          },
          onPressed: () => vm.treatAs(f),
          enabled: !s.restoring,
          maxLines: 3,
        )),
      if (s.chosen) _left(OutlinePillButton('Work it out again', onPressed: () => vm.treatAs(null), enabled: !s.restoring)),
      if (s.warnings.isNotEmpty)
        NoteCard(
          icon: Icons.error_outline_rounded,
          bold: 'Heads up.',
          text: few(s.warnings, 8, (String it) => it),
          tone: NoteTone.warn,
        ),
      if (s.skipped.isNotEmpty)
        NoteCard(
          icon: Icons.error_outline_rounded,
          bold: s.skipped.length == 1 ? "1 couldn't be read:" : "${s.skipped.length} couldn't be read:",
          text: few(s.skipped, 8, (SkippedRecipe it) => '${it.name}: ${it.reason}'),
          tone: NoteTone.warn,
        ),
      if (s.facts.extraPhotos) const _Small('Recipes here have one photo, so only the first of several comes in.'),
      ..._restorePhotos(s),
      Row(
        children: <Widget>[
          Expanded(child: Text(facts.isEmpty ? 'Tick the ones you want' : facts.join(' · '), style: text.bodyMedium)),
          if (none || s.fresh.isNotEmpty)
            TextButton(
              style: composeTextButton,
              onPressed: none ? vm.selectNone : vm.selectNew,
              child: Text(none ? 'Select none' : 'Select all new'),
            ),
        ],
      ),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Spacing.lg, vertical: Spacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          for (int i = 0; i < children.length; i++) ...<Widget>[
            if (i > 0) const SizedBox(height: Spacing.sm),
            children[i],
          ],
        ],
      ),
    );
  }

  List<Widget> _restorePhotos(ImportFilePreview s) {
    final int n = s.restore.matches.length;
    final int? restored = s.restored;
    return <Widget>[
      if (restored != null)
        NoteCard(
          icon: Icons.photo_library_rounded,
          bold: restored == 1 ? '1 photo restored.' : '$restored photos restored.',
          text: 'Nothing else about those recipes changed.',
        ),
      if (s.restoreFailed.isNotEmpty)
        NoteCard(
          icon: Icons.error_outline_rounded,
          bold: '',
          text: "Couldn't restore: ${few(s.restoreFailed, 8, (String it) => it)}",
          tone: NoteTone.warn,
        ),
      if (n > 0) ...<Widget>[
        NoteCard(
          icon: Icons.photo_library_rounded,
          bold: n == 1 ? '1 recipe in your box lost its photo.' : '$n recipes in your box lost their photos.',
          text: 'This file has them. Only the photo is put back: no second copies, and photos you still have stay.',
        ),
        OutlinePillButton(
          s.restoring ? 'Restoring…' : 'Restore photos for ${recipesText(n)}',
          onPressed: () => unawaited(vm.restorePhotos()),
          enabled: !s.restoring,
          maxLines: 3,
        ),
      ],
      if (s.restore.unsure.isNotEmpty)
        NoteCard(
          icon: Icons.error_outline_rounded,
          bold: 'Not restored:',
          text: "${few(s.restore.unsure, 8, (String it) => it)}\nMore than one recipe fits, so we didn't guess. Merging "
              'duplicates in Tidy up first usually fixes this.',
          tone: NoteTone.warn,
        ),
    ];
  }
}

String duplicateText(ImportDuplicate d) => switch (d) {
      ImportDuplicateInFile(:final ImportedRecipe first) => 'Twice in this file: ${first.title}',
      ImportDuplicateInBox(:final Recipe recipe, :final ImportDuplicateReason reason) => switch (reason) {
          ImportDuplicateReason.sameImport => 'Already imported',
          ImportDuplicateReason.sameLink => 'You have one from this link: ${recipe.title}',
          ImportDuplicateReason.sameTitle => 'You have one with this name',
          ImportDuplicateReason.similar => 'Much like one you have: ${recipe.title}',
        },
    };

class _RecipeRow extends StatelessWidget {
  const _RecipeRow({required this.row, required this.checked, required this.open, required this.vm});

  final ImportRow row;
  final bool checked;
  final bool open;
  final ImportFileController vm;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final ImportedRecipe r = row.recipe;
    final ImportDuplicate? dup = row.duplicate;
    final TextStyle small = text.bodySmall!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsetsDirectional.only(end: Spacing.sm),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Semantics(
                  container: true,
                  checked: checked,
                  child: InkWell(
                    onTap: () => vm.toggle(row.key),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 72),
                      child: Padding(
                        padding: const EdgeInsetsDirectional.only(start: Spacing.lg, top: Spacing.sm, bottom: Spacing.sm),
                        child: Row(
                          children: <Widget>[
                            CoquinaCheckbox(checked: checked),
                            const SizedBox(width: Spacing.md),
                            _Thumb(recipe: r, vm: vm),
                            const SizedBox(width: Spacing.md),
                            Expanded(
                              child: _column(<Widget>[
                                Text(r.title, style: text.titleMedium, maxLines: 2, overflow: TextOverflow.ellipsis),
                                if (row.tags.isNotEmpty)
                                  Text(
                                    row.tags.join(' · '),
                                    style: small.copyWith(color: scheme.onSurfaceVariant),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                if (dup != null) Text(duplicateText(dup), style: small.copyWith(color: scheme.primary)),
                                for (final String w in r.warnings.take(5)) Text(w, style: small.copyWith(color: scheme.error)),
                                if (r.warnings.length > 5) _Small('and ${r.warnings.length - 5} more'),
                              ]),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Semantics(
                container: true,
                label: '${open ? 'Hide ' : 'Look at '}${r.title}',
                button: true,
                excludeSemantics: true,
                child: TextButton(
                  style: composeTextButton,
                  onPressed: () => vm.toggleOpen(row.key),
                  child: Text(open ? 'Hide' : 'Look'),
                ),
              ),
            ],
          ),
        ),
        if (open) _Details(recipe: r),
      ],
    );
  }
}

const int _shownLines = 80;
const int _shownChars = 2000;

/// What would be saved, as words. A very long recipe is cut here, not in the import.
class _Details extends StatelessWidget {
  const _Details({required this.recipe});

  final ImportedRecipe recipe;

  @override
  Widget build(BuildContext context) {
    final ImportedRecipe r = recipe;
    final TextTheme text = Theme.of(context).textTheme;
    final List<String> facts = <String>[
      if (r.servings != null) 'Serves ${r.servings}' else if (r.yieldText != null) r.yieldText!,
      if (r.prepMinutes != null) 'Prep ${r.prepMinutes} min',
      if (r.cookMinutes != null) 'Cook ${r.cookMinutes} min',
      if (r.totalMinutes != null) 'Total ${r.totalMinutes} min',
      if (r.rating != null) '${r.rating} of 5 stars',
      if (r.favorite) 'Favorite',
      if (r.sourceName != null) r.sourceName! else if (r.sourceUrl != null) r.sourceUrl!,
    ];
    final List<Widget> children = <Widget>[
      if (facts.isNotEmpty) _Small(facts.join(' · ')),
      if (r.description.kotlinIsNotBlank) _Small(r.description.length > 600 ? r.description.substring(0, 600) : r.description),
      ..._lines(context, 'Ingredients', r.ingredients),
      ..._lines(context, 'Steps', r.steps),
      if (r.notes.kotlinIsNotBlank || r.photoLink != null) ...<Widget>[
        Text('Notes', style: text.labelLarge),
        if (r.notes.kotlinIsNotBlank)
          Text(
            (r.notes.length > _shownChars ? r.notes.substring(0, _shownChars) : r.notes) +
                (r.notes.length > _shownChars ? '…' : ''),
            style: text.bodySmall,
          ),
        if (r.photoLink != null) Text('Photo: ${r.photoLink}', style: text.bodySmall),
      ],
    ];
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: Spacing.lg, end: Spacing.lg, bottom: Spacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          for (int i = 0; i < children.length; i++) ...<Widget>[
            if (i > 0) const SizedBox(height: Spacing.xs),
            children[i],
          ],
        ],
      ),
    );
  }

  List<Widget> _lines(BuildContext context, String title, List<ImportedLine> lines) {
    if (lines.isEmpty) return const <Widget>[];
    final TextTheme text = Theme.of(context).textTheme;
    final List<Widget> out = <Widget>[Text(title, style: text.labelLarge)];
    String? section;
    for (final ImportedLine l in lines.take(_shownLines)) {
      if (l.section != section) {
        section = l.section;
        if (l.section != null) out.add(_Small(l.section!));
      }
      out.add(Text(l.text.length > _shownChars ? l.text.substring(0, _shownChars) : l.text, style: text.bodySmall));
    }
    if (lines.length > _shownLines) out.add(_Small('and ${lines.length - _shownLines} more'));
    return out;
  }
}

class _Thumb extends StatefulWidget {
  const _Thumb({required this.recipe, required this.vm});

  final ImportedRecipe recipe;
  final ImportFileController vm;

  @override
  State<_Thumb> createState() => _ThumbState();
}

class _ThumbState extends State<_Thumb> {
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_Thumb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.recipe.key != widget.recipe.key) {
      _bytes = null;
      _load();
    }
  }

  void _load() {
    final String key = widget.recipe.key;
    widget.vm.thumbnail(widget.recipe).then((Uint8List? b) {
      if (mounted && widget.recipe.key == key && b != null) setState(() => _bytes = b);
    }, onError: (Object _) {});
  }

  @override
  Widget build(BuildContext context) {
    final Uint8List? b = _bytes;
    return SizedBox(
      width: 56,
      height: 56,
      child: b == null
          ? LetterTile(widget.recipe.title, borderRadius: Radii.thumb)
          : ClipRRect(
              borderRadius: Radii.thumb,
              child: Image.memory(
                b,
                fit: BoxFit.cover,
                cacheWidth: (56 * MediaQuery.devicePixelRatioOf(context)).round(),
                errorBuilder: (BuildContext c, Object e, StackTrace? st) =>
                    LetterTile(widget.recipe.title, borderRadius: Radii.thumb),
              ),
            ),
    );
  }
}

class _RunView extends StatefulWidget {
  const _RunView({required this.run, required this.cloud, required this.onDone, this.onOpenTidy});

  final ImportRun run;
  final CloudServices cloud;
  final VoidCallback onDone;

  /// Null (Advanced features off, Todd's change 1.0.15): no offer to tidy with them.
  final VoidCallback? onOpenTidy;

  @override
  State<_RunView> createState() => _RunViewState();
}

class _RunViewState extends State<_RunView> {
  bool _undoing = false;
  bool _undoFailed = false;

  Future<void> _undo(String id) async {
    setState(() {
      _undoing = true;
      _undoFailed = false;
    });
    bool failed = false;
    try {
      await widget.cloud.fileImports.undo(id);
    } on Object {
      failed = true;
    }
    if (!mounted) return;
    setState(() {
      _undoFailed = failed;
      _undoing = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final ImportRun run = widget.run;
    final TextTheme text = Theme.of(context).textTheme;
    final ImportResult? result = run.result;
    if (result == null) {
      return _Page(
        children: <Widget>[
          if (run.saving)
            const LinearProgressIndicator()
          else
            LinearProgressIndicator(value: run.done / (run.total < 1 ? 1 : run.total)),
          Text(
            run.saving ? 'Saving ${recipesText(run.total)}…' : 'Importing ${run.done} of ${run.total}…',
            style: text.bodyLarge,
          ),
          const _Small('You can leave this screen; it goes on while Coquina is open.'),
          _left(OutlinePillButton(
            run.cancelling ? 'Cancelling…' : 'Cancel',
            onPressed: widget.cloud.fileImports.cancel,
            enabled: !run.saving && !run.cancelling,
          )),
        ],
      );
    }
    final ImportUndo? undone = run.undone;
    final String? error = result.error;
    final List<String> facts = <String>[
      if (result.photos > 0) result.photos == 1 ? '1 photo copied' : '${result.photos} photos copied',
      if (result.leftOut > 0) '${result.leftOut} left out',
    ];
    return StateFlowBuilder<ImportHistory>(
      flow: widget.cloud.fileImports.history,
      builder: (BuildContext context, ImportHistory history) => StateFlowBuilder<AuthUser?>(
        flow: widget.cloud.auth.signedInUser,
        builder: (BuildContext context, AuthUser? _) {
          final String? id = result.batchId;
          final bool canUndo = widget.cloud.fileImports.undoable(history).any((ImportBatch it) => it.id == id);
          return _Page(
            children: <Widget>[
              if (result.cancelled)
                const NoteCard(icon: Icons.check_circle_rounded, bold: 'Cancelled.', text: 'Nothing was added.')
              else if (error != null)
                NoteCard(icon: Icons.error_outline_rounded, bold: '', text: error, tone: NoteTone.warn)
              else if (undone != null)
                NoteCard(icon: Icons.undo_rounded, bold: 'Undone.', text: undoText(undone))
              else ...<Widget>[
                Semantics(
                  header: true,
                  liveRegion: true,
                  child: Text('Imported ${recipesText(result.imported)}', style: text.headlineSmall),
                ),
                if (facts.isNotEmpty) Text(facts.join(' · '), style: text.bodyLarge),
                if (result.photosFailed > 0)
                  _Small(result.photosFailed == 1
                      ? "1 photo couldn't be read."
                      : "${result.photosFailed} photos couldn't be read."),
                if (result.notesOnly > 0)
                  _Small('${recipesText(result.notesOnly)} came in as notes. Open and edit to sort out ingredients and '
                      'steps.'),
                if (result.tidyable > 0 && widget.onOpenTidy != null) ...<Widget>[
                  const NoteCard(
                    icon: Icons.auto_awesome_rounded,
                    bold: 'Want help tidying?',
                    text: 'Advanced features can clean up the text. You pick the recipes and see every change first.',
                  ),
                  _left(OutlinePillButton('Tidy with advanced features', onPressed: widget.onOpenTidy!)),
                ],
              ],
              if (result.failed.isNotEmpty)
                NoteCard(
                  icon: Icons.error_outline_rounded,
                  bold: "Couldn't save:",
                  text: few(result.failed, 8, (String it) => it),
                  tone: NoteTone.warn,
                ),
              if (_undoFailed) const NoteCard(icon: Icons.error_outline_rounded, bold: '', text: _undoFailedText, tone: NoteTone.warn),
              if (id != null && undone == null && !canUndo)
                const _Small('To undo this import, sign in to the account it was imported with.')
              else if (id != null && undone == null)
                _left(OutlinePillButton(
                  _undoing ? 'Undoing…' : 'Undo this import',
                  onPressed: () => unawaited(_undo(id)),
                  icon: Icons.undo_rounded,
                  enabled: !_undoing,
                )),
              PrimaryPillButton('Done', onPressed: widget.onDone, enabled: !_undoing),
            ],
          );
        },
      ),
    );
  }
}

/// On the Recipes tab while an import goes on, or until its summary was read.
class ImportRunStrip extends ConsumerStatefulWidget {
  const ImportRunStrip({super.key, required this.onOpen});

  final VoidCallback onOpen;

  @override
  ConsumerState<ImportRunStrip> createState() => _ImportRunStripState();
}

class _ImportRunStripState extends ConsumerState<ImportRunStrip> {
  late final CloudServices _cloud = ref.read(cloudServicesProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_cloud.fileImports.load().then((_) {}, onError: (Object _) {}));
  }

  @override
  Widget build(BuildContext context) => StateFlowBuilder<ImportRun?>(
        flow: _cloud.fileImports.run,
        builder: (BuildContext context, ImportRun? r) {
          if (r == null) return const SizedBox.shrink();
          final ColorScheme scheme = Theme.of(context).colorScheme;
          final TextStyle label = Theme.of(context).textTheme.labelLarge!.copyWith(color: scheme.onPrimaryContainer);
          final ImportResult? result = r.result;
          final String line = result == null
              ? (r.saving ? 'Saving ${recipesText(r.total)}…' : 'Importing ${r.done} of ${r.total}…')
              : result.cancelled
                  ? 'Import cancelled'
                  : result.error != null
                      ? "The import didn't work"
                      : 'Imported ${recipesText(result.imported)}';
          return Material(
            color: scheme.primaryContainer,
            child: InkWell(
              onTap: widget.onOpen,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
                  child: Row(
                    children: <Widget>[
                      Expanded(child: Text(line, style: label)),
                      Text('See', style: label),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      );
}
