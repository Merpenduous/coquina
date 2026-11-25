import os
import re
import sys
import json

KT = sys.argv[1]
DART = sys.argv[2]

fun_rx = re.compile(r'@Test\b(?:\s*@\w+(?:\([^)]*\))?)*\s*(?:internal\s+|public\s+)?fun\s+(`[^`]+`|\w+)')
class_rx = re.compile(r'^(?:internal\s+|private\s+)?class\s+(\w+)', re.M)

kotlin = []  # (file, class, name)
for root, _, files in os.walk(KT):
    for f in sorted(files):
        if not f.endswith('.kt'):
            continue
        p = os.path.join(root, f)
        s = open(p, encoding='utf-8').read()
        classes = [(m.start(), m.group(1)) for m in class_rx.finditer(s)]
        for m in fun_rx.finditer(s):
            cls = None
            for pos, c in classes:
                if pos < m.start():
                    cls = c
            name = m.group(1).strip('`')
            kotlin.append((os.path.relpath(p, KT).replace(os.sep, '/'), cls, name))
        n_at = len(re.findall(r'@Test\b', s))
        n_found = sum(1 for k in kotlin if k[0] == os.path.relpath(p, KT).replace(os.sep, '/'))
        if n_at != n_found:
            print('PARSE MISMATCH', p, n_at, n_found)

# Dart: every test('...') / test("...") description, per file
desc_rx = re.compile(r"""\btest\(\s*(?:'((?:[^'\\]|\\.)*)'|"((?:[^"\\]|\\.)*)")""")
dart = {}
for root, _, files in os.walk(DART):
    for f in files:
        if f.endswith('_test.dart'):
            p = os.path.join(root, f)
            s = open(p, encoding='utf-8').read()
            dart[os.path.relpath(p, DART).replace(os.sep, '/')] = [m.group(1) if m.group(1) is not None else m.group(2) for m in desc_rx.finditer(s)]


def lower_camel(n):
    return n[0].lower() + n[1:] if n else n


out = {}
for file, cls, name in kotlin:
    key = cls
    out.setdefault(key, {'file': file, 'kotlin': 0, 'found': 0, 'missing': [], 'where': set()})
    out[key]['kotlin'] += 1
    cands = {name, lower_camel(name)}
    hit = None
    for df, descs in dart.items():
        for d in descs:
            if d in cands:
                hit = df
                break
        if hit:
            break
    if hit is None:
        # looser: description contains the name
        for df, descs in dart.items():
            for d in descs:
                if any(c in d for c in cands):
                    hit = df + ' (contains)'
                    break
            if hit:
                break
    if hit:
        out[key]['found'] += 1
        out[key]['where'].add(hit)
    else:
        out[key]['missing'].append(name)

tot_k = tot_f = 0
for k, v in sorted(out.items(), key=lambda kv: kv[1]['file']):
    tot_k += v['kotlin']
    tot_f += v['found']
    print(f"{k:28s} kotlin={v['kotlin']:3d} dart_named={v['found']:3d} where={sorted(v['where'])} missing={v['missing']}")
print('total', tot_k, tot_f, 'classes', len(out))
print()
for df, descs in sorted(dart.items()):
    print(f'{len(descs):4d} {df}')
