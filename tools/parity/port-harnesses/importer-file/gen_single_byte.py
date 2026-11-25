# Writes lib/importer/file/java_single_byte.dart from the `charsetTables` that ImporterFileHarness.kt records
# (JDK 21's single-byte decoders). Run from the coquina_flutter root: python tools/parity/port-harnesses/importer-file/gen_single_byte.py
import json

d = json.load(open('test/importer/fixtures/parity/importer_file_parity.json', encoding='utf-8'))['charsetTables']
lines = [
    "// JDK 21's single-byte decoders for the charsets the file importer's TextSource.declared can pick: what",
    "// `String(byteArrayOf(b), charset)` gives for each byte 0x80..0xFF (bytes below 0x80 are ASCII in all of them).",
    "// 0xFFFD where Java's decoder has no character (it replaces). Generated from tools/parity/port-harnesses/importer-file",
    "// (`charsetTables` in test/importer/fixtures/parity/importer_file_parity.json); do not edit by hand.",
    "// package:charset's tables differ from Java's in a few places (windows-1255 0xCA, ISO-8859-3 0xA4/0xA5, the C1",
    "// controls of ISO-8859-N), which is why these are Java's own.",
    "",
    "/// Java canonical name -> the chars for bytes 0x80..0xFF.",
    "const Map<String, List<int>> javaSingleByteHigh = <String, List<int>>{",
]
for k, v in d.items():
    if k.startswith('forName:'):
        continue
    chars = v['chars']
    assert chars[:128] == list(range(128)), k
    hi = [c if c >= 0 else 0xFFFD for c in chars[128:]]
    lines.append("  '%s': <int>[ // %s" % (k, v['canonical']))
    for i in range(0, 128, 16):
        lines.append('    ' + ', '.join('0x%04X' % c for c in hi[i:i + 16]) + ',')
    lines.append('  ],')
lines.append('};')
open('lib/importer/file/java_single_byte.dart', 'w', encoding='utf-8', newline='\n').write('\n'.join(lines) + '\n')
