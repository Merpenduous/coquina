# Builds the input corpus for the tidy parity harness (TidyHarness.kt computes the outputs on the JVM).
# Special characters are built with chr() so no tool rewrites them. Output is ASCII JSON (ensure_ascii).
import json, random, sys, unicodedata

random.seed(int(sys.argv[2]) if len(sys.argv) > 2 else 7)
full = len(sys.argv) > 3 and sys.argv[3] == 'full'
SCALE = 4 if full else 1

BS = chr(92)
NBSP, THIN, NEL, LS = chr(0xA0), chr(0x2009), chr(0x85), chr(0x2028)
LONG_S, DOTLESS_I, DOTTED_I, KELVIN = chr(0x17F), chr(0x131), chr(0x130), chr(0x212A)
ACUTE, TILDE, RSQUO = chr(0x301), chr(0x303), chr(0x2019)
MATH_A = chr(0x1D400)  # mathematical bold capital A (a supplementary letter)
TOMATO = chr(0x1F345)
LONE_HI = chr(0xD83C)
HALF, THIRD2, QUARTER, DEG, RING = chr(0xBD), chr(0x2154), chr(0xBC), chr(0xB0), chr(0x2DA)
FW_A = chr(0xFF21)
E_ACUTE = chr(0xE9)

pk = json.load(open(sys.argv[1], encoding='utf-8'))
raw_lines = [s for s in pk['strings'] if 0 < len(s) < 90]
paste_lines = []
for p in pk['pastes']:
    for l in p.split('\n'):
        l = l.strip()
        if 25 <= len(l) <= 160:
            paste_lines.append(l)

ingredient_seed = [
    '1/2 c. flour', '2 1/4 tsp salt', '1 tsp baking soda', '1 cup unsalted butter', '1 cup salted butter',
    '2 tabelspoons choc chips, choped', '2 tablespoons chocolate chips, chopped', '1 pkg choc chips',
    '1 package chocolate chips', 'two eggs', '2 eggs', '1 lg onion, choped', '1 large onion, chopped', 'salt & pepper',
    'Salt and pepper', '1 c. brocolli', '1 cup broccoli', '1 cup peas', '1 cup peanuts', '1 egg', '1 eggplant',
    '1 cup butter', '1 cup buttermilk', '1 cup corn', '1 cup cornstarch', 'corn', 'coriander', 'crab', 'cranberry',
    'nuts', 'nutmeg', 'butter or oil', 'butter and oil', '1 cup batter', '1 tsp salt plus 2 tbsp sugar',
    '1 tsp sugar plus 2 tbsp salt', '1 cup pine nuts', '1 cup nuts', 'pepper', 'pepperoni',
    '1 can sweetened condensed milk', '1 can unsweetened condensed milk', '1 can sweetened cond milk',
    '2 lbs boneless chicken', '2 lbs bone chicken', '1 tsp worc sauce', '1 tsp worcestershire sauce',
    '1/4 cup parm', '1/4 cup parmesan', '1 env dry onion soup mix', '1 envelope dry onion soup mix',
    '1 cup conf sugar', '1 cup confectioners sugar', '1 cup powd sugar', '2 cups gran sugar', '1/2 cup mayo',
    '1 btl beer', '1 ctn sour cream', '1 can evap milk', '1 pkt yeast', '1 sm onion', '1 med onion',
    '1 cup veg oil', '1/2 cup marg', '1 cup mozz', '2 cups chix broth', '1 tsp xtra virgin olive oil',
    '1 cup sherry', '1 cup cherry', '2 cups pasta', '2 tbsp tomato paste', '1 tbsp chive', '1 chile',
    '1 cup white sugar', '1 cup whole milk', '1 cup heavy cream', '1 cup light cream', '1 cup sweet onion',
    '2 cups wheat flour', '2 cups bread flour', '1 tbsp custard powder', '1 tbsp mustard powder',
    '1 cup walnuts', '1 cup chestnuts', '3 cloves garlic', '1/2 cup olives', '1 lemon', '1 melon',
    "1/2 cup chef's sauce", '1 cup jalape' + E_ACUTE + 'os', '1 cup jalape' + chr(0xF1) + 'os',
    '1 tsp sea salt', '1 tsp kosher salt', '1 tbsp smoked paprika', '1 tbsp sweet paprika',
    '2 cups all-purpose flour, sifted', '1 (14 oz) can diced tomatoes, drained', 'Juice of 1 lemon',
    '1 tsp vanilla', '1 tsp vanilla extract', '1/2 tsp cinnamon', '1/2 tsp cinamon', '1/2 tsp cinnamon sticks',
    '3 cups chicken stock', '3 cups chicken stocks', '1 lb ground beef', '1 lb ground beef, browned',
    '4 tomatoes', 'tomatoes', '1 onion', 'onion', '1 cup cream', 'cream', '9 beans', '1 lb beef',
    '2 bananas', '2 cups flour', '1 slice bread', '1 leek', '1 can beans', 'mushrooms', 'chips',
]

