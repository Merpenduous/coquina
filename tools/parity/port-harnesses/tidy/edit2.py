import sys
p = sys.argv[1]
s = open(p, encoding='utf-8').read()
anchor = "step_pairs += [[a, b, ['sugar', 'flour']] for a, b in seed_steps]"
i = s.index(anchor)
j = s.index('\n', i)
extra = '''
# The apostrophe lookbehind sees one UTF-16 char in Java: a supplementary letter before it does not count.
for a, b in [(MATH_A + "'s pan: bake it.", MATH_A + 's pan: bake it.'), (MATH_A + "'s pan", MATH_A + ' s pan'),
             ("x's pan", 'xs pan'), ("x'" + MATH_A + ' pan', 'x' + MATH_A + ' pan'), (MATH_A + RSQUO + 's', MATH_A + 's'),
             ("don't boil", 'dont boil'), ('don' + RSQUO + 't boil', 'do not boil'), ("'tis cold", 'tis cold'),
             ('Saut' + E_ACUTE + ' it', 'Saute' + ACUTE + ' it'), ('Saut' + E_ACUTE + 'ed onions', 'sauteed onions'),
             ('saut' + E_ACUTE + 'ing', 'saute'), (LONE_HI + "'s pan", LONE_HI + 's pan')]:
    for foods in ([], ['pan'], [MATH_A, 'pan'], [MATH_A + 's', 'pan']):
        step_pairs.append([a, b, foods])
        step_pairs.append([b, a, foods])
        food_pairs.append([a, b])
'''
s = s[:j + 1] + extra + s[j + 1:]
s = s.replace("for ci in range((60 if not full else 220) * SCALE):", "for ci in range((50 if not full else 220) * SCALE):")
s = s.replace("for oi in range((70 if not full else 150) * SCALE):", "for oi in range((55 if not full else 150) * SCALE):")
s = s.replace("for bi in range((50 if not full else 120) * SCALE):", "for bi in range((40 if not full else 120) * SCALE):")
s = s.replace("for pi in range((80 if not full else 150) * SCALE):", "for pi in range((70 if not full else 150) * SCALE):")
open(p, 'w', encoding='utf-8', newline='').write(s)
