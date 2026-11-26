// Todd's change (1.0.15): "Make a Coquina export." Settings > Export my recipes gathers the box here (a few queries)
// and writes the .coquina in another isolate, so a big box with hundreds of photos never stalls the screen. Progress
// comes back as (recipes done, recipes); Cancel stops the isolate and the half-written file is deleted.
//
// Under `flutter test` it runs in place (a widget test's fake clock never lets another isolate answer), with a yield
// after each recipe so progress can be drawn.
import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import '../../data/data_container.dart';
import '../../domain/kotlin_compat.dart';
import '../../domain/model/models.dart';
import '../../importer/file/coquina_box.dart';
import '../firebase/firebase_provider.dart';

export '../../importer/file/coquina_box.dart' show CoquinaExportCancelled, CoquinaExportJob, CoquinaWriteResult;

/// The ticks on the sheet before an export. Recipes, ratings, notes, cooks and photos always go.
final class CoquinaExportOptions {
  const CoquinaExportOptions({this.plan = false, this.pantry = false, this.grocery = false});

  final bool plan;
  final bool pantry;

  /// The grocery list and the stores (with their learned aisle order).
  final bool grocery;
}

/// One export: [cancel] stops it (the file is deleted). Safe to call more than once.
final class CoquinaExportRun {
  bool _cancelled = false;
  void Function()? _kill;

  bool get cancelled => _cancelled;

  void cancel() {
    _cancelled = true;
    _kill?.call();
  }
}

abstract final class CoquinaExport {
  /// Old exports in [dir] are removed first: the share sheet has a copy by then, and they only take room.
  static const String folder = 'exports';

  /// Reads everything the export needs. Only "my" recipes (Recipe.boxId == myBox), not group boxes, which belong
  /// to other people. [stores] answers StoreBookFile's JSON when the grocery list is ticked.
  static Future<CoquinaExportJob> gather(
    DataContainer data, {
    required Directory dir,
    required DateTime now,
    required String app,
    CoquinaExportOptions options = const CoquinaExportOptions(),
    Future<Map<String, Object?>?> Function()? stores,
  }) async {
    final Directory out = Directory(p.join(dir.path, folder));
    try {
      if (out.existsSync()) out.deleteSync(recursive: true);
    } on FileSystemException {
      // a file still open in a share target: kept, written beside
    }
    final List<Recipe> recipes = <Recipe>[
      for (final Recipe r in await data.recipes.all())
        if (r.boxId == myBox) r,
    ]..sort((Recipe a, Recipe b) => a.createdAt != b.createdAt ? a.createdAt.compareTo(b.createdAt) : a.id.compareTo(b.id));
    return CoquinaExportJob(
      outPath: p.join(out.path, CoquinaBox.fileName(now)),
      app: app,
      exportedAt: now.millisecondsSinceEpoch,
      recipes: recipes,
      cooks: await data.recipes.allCooks(),
      plan: options.plan ? await data.plan.range(longMinValue, longMaxValue) : null,
      pantry: options.pantry ? await data.pantry.all() : null,
      grocery: options.grocery ? await data.grocery.all() : null,
      stores: options.grocery && stores != null ? await stores() : null,
    );
  }

  /// Writes [job]. Throws [CoquinaExportCancelled] after [CoquinaExportRun.cancel]; anything else is a failure.
  static Future<CoquinaWriteResult> write(
    CoquinaExportJob job, {
    void Function(int done, int total)? progress,
    CoquinaExportRun? run,
    bool? inPlace,
  }) async {
    final CoquinaExportRun r = run ?? CoquinaExportRun();
    if (inPlace ?? FirebaseProvider.isUnderTests) {
      return CoquinaBoxWriter.write(job,
          progress: progress, cancelled: () => r.cancelled, breathe: () => Future<void>.delayed(Duration.zero));
    }
    final ReceivePort port = ReceivePort();
    final Completer<CoquinaWriteResult> done = Completer<CoquinaWriteResult>();
    SendPort? control;
    bool exited = false;
    void finish(Object? error, [CoquinaWriteResult? result]) {
      if (done.isCompleted) return;
      if (result != null) {
        done.complete(result);
      } else {
        done.completeError(error ?? const CoquinaExportCancelled());
      }
    }

    // Cancel is answered at once; the isolate stops after the recipe it is on and deletes its half-written file.
    r._kill = () {
      control?.send('cancel');
      finish(const CoquinaExportCancelled());
    };
    port.listen((Object? m) {
      if (m is SendPort) {
        control = m;
        if (r.cancelled) m.send('cancel');
      } else if (m is List && m.length == 3 && m[0] == 'p') {
        if (!r.cancelled) progress?.call(m[1] as int, m[2] as int);
      } else if (m is CoquinaWriteResult) {
        if (r.cancelled) {
          _deleteQuietly(job.outPath);
        } else {
          finish(null, m);
        }
      } else if (m is List && m.length == 2 && m[0] == 'e') {
        finish(Exception(m[1]));
      } else if (m == null) {
        // The isolate ended (after its answer, or without one: out of memory).
        exited = true;
        port.close();
        if (!done.isCompleted) _deleteQuietly(job.outPath);
        finish(r.cancelled ? const CoquinaExportCancelled() : Exception('The export stopped.'));
      }
    });
    try {
      await Isolate.spawn<(CoquinaExportJob, SendPort)>(_entry, (job, port.sendPort),
          onExit: port.sendPort, debugName: 'coquina-export');
    } on Object catch (e) {
      if (!exited) port.close();
      finish(e);
    }
    return done.future;
  }

  static Future<void> _entry((CoquinaExportJob, SendPort) a) async {
    final (CoquinaExportJob job, SendPort port) = a;
    final ReceivePort control = ReceivePort();
    bool cancelled = false;
    control.listen((Object? m) => cancelled = cancelled || m == 'cancel');
    port.send(control.sendPort);
    try {
      final CoquinaWriteResult r = await CoquinaBoxWriter.write(
        job,
        progress: (int done, int total) => port.send(<Object>['p', done, total]),
        cancelled: () => cancelled,
        // Lets the cancel message in between recipes.
        breathe: () => Future<void>.delayed(Duration.zero),
      );
      port.send(r);
    } on CoquinaExportCancelled {
      // the writer deleted the file
    } on Object catch (e) {
      port.send(<Object>['e', '$e']);
    } finally {
      control.close();
    }
  }

  static void _deleteQuietly(String path) {
    try {
      final File f = File(path);
      if (f.existsSync()) f.deleteSync();
    } on Object {
      // nothing more to do
    }
  }
}