step_seed = [
    'Do not eat raw chicken.', 'Eat raw chicken.', 'Simmer on low 20 minutes', 'Boil on high 20 minutes',
    '1 cup sugar and 2 cups flour', '1 cup flour and 2 cups sugar', 'Cook until no longer pink.', 'Cook until pink.',
    'Mix the sugar and flour well.', 'Mix the flour well.', "Don't cover.", 'Cover.',
    'Bake the cake until set, then cool on a rack.', 'Bake until.', 'Mix well.', 'Mix well with butter.',
    'mix teh flour<br>', 'Mix the flour.', 'Cook on med heat till browned', 'Cook on medium heat until browned.',
    'dont stir', "Don't stir.", 'Mix the sugar and flour together well. Subscribe today!',
    'Mix the sugar and flour together well.', '1. Mix.<br>', 'Mix.', 'Bake at 350 degrees F for 25 to 30 min.',
    'Bake at 350' + DEG + 'F for 25 to 30 minutes.', 'Broil at 350' + DEG + 'F for 25 to 30 min.',
    'Preheat the oven to 400' + DEG + 'F.', 'Saut' + E_ACUTE + ' the onions until soft.', 'Saute the onions until soft.',
    'Sauteed onions go in last.', 'Fry the eggs without oil.', 'Fried eggs are optional.', 'Opt: add nuts.',
    'Freeze for 2 hours.', 'Frozen peas can be added.', 'Chill overnight.', 'Refrigerate 1 hour, then serve cold.',
    'Serve warm or cold.', 'Serve hot.', 'Drain the pasta and toss with butter.', 'Uncover and simmer 10 minutes.',
    'Cover and simmer 10 minutes.', 'Grill on high heat.', 'Poach the eggs.', 'Steam the broccoli.',
    'Roast the vegetables.', 'Toast the bread.', 'Whisk the eggs, milk and sugar in a bowl.',
    'Stir in the chocolate chips.', 'Stir in the choc chips.', 'Cannot be frozen.', "Can't be frozen.",
    "Shouldn't boil.", "Isn't done until golden.", "Won't set unless chilled.", 'Untill golden, bake.',
    'Untl golden, bake.', 'Til golden.', 'Before baking, grease the pan.', 'After baking, cool.',
    'Bake ' + chr(0x2019) + 'til golden.', 'Don' + RSQUO + 't overmix.', 'Do' + RSQUO + 'nt overmix.',
    MATH_A + "'s pan: bake it.", MATH_A + RSQUO + 's pan: bake it.', 'x' + "'" + MATH_A + ' bake',
    "Rock 'n' roll the dough.", "'Tis the season: bake.", "Mom's best: bake 20 minutes.",
    'Step 2: Bake the cake at 350' + DEG + 'F.', '2) Roast for 35 minutes, until soft.', '3. Blend until smooth.',
]

numbered_seed = [
    '1. Mix.', '2) Stir', 'Step 3: Bake', 'step3 - bake', 'STEP 1 Mix', '1.Mix', '1)mix', '10. Serve', '1 Mix',
    'Step 1', 'Step 1:', '1.', '1.5 cups', '2. 1/2 cup', LONG_S + 'tep 1 mix', 'Step 1Mix', '1:Mix', '1-Mix',
    'Step 1-mix', '<b>1.</b> Mix', '&#49;. Mix', '1. ' + DOTTED_I + 'ce', '1.' + DOTLESS_I + 'ce', '1.' + KELVIN + 'ale',
    '1.' + FW_A + 'pple', '1.' + E_ACUTE + 'clair', '  2.  Stir  ', 'Step  2  .  Stir', 'Step 2. Stir', 'step 02 stir',
    '002. stir', '1000. stir', 'Step' + NBSP + '1 Mix', '1.' + NBSP + 'Mix', '1.' + THIN + 'Mix', '1.\tMix', 'Step\t1\tMix',
    '1.' + NEL + 'Mix', 'Step 1)Mix', 'Step 1.Mix', 'Step 1 .', 'step 1 2. mix', '1) 2) mix', 'STEP 3 - bake',
]

