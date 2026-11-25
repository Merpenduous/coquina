// Port of importer/src/test/.../RecipeKeeperFixture.kt: builds the synthetic Recipe Keeper zip
// (see fixtures/recipekeeper/README.md). Nothing here is real data.
//
// Kotlin draws each photo with javax.imageio at test time. Dart has no JPEG encoder in the SDK, so the three photos
// are the exact bytes ImageIO wrote for those colours on JDK 21, recorded by tools/parity/port-harnesses/importer-web
// into fixtures/recipekeeper/jpeg_<rgb>.jpg. The zip is written the way java.util.zip.ZipOutputStream writes one:
// deflated entries, UTF-8 names, CRC and sizes in a data descriptor after each entry.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' as archive;

abstract final class RecipeKeeperFixture {
  static const String frittataId = '11111111-aaaa-4bbb-8ccc-000000000001';
  static const String chiliId = '22222222-aaaa-4bbb-8ccc-000000000002';
  static const String lemonId = '33333333-aaaa-4bbb-8ccc-000000000003';

  static final Uint8List html = File('test/importer/fixtures/recipekeeper/recipes.html').readAsBytesSync();

  /// A real (tiny) JPEG of one flat colour, so anything that decodes it also works.
  static Uint8List jpeg(int rgb) =>
      File('test/importer/fixtures/recipekeeper/jpeg_${rgb.toRadixString(16).padLeft(6, '0')}.jpg').readAsBytesSync();

  static final Map<String, Uint8List> photos = <String, Uint8List>{
    'images/${frittataId}_0.jpg': jpeg(0xE0A030),
    'images/${frittataId}_1.jpg': jpeg(0x40A040),
    'images/${chiliId}_0.jpg': jpeg(0xA03020),
  };

  static Map<String, Uint8List> files() => <String, Uint8List>{'recipes.html': html, ...photos};

  static Uint8List zip([Map<String, List<int>>? files]) => javaZip(files ?? RecipeKeeperFixture.files());
}

/// What `ZipOutputStream` writes for [files], in order: for each entry a local header (flags 0x0808: data descriptor
/// + UTF-8 name), the deflated bytes and a signed data descriptor; then the central directory and its end record.
Uint8List javaZip(Map<String, List<int>> files) {
  final BytesBuilder out = BytesBuilder();
  final BytesBuilder central = BytesBuilder();
  int count = 0;
  void u16(BytesBuilder b, int v) => b.add(<int>[v & 0xFF, (v >> 8) & 0xFF]);
  void u32(BytesBuilder b, int v) => b.add(<int>[v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF]);
  const int dosTime = 0x6000, dosDate = 0x5978;
  files.forEach((String name, List<int> data) {
    final List<int> nameBytes = utf8.encode(name);
    final int offset = out.length;
    final List<int> deflated = ZLibEncoder(raw: true).convert(data);
    final int crc = archive.getCrc32(data);
    u32(out, 0x04034b50);
    u16(out, 20);
    u16(out, 0x0808);
    u16(out, 8);
    u16(out, dosTime);
    u16(out, dosDate);
    u32(out, 0);
    u32(out, 0);
    u32(out, 0);
    u16(out, nameBytes.length);
    u16(out, 0);
    out.add(nameBytes);
    out.add(deflated);
    u32(out, 0x08074b50);
    u32(out, crc);
    u32(out, deflated.length);
    u32(out, data.length);

    u32(central, 0x02014b50);
    u16(central, 20);
    u16(central, 20);
    u16(central, 0x0808);
    u16(central, 8);
    u16(central, dosTime);
    u16(central, dosDate);
    u32(central, crc);
    u32(central, deflated.length);
    u32(central, data.length);
    u16(central, nameBytes.length);
    u16(central, 0);
    u16(central, 0);
    u16(central, 0);
    u16(central, 0);
    u32(central, 0);
    u32(central, offset);
    central.add(nameBytes);
    count++;
  });
  final int cdOffset = out.length;
  final Uint8List cd = central.takeBytes();
  out.add(cd);
  u32(out, 0x06054b50);
  u16(out, 0);
  u16(out, 0);
  u16(out, count);
  u16(out, count);
  u32(out, cd.length);
  u32(out, cdOffset);
  u16(out, 0);
  return out.takeBytes();
}
