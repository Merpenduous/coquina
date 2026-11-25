// Port of core/photos/PhotoEncoder.kt: makes the copy that is uploaded. A fresh JPEG: at most [JpegPhotoEncoder.maxSide]
// px, aiming for [JpegPhotoEncoder.targetBytes], never over [JpegPhotoEncoder.maxBytes], turned the right way up.
// Drawing into a new picture drops every bit of metadata (GPS position included). The file on the phone is untouched.
//
// Pinned behaviour (decided in Phase 4 part 2): the pure-Dart `image` package (4.13.1), so the bytes are the same on
// Android, iOS and the host, and every run of the same file gives the same bytes (tested). Differences from Android's
// BitmapFactory + Bitmap.compress, none of which reaches stored data (paths hash whatever bytes are uploaded):
// - It reads JPEG, PNG, WebP, GIF, BMP and TIFF, not HEIC/HEIF: an app-owned HEIC photo counts as unreadable.
// - It decodes the whole picture (no inSampleSize), then scales once with bilinear filtering; Android scaled a
//   power-of-two-sampled bitmap with FILTER_BITMAP_FLAG. Pixels differ slightly, dimensions do not.
// - JPEG with 4:2:0 chroma (as Android's encoder), libjpeg-style quality tables; the size per quality step differs a
//   little from Skia's, so the quality chosen for a photo may differ by one step.
// Heavy: the app runs it on a background isolate ([IsolatePhotoEncoder]).
import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Kotlin `fun interface PhotoEncoder`. Null = not a picture this phone can read (or it can't be made small enough).
abstract class PhotoEncoder {
  const PhotoEncoder();

  /// Kotlin's lambda form (tests).
  factory PhotoEncoder.of(FutureOr<Uint8List?> Function(File file) encode) = _LambdaEncoder;

  FutureOr<Uint8List?> encode(File file);
}

final class _LambdaEncoder extends PhotoEncoder {
  const _LambdaEncoder(this._encode);

  final FutureOr<Uint8List?> Function(File file) _encode;

  @override
  FutureOr<Uint8List?> encode(File file) => _encode(file);
}

final class JpegPhotoEncoder extends PhotoEncoder {
  const JpegPhotoEncoder();

  static const JpegPhotoEncoder instance = JpegPhotoEncoder();

  static const int maxSide = 1600;
  static const int targetBytes = 150 * 1024;
  static const int maxBytes = 400 * 1024;
  static const List<int> _sides = <int>[1600, 1280, 1024, 800];
  static const List<int> _qualities = <int>[82, 74, 66, 58];

  @override
  Uint8List? encode(File file) {
    final img.Image? decoded;
    try {
      if (!file.existsSync()) return null;
      decoded = img.decodeImage(file.readAsBytesSync());
    } on Object {
      return null;
    }
    if (decoded == null || decoded.width <= 0 || decoded.height <= 0) return null;
    // Turned the right way up (EXIF orientation), as Kotlin's matrix does before scaling.
    final img.Image upright = decoded.exif.imageIfd.hasOrientation ? img.bakeOrientation(decoded) : decoded;
    final int largest = math.max(upright.width, upright.height);
    Uint8List? best;
    // Never scaled up; a small picture gets one size only.
    for (final int side in <int>{for (final int s in _sides) math.min(s, largest)}) {
      final img.Image picture = _draw(upright, side);
      for (final int q in _qualities) {
        final Uint8List bytes = img.encodeJpg(picture, quality: q, chroma: img.JpegChroma.yuv420);
        if (bytes.length <= targetBytes) return bytes;
        if (best == null || bytes.length < best.length) best = bytes;
      }
    }
    return (best != null && best.length <= maxBytes) ? best : null;
  }

  /// A new picture on white (JPEG has no transparency), [side] px on its longer edge, no metadata.
  static img.Image _draw(img.Image from, int side) {
    final double scale = side / math.max(from.width, from.height);
    final int w = math.max(1, (from.width * scale).round());
    final int h = math.max(1, (from.height * scale).round());
    final img.Image scaled = (w == from.width && h == from.height)
        ? from
        : img.copyResize(from, width: w, height: h, interpolation: img.Interpolation.linear);
    final img.Image out = img.Image(width: w, height: h);
    img.fill(out, color: img.ColorRgb8(255, 255, 255));
    img.compositeImage(out, scaled);
    return out;
  }
}

/// [JpegPhotoEncoder] on a background isolate (the app's encoder: never on the UI isolate).
final class IsolatePhotoEncoder extends PhotoEncoder {
  const IsolatePhotoEncoder();

  @override
  Future<Uint8List?> encode(File file) {
    final String path = file.path;
    return Isolate.run(() => JpegPhotoEncoder.instance.encode(File(path)));
  }
}