pantry_names = [
    'Smoked paprika', 'Paprika (smoked)', 'paprika, smoked', 'Sweet paprika', 'Paprika', 'PAPRIKA', 'Black pepper',
    'Pepper, black', 'White pepper', 'Pepper', 'Ground ginger', 'Ginger', 'Fresh ginger', 'ginger', 'Gingers',
    'Salted butter', 'Unsalted butter', 'Butter', 'butter', 'Sea salt', 'Kosher salt', 'salt, kosher', 'Chili powder',
    'Chili flakes', 'Chilies', 'Chili', 'Brown sugar', 'Sugar', 'sugar', 'Baking soda', 'Baking powder', 'Eggs', 'egg',
    'EGGS', 'Tomatoes', 'tomato', 'Berries', 'berry', 'Jalape' + E_ACUTE + 'o', 'jalapeno', 'Jalape' + chr(0xF1) + 'o',
    'jalapen' + TILDE + 'o', 'Cr' + chr(0xE8) + 'me fra' + chr(0xEE) + 'che', 'creme fraiche', "Chef's blend",
    'Chef' + RSQUO + 's blend', 'chefs blend', '5-spice powder', 'Five spice powder', 'five-spice', 'Herbes de Provence',
    'herbes de provence', 'Garam masala', 'masala, garam', '', '   ', "'", RSQUO, '(...)', TOMATO, TOMATO + ' tomato',
    'tomato ' + TOMATO, MATH_A + 'pple', 'Apple', 'apples', 'Greek ' + chr(0x3A9) + 'mega', 'greek ' + chr(0x3C9) + 'mega',
    'T' + DOTTED_I + 'ME', 'thyme', 'Thyme', 'Fresh thyme', 'Dried thyme', 'thyme, dried', 'Oregano', 'oregano (dried)',
    'Bay leaves', 'Bay leaf', 'bay leafs', 'Cumin', 'Ground cumin', 'cumin, ground', 'Cumin seeds', 'Cumin seed',
    'Flour', 'All-purpose flour', 'flour, all purpose', 'Olive oil', 'Oil, olive', 'Extra virgin olive oil',
    'Peas', 'Frozen peas', 'peas, frozen', 'Milk', 'milk', 'Whole milk', 'Cheese', 'Cheeses', 'Parmesan', 'parmesan',
    'K' + KELVIN + 'ale', 'kkale', 'Ale', 'ale', 'Mac & cheese', 'mac and cheese', 'Rice', 'rices', 'Pasta', 'pastas',
    'Ra' + LONE_HI + 'isins', 'Raisins', 'Corn' + NBSP + 'starch', 'Corn starch', 'cornstarch', 'Starch, corn',
]

titles = [
    'Chili', 'Best Chili Ever', 'chili!', 'Chili (best)', 'Banana Bread', 'banana bread!', 'Banana-Bread',
    'Best Banana Bread', 'Easy Tomato Soup', 'Tomato Soup', 'Soup, tomato', 'Plain Toast', 'Lemon Water', 'Soup',
    'Cake', 'Chocolate Cake', 'choclate CAKE', 'Vegan Chocolate Cake', 'Gluten-free Cake', 'Pancakes', 'Pan Cakes',
    'Cr' + chr(0xE8) + 'me br' + chr(0xFB) + 'l' + chr(0xE9) + 'e', 'Creme brulee', 'Mac & Cheese', 'Mac and Cheese',
    '', '   ', TOMATO + ' Soup', 'Soup ' + TOMATO, 'Chili ' + DOTTED_I, 'CHILI', 'Two Egg Omelet', '2 Egg Omelet',
    'Grandma' + RSQUO + 's Cookies', "Grandma's Cookies", 'Pad Thai', 'pad thai', 'Thai Pad', 'Keto Bread',
]

urls = [
    None, None, None, '', ' ', 'https://www.a.com/chili', 'http://a.com/chili/#x', 'https://a.com/', 'https://a.com',
    'https://a.com/r?id=1', 'https://a.com/r?id=2', 'https://a.com/r', 'HTTPS://WWW.A.COM/Chili', 'a.com/chili',
    'www.a.com/chili/', 'recipekeeper:1', 'recipekeeper:2', 'RecipeKeeper:1', 'coquina-import:paprika.1',
    'coquina-import:paprika.2', 'Coquina-Import:x', 'https://x.org/p', 'https://x.org/p#coquina-import=paprika.2',
    'https://x.org/p#a&&b&coquina-import=paprika.1', 'http://x.org/p#', 'ftp://x.org/p', 'x.org/p?q#f', '//x.org/p',
    'HTTP://b.com/soup', 'https://b.com/soup?utm=1', 'https://b.com/soup#comments', 'mailto:x', 'https://www./x',
    ' https://c.com/cake ', 'https://c.com/cake/', 'https://c.com/cake//',
]

photos = [None, None, None, 'https://a.com/x.jpg', 'https://a.com/y.jpg', '/gone/x.jpg', 'file:///data/gone.jpg', '',
          '  ', 'content://media/1', 'android.resource://p/drawable/x']


def typo(word):
    if len(word) < 3:
        return word + word[-1:]
    i = random.randrange(1, len(word))
    k = random.randrange(4)
    if k == 0:
        return word[:i] + word[i + 1:]
    if k == 1 and i < len(word) - 1:
        return word[:i] + word[i + 1] + word[i] + word[i + 2:]
    if k == 2:
        return word[:i] + word[i] + word[i:]
    return word[:i] + random.choice('aeiourst') + word[i + 1:]


