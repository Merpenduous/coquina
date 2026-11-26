// Port of ui/add/ImportLinkScreen.kt.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/components.dart';
import '../../design/spacing.dart';
import '../shell/providers.dart';
import 'add_controllers.dart';
import 'form_fields.dart';

class ImportLinkScreen extends ConsumerStatefulWidget {
  const ImportLinkScreen({
    super.key,
    this.initialUrl,
    required this.onClose,
    required this.onImported,
    required this.onWriteOwn,
    this.onBrowse,
  });

  final String? initialUrl;
  final VoidCallback onClose;
  final ValueChanged<String> onImported;
  final VoidCallback onWriteOwn;

  /// Todd's change (1.0.17): open the in-app browser (its only way in), on the link typed here if there is one.
  final ValueChanged<String?>? onBrowse;

  @override
  ConsumerState<ImportLinkScreen> createState() => _ImportLinkScreenState();
}

class _ImportLinkScreenState extends ConsumerState<ImportLinkScreen> {
  late final ImportLinkController _vm = ImportLinkController(
    ref.read(cloudServicesProvider),
    ref.read(recipeImporterProvider),
    widget.initialUrl,
  );

  @override
  void initState() {
    super.initState();
    _vm.state.addListener(_navigate);
    // Fable-pass fix: Kotlin read the clipboard here, on every open (Android 12+ then shows "pasted from your
    // clipboard" each time). The clipboard is now read only when "Paste a copied link" is tapped.
  }

  void _navigate() {
    final String? key = _vm.state.value.importedKey;
    if (key == null) return;
    _vm.onNavigated();
    widget.onImported(key);
  }

  @override
  void dispose() {
    _vm.state.removeListener(_navigate);
    _vm.dispose();
    super.dispose();
  }

  void _go() {
    FocusScope.of(context).unfocus();
    _vm.import();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return Material(
      color: scheme.surface,
      child: ValueListenableBuilder<ImportLinkUiState>(
        valueListenable: _vm.state,
        builder: (BuildContext context, ImportLinkUiState state, _) {
          final bool loading = state.status is ImportLoading;
          final ImportStatus status = state.status;
          final ImportFailed? failed = status is ImportFailed ? status : null;
          return Column(
            children: <Widget>[
              SubTopBar(title: 'Import a recipe', navIcon: Icons.close_rounded, navDescription: 'Close', onNav: widget.onClose),
              Expanded(
                child: SingleChildScrollView(
                  padding: EdgeInsets.only(
                    left: Spacing.lg,
                    right: Spacing.lg,
                    bottom: MediaQuery.paddingOf(context).bottom + MediaQuery.viewInsetsOf(context).bottom,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: spaced(<Widget>[
                      SyncedTextField(
                        value: state.url,
                        onChanged: _vm.setUrl,
                        label: 'Recipe link',
                        placeholder: 'https://',
                        prefixIcon: const Icon(Icons.link_rounded),
                        enabled: !loading,
                        keyboardType: TextInputType.url,
                        textInputAction: TextInputAction.go,
                        capitalization: TextCapitalization.none,
                        autocorrect: false,
                        onSubmitted: (_) => _go(),
                      ),
                      // Fable-pass fix: a deliberate "Paste a copied link" instead of reading the clipboard on open.
                      if (!loading && state.url.trim().isEmpty)
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: TagChip(
                            text: 'Paste a copied link',
                            selected: false,
                            icon: Icons.content_paste_rounded,
                            onPressed: () {
                              FocusScope.of(context).unfocus();
                              _vm.pasteFromClipboard(ref.read(platformActionsProvider));
                            },
                          ),
                        ),
                      if (state.clipboardNote != null)
                        Text(
                          state.clipboardNote!,
                          style: theme.textTheme.bodySmall!.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      if (loading)
                        Semantics(
                          liveRegion: true,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: spaced(<Widget>[
                              Text(
                                'Reading the page…',
                                style: theme.textTheme.bodyMedium!.copyWith(color: scheme.onSurface),
                              ),
                              const LinearProgressIndicator(),
                              OutlinePillButton('Cancel', onPressed: _vm.cancel),
                            ], Spacing.sm),
                          ),
                        )
                      else if (failed != null)
                        Semantics(
                          liveRegion: true,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              NoteCard(
                                icon: Icons.error_outline_rounded,
                                bold: '',
                                text: failed.error.message,
                                tone: NoteTone.warn,
                              ),
                              const SizedBox(height: Spacing.sm),
                              Wrap(
                                spacing: Spacing.sm,
                                runSpacing: Spacing.sm,
                                children: <Widget>[
                                  PrimaryPillButton('Try again', onPressed: _vm.import, enabled: state.canImport),
                                  OutlinePillButton(
                                    'Write it in instead',
                                    onPressed: widget.onWriteOwn,
                                    icon: Icons.edit_note_rounded,
                                  ),
                                ],
                              ),
                            ],
                          ),
                        )
                      else
                        PrimaryPillButton('Import', onPressed: _go, enabled: state.canImport),
                      // Todd's change (1.0.17): or find the recipe in the in-app browser and add it from there.
                      if (!loading && widget.onBrowse != null)
                        OutlinePillButton(
                          'Browse',
                          icon: Icons.travel_explore_rounded,
                          onPressed: () {
                            FocusScope.of(context).unfocus();
                            final String typed = state.url.trim();
                            widget.onBrowse!(typed.isEmpty ? null : typed);
                          },
                        ),
                      Padding(
                        padding: const EdgeInsets.only(top: Spacing.xs, bottom: Spacing.lg),
                        child: Text(
                          'We read one page and keep the link to the original site.',
                          style: theme.textTheme.bodySmall!.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ),
                    ], Spacing.md),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
