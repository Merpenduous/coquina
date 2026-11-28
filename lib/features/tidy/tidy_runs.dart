// 1.0.12 (Todd: "Can clean up work in background?"): the AI Tidy up runs (Clean up, Organize) belong to the app, not
// to their screens. Leaving the screen no longer stops a run; [TidyRunStrip] above the tab bar shows "Cleaning up 3 of
// 12" with Cancel while it goes, and "ready to review" when it is done. Each answer is saved (TidyRunFile), so if
// the phone kills Coquina the answers already paid for come back as a review the next time.
//
// The AI wait is the network and the server; the app's own share per answer (reading and checking one reply) is
// small. The whole-box work that froze 1.0.11 ("You might also like", Find duplicates) now runs off the main thread
// (common/off_main.dart).
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/spacing.dart';
import '../../domain/tidy/organize.dart';
import '../../services/cloud_services.dart';
import '../shell/providers.dart';
import 'ai_tidy_controller.dart';
import 'tidy_done.dart';
import 'tidy_everything.dart';
import 'tidy_run_file.dart';
import 'tidy_up_screen.dart' show TidyTool;

class TidyRuns {
  TidyRuns(this._cloud, Directory? files, {TidyRunFile? cleanUpFile, TidyRunFile? organizeFile, TidyRunFile? everythingFile})
      : _cleanUpFile = cleanUpFile ?? TidyRunFile(file: TidyRunFile.fileIn(files, 'cleanup')),
        _organizeFile = organizeFile ?? TidyRunFile(file: TidyRunFile.fileIn(files, 'organize')),
        _everythingFile = everythingFile ?? TidyRunFile(file: TidyRunFile.fileIn(files, 'everything')),
        _cleanUpDone = TidyDoneStore(file: TidyDoneStore.fileIn(files, 'cleanup'), withTags: false),
        _organizeDone = TidyDoneStore(file: TidyDoneStore.fileIn(files, 'organize')),
        _simplifyDone = TidyDoneStore(file: TidyDoneStore.fileIn(files, 'simplify'), withTags: false),
        _furtherDone = TidyDoneStore(file: TidyDoneStore.fileIn(files, 'simplify_further'), withTags: false);

  final CloudServices _cloud;
  final TidyRunFile _cleanUpFile;
  final TidyRunFile _organizeFile;
  final TidyDoneStore _cleanUpDone;
  final TidyDoneStore _organizeDone;
  final TidyRunFile _everythingFile;
  final TidyDoneStore _simplifyDone;
  final TidyDoneStore _furtherDone;

  /// Made on first use: each reads the recipe box and asks the server for the quota.
  CleanUpController get cleanUp => _cleanUp ??= _watch(CleanUpController(_cloud, runFile: _cleanUpFile, done: _cleanUpDone));
  OrganizeController get organize => _organize ??= _watch(OrganizeController(_cloud, runFile: _organizeFile, done: _organizeDone));
  CleanUpController? _cleanUp;
  OrganizeController? _organize;

  /// Todd's change (1.0.39): Tidy everything, sharing the two tools' "done" lists.
  TidyEverythingController get everything => _everything ??= () {
        final TidyEverythingController c = TidyEverythingController(
          _cloud,
          runFile: _everythingFile,
          cleanUpDone: _cleanUpDone,
          organizeDone: _organizeDone,
          simplifyDone: _simplifyDone,
          furtherDone: _furtherDone,
          busyElsewhere: () =>
              _cleanUp?.state.value.stage == AiStage.running || _organize?.state.value.stage == AiStage.running,
          onMarked: () {
            unawaited(_cleanUp?.recount());
            unawaited(_organize?.recount());
          },
        );
        c.state.addListener(_changed);
        return c;
      }();
  TidyEverythingController? _everything;

  /// A single tool may not start while Tidy everything is sending.
  bool get everythingRunning => _everything?.state.value.stage == EverythingStage.running;

  /// Bumped when either run changes (the strip listens).
  final ValueNotifier<int> changes = ValueNotifier<int>(0);

  final Set<TidyTool> _open = <TidyTool>{};

  C _watch<C extends AiTidyController<Object?>>(C c) {
    c.state.addListener(_changed);
    c.blockedBy = () => everythingRunning;
    return c;
  }

  void _changed() => changes.value++;

  /// The screen of [tool] is showing (the strip leaves that run to it).
  void opened(TidyTool tool) {
    _open.add(tool);
    _changed();
  }

  void closed(TidyTool tool) {
    _open.remove(tool);
    _changed();
  }

  bool isOpen(TidyTool tool) => _open.contains(tool);

  /// At start: a run saved by an app that was closed mid-way is brought back, so the strip can offer its review.
  Future<void> wakeSaved() async {
    if (_cleanUp == null && await _cleanUpFile.read() != null) cleanUp;
    if (_organize == null && await _organizeFile.read() != null) organize;
    if (_everything == null && await _everythingFile.read() != null) everything;
  }

  EverythingState? get everythingState => _everything?.state.value;