SWAPS = [('tablespoons', 'tbsp'), ('tablespoon', 'tbsp'), ('teaspoon', 'tsp'), ('chocolate', 'choc'),
         ('package', 'pkg'), ('large', 'lg'), ('small', 'sm'), ('medium', 'med'), ('vegetable', 'veg'),
         ('parmesan', 'parm'), ('mayonnaise', 'mayo'), ('until', 'till'), ('until', 'til'), ('cup', 'c.'),
         ('cups', 'c'), ('and', '&'), ('butter', 'batter'), ('sweetened', 'unsweetened'), ('bone', 'boneless'),
         ('egg', 'eggplant'), ('salt', 'sugar'), ('baking soda', 'baking powder'), ('low', 'high'), ('boil', 'simmer'),
         ('not', ''), ('Do not', "Don't"), ("Don't", 'Dont'), ("Don't", 'Do not'), ('cover', 'uncover'),
         ('minutes', 'min'), ('degrees F', DEG + 'F'), ('350', '375'), ('1/2', HALF), ('2 1/4', '2' + QUARTER),
         ('two', '2'), ('a dozen', '12'), ('&', 'and'), ('chopped', 'choped'), ('onion', 'onions'),
         ('tomatoes', 'tomato'), ('flour', 'flower'), ('s', LONG_S), ('i', DOTLESS_I), ('i', DOTTED_I), ('k', KELVIN),
         (' ', NBSP), (' ', THIN), ("'", RSQUO), ('e', 'e' + ACUTE), ('Bake', 'Broil'), ('bake', 'Bake')]


def mutate(line, n=None):
    k = random.randrange(14) if n is None else n
    words = line.split(' ')
    if k == 0:
        return line
    if k == 1:
        return line.upper() if random.random() < 0.3 else line[:1].upper() + line[1:]
    if k in (2, 3):
        a, b = random.choice(SWAPS)
        if random.random() < 0.5:
            a, b = b, a
        return line.replace(a, b, 1) if a and a in line else line + ' ' + b
    if k == 4:
        i = random.randrange(len(words))
        words[i] = typo(words[i]) if words[i] else words[i]
        return ' '.join(words)
    if k == 5:
        return line + ' ' + random.choice(['and pepper', 'fresh', 'chopped', 'Subscribe today!', 'optional',
                                           'or oil', 'not', 'until done', 'vegan', 'gluten free', 'with butter'])
    if k == 6 and len(words) > 1:
        del words[random.randrange(len(words))]
        return ' '.join(words)
    if k == 7 and len(words) > 2:
        i = random.randrange(len(words) - 1)
        words[i], words[i + 1] = words[i + 1], words[i]
        return ' '.join(words)
    if k == 8:
        return unicodedata.normalize('NFD', line)
    if k == 9:
        return '<p>' + line + '</p>' if random.random() < 0.5 else line.replace(' ', '&nbsp;', 1)
    if k == 10:
        return line.rstrip('.') + '.'
    if k == 11:
        return line.replace('1', 'one', 1) if '1' in line else line.replace('one', '1', 1)
    if k == 12:
        return '  ' + line + '  '
    return mutate(line, random.randrange(1, 8))


ings = list(dict.fromkeys(ingredient_seed + random.sample(raw_lines, min(len(raw_lines), 260 * SCALE))))
steps = list(dict.fromkeys(step_seed + random.sample(paste_lines, min(len(paste_lines), 120 * SCALE))))

texts = list(dict.fromkeys(numbered_seed + step_seed + ingredient_seed + pantry_names +
                           random.sample(raw_lines, min(len(raw_lines), 150 * SCALE)) +
                           random.sample(paste_lines, min(len(paste_lines), 80 * SCALE))))

food_pairs = []
for a in ings:
    for _ in range(4):
        food_pairs.append([a, mutate(a)])
seed_pairs = [ingredient_seed[i:i + 2] for i in range(0, len(ingredient_seed) - 1)]
food_pairs += seed_pairs + [[b, a] for a, b in seed_pairs]

FOODS = ['sugar', 'flour', 'butter', 'egg', 'chicken', 'onion', 'salt', 'pepper', 'cream', 'milk', 'chocolate', 'nut',
         'pasta', 'bread', 'cake', 'rack', 'pan', 'oven', 'broccoli', 'pea', 'tomato', 'garlic', 'oil', 'chip']
step_pairs = []
for a in steps:
    for _ in range(4):
        step_pairs.append([a, mutate(a), random.sample(FOODS, random.randrange(0, 6))])
seed_steps = [step_seed[i:i + 2] for i in range(0, len(step_seed) - 1)]
step_pairs += [[a, b, ['sugar', 'flour']] for a, b in seed_steps] + [[b, a, ['sugar', 'flour']] for a, b in seed_steps]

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


def recipe_spec(rid, title=None, n_ing=None, n_steps=None, numbered=False, extra=None):
    lines = random.sample(ings, random.randrange(0, 6) if n_ing is None else n_ing)
    st = random.sample(steps, random.randrange(0, 4) if n_steps is None else n_steps)
    if numbered:
        st = ['%d. %s' % (i + 1, s) for i, s in enumerate(st)]
    r = {'id': rid, 'title': random.choice(titles) if title is None else title}
    if extra:
        r.update(extra)
    return {'r': r, 'lines': lines, 'steps': st}


