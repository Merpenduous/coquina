import sys
p = sys.argv[1]
s = open(p, encoding='utf-8').read()
BS = chr(92)
lines = s.split('\n')
out = []
for l in lines:
    if l.startswith("    '{\"stub\":true" + BS + "}'"):
        l = ("    '{\"stub\":true' + BS + '}', '{\"stub\":#true}', \"{'stub':'true'}\", '{\"stub\":true' + chr(0x7E) + '}', "
             "'{\"stub\":true,' + chr(0xC) + '}',")
    elif l.startswith("    '{\"stub\":true,\"x\":\"" + BS + "u00e9"):
        l = ("    '{\"stub\":true,\"x\":\"' + BS + 'u00e9' + BS + 'ud83c' + BS + 'udf45\"}', '{\"stub\":true,\"x\":\"' + BS + 'u00G0\"}', "
             "'{\"stub\":true,\"x\":\"' + BS, '{\"stub\":\"tr' + BS + 'u0075e\"}',")
    elif "(20, 12, 'n' * 41, 13, '" in l:
        l = "        (20, 12, 'n' * 41, 13, BS * 20, 'T' * 89), (20, 2, 'x', 3, 't', 't'), (5, 30, C1 * 40, 30, C1 * 40, C1 * 99),"
    elif l == '# Payload tiers: very long recipes force 10, 6 and 3 names each, then none.':
        continue
    out.append(l)
s = '\n'.join(out)
s = s.replace("C1 = chr(1)\n", "C1 = chr(1)\nBS = chr(92)\n", 1)
s = s.replace("NBSP, THIN, NEL, LS = ", "BS = chr(92)\nNBSP, THIN, NEL, LS = ", 1)
open(p, 'w', encoding='utf-8', newline='').write(s)
