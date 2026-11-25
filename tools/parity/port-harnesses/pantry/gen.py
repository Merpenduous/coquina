# Builds the INPUT corpus for the pantry parity harness (PantryHarness.kt computes every output on the JVM).
# Special characters are built with chr() so no tool rewrites them.
import json, random, sys, unicodedata

NEL = chr(0x85); LS = chr(0x2028); NBSP = chr(0xA0); THIN = chr(0x2009)
LONG_S = chr(0x17F); DOTLESS_I = chr(0x131); DOTTED_I = chr(0x130); KELVIN = chr(0x212A)
N_TILDE = chr(0xF1); E_ACUTE = chr(0xE9); TOMATO = chr(0x1F345); POT = chr(0x1F372); LONE_HI = chr(0xD83C)
FW = lambda s: ''.join(chr(ord(c) - 0x20 + 0xFF00) if '!' <= c <= '~' else c for c in s)

full = len(sys.argv) > 2 and sys.argv[2] == 'full'
rng = random.Random(20261124)

foods = [
    "chicken breasts", "chicken thighs", "ground beef", "pork shoulder", "bacon", "salmon fillets", "shrimp", "eggs", "egg noodles",
    "butter", "unsalted butter", "peanut butter", "buttermilk", "butternut squash", "milk", "whole milk", "coconut milk", "heavy cream",
    "sour cream", "cream cheese", "ice cream", "cream of tartar", "cheddar cheese", "Parmesan", "mozzarella", "yogurt",
    "all-purpose flour", "bread flour", "sugar", "brown sugar", "powdered sugar", "baking soda", "baking powder", "cornstarch",
    "rolled oats", "rice", "pasta", "spaghetti", "olive oil", "extra-virgin olive oil", "vegetable oil", "sesame oil", "honey",
    "maple syrup", "soy sauce", "vinegar", "rice vinegar", "chicken stock", "chicken broth", "beef broth", "tomatoes",
    "Roma tomatoes", "cherry tomatoes", "tomato paste", "tomato sauce", "onions", "yellow onion", "red onion", "green onions",
    "garlic", "cloves garlic", "garlic powder", "garlic salt", "onion powder", "carrots", "celery", "celery salt", "potatoes",
    "sweet potatoes", "bell pepper", "red bell pepper", "jalape" + N_TILDE + "o pepper", "jalapenos", "cayenne pepper", "cayenne",
    "poblano peppers", "red pepper flakes", "black pepper", "freshly ground black pepper", "pepper", "salt", "kosher salt", "sea salt",
    "salt and pepper", "salt & pepper", "cinnamon", "ground cinnamon", "cumin", "paprika", "smoked paprika", "chili powder",
    "nutmeg", "cloves", "ginger", "fresh ginger", "turmeric", "oregano", "dried oregano", "basil", "fresh basil", "thyme",
    "rosemary", "bay leaves", "parsley", "cilantro", "dill", "mint", "lemon juice", "lemons", "lemon pepper", "limes", "vanilla",
    "vanilla extract", "almond extract", "almonds", "almond milk", "walnuts", "pecans", "chocolate chips", "cocoa powder",
    "cocoa butter", "water", "warm water", "ice", "ice water", "hot water", "mushrooms", "spinach", "kale", "zucchini",
    "broccoli", "cabbage", "lettuce", "cucumber", "avocado", "black beans", "chickpeas", "lentils", "mustard", "Dijon mustard",
    "mayonnaise", "ketchup", "Worcestershire sauce", "hot sauce", "white wine", "butter or margarine", "raisins", "apples",
    "bananas", "blueberries", "strawberries", "peaches", "cherries", "tortillas", "bread crumbs", "gnocchi", "molasses",
]
starter = [
    "Basil", "Oregano", "Thyme", "Rosemary", "Dill", "Bay leaves", "Parsley", "Sage",
    "Cinnamon", "Cumin", "Paprika", "Smoked paprika", "Chili powder", "Nutmeg", "Garlic powder", "Ginger",
    "Turmeric", "Red pepper flakes", "Cloves", "Kosher salt", "Black pepper", "Vanilla",
    "Italian seasoning", "Curry powder", "Garam masala", "Chinese five-spice",
    "Tarragon", "Chervil", "Marjoram", "Lovage", "Savory", "Lemongrass", "Curry leaves", "Fenugreek leaves",
    "Mint", "Chives", "Cilantro", "Makrut lime leaves",
    "Sumac", "Za'atar", "Star anise", "Green cardamom", "Black cardamom", "Juniper berries", "Asafoetida", "Ajwain",
    "Nigella seeds", "Mace", "Fenugreek seed", "Annatto", "Long pepper", "Allspice", "Coriander seed",
    "Fennel seed", "Mustard seed", "Caraway seed", "Celery seed", "Saffron",
    "Sea salt", "Flaky salt", "Sichuan peppercorns", "Vanilla beans", "Almond extract",
    "Ras el hanout", "Baharat", "Berbere", "Herbes de Provence", "Furikake", "Shichimi togarashi",
    "Pumpkin pie spice", "Cajun seasoning", "Jerk seasoning", "Dukkah", "Everything bagel seasoning",
    "Sweet paprika", "Hot paprika", "White pepper", "Pink peppercorns", "Chili flakes", "Chipotle powder", "Ancho chili powder",
    "All-purpose flour", "Sugar", "Brown sugar", "Baking soda", "Baking powder", "Rolled oats", "Olive oil",
    "Vegetable oil", "Rice", "Pasta", "Honey", "Soy sauce", "Vinegar", "Chicken stock",
    "Eggs", "Butter", "Milk", "Heavy cream", "Cheddar", "Parmesan", "Lemons", "Onions", "Garlic", "Yogurt",
]
odd = [
    "", " ", ",", "()", "!!!", "-", "pepper", "jalape" + N_TILDE + "o", "jalape" + N_TILDE + "o pepper",
    "Jalape" + N_TILDE + "os (seeded)", "pepper jack", "a", "the", "large", "Large, fresh", "butter butter",
    "peanut butter cups", "cream", "cream cream cheese", DOTTED_I + "stanbul", FW("SALT"), "salt\nand\tpepper",
    "ice", "Ice Water", "water, cold", "cold water (about 2 cups)", "extra-virgin olive oil", "oil", "chili pepper pepper",
    "black pepper pepper", "tofu " + POT, "ginger (fresh)", "lemon-pepper", "x" * 500 + " butter", "and",
    "salt and pepper or lemon pepper & garlic salt",
    # PantryLogicTest / PantryDrawTest names
    "Salt", "Kosher salt", "freshly ground black pepper", "large eggs", "unsalted butter, softened", "Cream", "heavy cream",
    "buttermilk", "cream cheese", "Milk", "coconut milk", "garlic powder", "brown sugar", "unsalted butter", "vegetable oil",
    "Jalape" + N_TILDE + "os", "ground cayenne pepper", "Poblano peppers", "poblano", "Paprika (smoked)", "Paprika (sweet)",
    "cloves garlic", "garlic cloves", "ground cloves", "whole cloves", "crushed red pepper", "Bell pepper", "red bell peppers",
    "Garlic salt", "salt or garlic salt", "salt & freshly ground black pepper", "Lemon pepper", "fresh basil leaves",
    "fresh ginger, grated", "fresh grated nutmeg", "fresh ground black pepper", "Fresh basil", "dried basil", "some cumin",
    "a pinch of cumin", "cumin to taste", "pepper to taste", "salt to taste", "Frozen peas", "Red pepper flakes!",
    # aliases and kinds
    "evoo", "EVOO", "extra virgin olive oil", "pure vanilla extract", "vanilla extract", "cilantro leaves", "coriander leaves",
    "peppercorns", "black peppercorns", "ground pepper", "chile flakes", "chilli flakes", "pepper flakes",
    "crushed red pepper flakes", "head garlic", "1 head garlic", "bulb garlic", "garlic bulbs", "himalayan pink salt",
    "maldon sea salt", "fine sea salt", "coarse kosher salt", "iodized table salt", "cracked black pepper",
    "whole black peppercorns", "white peppercorns", "pink peppercorns", "Sichuan peppercorns", "seasoned salt",
    "truffle salt", "smoked salt", "onion salt", "celery salt", "sesame oil", "coconut oil", "oil spray", "canola oil",
    "pinch", "a dash", "dash", "dashes", "splash", "drops", "smidgen", "sprigs", "handfuls", "bunch", "bunches",
    "an handful of basil", "A pinch of saffron", "a few sprigs of thyme", "freshly cracked pepper",
    "salt + pepper", "salt  and  pepper", "SALT AND PEPPER", "salt And pepper", "butter OR margarine", "oil or butter",
    "salt" + NBSP + "and" + NBSP + "pepper", "salt" + THIN + "and pepper", "salt\tand\tpepper", "salt\u000band pepper",
    "salt\u000cand\u000cpepper", "salt" + NEL + "and pepper", "s" + LONG_S + "alt and pepper", "lemon pepper, garlic salt",
    "caf" + E_ACUTE, "cafe" + chr(0x301), "jalapen" + chr(0x303) + "o pepper", "J" + chr(0xC1) + "LAPE" + chr(0xD1) + "O",
    TOMATO + " tomato", LONE_HI + " salt", "salt" + LONE_HI, "1/2", "2", "1 1/2 cups", "½ cup",
    "w" + chr(0x0300) + "ater", "WATER", "Water ", " ice ", "ice  water", "hot\twater", "ice water", "cold water, divided",
    "water (about 2 cups)", "warm water (110" + chr(0xB0) + "F)", "Ice", "Ice cubes", "ICE WATER",
    "Peanut Butter", "Almond butter", "Apple butter", "butternut", "squash", "cream of tartar", "tartar",
    "coconut cream", "oat milk", "evaporated milk", "condensed milk", "sweetened condensed milk", "onion powder",
    "chili powder", "baking powder", "baking soda", "powdered sugar", "red pepper flake", "chicken stock", "beef stock",
    "vegetable stock", "vegetable broth", "egg noodles", "rice vinegar", "tomato paste", "tomato sauce", "cocoa butter",
    "banana peppers", "chili peppers", "chile peppers", "sweet peppers", "green peppers", "red peppers", "yellow peppers",
    "orange peppers", "pepper jack cheese", "serrano peppers", "habanero pepper", "jalapeno peppers", "cayenne peppers",
    "Cayenne pepper", "Cayenne", "serrano", "habanero",
]

