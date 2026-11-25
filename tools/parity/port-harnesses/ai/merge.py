# Merges corpus (inputs) and the Kotlin harness output into the one file the Dart parity test reads.
import json, sys
c = json.load(open(sys.argv[1], encoding='ascii'))
o = json.load(open(sys.argv[2], encoding='ascii'))
m = {
    'texts': o['texts'], 'joins': o['joins'],
    'simplify': [[i, r] for i, r in zip(c['recipes'], o['simplify'])],
    'cleanUp': [[i, r] for i, r in zip(c['cleanups'], o['cleanUp'])],
    'tags': [[i, r] for i, r in zip(c['tagRecipes'], o['tags'])],
    'subs': o['subs'], 'targets': o['targets'], 'constants': o['constants'],
}
assert len(c['recipes']) == len(o['simplify']) and len(c['cleanups']) == len(o['cleanUp'])
json.dump(m, open(sys.argv[3], 'w', encoding='ascii', newline=''), ensure_ascii=True, separators=(',', ':'))
