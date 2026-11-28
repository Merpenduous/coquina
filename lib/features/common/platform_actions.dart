// What the Kotlin screens did with Android intents and system services, behind one seam so widget tests never reach a
// plugin: share a recipe (Intent.ACTION_SEND chooser), open a link (ACTION_VIEW), pick a photo (PickVisualMedia),
// keep the screen on (View.keepScreenOn) and read the clipboard (ClipboardManager).
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

abstract class PlatformActions {
  const PlatformActions();

  /// Kotlin `Intent.createChooser(ACTION_SEND text/plain, "Share recipe")`. Nothing can share: nothing happens.
  Future<void> shareText({required String subject, required String text});

  /// Todd's change (1.0.15): the system share sheet for one file (Export my recipes): send it, or save it to Files /
  /// Drive / Downloads from there. False when no share sheet could open.
  Future<bool> shareFile({required String path, required String mimeType, required String subject}) async => false;

  /// Kotlin `startActivity(ACTION_VIEW, url)`; no app for it: nothing happens.
  Future<void> openUrl(String url);

  /// Phase 5d: Kotlin KrogerSearch.open / MeijerLauncher.open (and the List's Instacart link): opens [url] in the app
  /// that claims it (the Meijer app for a meijer.com link when installed), else a browser. False when nothing on the
  /// phone can open it, so the screen can say so.
  Future<bool> openLink(String url) async {
    await openUrl(url);
    return true;
  }

  /// Kotlin `PickVisualMedia(ImageOnly)`: the picked image as a readable file path, or null when cancelled.
  Future<String?> pickPhoto();

  /// Todd's change (1.0.10, Snap a recipe): a new photo from the camera, or null when cancelled. The system camera app
  /// takes it (no camera permission of our own on Android).
  Future<String?> takePhoto() => pickPhoto();

  /// Kotlin `view.keepScreenOn` (cook mode).
  Future<void> keepScreenOn(bool on);

  /// Kotlin `OpenDocument(mimeTypes)` (+ CATEGORY_OPENABLE): the picked file as a readable local path, or null when
  /// cancelled. `['*/*']` = anything (Import from a file); otherwise a zip (Recipe Keeper). Phase 5c.
  Future<String?> pickFile(List<String> mimeTypes);

  /// The clipboard's text, or null. Only ever called on a deliberate tap (Fable-pass fix: Android 12+ shows a "pasted
  /// from your clipboard" toast on every read, so Kotlin's read-on-open put one up every time Import opened).
  Future<String?> clipboardText();

  /// Phase 5e: Kotlin `ClipboardManager.setPrimaryClip(ClipData.newPlainText(label, text))` (Sign-in details' Copy).
  /// False when the clipboard could not be written.
  Future<bool> copyText(String label, String text) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      return true;
    } on Object {
      return false;
    }
  }
}

/// The phone's own share sheet, browser, photo picker, screen flag and clipboard.
class DevicePlatformActions extends PlatformActions {
  const DevicePlatformActions();

  /// Native half: android/app/src/main/kotlin/.../ScreenChannel.kt.
  static const MethodChannel screenChannel = MethodChannel('digital.bluegrass.coquina/screen');

  @override
  Future<void> shareText({required String subject, required String text}) async {
    try {
      await SharePlus.instance.share(ShareParams(text: text, subject: subject, title: 'Share recipe'));
    } on Object catch (e) {
      debugPrint('share failed: $e');
    }
  }

  @override
  Future<bool> shareFile({required String path, required String mimeType, required String subject}) async {
    try {
      await SharePlus.instance.share(ShareParams(
        files: <XFile>[XFile(path, mimeType: mimeType)],
        subject: subject,
        title: subject,
      ));
      return true;
    } on Object catch (e) {
      debugPrint('share failed: $e');
      return false;
    }
  }

  @override
  Future<void> openUrl(String url) async {
    if (!openableLink(url)) return; // security review (1.0.38): web, mail and phone links only
    try {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } on Object catch (e) {
      debugPrint('open failed: $e');
    }
  }

  @override
  Future<bool> openLink(String url) async {
    if (!openableLink(url)) return false;
    try {
      // An https link opens in the app that claims it (Android app links: the Meijer app), else the browser.
      return await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } on Object catch (e) {
      debugPrint('open failed: $e');
      return false;
    }
  }

  @override
  Future<String?> pickPhoto() async {
    try {
      final XFile? f = await ImagePicker().pickImage(source: ImageSource.gallery);
      return f?.path;
    } on Object catch (e) {
      debugPrint('photo pick failed: $e');
      return null;
    }
  }

  @override
  Future<String?> takePhoto() async {
    try {
      final XFile? f = await ImagePicker().pickImage(source: ImageSource.camera);
      return f?.path;
    } on Object catch (e) {
      debugPrint('camera failed: $e');
      return null;
    }
  }

  @override
  Future<String?> pickFile(List<String> mimeTypes) async {
    try {
      final bool any = mimeTypes.contains('*/*');
      final List<PlatformFile> picked = await FilePicker.pickFiles(
        type: any ? FileType.any : FileType.custom,
        allowedExtensions: any ? null : const <String>['zip'],
      );
      if (picked.isEmpty) return null;
      final PlatformFile f = picked.first;
      final String? path = f.path;
      if (path != null) return path;
      // A content:// document (Android): copied out under its own name so the importer can open it as a file.
      // Written without a device run: check at the first device build.
      final Directory dir = await Directory.systemTemp.createTemp('picked-');
      final File out = File('${dir.path}${Platform.pathSeparator}${_safeName(f.name)}');
      final IOSink sink = out.openWrite();
      try {
        await sink.addStream(f.readAsByteStream());
      } finally {
        await sink.close();
      }
      return out.path;
    } on Object catch (e) {
      debugPrint('file pick failed: $e');
      return null;
    }
  }

  static String _safeName(String name) {
    final String n = name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_');
    return n.isEmpty ? 'picked' : (n.length > 200 ? n.substring(n.length - 200) : n);
  }

  @override
  Future<void> keepScreenOn(bool on) async {
    try {
      await screenChannel.invokeMethod<void>('keepOn', on);
    } on Object {
      // No native half (tests): the screen just follows the phone's own timeout.
    }
  }

  @override
  Future<String?> clipboardText() async {
    try {
      return (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    } on Object {
      return null;
    }
  }
}

/// Copies a picked photo into [dir] (created if needed) under [name] and answers its `file://` uri (Kotlin
/// `Uri.fromFile(file).toString()`), or null when it cannot be read.
Future<String?> copyPhotoInto(Directory dir, String pickedPath, String name) async {
  try {
    await dir.create(recursive: true);
    final File out = File('${dir.path}${Platform.pathSeparator}$name');
    await File(pickedPath).copy(out.path);
    if (await out.length() == 0) {
      await out.delete();
      return null;
    }
    return Uri.file(out.path).toString();
  } on Object {
    return null;
  }
}

/// Security review (1.0.38): the only links Coquina hands to another app. A recipe's source link comes from a web page,
/// an imported file or another person (a shared or family recipe), so an `intent:` or other app scheme there must
/// not start some other app with whatever it carries.
bool openableLink(String url) {
  final Uri? u = Uri.tryParse(url.trim());
  if (u == null) return false;
  return switch (u.scheme.toLowerCase()) {
    'http' || 'https' => u.host.isNotEmpty,
    'mailto' || 'tel' => true,
    _ => false,
  };
}