  /// What the strip shows for [tool], or null.
  AiTidyState<Object?>? stateOf(TidyTool tool) => switch (tool) {
        TidyTool.cleanUp => _cleanUp?.state.value,
        TidyTool.organize => _organize?.state.value,
        _ => null,
      };

  void cancel(TidyTool tool) => switch (tool) {
        TidyTool.cleanUp => _cleanUp?.stopRun(),
        TidyTool.organize => _organize?.stopRun(),
        TidyTool.everything => _everything?.stopRun(),
        _ => null,
      };

  void dispose() {
    _cleanUp?.dispose();
    _organize?.dispose();
    _everything?.dispose();
    changes.dispose();
  }
}

final Provider<TidyRuns> tidyRunsProvider = Provider<TidyRuns>((Ref ref) {
  final TidyRuns runs = TidyRuns(ref.watch(cloudServicesProvider), ref.watch(appFilesDirProvider));
  ref.onDispose(runs.dispose);
  return runs;
});

/// One line per AI Tidy up run that is going or waiting for review, above the tab bar.
class TidyRunStrip extends ConsumerStatefulWidget {
  const TidyRunStrip({super.key, required this.onOpen});

  final ValueChanged<TidyTool> onOpen;

  @override
  ConsumerState<TidyRunStrip> createState() => _TidyRunStripState();
}

class _TidyRunStripState extends ConsumerState<TidyRunStrip> {
  late final TidyRuns _runs = ref.read(tidyRunsProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_runs.wakeSaved().then((_) {}, onError: (Object _) {}));
  }

  static String _name(TidyTool t) => t == TidyTool.cleanUp ? 'Clean up' : 'Organize';

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
        valueListenable: _runs.changes,
        builder: (BuildContext context, int _, Widget? _) {
          final List<Widget> lines = <Widget>[
            for (final TidyTool t in <TidyTool>[TidyTool.cleanUp, TidyTool.organize])
              if (_line(context, t) case final Widget w) w,
            if (_everythingLine(context) case final Widget w) w,
          ];
          return lines.isEmpty ? const SizedBox.shrink() : Column(mainAxisSize: MainAxisSize.min, children: lines);
        },
      );

  Widget? _everythingLine(BuildContext context) {
    final EverythingState? s = _runs.everythingState;
    if (s == null || _runs.isOpen(TidyTool.everything)) return null;
    final bool running = s.stage == EverythingStage.running;
    final String text;
    if (running) {
      final (int done, int total) = s.progress;
      text = s.stopping
          ? 'Tidy everything: cancelling after this one…'
          : 'Tidy everything: ${s.phase.verb.toLowerCase()}${total > 0 ? ' ${(done + 1).clamp(1, total)} of $total' : ''}…';
    } else if (s.stage == EverythingStage.review && s.hasRows) {
      final int n = s.cleanRows.length + s.organizeRows.length + s.simplifyRows.length;
      text = 'Tidy everything: ${n == 1 ? '1 change' : '$n changes'} ready to review';
    } else {
      return null;
    }
    return _strip(context, TidyTool.everything, text, running: running, stopping: s.stopping,
        value: s.progress.$2 == 0 ? null : s.progress.$1 / s.progress.$2);
  }

  Widget? _line(BuildContext context, TidyTool t) {
    final AiTidyState<Object?>? s = _runs.stateOf(t);
    if (s == null || _runs.isOpen(t)) return null;
    final String text;
    final bool running = s.stage == AiStage.running;
    if (running) {
      final (int done, int total) = s.progress;
      text = s.stopping
          ? '${_name(t)}: cancelling after this one…'
          : switch (batchProgressLabel(done, total, t == TidyTool.organize ? OrganizeLogic.batch : 1, s.selected.length)) {
              final String range => '${t == TidyTool.cleanUp ? 'Cleaning up' : 'Organizing'}: ${range.toLowerCase()}…',
              null => '${_name(t)}: asking advanced features…',
            };
    } else if (s.stage == AiStage.review && s.rows.isNotEmpty) {
      text = '${_name(t)}: ${s.rows.length == 1 ? '1 change' : '${s.rows.length} changes'} ready to review';
    } else {
      return null;
    }
    return _strip(context, t, text, running: running, stopping: s.stopping,
        value: s.progress.$2 == 0 ? null : s.progress.$1 / s.progress.$2);
  }

  Widget _strip(BuildContext context, TidyTool t, String text,
      {required bool running, required bool stopping, required double? value}) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextStyle label = Theme.of(context).textTheme.labelLarge!.copyWith(color: scheme.onPrimaryContainer);
    return Material(
      key: ValueKey<String>('tidy-run-${t.name}'),
      color: scheme.primaryContainer,
      child: InkWell(
        onTap: () => widget.onOpen(t),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
            child: Row(
              children: <Widget>[
                if (running) ...<Widget>[
                  SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      value: value,
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(width: Spacing.md),
                ],
                Expanded(child: Text(text, style: label)),
                if (running && !stopping)
                  TextButton(onPressed: () => _runs.cancel(t), child: const Text('Cancel'))
                else if (!running)
                  Text('Review', style: label),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
