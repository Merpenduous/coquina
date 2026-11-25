// Tests for lib/domain/recipe_photos.dart. The two `photos...` tests are TidyLogicTest.photos_missingFileIsNoPhoto and
// photos_afterSync (Kotlin), same inputs and expectations; TidyLogicTest itself is ported in Wave 3. The fixture
// recipe_photos_kotlin.json holds what the real RecipePhotos.kt answered for 41 photo strings on JDK 21 / Windows.
import 'dart:convert';
import 'dart:io';

import 'package:coquina/domain/recipe_photos.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;
  late File real;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('coquina-photos');
    real = File('${dir.path}${Platform.pathSeparator}photo.jpg')..writeAsBytesSync(<int>[1]);
  });

  tearDown(() => dir.deleteSync(recursive: true));

  // TidyLogicTest.photos_missingFileIsNoPhoto
  test('photosMissingFileIsNoPhoto', () {
    expect(RecipePhotos.usable('/data/user/0/app/files/recipe-photos/gone.jpg'), isNull);
    expect(RecipePhotos.usable('file:///data/gone.jpg'), isNull);
    expect(RecipePhotos.usable(null), isNull);
    expect(RecipePhotos.usable(real.path), real.path);
    // Kotlin passes real.toURI().toString(): 'file:/C:/...' or 'file:/tmp/...' (one slash, no authority).
    expect(RecipePhotos.isWorkingLocal('file:${Uri.file(real.absolute.path).path}'), isTrue);
    expect(RecipePhotos.isWorkingLocal(Uri.file(real.path).toString()), isTrue); // Android Uri.fromFile's file:/// form
    for (final String it in <String>['https://a.com/x.jpg', 'android.resource://p/drawable/x']) {
      expect(RecipePhotos.usable(it), it);
      expect(RecipePhotos.isLocal(it), isFalse);
    }
  });

  // TidyLogicTest.photos_afterSync
  test('photosAfterSync', () {
    final String path = real.path;
    const String dead = '/other/phone.jpg';
    expect(RecipePhotos.afterSync(path, dead), path);
    expect(RecipePhotos.afterSync(path, null), path);
    expect(RecipePhotos.afterSync(path, 'https://a/x.jpg'), path);
    expect(RecipePhotos.afterSync('https://a/x.jpg', dead), 'https://a/x.jpg');
    expect(RecipePhotos.afterSync('https://a/x.jpg', 'https://a/y.jpg'), 'https://a/y.jpg');
    expect(RecipePhotos.afterSync('https://a/x.jpg', null), isNull);
    expect(RecipePhotos.afterSync(dead, 'https://a/x.jpg'), 'https://a/x.jpg');
  });

  test('matches the Kotlin RecipePhotos.kt: isLocal everywhere, fileOf paths on Windows', () {
    final Map<String, Object?> kotlin =
        jsonDecode(File('test/domain/recipe_photos_kotlin.json').readAsStringSync()) as Map<String, Object?>;
    final List<Object?> rows = kotlin['photos']! as List<Object?>;
    expect(rows, hasLength(41));
    final List<String> problems = <String>[];
    for (final Object? r in rows) {
      final Map<String, Object?> row = r! as Map<String, Object?>;
      final String photo = row['photo']! as String;
      if (RecipePhotos.isLocal(photo) != row['isLocal']) problems.add('isLocal(${jsonEncode(photo)}): Kotlin ${row['isLocal']}');
      final String? path = RecipePhotos.fileOf(photo)?.path;
      final String? kotlinPath = row['file'] as String?;
      // The Kotlin paths are WinNTFileSystem's; elsewhere only "is there a file at all" can be compared.
      final bool ok = Platform.isWindows ? path == kotlinPath : (path == null) == (kotlinPath == null);
      if (!ok) problems.add('fileOf(${jsonEncode(photo)}) = ${jsonEncode(path)}: Kotlin ${jsonEncode(kotlinPath)}');
    }
    expect(problems, isEmpty);
  });

  group('isLocal', () {
    test('a path, a file or content uri and a drive letter are local, after Kotlin trim', () {
      for (final String p in <String>['/x.jpg', 'file:/x.jpg', 'FILE:///x.jpg', 'content://m/1', 'Content:x', r'C:\x.jpg', 'c:/x.jpg', ' \t/x.jpg']) {
        expect(RecipePhotos.isLocal(p), isTrue, reason: p);
      }
      for (final String? p in <String?>[null, '', '   ', 'https://a/x.jpg', 'x.jpg', 'C:x.jpg', '1:/x', 'C:\\x\ny', '\u0085/x.jpg']) {
        expect(RecipePhotos.isLocal(p), isFalse, reason: jsonEncode(p));
      }
    });
  });

  group('fileOf and isMissing', () {
    test('content uris are trusted and have no file', () {
      expect(RecipePhotos.fileOf('content://media/1'), isNull);
      expect(RecipePhotos.isMissing('content://media/1'), isFalse);
      expect(RecipePhotos.usable('content://media/1'), 'content://media/1');
      expect(RecipePhotos.isWorkingLocal('content://media/1'), isTrue);
    });

    test('a file uri is parsed like java.net.URI + File(URI)', () {
      expect(RecipePhotos.fileOf('file://host/x.jpg'), isNull); // authority
      expect(RecipePhotos.fileOf('file:///x.jpg?q'), isNull); // query
      expect(RecipePhotos.fileOf('file:///x.jpg#f'), isNull); // fragment
      expect(RecipePhotos.fileOf('file:x.jpg'), isNull); // opaque
      expect(RecipePhotos.fileOf('file:///a b.jpg'), isNull); // illegal character
      expect(RecipePhotos.fileOf('file:///a%2.jpg'), isNull); // bad escape
      expect(RecipePhotos.fileOf('f\u0131le:/x.jpg'), isNull); // ignore-case let it in, URI refuses the scheme
      expect(RecipePhotos.isMissing('file://host/x.jpg'), isTrue);
      final String sep = Platform.pathSeparator;
      expect(RecipePhotos.fileOf('file:///data/a%20b.jpg')!.path, '${sep}data${sep}a b.jpg');
      expect(RecipePhotos.fileOf('file:/data/%E2%82%AC.jpg')!.path, '${sep}data$sep€.jpg');
    });

    test('a real file works by path, by uri and with a trailing slash; an empty file or a folder does not', () {
      expect(RecipePhotos.isMissing(real.path), isFalse);
      expect(RecipePhotos.isMissing(Uri.file(real.path).toString()), isFalse);
      expect(RecipePhotos.isMissing('  ${real.path}/'), isFalse); // java.io.File drops the trailing slash
      final File empty = File('${dir.path}${Platform.pathSeparator}empty.jpg')..createSync();
      expect(RecipePhotos.isMissing(empty.path), isTrue);
      expect(RecipePhotos.usable(empty.path), isNull);
      expect(RecipePhotos.isMissing(dir.path), isTrue);
      expect(RecipePhotos.isMissing('https://a/x.jpg'), isFalse);
      expect(RecipePhotos.isMissing(null), isFalse);
    });

    test('usable keeps the photo string exactly and refuses blanks', () {
      final String padded = '  ${real.path}  ';
      expect(RecipePhotos.usable(padded), padded);
      expect(RecipePhotos.usable('   '), isNull);
      expect(RecipePhotos.usable(''), isNull);
    });
  });
}