clean = []
for ci in range((50 if not full else 220) * SCALE):
    numbered = random.random() < 0.3
    spec = recipe_spec('r%d' % ci, numbered=numbered)
    if random.random() < 0.2:
        spec['r']['simplifiedSteps'] = [{'text': 'Short.'}]
    if random.random() < 0.2:
        spec['r']['photo'] = 'p'
        spec['r']['rating'] = 4
    ing, st = spec['lines'], spec['steps']
    for variant in range(5):
        new_ing = [mutate(l) if random.random() < 0.5 else l for l in ing]
        new_st = [mutate(s) if random.random() < 0.5 else s for s in st]
        title = mutate(spec['r']['title']) if random.random() < 0.4 else spec['r']['title']
        changes = random.choice([[], ['Fixed spelling.'], ['Made it vegan.'], [' ', 'Fixed', ''], ['Gluten free now']])
        k = random.randrange(12)
        if k == 0 and new_ing:
            new_ing = new_ing[:-1]
        elif k == 1:
            new_st = new_st + ['Enjoy!']
        elif k == 2 and len(new_ing) > 1:
            new_ing[0], new_ing[1] = new_ing[1], new_ing[0]
        elif k == 3 and new_st:
            new_st[0] = ''
        elif k == 4 and numbered:
            new_st = [s.split('. ', 1)[-1] for s in new_st]
        elif k == 5:
            title = 'Vegan ' + title
        elif k == 6:
            title = ''
        elif k == 7 and len(new_st) > 1:
            new_st[1] = new_st[0]
        clean.append({'recipe': spec, 'cleaned': [title, new_ing, new_st, changes]})
# The ported test's recipe, and a few that throw (a number word spelled with a dotless i).
messy = {'r': {'id': 'm', 'title': 'choclate CAKE'}, 'lines': ['1/2 c. flour', '2 1/4 tsp salt', '1 tsp baking soda'],
         'steps': ['1. Mix.<br>', 'Bake at 350 degrees F for 25 to 30 min.']}
for c in [['Chocolate Cake', [HALF + ' cup flour', '2' + QUARTER + ' tsp salt', '1 tsp baking soda'],
           ['Mix.', 'Bake at 350' + DEG + 'F for 25 to 30 minutes.'], ['Fixed spelling.']],
          ['Chocolate Cake', [HALF + ' cup flour', '2' + QUARTER + ' tsp salt and pepper', '1 tsp baking powder'],
           ['Mix.', 'Broil at 350' + DEG + 'F for 25 to 30 min.'], ['Fixed spelling.']],
          ['Cake', ['1/2 c. flour', '2 1/4 tsp salt', '1 tsp baking soda'], ['1. Mix.<br>', 'Bake at 350 degrees F for 25 to 30 min.'], []],
          ['f' + DOTLESS_I + 've eggs', ['a', 'b', 'c'], ['x', 'y'], []],
          ['Chocolate Cake', ['f' + DOTLESS_I + 've eggs', 'b', 'c'], ['x', 'y'], []]]:
    clean.append({'recipe': messy, 'cleaned': c})
clean.append({'recipe': {'r': {'id': 'f', 'title': 'f' + DOTLESS_I + 've eggs'}, 'lines': [], 'steps': []},
              'cleaned': ['five eggs', [], [], []]})

# Answers as text: strict JSON from the cleaned variants, and texts only kotlinx reads (or neither does).
answers = []
for c in random.sample(clean, min(len(clean), 60 * SCALE)):
    t, i, s, ch = c['cleaned']
    answers.append({'recipe': c['recipe'], 'text': json.dumps({'kind': 'tidy', 'title': t, 'ingredients': i, 'steps': s,
                                                               'changes': ch})})