def variants(s):
    return [
        s.upper(), s.replace('s', LONG_S), s.replace('i', DOTLESS_I), s.replace('i', DOTTED_I).replace('I', DOTTED_I),
        s.replace('k', KELVIN).replace('K', KELVIN), s + NEL, s.replace(' ', NBSP), s.replace(' ', chr(9)),
        unicodedata.normalize('NFD', s), s.title(), FW(s), '  ' + s + ' ' + chr(13),
    ]

base = []
seen = set()
def add(s):
    if s not in seen:
        seen.add(s); base.append(s)

for s in odd + starter + foods:
    add(s)
for s in starter + foods + odd[:120]:
    vs = [v for v in variants(s) if v != s]
    for v in (vs if full else rng.sample(vs, min(2, len(vs)))):
        add(v)
before = ["", "large ", "fresh ", "finely chopped ", "organic ", "ripe ", "cold ", "(8 oz) ", "Trader Joe's ", "1/2-inch "]
after = ["", ", chopped", ", divided", " (optional)", ", softened", " to taste", ", at room temperature", " (about 2 cups)",
         " for serving", ", plus more as needed", " - peeled"]
for _ in range(1500 if full else 400):
    add(rng.choice(before) + rng.choice(foods + starter) + rng.choice(after))

# Raw ingredient lines from the parse/grocery corpus: the harness adds IngredientParser.parse(line).name for each.
pk = json.load(open(sys.argv[1], encoding='utf-8'))['strings']
lines = pk if full else rng.sample(pk, 900)

