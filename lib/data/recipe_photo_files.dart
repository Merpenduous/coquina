// Port of core/data/RecipePhotoFiles.kt.
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../domain/misc.dart';

/// Recipe photos this phone keeps as files: `<filesDir>/recipe-photos/<uuid>.jpg`. Not uploaded, not backed up.
abstract final class RecipePhotoFiles {
  static const String dir = 'recipe-photos';

  /// The file called [name] (made by us) in the photo folder, which is created. Only the last path segment of
  /// [name] is used (Kotlin `File(name).name`).
  static File named(Directory filesDir, String name) {
    final Directory d = Directory(p.join(filesDir.path, dir))..createSync(recursive: true);
    return File(p.join(d.path, _lastSegment(name)));
  }

  /// Blocking: call off the UI isolate for big photos.
  static File write(Directory filesDir, Uint8List bytes) {
    final Directory d = Directory(p.join(filesDir.path, dir))..createSync(recursive: true);
    return File(p.join(d.path, '${Ids.newId()}.jpg'))..writeAsBytesSync(bytes);
  }

  /// java.io.File.getName on Android: the text after the last '/'.
  static String _lastSegment(String name) {
    final int i = name.lastIndexOf('/');
    return i < 0 ? name : name.substring(i + 1);
  }
}
