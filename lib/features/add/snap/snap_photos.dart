// Todd's change (1.0.10): Snap a recipe's photos. Each picked photo can be turned and cropped; it is then written as an
// upright JPEG for the phone's text reader, and a smaller copy (longest side 1280, about 150 KB) goes to advanced
// features when they are asked. Done off the main thread (package:image in an isolate).
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:meta/meta.dart';

/// One photo as picked plus the person's turn and crop. [crop] is left, top, right, bottom as 0..1 of the turned photo.
@immutable
final class SnapPhoto {
  const SnapPhoto(this.path, {this.quarterTurns = 0, this.crop = const <double>[0, 0, 1, 1]});

  final String path;
  final int quarterTurns;
  final List<double> crop;

  SnapPhoto turned() => SnapPhoto(path, quarterTurns: (quarterTurns + 1) % 4, crop: const <double>[0, 0, 1, 1]);
  SnapPhoto cropped(List<double> c) => SnapPhoto(path, quarterTurns: quarterTurns, crop: c);
  bool get edited => quarterTurns != 0 || crop[0] > 0 || crop[1] > 0 || crop[2] < 1 || crop[3] < 1;
}

/// The photo turned and cropped, its longest side at most [maxSide], as JPEG bytes. Null when it can't be read.
Uint8List? prepareJpeg(Uint8List bytes, int quarterTurns, List<double> crop, int maxSide, int quality) {
  img.Image? im = img.decodeImage(bytes);
  if (im == null) return null;
  im = img.bakeOrientation(im);
  if (quarterTurns % 4 != 0) im = img.copyRotate(im, angle: 90 * (quarterTurns % 4));
  final int x = (crop[0].clamp(0, 1) * im.width).round();
  final int y = (crop[1].clamp(0, 1) * im.height).round();
  final int w = ((crop[2].clamp(0, 1) - crop[0].clamp(0, 1)) * im.width).round();
  final int h = ((crop[3].clamp(0, 1) - crop[1].clamp(0, 1)) * im.height).round();
  if (w > 8 && h > 8 && (w < im.width || h < im.height)) im = img.copyCrop(im, x: x, y: y, width: w, height: h);
  final int longest = im.width > im.height ? im.width : im.height;
  if (longest > maxSide) {
    im = im.width >= im.height ? img.copyResize(im, width: maxSide) : img.copyResize(im, height: maxSide);
  }
  return Uint8List.fromList(img.encodeJpg(im, quality: quality));
}

/// Writes the upright, cropped photo for the text reader (longest side 2000) to [outPath]. False when it fails.
Future<bool> writeForReading(SnapPhoto p, String outPath) async {
  try {
    final Uint8List bytes = await File(p.path).readAsBytes();
    final Uint8List? out = await Isolate.run(() => prepareJpeg(bytes, p.quarterTurns, p.crop, 2000, 90));
    if (out == null) return false;
    await File(outPath).writeAsBytes(out, flush: true);
    return true;
  } on Object {
    return false;
  }
}

/// The small copy for advanced features, base64 (null when it can't be read).
Future<String?> base64ForScan(SnapPhoto p) async {
  try {
    final Uint8List bytes = await File(p.path).readAsBytes();
    final Uint8List? out = await Isolate.run(() => prepareJpeg(bytes, p.quarterTurns, p.crop, 1280, 75));
    return out == null ? null : base64Encode(out);
  } on Object {
    return null;
  }
}

/// Reads the text in a photo on the phone (OcrChannel.kt / CoquinaOcr in CoquinaNative.swift).
abstract class TextReader {
  const TextReader();

  /// The text (lines joined with \n), "" when there is none; null when the phone can't read text at all.
  Future<String?> read(String path);
}

class NoTextReader extends TextReader {
  const NoTextReader();

  @override
  Future<String?> read(String path) async => null;
}

class ChannelTextReader extends TextReader {
  const ChannelTextReader([this._ch = const MethodChannel('digital.bluegrass.coquina/ocr')]);

  final MethodChannel _ch;

  @override
  Future<String?> read(String path) async {
    try {
      return await _ch.invokeMethod<String>('read', <String, Object?>{'path': path}) ?? '';
    } on Object {
      return null;
    }
  }
}

/// Tests: answers [text] for every photo.
class FakeTextReader extends TextReader {
  FakeTextReader(this.text);

  final String? text;
  final List<String> read_ = <String>[];

  @override
  Future<String?> read(String path) async {
    read_.add(path);
    return text;
  }
}
