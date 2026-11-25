// Port of ui/importfile/ImportRecipeKeeperScreen.kt: preview and import a Recipe Keeper export.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../../importer/recipekeeper/recipe_keeper_mapper.dart';
import '../shell/providers.dart';
import 'import_file_screen.dart' show composeTextButton;
import 'recipe_keeper_controller.dart';

/// [zipUri] is the export zip (a path or `file:` uri); null shows a "no file" message. [onClose] leaves without
/// importing; [onDone] gets the number of recipes saved, after the user taps Done on the summary. [onTryFileImport]
/// opens a file this reader refused (too big for it, or another app's) in the Import screen.
class ImportRecipeKeeperScreen extends ConsumerStatefulWidget {
  const ImportRecipeKeeperScreen({
    super.key,
    required this.zipUri,
    required this.onClose,
    required this.onDone,
    this.onTryFileImport,
  });

  final String? zipUri;
  final VoidCallback onClose;
  final ValueChanged<int> onDone;
  final ValueChanged<String>? onTryFileImport;

  @override
  ConsumerState<ImportRecipeKeeperScreen> createState() => _ImportRecipeKeeperScreenState();
}

class _ImportRecipeKeeperScreenState extends ConsumerState<ImportRecipeKeeperScreen> {
  late final RecipeKeeperController _vm;

  @override
  void initState() {
    super.initState();
    // Created now: Kotlin's ViewModel starts reading at once.
    _vm = RecipeKeeperController(
      ref.read(cloudServicesProvider),
      widget.zipUri,
      filesDir: ref.read(appFilesDirProvider) ?? Directory.systemTemp,
    );
  }

  @override
  void dispose() {
    _vm.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<RecipeKeeperUiState>(
        valueListenable: _vm.state,
        builder: (BuildContext context, RecipeKeeperUiState state, _) {
          // While recipes are being saved, X and Back are held: leaving would cancel the import part-way.
          final bool importing = state is RecipeKeeperImporting || (state is RecipeKeeperReady && state.restoring);
          final String? uri = widget.zipUri;
          final ValueChanged<String>? tryFile = widget.onTryFileImport;
          return PopScope<Object?>(
            canPop: !importing,
            child: Material(
              color: Theme.of(context).colorScheme.surface,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  SubTopBar(
                    title: 'Recipe Keeper',
                    navIcon: Icons.close_rounded,
                    navDescription: 'Close',
                    onNav: () {
                      if (!importing) widget.onClose();
                    },
                  ),
                  ...switch (state) {
                    RecipeKeeperLoading() => <Widget>[const _Busy(text: 'Reading your export…')],
                    RecipeKeeperImporting(:final int done, :final int total) => <Widget>[
                        _Busy(
                          text: "Importing $done of $total… Keep this screen open until it's done.",
                          progress: done / (total < 1 ? 1 : total),
                        ),
                      ],
                    RecipeKeeperFailed(:final String message) => <Widget>[
                        _Message(text: message, button: 'Close', onPressed: widget.onClose),
                        if (tryFile != null && uri != null && uri.trim().isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
                            child: OutlinePillButton('Try Import from another app', onPressed: () => tryFile(uri)),
                          ),
                      ],
                    RecipeKeeperReady() => <Widget>[Expanded(child: _ReadyList(state: state, vm: _vm))],
                    RecipeKeeperDone(:final RecipeKeeperSummary summary) => <Widget>[
                        _DoneSummary(summary: summary, onDone: () => widget.onDone(summary.imported)),
                      ],
                  },
                ],
              ),
            ),
          );
        },
      );
}

class _Busy extends StatelessWidget {
  const _Busy({required this.text, this.progress});

  final String text;
  final double? progress;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(Spacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            LinearProgressIndicator(value: progress),
            const SizedBox(height: Spacing.md),
            Text(text, style: Theme.of(context).textTheme.bodyLarge),
          ],
        ),
      );
}

class _Message extends StatelessWidget {
  const _Message({required this.text, required this.button, required this.onPressed});