# Pantry side of the pair matrix.
pantry_names = list(dict.fromkeys(starter + foods[:120] + odd[:40] + odd[36:110]))
pantry_names += [v for s in rng.sample(starter + foods, 40) for v in rng.sample([v for v in variants(s) if v != s], 1)]

levels = ['FULL', 'HALF', 'LOW', 'OUT']
cats = ['HERBS', 'SPICES', 'BASICS', 'BAKING', 'PANTRY', 'FRIDGE', 'FREEZER', 'PRODUCE', 'OTHER']
fractions = [None, None, None, 1.0, 0.9, 0.67, 0.66, 0.5, 0.34, 0.33, 0.2, 0.05, 0.001, 0.0, 0.123456789]

def pantry(k, n):
    r = random.Random(1000 + k)
    names = r.sample(pantry_names, min(n, len(pantry_names)))
    out = []
    for i, nm in enumerate(names):
        out.append({'id': 'p%d' % i if r.random() > 0.05 else 'dup', 'name': nm, 'level': r.choice(levels),
                    'category': r.choice(cats), 'fraction': r.choice(fractions), 'uses': r.choice([0, 1, 2, 3, 5, 9])})
    return out

pantries = [pantry(k, n) for k, n in enumerate([12, 40, 90, 160, len(pantry_names)])]

# amountFor items: (name, category)
items = [("Cumin", "SPICES"), ("Kosher salt", "BASICS"), ("Black pepper", "BASICS"), ("Olive oil", "PANTRY"),
         ("Garlic salt", "SPICES"), ("Lemon pepper", "OTHER"), ("Basil", "HERBS"), ("Fresh basil", "HERBS"),
         ("Sea salt", "OTHER"), ("Sichuan peppercorns", "BASICS"), ("Flour", "BAKING"), ("Cayenne pepper", "SPICES"),
         ("Vanilla", "BASICS"), ("Sesame oil", "OTHER"), ("Eggs", "FRIDGE"), ("Smoked paprika", "OTHER")]
