// Port of core/src/test/.../photos/JpegPhotoEncoderTest.kt. Kotlin drew its inputs with android.graphics under
// Robolectric NATIVE graphics; here the `image` package draws and writes them (JPEG quality 95 / PNG), and the EXIF block
// is spliced in after the SOI marker exactly as the Kotlin test does.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:coquina/services/photos/photo_encoder.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import '../support/part2.dart';

void main() {
  late Directory tmp;
  int n = 0;

  setUp(() => tmp = tempDir('jpeg'));
  tearDown(() => deleteQuietly(tmp));

  File file(img.Image b, {bool png = false, List<int>? exif}) {
    final Uint8List out = png ? img.encodePng(b) : img.encodeJpg(b, quality: 95);
    final List<int> bytes = exif == null ? out : <int>[...out.sublist(0, 2), ...exif, ...out.sublist(2)];
    return File(p.join(tmp.path, 'f${n++}'))..writeAsBytesSync(bytes);
  }

  /// Left half red, right half blue.
  img.Image halves(int w, int h) {
    final img.Image b = img.Image(width: w, height: h);
    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        b.setPixelRgb(x, y, x < w ~/ 2 ? 255 : 0, 0, x < w ~/ 2 ? 0 : 255);
      }
    }
    return b;
  }

  /// An APP1 block: orientation [o], plus a marker standing in for a GPS position.
  List<int> exif(int o) {
    final List<int> secret = ascii.encode('GPS-SECRET-POSITION');
    final List<int> tiff = <int>[0x4D, 0x4D, 0, 0x2A, 0, 0, 0, 8, 0, 1, 0x01, 0x12, 0, 3, 0, 0, 0, 1, 0, o, 0, 0, 0, 0, 0, 0, ...secret];
    final List<int> body = <int>[...ascii.encode('Exif'), 0, 0, ...tiff];
    final int len = body.length + 2;
    return <int>[0xFF, 0xE1, (len >> 8) & 0xFF, len & 0xFF, ...body];
  }

  img.Image decode(Uint8List b) => img.decodeJpg(b)!;

  String latin1Of(List<int> b) => latin1.decode(b);

  test('bigPhoto_becomesASmallJpeg_theSameEveryTime_andTheFileIsUntouched', () {
    final File f = file(halves(4000, 3000));
    final Uint8List before = f.readAsBytesSync();
    final Uint8List out = JpegPhotoEncoder.instance.encode(f)!;
    final img.Image b = decode(out);
    expect((b.width, b.height), (1600, 1200));
    expect(out.length <= JpegPhotoEncoder.targetBytes, isTrue);
    expect(out[0] == 0xFF && out[1] == 0xD8, isTrue);
    expect(JpegPhotoEncoder.instance.encode(f), out);
    expect(f.readAsBytesSync(), before);
  });

  test('neverScaledUp', () {
    final img.Image b = decode(JpegPhotoEncoder.instance.encode(file(halves(300, 200)))!);
    expect((b.width, b.height), (300, 200));
  });

  test('orientationIsApplied_andAllMetadataIsGone', () {
    final File f = file(halves(400, 200), exif: exif(6)); // turn 90 degrees clockwise: the left half ends up on top
    expect(latin1Of(f.readAsBytesSync()).contains('GPS-SECRET'), isTrue);
    final Uint8List out = JpegPhotoEncoder.instance.encode(f)!;
    final img.Image b = decode(out);
    expect((b.width, b.height), (200, 400));
    expect(b.getPixel(100, 50).r > 200, isTrue);
    expect(b.getPixel(100, 350).b > 200, isTrue);
    final String text = latin1Of(out);
    expect(text.contains('GPS-SECRET'), isFalse);
    expect(text.contains('Exif'), isFalse);
  });

  test('upsideDown', () {
    final img.Image b = decode(JpegPhotoEncoder.instance.encode(file(halves(400, 200), exif: exif(3)))!);
    expect(b.getPixel(50, 100).b > 200, isTrue);
  });

  test('transparentPng_getsAWhiteBackground', () {
    final img.Image clear = img.Image(width: 50, height: 50, numChannels: 4); // all zero: transparent black
    final img.Image b = decode(JpegPhotoEncoder.instance.encode(file(clear, png: true))!);
    expect(b.getPixel(25, 25).r > 245, isTrue);
  });

  test('theWorstPicture_neverPassesTheCap', () {
    final math.Random rnd = math.Random(1);
    final img.Image noise = img.Image(width: 2000, height: 2000);
    for (int y = 0; y < 2000; y++) {
      for (int x = 0; x < 2000; x++) {
        noise.setPixelRgb(x, y, rnd.nextInt(256), rnd.nextInt(256), rnd.nextInt(256));
      }
    }
    final Uint8List? out = JpegPhotoEncoder.instance.encode(file(noise));
    expect(out == null || out.length <= JpegPhotoEncoder.maxBytes, isTrue);
  });

  test('notAPicture_isNull', () {
    expect(JpegPhotoEncoder.instance.encode(File(p.join(tmp.path, 'text'))..writeAsStringSync('not a picture')), isNull);
    expect(JpegPhotoEncoder.instance.encode(File(p.join(tmp.path, 'missing.jpg'))), isNull);
  });
}
