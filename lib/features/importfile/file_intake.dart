// Port of ui/importfile/FileIntake.kt (the copy half) and ZipIntake.kt (the picker types).
//
// Kotlin reads a content:// or file:// uri through the ContentResolver. Here a picked or shared file arrives as a local
// path or a `file:` uri (PlatformActions.pickFile copies a content:// document out first), so the copy reads a File.
// `fileUriOf` and its own-storage check are in features/common/intake.dart (IntakePolicy; Phase 6), with the native
// content:// copy in IntakeChannel.kt. `letGo` / `keepReadAccess` are not needed: a picked document is copied out at
// once by file_picker (PlatformActions.pickFile) and only that private copy's path is kept, so nothing reads the
// content:// uri again after the picker returns (HANDOVER "Phase 6 (build)").
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../domain/kotlin_compat.dart';
import '../../domain/misc.dart';
import '../../importer/file/java_io.dart';
import '../../importer/file/safety.dart';
import '../../services/importfile/file_imports.dart';

/// The private copy of a picked or shared file, and the folder the importer may work in. [release] deletes both.
class ImportFileCopy {
  ImportFileCopy(this.file, this.displayName);

  final File file;
  final String displayName;

  late final Directory workDir = Directory(p.join(file.parent.path, '${_beforeDot(p.basename(file.path))}-work'));

  static String _beforeDot(String name) {
    final int i = name.indexOf('.');
    return i < 0 ? name : name.substring(0, i);
  }

  /// Blocking.
  void release() {
    try {
      if (file.existsSync()) file.deleteSync();
    } on Object {
      // File.delete() returns false
    }
    try {
      if (workDir.existsSync()) workDir.deleteSync(recursive: true);
    } on Object {
      // deleteRecursively() returns false
    }
    FileIntake.inUse.removeAll(<String>{p.basename(file.path), p.basename(workDir.path)});
  }
}

/// How the copy went.
sealed class Copied {
  const Copied();
}

final class CopiedOk extends Copied {
  const CopiedOk(this.copy);

  final ImportFileCopy copy;
}

final class CopiedTooBig extends Copied {
  const CopiedTooBig();
}

final class CopiedFailed extends Copied {
  const CopiedFailed();
}

final class CopiedCancelled extends Copied {
  const CopiedCancelled();
}

/// How any file reaches the Import screen: the picker (or, once the platform intake is wired, Share / Open with).
abstract final class FileIntake {
  /// The picker shows everything: what a file is, is decided by its content, and providers label exports every which
  /// way.
  static const List<String> pickerTypes = <String>['*/*'];

  /// Names in the copy folder that are being read or imported right now; everything else there is left over.
  static final Set<String> inUse = <String>{};

  static final RegExp _safeExtension = RegExp(r'^[a-z0-9]{1,16}$');

  static Directory dir(Directory cacheDir) => Directory(p.join(cacheDir.path, FileImports.cacheDirName));

  /// A `file:` uri or a plain path, as the local file it names (null when it is neither).
  static File? fileOf(String uri) {
    try {
      if (uri.startsWith('file:')) return File(Uri.parse(uri).toFilePath());
      if (uri.contains('://')) return null; // content:// and the like: not readable here
      return File(uri);
    } on Object {
      return null;
    }
  }

  static String _nameOf(File f) {
    final String n = p.basename(f.path);
    return n.length > 200 ? n.substring(0, 200) : n;
  }

  /// Blocking. A copy already in the copy folder (made by the platform intake) is adopted as it is.
  static Copied copy(Directory cacheDir, String uri, {bool Function()? cancelled}) {
    final Directory d = dir(cacheDir);
    final File? source = fileOf(uri);
    if (source == null) return const CopiedFailed();
    final ImportFileCopy? adopted = _adopt(d, source);
    if (adopted != null) return CopiedOk(adopted);
    final String name = _nameOf(source);
    final int dot = name.lastIndexOf('.');
    final String rawExt = dot < 0 ? '' : name.substring(dot + 1).kotlinLowercase();
    final String ext = _safeExtension.hasMatch(rawExt) ? rawExt : 'bin';
    final ImportFileCopy made = ImportFileCopy(File(p.join(d.path, '${Ids.newId()}.$ext')), name);
    inUse.addAll(<String>{p.basename(made.file.path), p.basename(made.workDir.path)});
    ImportCopyResult result;
    try {
      if (!source.existsSync()) {
        result = ImportCopyResult.failed;
      } else {
        final FileInputStream input = FileInputStream(source);
        try {
          result = ImportCopy.copy(input, made.file, cancelled: cancelled);
        } finally {
          input.close();
        }
      }
    } on Object {
      result = ImportCopyResult.failed;
    }
    if (result == ImportCopyResult.ok) return CopiedOk(made);
    made.release();
    return switch (result) {
      ImportCopyResult.tooBig => const CopiedTooBig(),
      ImportCopyResult.cancelled => const CopiedCancelled(),
      _ => const CopiedFailed(),
    };
  }

  static ImportFileCopy? _adopt(Directory d, File file) {
    try {
      if (!file.existsSync()) return null;
      if (!d.existsSync() || file.parent.resolveSymbolicLinksSync() != d.resolveSymbolicLinksSync()) return null;
    } on Object {
      return null;
    }
    final ImportFileCopy c = ImportFileCopy(file, p.basename(file.path));
    inUse.addAll(<String>{p.basename(c.file.path), p.basename(c.workDir.path)});
    return c;
  }

  /// Drops what a closed app left behind. Blocking.
  static void sweep(Directory cacheDir) {
    final Directory d = dir(cacheDir);
    if (!d.existsSync()) return;
    try {
      for (final FileSystemEntity it in d.listSync()) {
        if (inUse.contains(p.basename(it.path))) continue;
        try {
          it.deleteSync(recursive: true);
        } on Object {
          // deleteRecursively() returns false
        }
      }
    } on Object {
      // listFiles() returns null
    }
  }
}