# Hand-built ingredients: [raw, min, max, unit, unitText, name]; min/max may be "NaN", "Infinity", "-Infinity".
hand = [
    ["NaN tsp cumin", "NaN", None, "TSP", None, "cumin"], ["inf cumin", "Infinity", None, "TSP", None, "cumin"],
    ["-inf", "-Infinity", None, "TSP", None, "cumin"], ["neg", -1.0, None, "TSP", None, "cumin"],
    ["zero", 0.0, None, "TSP", None, "cumin"], ["negzero", -0.0, None, None, None, "bay leaves"],
    ["range", 1.0, 3.0, "TBSP", None, "cumin"], ["nan range", 1.0, "NaN", "TSP", None, "cumin"],
    ["pieces", 2.0, None, None, None, "bay leaves"], ["pieces nan", "NaN", None, None, None, "bay leaves"],
    ["pieces inf", "Infinity", None, None, None, "cloves"], ["huge", 1e300, None, "CUP", None, "salt"],
    ["oz", 2.0, None, "OZ", None, "cumin"], ["lb", 0.25, None, "LB", None, "salt"], ["kg", 0.01, None, "KG", None, "oil"],
    ["ml", 15.0, None, "ML", None, "olive oil"], ["l", 0.5, None, "L", None, "olive oil"], ["inch", 2.0, None, "INCH", None, "ginger"],
    ["cm", 2.0, None, "CM", None, "ginger"], ["floz", 1.0, None, "FL_OZ", None, "oil"], ["gallon", 1.0, None, "GALLON", None, "oil"],
    ["pinches", 2.0, None, None, "pinches", "salt"], ["dashes", 3.0, None, None, "dashes", "hot sauce"],
    ["splash", 1.0, None, None, "splash", "vinegar"], ["drops", 4.0, None, None, "drops", "vanilla"],
    ["smidgen", 1.0, None, None, "smidgen", "cumin"], ["sprigs", 3.0, None, None, "sprigs", "thyme"],
    ["handful", 1.0, None, None, "Handfuls", "basil"], ["bunch", 0.5, None, None, "bunch", "basil"],
    ["blank text", 1.0, None, None, "  ", "basil"], ["paren text", 1.0, None, None, "(pinch)", "basil"],
    ["weird text", 1.0, None, None, "PINCH", "basil"], ["long s", 1.0, None, None, "pinche" + LONG_S, "basil"],
    ["no amount pinch", None, None, None, None, "Pinch of salt"], ["no amount a", None, None, None, None, "a dash of salt"],
    ["no amount an", None, None, None, None, "an handful basil"], ["no amount", None, None, None, None, "salt"],
    ["no amount empty", None, None, None, None, ""], ["no amount sym", None, None, None, None, "!!! sprig"],
    ["no amount nbsp", None, None, None, None, "a" + NBSP + "pinch"], ["no amount upper", None, None, None, None, "A PINCH OF SALT"],
    ["fresh", 1.0, None, "CUP", None, "fresh basil"], ["fresh ground", 1.0, None, "TSP", None, "fresh ground pepper"],
    ["fresh end", 1.0, None, "TSP", None, "basil, fresh"], ["fresh caps", 1.0, None, "TSP", None, "FRESH basil"],
    ["freshly", 1.0, None, "TSP", None, "freshly chopped basil"], ["fresh crushed", 1.0, None, "TSP", None, "fresh crushed garlic"],
]
factors = [1.0, 2.0, 0.5, 0.0, -1.0, "NaN", "Infinity", 1e-9, 3.0]

def recipe_lines(r):
    return r.sample(lines, r.randint(0, 8)) + r.sample(odd + foods + starter, r.randint(0, 4))

rr = random.Random(77)
draws = []
for k in range(160 if not full else 600):
    draws.append({'lines': recipe_lines(rr), 'pantry': rr.randrange(len(pantries)),
                  'factor': rr.choice(factors), 'rates': rr.choice([None, None, None, 'fast', 'cats', 'cap'])})
can = []
for k in range(12):
    recs = [recipe_lines(rr) for _ in range(rr.randint(5, 40))]
    can.append({'recipes': recs, 'pantry': rr.randrange(len(pantries)), 'allow': rr.choice([-1, 0, 0, 1, 2, 5])})

json.dump({'names': base, 'lines': lines, 'pantryNames': pantry_names, 'pantries': pantries, 'items': items,
           'hand': hand, 'factors': factors, 'draws': draws, 'canMake': can},
          open(sys.argv[3] if len(sys.argv) > 3 else 'corpus.json', 'w', encoding='utf-8'), ensure_ascii=True)
print(len(base), len(lines), len(pantry_names), [len(p) for p in pantries], len(draws), len(can))