  final String text;
  final String button;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(Spacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            NoteCard(icon: Icons.error_outline_rounded, bold: '', text: text, tone: NoteTone.warn),
            const SizedBox(height: Spacing.md),
            PrimaryPillButton(button, onPressed: onPressed),
          ],
        ),
      );
}

class _ReadyList extends StatelessWidget {
  const _ReadyList({required this.state, required this.vm});

  final RecipeKeeperReady state;
  final RecipeKeeperController vm;

  @override
  Widget build(BuildContext context) {
    final RecipeKeeperReady s = state;
    final bool allChecked = s.rows.every((RecipeKeeperRow it) => it.checked);
    final Color divider = Theme.of(context).colorScheme.outlineVariant;
    final int n = s.checkedCount;
    final String found = '${s.rows.length} recipes found${s.duplicateCount > 0 ? ' · ${s.duplicateCount} already in your box' : ''}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
          child: Row(
            children: <Widget>[
              Expanded(child: Text(found, style: Theme.of(context).textTheme.bodyMedium)),
              TextButton(
                style: composeTextButton,
                onPressed: () => vm.setAll(!allChecked),
                child: Text(allChecked ? 'Select none' : 'Select all'),
              ),
            ],
          ),
        ),
        if (s.warnings.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Spacing.lg, vertical: Spacing.xs),
            child: NoteCard(
              icon: Icons.error_outline_rounded,
              bold: 'Heads up.',
              text: "${s.warnings.length} thing(s) in the export couldn't be read and were left out.",
              tone: NoteTone.warn,
            ),
          ),
        Expanded(
          child: ListView.builder(
            itemCount: s.rows.length + 1,
            itemBuilder: (BuildContext context, int i) {
              if (i == 0) return _RestorePhotosCard(state: s, onRestore: () => unawaited(vm.restorePhotos()));
              final RecipeKeeperRow row = s.rows[i - 1];
              return Column(
                key: ValueKey<String>(row.key),
                children: <Widget>[
                  _RecipeRow(row: row, vm: vm),
                  Divider(height: 1, thickness: 1, color: divider),
                ],
              );
            },
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(Spacing.lg),
            child: PrimaryPillButton(
              n == 1 ? 'Import 1 recipe' : 'Import $n recipes',
              onPressed: () => unawaited(vm.importChecked()),
              enabled: n > 0 && !s.restoring,
            ),
          ),
        ),
      ],
    );
  }
}

/// Recipes already here whose photo was lost: put the export's photo back without importing anything again.
class _RestorePhotosCard extends StatelessWidget {
  const _RestorePhotosCard({required this.state, required this.onRestore});

  final RecipeKeeperReady state;
  final VoidCallback onRestore;