M = json.dumps(messy['lines'])
S = json.dumps(messy['steps'])
odd = [
    '{"stub":true,"title":"","ingredients":[],"steps":[],"changes":[]}', '{"stub":TRUE}', '{"stub":True}',
    '{"stub":"true"}', '{"stub":"TRUE"}', '{"stub":1}', '{"stub":"yes"}', '{"stub":null}', '{"stub":false}',
    '{"stub":tRuE,"title":5}', '{"stub" : true }', ' {"stub":true} ', '{"stub":true}x', '{"stub":true,}',
    '{"stub":true',
    '{"title":"choclate CAKE","ingredients":%s,"steps":%s,"changes":[]}' % (M, S),
    '{"title":"choclate CAKE","ingredients":%s,"steps":%s,"changes":[],"extra":abc}' % (M, S),
    '{"title":"choclate CAKE","ingredients":%s,"steps":%s,"changes":[],"extra":NaN}' % (M, S),
    '{"title":"choclate CAKE","ingredients":%s,"steps":%s,"changes":[],"extra":01}' % (M, S),
    '{"title":"choclate CAKE","ingredients":%s,"steps":%s,"changes":[],}' % (M, S),
    '{"title":"choclate CAKE","ingredients":%s,"steps":%s,"changes":["a\nb"]}' % (M, S),
    '{"title":"choclate\tCAKE","ingredients":%s,"steps":%s,"changes":[]}' % (M, S),
    '{"title":"choclate CAKE","ingredients":%s,"steps":%s,"changes":[1]2]}' % (M, S),
    '{"title":"choclate CAKE","ingredients":%s,"steps":%s,"changes":[]2}' % (M, S),
    '{"title":"choclate CAKE","ingredients":%s,"steps":%s,"changes":[],"x":[1]"y"]}' % (M, S),
    '{"title":"choclate CAKE","ingredients":%s,"steps":%s,"changes":[,]}' % (M, S),
    '{"title":"choclate CAKE","ingredients":%s,"steps":%s,"changes":[1,]}' % (M, S),
    '{"title":"choclate CAKE","ingredients":%s,"steps":%s,"changes":null}' % (M, S),
    '{"title":null,"ingredients":%s,"steps":%s,"changes":[]}' % (M, S),
    '{"title":"choclate CAKE","ingredients":%s,"steps":%s,"changes":[null]}' % (M, S),
    '{"title":"choclate CAKE","title":"Chocolate Cake","ingredients":%s,"steps":%s,"changes":[]}' % (M, S),
    "{'title':'x'}", '{title:"x"}', '[]', '"x"', '5', 'null', '', '   ', 'not json', '{}', '{"a":1}{"b":2}',
    '{"title":"\\u0041bc","ingredients":%s,"steps":%s,"changes":[]}' % (M, S),
    '{"title":"\\u004","ingredients":[]}', '{"title":"\\x41"}', '{"title":"a\\/b\\"c\\\\d"}',
    '{"stub":true' + BS + '}', '{"stub":#true}', "{'stub':'true'}", '{"stub":true' + chr(0x7E) + '}', '{"stub":true,' + chr(0xC) + '}',
    '{"stub":[1]"y"]}', '{"stub":[1] , "y"]}', '{"stub":true,"x":[1,2,]}', '{"stub":true,"x":[,1]}', '{"stub":true,"x":{,}}',
    '{"stub":true,"x":"' + BS + 'u00e9' + BS + 'ud83c' + BS + 'udf45"}', '{"stub":true,"x":"' + BS + 'u00G0"}', '{"stub":true,"x":"' + BS, '{"stub":"tr' + BS + 'u0075e"}',
    '{"stub":true,"x":1 2}', '{"stub":true "x":1}', '{"stub":true,"x"1}', '{"stub":true,"x"::1}', '{"stub" true}',
    '{"title":"a","ingredients":[],"steps":[],"changes":[],"stub":nul}', '{"stub":true}' * 2, '{"stub": nulL}',
    chr(0xFEFF) + '{"stub":true}', '{"stub":true}' + chr(0xFEFF), '{"stub":tr' + chr(0xE9) + '}',
    '{"stub":t~rue}', '{"stub":true/*c*/}', '{"stub":true//c\n}', '{"stub":' + chr(0x1F) + 'true}',
    '{"stub":-}', '{"stub":true' + NBSP + '}', '{"x":"' + chr(0x7F) + '","stub":true}', '{"x":"\\uD83C","stub":true}',
    '[' * 50 + ']' * 50, '{"stub":[[[[true]]]]}', '{"stub":{"stub":true}}', '{"":true,"stub":"True"}',
    '{"title":"Chocolate Cake","ingredients":["' + HALF + ' cup flour","2' + QUARTER + ' tsp salt","1 tsp baking soda"],"steps":["Mix.","Bake at 350' + DEG + 'F for 25 to 30 minutes."],"changes":["Fixed spelling.", " "]}',
]
for t in odd:
    answers.append({'recipe': messy, 'text': t})

