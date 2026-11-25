# Turns invisible / look-alike characters in code lines back into \uXXXX escapes (built with chr(92), so no tool
# rewrites them). Comment-only lines are left alone. Asserts none of them sits inside a raw string.
import io
import re
import sys

BS = chr(92)
TARGETS = [0x00A0, 0x2009, 0x2003, 0x0301, 0x0307, 0x212A, 0x017F, 0x0130, 0x0131, 0x2010, 0x2011, 0x2013,
           0x2014, 0x2019, 0x201D, 0x2033, 0x2044, 0x2212, 0x02DA, 0x00BA]
root = 'D:/VS_Claude/BluegrassDigital/Recipe/Claude/coquina_flutter/'
files = sys.argv[1:]
raw = re.compile(r"""r'[^']*'|r"[^"]*\"""")
for rel in files:
    path = root + rel
    src = io.open(path, encoding='utf-8', newline='').read()
    out = []
    changed = 0
    for line in src.split('\n'):
        if line.lstrip().startswith('//') or rel.endswith('.json') and False:
            out.append(line)
            continue
        for m in raw.finditer(line):
            assert not any(ord(c) in TARGETS for c in m.group(0)), (rel, line)
        new = ''.join((BS + 'u%04X' % ord(c)) if ord(c) in TARGETS else c for c in line)
        changed += new != line
        out.append(new)
    io.open(path, 'w', encoding='utf-8', newline='').write('\n'.join(out))
    print(rel, changed, 'lines')
