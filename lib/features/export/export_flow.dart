// Todd's change (1.0.15): "Make a Coquina export." Settings > Export my recipes: a small sheet with what else to
// include, then a dialog that shows "Exporting 120 of 480" with Cancel, and at the end offers the share sheet (which
// also saves to Files / Drive / Downloads). The file is written by services/export/coquina_export.dart, off the main
// isolate.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../app_version.dart';
import '../../design/spacing.dart';
import '../../services/export/coquina_export.dart';
import '../grocery/grocery_controller.dart' show StoreBookFile;
import '../shell/providers.dart';

const String exportLabel = 'Export my recipes';
const String exportBody = 'One file with every recipe, photo, rating, note and cook. Keep it safe, or open it in '
    'Coquina on another phone.';

/// The sheet, then the export. Nothing is written when the sheet is closed.
Future<void> startCoquinaExport(BuildContext context) async {
  final CoquinaExportOptions? options = await showModalBottomSheet<CoquinaExportOptions>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useRootNavigator: true,
    builder: (BuildContext ctx) => const ExportOptionsSheet(),
  );
  if (options == null || !context.mounted) return;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    useRootNavigator: true,
    builder: (BuildContext ctx) => ExportProgressDialog(options: options),
  );
}

class ExportOptionsSheet extends StatefulWidget {
  const ExportOptionsSheet({super.key});

  @override
  State<ExportOptionsSheet> createState() => _ExportOptionsSheetState();
}

class _ExportOptionsSheetState extends State<ExportOptionsSheet> {
  bool _plan = false;
  bool _pantry = false;
  bool _grocery = false;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    Widget tick(String key, String title, bool value, void Function(bool) set) => CheckboxListTile(
          key: ValueKey<String>(key),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: Text(title, style: text.bodyLarge),
          value: value,
          onChanged: (bool? v) => setState(() => set(v ?? false)),
        );
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(Spacing.lg, 0, Spacing.lg, Spacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Semantics(header: true, child: Text(exportLabel, style: text.headlineSmall)),
            const SizedBox(height: Spacing.sm),
            Text(
              'Every recipe goes in, with its photos, ratings, notes, tags, courses and the times you made it. '
              'Also include:',
              style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: Spacing.sm),
            tick('export-plan', 'Meal plan', _plan, (bool v) => _plan = v),
            tick('export-pantry', 'Pantry', _pantry, (bool v) => _pantry = v),
            tick('export-grocery', 'Grocery list and stores', _grocery, (bool v) => _grocery = v),
            const SizedBox(height: Spacing.md),
            FilledButton(
              key: const ValueKey<String>('export-go'),
              onPressed: () => Navigator.of(context)
                  .pop(CoquinaExportOptions(plan: _plan, pantry: _pantry, grocery: _grocery)),
              child: const Text('Export'),
            ),
            TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          ],
        ),
      ),
    );
  }
}

class ExportProgressDialog extends ConsumerStatefulWidget {
  const ExportProgressDialog({super.key, required this.options});

  final CoquinaExportOptions options;

  @override
  ConsumerState<ExportProgressDialog> createState() => _ExportProgressDialogState();
}

class _ExportProgressDialogState extends ConsumerState<ExportProgressDialog> {
  final CoquinaExportRun _run = CoquinaExportRun();
  int _done = 0;
  int? _total;
  String? _path;
  CoquinaWriteResult? _result;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_go());
  }

  @override
  void dispose() {
    if (_result == null) _run.cancel();
    super.dispose();
  }

  Future<void> _go() async {
    try {
      final Directory dir = ref.read(appCacheDirProvider) ?? Directory.systemTemp;
      final DateTime now = ref.read(clockProvider)();
      final StoreBookFile stores = ref.read(storeBookProvider);
      final CoquinaExportJob job = await CoquinaExport.gather(
        ref.read(cloudServicesProvider).data,
        dir: dir,
        now: now,
        app: appVersion,
        options: widget.options,
        stores: () async {
          await stores.load();
          return <String, Object?>{'book': stores.book.value.toJson(), 'history': stores.history.value};
        },
      );
      if (!mounted || _run.cancelled) return;
      final CoquinaWriteResult r = await CoquinaExport.write(job, run: _run, progress: (int done, int total) {
        if (mounted) {
          setState(() {
            _done = done;
            _total = total;
          });
        }
      });
      if (mounted) {
        setState(() {
          _result = r;
          _path = job.outPath;
        });
      }
    } on CoquinaExportCancelled {
      // closed by Cancel
    } on Object {
      if (mounted && !_run.cancelled) setState(() => _failed = true);
    }
  }

  void _cancel() {
    _run.cancel();
    Navigator.of(context).pop();
  }

  Future<void> _share() async {
    final String? path = _path;
    if (path == null) return;
    await ref
        .read(platformActionsProvider)
        .shareFile(path: path, mimeType: 'application/zip', subject: p.basename(path));
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final CoquinaWriteResult? r = _result;
    final String title;
    final List<Widget> body;
    final List<Widget> actions;
    if (_failed) {
      title = "Couldn't export";
      body = <Widget>[Text('Something went wrong, so no file was made. Try again.', style: text.bodyMedium)];
      actions = <Widget>[TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Close'))];
    } else if (r != null) {
      String n(int count, String one) => count == 1 ? '1 $one' : '$count ${one}s';
      title = 'Export ready';
      body = <Widget>[
        Text(p.basename(_path!), style: text.titleSmall),
        const SizedBox(height: Spacing.xs),
        Text('${n(r.recipes, 'recipe')}, ${n(r.photos, 'photo')}, ${n(r.cooks, 'cook')}.',
            style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant)),
        const SizedBox(height: Spacing.sm),
        Text('Share it, or save it to your files. To bring it back, use Import from a file.', style: text.bodyMedium),
      ];
      actions = <Widget>[
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Done')),
        FilledButton.icon(
          key: const ValueKey<String>('export-share'),
          onPressed: () => unawaited(_share()),
          icon: const Icon(Icons.ios_share_rounded),
          label: const Text('Share'),
        ),
      ];
    } else {
      final int? total = _total;
      title = 'Exporting';
      body = <Widget>[
        Text(total == null ? 'Getting your recipes ready' : 'Exporting $_done of $total', style: text.bodyMedium),
        const SizedBox(height: Spacing.md),
        LinearProgressIndicator(value: total == null || total == 0 ? null : _done / total),
      ];
      actions = <Widget>[TextButton(onPressed: _cancel, child: const Text('Cancel'))];
    }
    return PopScope(
      canPop: false,
      child: AlertDialog(
        title: Text(title, style: text.headlineSmall),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: body,
        ),
        actions: actions,
      ),
    );
  }
}
