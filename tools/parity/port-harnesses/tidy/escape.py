# Puts invisible and look-alike characters back as \uXXXX escapes in Dart code lines (not comments).
# Refuses to touch a line where the character sits inside a raw string (r'...' / r"..."), where \u is not an escape.
import sys

CHARS = {0x017F, 0x212A, 0x0130, 0x0131, 0x2019, 0x00A0, 0x2009, 0x0301, 0x02DA, 0x00B7}
BS = chr(92)

for path in sys.argv[1:]:
    text = open(path, encoding='utf-8', newline='').read()
    out = []
    changed = 0
    for line in text.split('\n'):
        stripped = line.lstrip()
        if stripped.startswith('//') or not any(ord(c) in CHARS for c in line):
            out.append(line)
            continue
        code, _, comment = line.partition(' // ')
        if any(ord(c) in CHARS for c in code) and (" r'" in code or ' r"' in code or "(r'" in code or '(r"' in code):
            print('SKIPPED raw-string line in', path, ':', ascii(line))
            out.append(line)
            continue
        new = ''.join(BS + 'u%04X' % ord(c) if ord(c) in CHARS else c for c in code)
        if new != code:
            changed += 1
        out.append(new + (' // ' + comment if _ else ''))
    open(path, 'w', encoding='utf-8', newline='').write('\n'.join(out))
    print(path, 'lines changed:', changed)
