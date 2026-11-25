# Merges the harness inputs (corpus.json) and Kotlin outputs into one file for the Dart parity test.
import json, sys
c = json.load(open(sys.argv[1], encoding='utf-8'))
o = json.load(open(sys.argv[2], encoding='utf-8'))
o['input'] = {k: c[k] for k in ('lines', 'pantries', 'items', 'hand', 'factors', 'draws', 'canMake')}
json.dump(o, open(sys.argv[3], 'w', encoding='utf-8', newline=''), ensure_ascii=True, separators=(',', ':'))