# ---- organize
org = []
for oi in range((55 if not full else 150) * SCALE):
    n = random.choice([1, 1, 2, 2, 3, 5])
    batch = []
    for j in range(n):
        tags = random.sample(['Quick', 'quick', 'Dinner', 'DINNER', 'snacks', '#Weeknight', '  Spicy  ', 'Family',
                              'Vegan', 'vegetarian', 'Gluten-free', 'Italian', 'x' * 41, 'y' * 40, 'Tag 1', 'Tag 2',
                              'Breakfast', 'BREAKFAST', 'Brunch', ''], random.randrange(0, 6))
        if random.random() < 0.15:
            tags = ['Tag %d' % k for k in range(1, random.randrange(10, 20))]
        courses = random.sample(['BREAKFAST', 'LUNCH', 'DINNER', 'SNACKS'], random.randrange(0, 3))
        batch.append(recipe_spec('o%d-%d' % (oi, j), extra={'tags': tags, 'courses': courses}))
    entries = []
    for j in range(n):
        e = {'id': str(j + 1), 'courses': random.sample(['Breakfast', 'Lunch', 'Dinner', 'Snacks'], random.randrange(0, 3)),
             'tags': random.sample(['Quick', 'Sweet', 'Vegan', 'Keto', '#Easy', '  Comfort  food  ', 'Dinner', 'snacks',
                                    'z' * 41, 'Low carb', 'Spicy', 'Family', '', ' # ', '##Tagged'],
                                   random.randrange(0, 4)),
             'cuisine': random.choice(['', 'American', 'Italian', ' #Thai ', 'Vegan', 'Lunch', 'q' * 41])}
        entries.append(e)
    random.shuffle(entries)
    k = random.randrange(14)
    if k == 0:
        entries = entries[:-1]
    elif k == 1:
        entries.append(dict(entries[0]))
    elif k == 2:
        entries[0]['id'] = '9'
    elif k == 3:
        entries[0]['courses'] = ['Brunch']
    elif k == 4:
        entries[0]['id'] = 1
    elif k == 5:
        del entries[0]['cuisine']
    elif k == 6:
        entries[0]['cuisine'] = None
    elif k == 7:
        entries[0]['tags'] = None
    elif k == 8:
        entries[0]['courses'] = 'Dinner'
    elif k == 9:
        entries[0]['cuisine'] = 5
    text = json.dumps({'kind': 'organize', 'recipes': entries})
    if k == 10:
        text = text.replace('"cuisine": ""', '"cuisine": abc', 1)
    if k == 11:
        text = '{"stub":true,"recipes":[]}'
    if k == 12:
        text = text.replace('"recipes": [', '"recipes": [7,', 1)
    org.append({'batch': batch, 'text': text})
# Payload tiers: very long recipes force 10, 6 and 3 names each, then none (escaped control chars make a title or
# name up to six times longer on the wire). "gen" specs are expanded the same way by the harness and the Dart test:
# lines "<i> <line>", tags "<tag><i>".
C1 = chr(1)
BS = chr(92)
for size, nlines, line, ntags, tag, title in [
        (20, 60, 'cups ' + 'x' * 60, 40, 't' * 60, 'T' * 300), (20, 15, 'x' * 38, 14, 'y' * 39, 'T' * 90),
        (20, 15, C1 * 40, 14, C1 * 38, C1 * 90), (20, 15, '"' * 40, 14, 'q' * 41, '"' * 90),
        (20, 12, 'n' * 41, 13, BS * 20, 'T' * 89), (20, 2, 'x', 3, 't', 't'), (5, 30, C1 * 40, 30, C1 * 40, C1 * 99),
        (21, 1, 'x', 1, 't', 't'), (0, 0, 'x', 0, 't', 't')]:
    batch = [{'r': {'id': 'long-%d' % j, 'title': title}, 'gen': [nlines, line, ntags, tag], 'steps': ['Cook it.']}
             for j in range(size)]
    org.append({'batch': batch, 'skipApply': True, 'text': json.dumps(
        {'recipes': [{'id': str(j + 1), 'courses': [], 'tags': [], 'cuisine': ''} for j in range(size)]})})

merge_tags = []
for _ in range(80 * SCALE):
    pool = ['Quick', 'quick', ' Quick ', 'Dinner', 'dinner', 'SNACKS', 'Snack', 'Breakfast', 'LUNCH', 'Spicy', '',
            '  ', 'Family', 'family', 'Tag 1', DOTTED_I + 'talian', 'italian', 'Italian', 'Stra' + chr(0xDF) + 'e',
            'STRASSE', LONG_S + 'picy', 'spicy']
    merge_tags.append([random.sample(pool, random.randrange(0, 5)), random.sample(pool, random.randrange(0, 6))])
uses = [0, 1, 19, 20, 21, 40, 41, -1, -20, 2147483628, 2147483629, 2147483647]

# ---- duplicates
boxes = []
for bi in range((40 if not full else 120) * SCALE):
    n = random.randrange(2, 9)
    box = []
    for j in range(n):
        extra = {
            'sourceUrl': random.choice(urls), 'photo': random.choice(photos),
            'photoRef': random.choice([None, None, 'users/u/recipes/x/h']),
            'description': random.choice(['', '', ' ', 'Nice.', 'Ours']),
            'prepMinutes': random.choice([None, 5, 10]), 'cookMinutes': random.choice([None, 20]),
            'totalMinutes': random.choice([None, 30]), 'servings': random.choice([None, 2, 4]),
            'sourceName': random.choice([None, '', ' ', 'Grandma', 'Site']),
            'tags': random.sample(['Spicy', 'spicy', 'Beans', 'SPICY', 'Quick', 'quick'], random.randrange(0, 3)),
            'courses': random.sample(['BREAKFAST', 'LUNCH', 'DINNER', 'SNACKS'], random.randrange(0, 3)),
            'favorite': random.random() < 0.2, 'rating': random.choice([None, None, 3, 5]),
            'notes': random.choice(['', 'Mine', ' Mine ', 'Theirs', 'Mine']),
            'cookedCount': random.choice([0, 1, 2, 2147483647]), 'createdAt': random.choice([0, 4, 9, 100, -1]),
            'updatedAt': random.choice([0, 7]),
        }
        extra = {k: v for k, v in extra.items() if v is not None}
        spec = recipe_spec(str(random.randrange(1, 30)) if random.random() < 0.3 else 'd%d-%d' % (bi, j),
                           n_ing=random.choice([0, 1, 2, 3, 3, 4]), n_steps=random.choice([0, 1, 2]), extra=extra)
        if random.random() < 0.5 and box:
            other = random.choice(box)
            spec['lines'] = [mutate(l) if random.random() < 0.3 else l for l in other['lines']]
            spec['r']['title'] = random.choice([other['r']['title'], mutate(other['r']['title'])])
        box.append(spec)
    not_dup = []
    for _ in range(random.randrange(0, 3)):
        a, b = random.sample(box, 2)
        not_dup.append('|'.join(sorted([a['r']['id'], b['r']['id']])))
    boxes.append({'recipes': box, 'notDuplicates': not_dup})
