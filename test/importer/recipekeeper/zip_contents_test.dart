// Not a Kotlin port: pins what ZipContents does the way java.util.zip.ZipInputStream does (local headers front to
// back, stored and deflated entries, CRC and size checks, the inflated total counted as it grows).
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart' as archive;
import 'package:coquina/importer/recipekeeper/zip_contents.dart';
import 'package:test/test.dart';

import 'recipe_keeper_fixture.dart';

void main() {
  test('reads a zip with data descriptors (ZipOutputStream) and one with sizes in the header', () {
    final Uint8List javaStyle = javaZip(<String, List<int>>{'a.txt': utf8.encode('hello'), 'dir/': <int>[]});
    final ZipContents z1 = ZipContents.read(javaStyle);
    expect(z1.names, <String>{'a.txt'});
    expect(utf8.decode(z1.bytes('A.TXT')!), 'hello');

    final archive.Archive a = archive.Archive()
      ..addFile(archive.ArchiveFile.bytes('x/y.txt', utf8.encode('stored?')))
      ..addFile(archive.ArchiveFile.bytes('z.bin', List<int>.filled(1000, 7)));
    final ZipContents z2 = ZipContents.read(archive.ZipEncoder().encode(a));
    expect(z2.names, <String>{'x/y.txt', 'z.bin'});
    expect(z2.resolve('./X/Y.txt'), 'x/y.txt');
    expect(z2.totalBytes, 7 + 1000);
  });

  test('a damaged entry refuses the whole zip, as ZipInputStream does', () {
    final Uint8List bytes = javaZip(<String, List<int>>{'a.txt': utf8.encode('hello hello hello')});
    // Flip a byte of the CRC in the data descriptor.
    final Uint8List broken = Uint8List.fromList(bytes);
    final int desc = _indexOfSig(broken, 0x08074b50);
    broken[desc + 4] ^= 0xFF;
    expect(() => ZipContents.read(broken), throwsA(isA<ZipRejected>()
        .having((ZipRejected e) => e.reason, 'reason', ZipRejectedReason.notAZip)));
  });

  test('nothing but a central directory, or junk, is not a zip', () {
    expect(() => ZipContents.read(utf8.encode('PK not really')),
        throwsA(isA<ZipRejected>().having((ZipRejected e) => e.reason, 'reason', ZipRejectedReason.notAZip)));
  });
}

int _indexOfSig(Uint8List b, int sig) {
  for (int i = 0; i + 4 <= b.length; i++) {
    if ((b[i] | (b[i + 1] << 8) | (b[i + 2] << 16) | (b[i + 3] << 24)) == sig) return i;
  }
  return -1;
}