  @override
  Widget build(BuildContext context) {
    final RecipeKeeperReady s = state;
    final int n = s.photos.matches.length;
    final int? done = s.restored;
    if (n == 0 && done == null && s.photos.unsure.isEmpty) return const SizedBox.shrink();
    final List<Widget> children = <Widget>[
      if (done != null)
        NoteCard(
          icon: Icons.photo_library_rounded,
          bold: done == 1 ? '1 photo restored.' : '$done photos restored.',
          text: 'Nothing else about those recipes changed.',
        ),
      if (s.restoreFailed.isNotEmpty)
        NoteCard(
          icon: Icons.error_outline_rounded,
          bold: '',
          text: "Couldn't restore: ${s.restoreFailed.join(', ')}",
          tone: NoteTone.warn,
        ),
      if (n > 0) ...<Widget>[
        NoteCard(
          icon: Icons.photo_library_rounded,
          bold: n == 1 ? '1 recipe in your box lost its photo.' : '$n recipes in your box lost their photos.',
          text: 'This export has them. Only the photo is put back: no second copies, and photos you still have stay.',
        ),
        PrimaryPillButton(
          s.restoring ? 'Restoring…' : (n == 1 ? 'Restore photos for 1 recipe' : 'Restore photos for $n recipes'),
          onPressed: onRestore,
          enabled: !s.restoring,
        ),
      ],
      if (s.photos.unsure.isNotEmpty)
        NoteCard(
          icon: Icons.error_outline_rounded,
          bold: 'Not restored:',
          text: "${s.photos.unsure.join(', ')}. More than one recipe fits, so we didn't guess. Merging duplicates in Tidy "
              'up first usually fixes this.',
          tone: NoteTone.warn,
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
}

class _RecipeRow extends StatelessWidget {
  const _RecipeRow({required this.row, required this.vm});

  final RecipeKeeperRow row;
  final RecipeKeeperController vm;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final RecipeKeeperMapperDuplicate? dup = row.duplicate;
    return Semantics(
      container: true,
      checked: row.checked,
      child: InkWell(
        onTap: () => vm.toggle(row.key),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 72),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Spacing.lg, vertical: Spacing.sm),
            child: Row(
              children: <Widget>[
                CoquinaCheckbox(checked: row.checked),
                const SizedBox(width: Spacing.md),
                _Thumb(row: row, vm: vm),
                const SizedBox(width: Spacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(row.title, style: text.titleMedium, maxLines: 2, overflow: TextOverflow.ellipsis),
                      if (row.tags.isNotEmpty)
                        Text(
                          row.tags.join(' · '),
                          style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      if (dup != null)
                        Text(
                          switch (dup.reason) {
                            RecipeKeeperMapperDuplicateReason.sameRecipeKeeperId => 'Already imported',
                            RecipeKeeperMapperDuplicateReason.sameTitle => 'You have one with this name',
                          },
                          style: text.bodySmall!.copyWith(color: scheme.primary),
                        ),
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

class _Thumb extends StatefulWidget {
  const _Thumb({required this.row, required this.vm});

  final RecipeKeeperRow row;
  final RecipeKeeperController vm;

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
    if (oldWidget.row.key != widget.row.key) {
      _bytes = null;
      _load();
    }
  }

  void _load() {
    if (!widget.row.hasPhoto) return;
    final String key = widget.row.key;
    widget.vm.thumbnail(key).then((Uint8List? b) {
      if (mounted && widget.row.key == key && b != null) setState(() => _bytes = b);
    }, onError: (Object _) {});
  }

  @override
  Widget build(BuildContext context) {
    final Uint8List? b = _bytes;
    final Widget tile = LetterTile(widget.row.title, borderRadius: Radii.thumb);
    return SizedBox(
      width: 56,
      height: 56,
      child: b == null
          ? tile
          : ClipRRect(
              borderRadius: Radii.thumb,
              child: Image.memory(
                b,
                fit: BoxFit.cover,
                semanticLabel: '${widget.row.title} photo',
                cacheWidth: (56 * MediaQuery.devicePixelRatioOf(context)).round(),
                errorBuilder: (BuildContext c, Object e, StackTrace? st) => tile,
              ),
            ),
    );
  }
}

class _DoneSummary extends StatelessWidget {
  const _DoneSummary({required this.summary, required this.onDone});

  final RecipeKeeperSummary summary;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final List<String> lines = <String>[
      if (summary.photos > 0) summary.photos == 1 ? '1 photo copied' : '${summary.photos} photos copied',
      if (summary.skipped > 0) '${summary.skipped} left out',
    ];
    final List<Widget> children = <Widget>[
      Text(summary.imported == 1 ? 'Imported 1 recipe' : 'Imported ${summary.imported} recipes', style: text.headlineSmall),
      if (lines.isNotEmpty) Text(lines.join(' · '), style: text.bodyLarge),
      if (summary.failed.isNotEmpty)
        NoteCard(
          icon: Icons.error_outline_rounded,
          bold: '',
          text: "Couldn't save: ${summary.failed.join(', ')}",
          tone: NoteTone.warn,
        ),
      PrimaryPillButton('Done', onPressed: onDone),
    ];
    return Padding(
      padding: const EdgeInsets.all(Spacing.lg),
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
}