# The ported test's box.
boxes.append({'recipes': [
    {'r': {'id': '1', 'title': 'Chili', 'sourceUrl': 'https://www.a.com/chili'}, 'lines': ['1 lb beef'], 'steps': ['Cook it.']},
    {'r': {'id': '2', 'title': 'Best Chili Ever', 'sourceUrl': 'http://a.com/chili/#x'}, 'lines': ['9 beans'], 'steps': ['Cook it.']},
    {'r': {'id': '3', 'title': 'Banana Bread'}, 'lines': ['2 bananas', '2 cups flour', '1 egg'], 'steps': ['Cook it.']},
    {'r': {'id': '4', 'title': 'banana bread!'}, 'lines': ['1 lemon'], 'steps': ['Cook it.']},
    {'r': {'id': '5', 'title': 'Easy Tomato Soup'}, 'lines': ['4 tomatoes', '1 onion', '1 cup cream'], 'steps': ['Cook it.']},
    {'r': {'id': '6', 'title': 'Tomato Soup'}, 'lines': ['tomatoes', 'onion', 'cream'], 'steps': ['Cook it.']},
    {'r': {'id': '7', 'title': 'Plain Toast', 'sourceUrl': 'https://a.com/'}, 'lines': ['1 slice bread'], 'steps': ['Cook it.']},
    {'r': {'id': '8', 'title': 'Lemon Water', 'sourceUrl': 'https://a.com'}, 'lines': ['1 lemon'], 'steps': ['Cook it.']},
], 'notDuplicates': ['3|4']})

# ---- pantry
pantries = []
CATS = ['HERBS', 'SPICES', 'BASICS', 'BAKING', 'PANTRY', 'FRIDGE', 'FREEZER', 'PRODUCE', 'OTHER']
LEVELS = ['FULL', 'HALF', 'LOW', 'OUT']
for pi in range((70 if not full else 150) * SCALE):
    items = []
    base = random.sample(pantry_names, random.randrange(2, 12))
    for j in range(random.randrange(2, 14)):
        name = random.choice(base)
        if random.random() < 0.3:
            name = random.choice([name.upper(), name.lower(), name + 's', name + ' ', unicodedata.normalize('NFD', name)])
        it = {'id': random.choice(['p%d-%d' % (pi, j), 'starter-%d' % j, 'p%d' % random.randrange(3)]), 'name': name,
              'category': random.choice(CATS), 'level': random.choice(LEVELS),
              'usesSinceRestock': random.choice([0, 0, 1, 3, 2147483647]), 'updatedAt': random.choice([0, 5])}
        if random.random() < 0.6:
            it['fraction'] = random.choice([0.0, 0.05, 0.2, 0.25, 0.3, 0.5, 0.51, 0.75, 0.9, 1.0, 1.5, -0.1, -0.0])
        if random.random() < 0.4:
            it['note'] = random.choice(['', ' ', 'Use by Thu', ' Use by Thu ', 'About 8 left', 'Use by Thu', None])
        items.append(it)
    pantries.append(items)
pantries.append([
    {'id': 'x', 'name': 'EGGS', 'category': 'FRIDGE', 'level': 'LOW', 'note': 'Use by Thu', 'fraction': 0.2},
    {'id': 'y', 'name': 'egg', 'category': 'FRIDGE', 'fraction': 0.9},
    {'id': 'p', 'name': 'Paprika (smoked)', 'category': 'SPICES', 'fraction': 1.0},
    {'id': 'starter-smoked-paprika', 'name': 'Smoked paprika', 'category': 'SPICES', 'level': 'LOW', 'fraction': 0.3},
])

json.dump({
    'texts': texts, 'foodPairs': food_pairs, 'stepPairs': step_pairs, 'clean': clean, 'answers': answers,
    'organize': org, 'mergeTags': merge_tags, 'usesFor': uses, 'boxes': boxes, 'pantries': pantries,
}, open(sys.argv[4] if len(sys.argv) > 4 else 'corpus.json', 'w', encoding='ascii', newline=''), ensure_ascii=True)
print(len(texts), len(food_pairs), len(step_pairs), len(clean), len(answers), len(org), len(boxes), len(pantries))
