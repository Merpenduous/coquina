# Builds the input corpus for the parse/grocery parity harness. Inputs only: Kotlin (Harness.java) computes outputs.
# Special characters are built with chr() so no tool rewrites them.
import json, random, sys, unicodedata

NUL = chr(0)
NEL = chr(0x85)
LS = chr(0x2028)
PS = chr(0x2029)
NBSP = chr(0xA0)
THIN = chr(0x2009)
EM = chr(0x2003)
LONG_S = chr(0x17F)
DOTLESS_I = chr(0x131)
DOTTED_I = chr(0x130)
KELVIN = chr(0x212A)
ACUTE = chr(0x301)
FW_ONE = chr(0xFF11)
AR_THREE = chr(0x663)
TOMATO = chr(0x1F345)
LONE_HI = chr(0xD83C)
FRAC_SLASH = chr(0x2044)

full = len(sys.argv) > 2 and sys.argv[2] == 'full'

ingredient_lines = [
    # IngredientParserTest
    '1 1/2 cups all-purpose flour, sifted', '1½ cups sugar', '½ cup heavy cream', '3 lb ripe tomatoes, halved',
    '6 cloves garlic, peeled', '1 (28 oz) can crushed tomatoes', '2 (14.5 oz) cans diced tomatoes, drained',
    'Kosher salt, to taste', 'salt and pepper to taste', 'Juice of 1 lemon', '1 onion, chopped', '2 large eggs',
    '1 medium yellow onion, diced', '2-3 tablespoons olive oil', '2–3 tbsp. lemon juice', '2 to 3 cups chicken stock',
    '1 T butter', '1 t baking soda', '1/2 tsp. ground cinnamon', '8 fl oz whole milk', '400g spaghetti',
    '1.5 kg chicken thighs', '• 2 cups of rolled oats', '▢ 1 bunch fresh cilantro', '1 pinch of nutmeg',
    '1 stick (½ cup) unsalted butter, softened', '1-1/2 teaspoons vanilla extract', '2 sprigs thyme',
    '1 9-inch pie crust', '3 pounds boneless pork shoulder (cut into chunks)', 'Fresh parsley, for garnish',
    '1 cup milk (whole or 2%)', '', '   ', '(', ')', '1/', '/2', '--', '½½½', '1 1/0 cup', 'to to to', '1 to', NUL,
    TOMATO + ' tomato', '  - 2  cups   flour  ',
    # units port recorded lines
    '6 eggs', '2 cans crushed tomatoes', '1 can crushed tomatoes', '2 cloves garlic', '1 pinch salt', '1 cup flour',
    '2-3 tbsp olive oil', '2 to 3 tbsp olive oil', '1 tsp salt', '1 tsp vanilla', '4 tbsp butter', '2 tbsp butter',
    '5 tbsp water', '3 lb ripe tomatoes', '6 cloves garlic', '200 g flour', '100 g flour', '240 ml milk',
    # step linker / grocery tests
    '1 cup unsalted butter, softened', '1 cup brown sugar', '½ cup granulated sugar', '1½ cups all-purpose flour',
    '1 tsp kosher salt', '3 ripe tomatoes', '3 lb Roma tomatoes', '1 cup water', '2 eggs', '1 cup milk',
    '1 large egg', '2 tbsp milk', '3 eggs', '1 lemon',
    # meijer
    'Roma tomatoes', 'ripe Roma tomatoes', '2 lb Roma tomatoes, diced', '½ tsp kosher salt', '2-3 cloves garlic, minced',
    '1 (14 oz) can diced tomatoes', 'chicken thighs (bone-in, skin-on)', 'Salt to taste', 'Parmesan, for serving',
    '2 large eggs, beaten', '1/2 cup unsalted butter, softened', '1 lb ground beef', '1 medium onion, finely chopped',
    'freshly chopped cilantro', '2 cups strawberries, halved', '250 ml whole milk',
    '1/4 tsp red pepper flakes (optional)', '8 oz cream cheese, at room temperature', '1/3 cup sliced almonds',
    'Chopped', 'half & half jalapeño',
    # more real-world lines
    '2 (8 ounce) packages cream cheese, softened', '1/4 cup (60 ml) olive oil', '3-4 large carrots, peeled and sliced',
    '1 1/2 - 2 lbs chicken breasts', '2 c. sugar', '1 Tbsp. butter', '1 tbs olive oil', '1 TBS honey', '1 Tb oil',
    '10 oz frozen spinach, thawed and drained', 'One 14-ounce can coconut milk', 'a pinch of salt',
    'Salt and freshly ground black pepper', '1 lemon, zested and juiced', '2 cups (250g) all-purpose flour',
    '1 ⅓ cups milk', '⅓ cup honey', '1⅔ cup water', '2' + FRAC_SLASH + '3 cup sugar', '1' + FRAC_SLASH + '2 tsp salt',
    '1 to 2 tsp. chili flakes (optional)', '1 or 2 jalapeños, minced', '4 cups chicken stock or broth',
    '1 cup heavy cream, plus more for serving', '1 egg yolk', 'Zest of 1 orange', 'Juice and zest of 2 limes',
    'juice of half a lemon', 'zest and juice of one lime', '2 cloves garlic (minced)', '1 large onion (diced).',
    '1 x 400g tin chopped tomatoes', '200 ml double cream', '1 kg potatoes', '500 g. beef mince', '8 fl. oz. water',
    '1 fluid ounce lime juice', '1 qt. vegetable broth', '1 gallon water', '1 pint cherry tomatoes', '2 L water',
    '3 inches ginger, peeled', '2 cm fresh ginger', '1 head garlic', '1 bunch scallions, sliced', '2 stalks celery',
    '1 can (15 oz) black beans, rinsed and drained', '1 box (16 oz) penne pasta', '1 bag frozen peas', '1 jar salsa',
    '1 package yeast', '1 envelope gelatin', '3 slices bacon', '2 sticks unsalted butter', '1 knob butter',
    'Dash of hot sauce', 'Pinch of cayenne', '2 dashes bitters', '1 handful spinach', '2 ears corn', '1 carton eggs',
    'ice', 'water, as needed', 'Oil for frying', '1/2 tsp salt, or to taste', 'oil, for greasing',
    '2 tbsp fresh parsley, chopped, for garnish', '1 (9-inch) unbaked pie crust', '12 oz. dark chocolate chips',
    '1/3 cup + 2 tbsp sugar', '2 large Russet potatoes, peeled and cut into 1-inch cubes', '3/4 c brown sugar, packed',
    '½-¾ cup milk', '1-2 cups water', '2 - 3 cloves of garlic', '1.25 cups flour', '.5 tsp salt',
    '10-12 basil leaves', '5 ripe bananas', '1 whole chicken (about 4 lb)', '2 extra large eggs', '1 small red onion',
    '1 medium zucchini', 'Freshly ground pepper to taste', 'Parmesan cheese for serving', 'Fresh basil leaves if desired',
    '1 tsp vanilla extract (optional)', 'Cooking spray', 'Frozen mixed vegetables', 'Ice cream, for serving',
    'Half-and-half', 'jalapeño peppers', 'JALAPEÑO', 'crème fraîche', 'Crème Fraîche', 'brussels sprouts',
    '1 cup sugar; divided', '2 cups flour: sifted', '1 cup (2 sticks) butter (softened)', '1 cup (packed) brown sugar',
    '1 (1/4-ounce) envelope yeast', '2 to taste', '1 cup ((nested)) thing', '1 cup (unclosed thing',
    '2 cups of of flour', '1 small, ripe avocado', '1 medium-size onion', '1 extra-large egg', '3 whole cloves',
    '2 bay leaves', '1 sprig rosemary', '4 chicken fillets', '6 leaves sage', '2 pieces ginger',
    '1 pkg. cream cheese', '2 pkgs yeast', '1 ctn yogurt', '1 tin tomatoes', '3 cubes bouillon', '2 ribs celery',
    '3 strips bacon', '2 sheets puff pastry', '1 bottle wine', '1 container yogurt', '1 packet ranch',
    '1 loaf bread', '2 loaves bread', '1 splash vinegar', '3 drops vanilla', '1 cup', '2 cups', '1 tbsp', '3 cloves',
    '1 large', '2 small eggs', 'large eggs', '1 C. milk', '1 TSP salt', '1 Tsp salt', '1 tsps salt', '2 lbs. beef',
    '1 LB beef', '1 Lb. beef', '1 G sugar', '1 ML milk', '1 Kg flour', '1 OZ cheese', '1 Oz. cheese', '1 in ginger',
    '1 In ginger', '2 IN ginger', '1 fl. oz milk', '1 fl ounces milk', '1 fluid ounces milk', '2 tbsp. + 1 tsp sugar',
    '0 cups flour', '00 eggs', '99999999999999999999 eggs', '1e3 g sugar', '1,5 kg flour', FW_ONE + ' cup flour',
    AR_THREE + ' eggs', '1 ' + FW_ONE + '/2 cups', '⅕ cup', '⅙ tsp', '⅚ cup', '1/3/4 cup', '1//2 cup', '3/ cup',
    '1 1/2 1/2 cup', '1 - 1/2 cup', '1 —2 cups', '2—3 cups', '2 or 3 cups', '2 or more cups', '2 to taste', 'to 3 cups',
    '½ to 1 cup', '1½-2 cups', '1 ½ - 2 cups', '1/2-1 cup', '3 (14 oz) cans', '2 (8 oz)', '2 ( 8 oz ) packages cheese',
    '1 (8 oz.) package cream cheese, at room temperature', '2 tbsp (30 ml) oil (any kind)',
    'For the sauce:', 'Topping', '1. 2 cups flour', '- 1 cup sugar', '* 2 eggs', '✓ 1 tsp salt', '☐ 1 cup milk',
    '□ 2 tbsp butter', '● 1 onion', '◦ 2 carrots', '· 3 celery stalks', '▪ 4 cups broth', '✔ salt', '— 1 cup water',
    '– 2 cups milk', '- - 2 cups', '•2 cups flour', '1 cup flour.', 'salt.', 'pepper;', 'parsley:', 'basil,',
    'Optional: 1 cup nuts', 'nuts (optional)', '1 cup nuts optional', '1 cup nuts, optional', 'sugar for serving',
    'sugar, for serving', 'oil as needed', 'oil or to taste', 'salt if desired', 'salt, if desired.',
    'Salt TO TASTE', 'salt To Taste', 'Salt And Pepper', '2 Cups Flour', '2 CUPS FLOUR', 'OF flour', '2 cups OF flour',
    '1 can Of beans', 'tomato', 'tomatoes', 'potatoes', 'boxes', 'glasses', 'buzzes', 'dishes', 'cherries', 'pies',
    'leaves', 'species', 'asparagus', 'hummus', 'bus', 'gas', 'ies', 'oes', 'berries', 'loaves', 'halves', 'knives',
    'cookies', 'brownies', 'chillies', 'chilies', 'smoothies', 'calories', 'peaches', 'radishes', 'grits', 'swiss chard',
    'citrus fruit', 'bass fillets', 'glass noodles', 'watercress', 'gnocchi', 'tortellini', 'series', 'molasses',
    'couscous', 'oats', 'eggs', 'a', 'an', 'the', 'of', '-', '(a)(b', ')(', 'a,b,c', '1', '½', 'x', 'Ab', 'A b c d e f g',
    '-tomato-', "'quoted'", 'rock & roll', "baker's chocolate", 'semi-sweet chocolate', 'extra-virgin olive oil',
    'good-quality olive oil', 'room-temperature butter', 'butter, at room temperature', 'unsalted butter (cold)',
    'boneless, skinless chicken breasts', 'frozen corn', 'corn', 'cornstarch', 'corned beef', 'popcorn', 'peanut',
    'peanuts', 'peanut butter', 'walnuts', 'pecans', 'almonds', 'almond milk', 'nut butter', 'ice cream', 'icecream',
    'cream', 'heavy cream', 'sour cream', 'cream of tartar', 'cream cheese', 'pepper', 'peppers', 'bell peppers',
    'red pepper', 'red pepper flakes', 'black pepper', 'peppercorns', 'jalapeno pepper', 'chipotle peppers in adobo',
    'salt', 'kosher salt', 'sea salt flakes', 'garlic salt', 'garlic', 'garlic powder', 'onion', 'onions',
    'green onions', 'scallions', 'shallots', 'lemon', 'lemons', 'lemon juice', 'lemon zest', 'lime juice',
    'orange juice', 'juice', 'apple juice', 'apple', 'apples', 'pineapple', 'grapes', 'grapefruit', 'peas', 'pea',
    'chickpeas', 'black-eyed peas', 'beans', 'green beans', 'kidney beans', 'bean sprouts', 'coffee', 'tea', 'teaspoon',
    'wine', 'white wine vinegar', 'red wine', 'beer', 'root beer', 'club soda', 'soda', 'baking soda', 'flour tortillas',
    'tortilla chips', 'chips', 'chocolate chips', 'potato chips', 'crackers', 'pretzels', 'bread crumbs', 'breadcrumbs',
    'bread', 'buns', 'bagels', 'english muffins', 'pita bread', 'rice', 'rice vinegar', 'brown rice', 'wild rice',
    'noodles', 'egg noodles', 'eggplant', 'egg whites', 'egg yolks', 'pasta', 'pasta sauce', 'tomato sauce',
    'tomato paste', 'canned tomatoes', 'diced tomatoes', 'crushed tomatoes', 'cherry tomatoes', 'sun-dried tomatoes',
    'stock', 'chicken stock', 'broth', 'olive', 'olives', 'olive oil', 'oil', 'sesame oil', 'cooking oil', 'vinegar',
    'mustard', 'dijon mustard', 'mayo', 'honey', 'maple syrup', 'syrup', 'jam', 'jelly', 'ketchup', 'hot sauce',
    'fish sauce', 'soy sauce', 'worcestershire sauce', 'sauce', 'yogurt', 'greek yogurt', 'milk', 'buttermilk',
    'coconut milk', 'condensed milk', 'evaporated milk', 'cheese', 'cheddar', 'parmesan', 'mozzarella', 'feta',
    'ricotta', 'butter', 'unsalted butter', 'salted butter', 'eggs', 'egg', 'chicken', 'chicken breasts',
    'chicken thighs', 'beef', 'ground beef', 'steak', 'pork', 'pork chops', 'sausage', 'bacon', 'turkey', 'ham',
    'lamb', 'fish', 'salmon', 'tuna', 'shrimp', 'cod', 'tilapia', 'prosciutto', 'pancetta', 'chorizo', 'flour',
    'bread flour', 'sugar', 'brown sugar', 'powdered sugar', 'yeast', 'vanilla', 'chocolate', 'cocoa', 'oatmeal',
    'shortening', 'sprinkles', 'raisins', 'cumin', 'paprika', 'smoked paprika', 'cinnamon', 'oregano', 'fresh oregano',
    'dried oregano', 'basil', 'dried basil', 'thyme', 'dried thyme', 'parsley', 'dried parsley', 'rosemary',
    'dill', 'sage', 'chives', 'mint', 'cilantro', 'nutmeg', 'cayenne', 'turmeric', 'ground ginger', 'ginger',
    'cloves', 'ground cloves', 'whole cloves', 'bay leaf', 'italian seasoning', 'seasoning', 'spices', 'allspice',
    'curry powder', 'chili powder', 'salsa', 'pumpkin puree', 'quinoa', 'couscous', 'lasagna noodles', 'orzo',
    'barley', 'farro', 'fettuccine', 'linguine', 'spaghetti', 'penne', 'macaroni', 'panko', 'baguette', 'croissants',
    'frozen berries', 'strawberries', 'blueberries', 'raspberries', 'bananas', 'mango', 'peach', 'pears', 'kale',
    'arugula', 'cabbage', 'cucumber', 'zucchini', 'squash', 'butternut squash', 'mushrooms', 'avocado', 'broccoli',
    'cauliflower', 'asparagus spears', 'leeks', 'radish', 'carrots', 'celery', 'potato', 'sweet potatoes', 'herbs',
    'fresh herbs', 'mixed herbs', 'orange', 'oranges', 'orange zest', 'limes', 'grape tomatoes', 'roma tomato',
    'yellow onion', 'red onion', 'water', 'ice water', 'hot water', 'warm water', 'cold water', 'Water', 'WATER',
    'ice cubes', 'boiling water', 'sparkling water', 'water chestnuts', 'watermelon',
    'Juice of 2 lemons', 'juice of 1 lime', 'Zest and juice of 1 lemon', 'juice and zest of 1 orange',
    'zest of half a lemon', 'juice of a lime', 'juice of one lemon', 'juice of 1lemon',
    'plus more for dusting', 'flour, plus more for dusting', 'salt, plus more to taste', 'oil or more',
    'at room temperature', 'room temperature eggs', 'eggs, room temperature', 'eggs room-temperature',
    'diced tomatoes', 'crushed tomatoes', 'sliced almonds', 'sliced olives', 'sliced mushrooms', 'chopped walnuts',
    'diced', 'finely chopped', 'thinly sliced', 'the onion', 'some salt', 'an apple', 'a lemon, juiced',
    'salt and', 'pepper or', 'flour for', 'oil to', 'salt with', 'butter of',
    'chicken; boneless', 'beef (grass-fed); ground', 'milk (2%', 'milk (2%)', '(optional) nuts', '(1) egg',
    'eggs (2)', 'pepper - freshly ground', 'cheese - shredded', 'tomatoes-diced', '&', "'", '-&-',
    'pâte brisée', 'açaí', 'jalapeños', 'piñon nuts', 'Gruyère', 'GRUYÈRE', 'smörgåsbord', 'Ærøskøbing',
    'straße', 'STRASSE', 'café au lait', 'naïve', 'œufs', 'ÿogurt', 'yoğurt', 'ﬁsh sauce',
    '½ cup', '¼ tsp', '¾ cup', '⅛ tsp', '⅜ cup', '⅝ cup', '⅞ cup', '⅖ cup', '⅗ cup', '⅘ cup', '1¼ cups', '2¾ cups',
    '1 ½ cups', '1 ¼ cup', '1½ - 2 cups', '¼-½ tsp', '1/2 cup', '3/4 cup', '1 1/4 cups', '1-1/4 cups', '1 -1/4 cups',
    '2½ lb', '2 ½ lb', '10 ½ oz', '12.5 oz', '0.5 cup', '.25 cup', '1. cup', '1.0 cup', '01 cup', '2-3', '2 to 3',
    '2-', '-2', '2 -', '1/2', '1/2/', '1 /2 cup', '1/ 2 cup', '1  1/2  cups', '1' + chr(9) + '1/2 cups',
    '1' + NBSP + 'cup flour', '1' + THIN + 'cup flour', '1' + EM + 'cup flour', '2' + NBSP + '1/2 cups',
    '1 cup' + NEL, '1 cup flour' + NEL, 'salt to taste' + NEL, '1 cup' + LS + 'flour', 'salt to taste' + LS,
    '1 cup' + PS, '2 cups' + NEL + 'flour', '1 cup flour' + chr(13), '1 cup flour' + chr(10),
    '1 cup flour' + chr(13) + chr(10), '1 cup' + chr(10), 'salt' + chr(13) + 'pepper', NBSP, NEL, LS, LONE_HI,
    LONE_HI + ' cup', '1 cup ' + LONE_HI, TOMATO, '2 ' + TOMATO + ' tomatoes', '1 cup ' + TOMATO + ', diced',
]

timer_texts = [
    'Roast for 35 minutes, until browned.', 'Bake at 350°F for 10 to 12 min, until golden.',
    'Simmer gently 45-50 minutes.', 'Braise in the oven for 1 hour 15 minutes.', 'Cook 1 hour and 15 minutes',
    'Let the dough rise for 1½ hours.', 'Boil for 30 seconds.', 'Chill 2 hrs.', 'Refrigerate for 1/2 hour',
    'Bake the crust. Then wait 5 minutes.', 'Bake for 25 minutes, then cool for 10 minutes.',
    'Sauté the onions for 5 minutes.', 'Let it sit 10 minutes.', 'Marinate the chicken for 2 hours.',
    'Preheat the oven to 350°F.', 'Add 2 cups of flour and 400 g sugar.', '1 hour 15 minutes', '1 hr',
    'the onions for 5 minutes',
    'Bake for 25 to 30 minutes.', 'Cook for 1 1/2 hours, stirring.', 'Simmer 1 hr 30 mins.',
    'Rest the dough 2 hours or overnight.', 'Microwave 30 sec.', 'Boil for a minute.', 'Let stand for an hour.',
    'Proof for one hour, then shape.', 'Cook for forty-five minutes.', 'Freeze for 2-3 hours.',
    'Fry 3–4 minutes per side.', 'Grill 5 min. per side.', 'Knead for 8-10 minutes until smooth.',
    'Toast 30 seconds; then cool 5 minutes!', 'Wait 5 minutes? Then bake 10 minutes.', 'Steam for 12 mins.',
    'Broil for 2 minutes.', 'Soak overnight or at least 8 hours.', 'Chill for at least 4 hrs, or up to 2 days.',
    'Cook 10minutes', 'Cook 10-minute', 'Cook for 1.5 hours', 'bake 1 ½ hours', 'bake 1½hours', 'cook 3 - 5 minutes',
    'Roast at 425°F for 20 minutes, then reduce to 375°F and roast 40 minutes more.',
    'Marinate in the fridge 30 minutes. Grill.', 'Sear 2 minutes. Flip and sear 2 more minutes.',
    'Let it sit 10 minutes before slicing.', 'Let rest 5 minutes', 'let it   sit 3 minutes',
    'Cook pasta 8 to 10 minutes or until al dente.', 'In 5 minutes, add the cream.', 'Add 1 hr.', 'a.5 minutes',
    'v1.5 minutes', 'x5 minutes', '5 minutesx', '5 MINUTES', 'BAKE 10 MINS', 'Sauté 5 minutes', 'SAUTÉ 5 minutes',
    'sauteed 5 minutes', 'sautéed for 5 minutes', 'Sauteing 4 min', 'Cook 0 minutes', 'Cook 0.4 seconds',
    'Cook 0.5 seconds', 'Cook 0.6 seconds', 'cook 99999999999 hours', 'cook 999999999999999999999999 hours and 5 minutes',
    '1 hr 15 mins', '2 hours and 30 minutes', '45 min', '½ hour', '⅓ hour', '1 ⅓ hours', '1⅓ hours', '¼ hour',
    '⅛ hour', 'about 20 minutes', '20 minutes or so', '15 minutes' + NEL, 'Bake 20 minutes.' + chr(10) + 'Cool 10 minutes.',
    'Cook 5 minutes; rest 2 minutes.', 'Ten minutes', 'twenty-five minutes', 'forty-five minutes', 'An hour',
    'a few minutes', '5 hours 15', 'Cook 5 mins 30 secs', 'cook 5 min 30 sec.', '1 hr. 20 min.', '1hr20min',
    '1-2 hours', '1 to 2 hours', '1 or 2 hours', '1 — 2 hours', '1 – 2 hours', 'one to two hours', 'two or three minutes',
    'a minute or two', 'a hour', 'an minute', '3 seconds', '3 secs.', '3 sec', '3 s', '3 h', '3 m', '3 hours-', '3-hour',
    '3 - hour', '3-- hour', '30 minutes-1 hour', 'Simmer for 30 minutes and 1 hour', '1 hour and', '1 hour 15',
    '1 hour 15 minutes 30 seconds', '1/2 to 1 hour', '1 1/2 to 2 hours', '2 1/2 hours', '12 3/4 minutes',
    '3/0 minutes', '0/0 minutes', '1/0 hour', '5.5.5 minutes', '5. minutes', '.5 minutes', 'Cook.5 minutes',
    'cook_5 minutes', 'cook5 minutes', 'Bake 5minutes', 'Bake 5 minutesin', 'Bake 5 minutes.Then cool',
    'Bake. 5 minutes', 'Bake.5 minutes', 'Bake! 5 minutes', 'Bake? 5 minutes', 'Bake; 5 minutes', 'Bake:5 minutes',
    'Bake, 5 minutes', 'Bake' + chr(10) + '5 minutes', 'Bake' + chr(13) + '5 minutes', 'Bake.' + chr(9) + '5 minutes',
    'Bake.' + NBSP + '5 minutes', 'Bake.' + NEL + '5 minutes', 'Bake.' + LS + '5 minutes', 'Bake.' + EM + '5 minutes',
    'baked 5 minutes', 'baking 5 minutes', 'bakes 5 minutes', 'bakery 5 minutes', 'rebake 5 minutes',
    'roasted 5 minutes', 'roasting 5 min', 'roasts 5 min', 'simmering 5 min', 'boiled 2 min', 'cooks 2 min',
    'cooking 2 min', 'rested 2 min', 'resting 2 min', 'chilled 2 hours', 'chilling 2 hours', 'refrigerated 2 hours',
    'refrigerating 1 hour', 'freezes 1 hour', 'frozen 1 hour', 'freezing 1 hour', 'rises 1 hour', 'rising 1 hour',
    'proofed 1 hour', 'proofing 1 hour', 'marinated 1 hour', 'marinating 1 hour', 'fried 2 min', 'fries 2 min',
    'frying 2 min', 'grilled 2 min', 'grilling 2 min', 'steamed 2 min', 'steaming 2 min', 'toasted 2 min',
    'toasting 2 min', 'broiled 2 min', 'broiling 2 min', 'kneaded 2 min', 'kneading 2 min', 'cooled 2 min',
    'cooling 2 min', 'soaked 2 hours', 'soaking 2 hours', 'stands 2 min', 'standing 2 min', 'stand 2 min',
    'Bake and roast 5 minutes', 'Roast then bake 5 minutes', 'Cook, then let it sit 5 minutes',
    'Bake 5 minutes and roast 10 minutes', 'Let sit 5 minutes', 'let  it sit 5 minutes',
    'Proof the yeast 10 min; knead 8 min. Rise 1 hour!', 'Saute 5 min', 'SAUTÉED 5 min', 'sautés 5 min',
    'Sautéing 3 min', 'sauté 3 mın', 'cook 5 mınutes', 'cook 5 mİnutes', 'cook 5 minuteſ', 'cook 5 minutes' + KELVIN,
    'ſimmer 5 min', 'ſoak 1 hour', 'Soa' + KELVIN + ' 1 hour', KELVIN + 'nead 5 min', 'Rİse 1 hour', 'rıse 1 hour',
    'bake ſix minutes', 'bake fıve minutes', 'bake FİVE minutes', 'bake ſeven minutes', 'cook 5 hourſ',
    'cook 5 ſeconds', 'cook 5 ſecs', 'cook 2 hrſ', 'cook 2 hrs' + LONG_S, 'Bake 1 hour ANd 5 minutes',
    'Bake 1 hour and 5 mınutes', 'Bake 10 tO 12 minutes', 'Bake 10 OR 12 minutes', 'Bake 10 0r 12 minutes',
    'Cook TEN minutes', 'Cook Twelve Minutes', 'Cook A minute', 'cook FORTY-FIVE minutes', 'cook forty five minutes',
    'cook 5 MIN', 'cook 5 Hrs.', 'cook 5 SECS.', 'bake for 1' + NBSP + 'hour', 'bake for 1' + THIN + 'hour',
    'bake for 1 ' + chr(9) + 'hour', 'bake for 1½ hour', 'bake for 1 ½hour', 'bake for 1  ½ hour',
    'bake for ' + FW_ONE + ' hour', 'bake for ' + AR_THREE + ' hours', 'bake for ३ hours', 'bake 10' + chr(0x2010) + '12 min',
    'bake 10—12 min', 'bake 10 — 12 min', 'Bake 5 minutes.' + NEL, 'Bake (5 minutes)', 'Bake [5 minutes]',
    'Bake 5-minutes', 'Bake 5 -minutes', 'Bake 5 - minutes', 'Bake 5 --minutes', 'Cook 5 minutes' + LS + 'Bake 3 hours',
    'Done in 5 minutes!', 'Ready in 1 hour 30 minutes.', 'Takes about 2 hours and 15 minutes total.',
    'Bake for 25 minutes or until a toothpick comes out clean. Let cool for 10 minutes, then remove from pan.',
]

paste_lines = [
    'Serves 4', 'Servings: 4-6', 'Serving: 2', 'Yield: 8', 'Yields: 24 cookies', 'Yield 12 servings', 'Yield: 6 people',
    'Yield: 1 portion', 'Yield: 4 Portions', 'yield: 9 servingS', 'Makes about 2 dozen', 'Makes 12', 'SERVES 6',
    'servings 3', 'Serves: about 4', 'Serves 4' + NEL, 'Serves 4' + LS + 'people', 'Serves 4 ' + NEL,
    'Prep time: 15 minutes', 'Prep: 10 mins', 'Preparation time 20 minutes', 'Cook time: 1 hour 10 minutes',
    'Cooking time: 45 min', 'Bake time: 30 minutes', 'Baking: 1 hr', 'Total time: 1 hr 30 mins', 'Total: 2 hours',
    'Prep time: overnight', 'Cook: about 20 minutes', 'Prep: 5 minutes plus chilling', 'PREP TIME: 10 MINUTES',
    'Total Time 45 min', 'Cook 30 seconds', 'Prep 1 minute', 'Prep: 1 1/2 hours', 'Prep: 1½ hours', 'cook: 2-3 hours',
    'Prep time: 15 minutes' + NEL, 'Preparatİon: 20 minutes', 'Cooking: 1 hour', 'Cook time: 0 minutes',
    'Step 1: Mix.', '1. Mix', '1) Mix', 'Step2. Mix', 'STEP 3 - Mix', 'step 4) Mix', 'Step 5– Mix', 'ſtep 6: Mix',
    '10.5 cups', '2. 5 cups', '3.Mix well', '4 ) Mix', '12. Serve', 'Ingredients', 'INGREDIENTS:', "You'll need:",
    'What you need', 'Ingredient list:', 'Directions:', 'Method', 'How to make it', 'How to make:', 'Instructions:',
    'Steps', 'Preparation', 'For the sauce:', 'For 2 people:', 'Print Recipe', 'Advertisement - Continue Reading Below',
    'Jump to Video', 'Pin it!', 'Rate this recipe:', 'Save.', 'Share', 'AD', 'Watch the video', 'Skip to content',
    'Notes', 'Nutrition', '• ', '▢', '1.', '- - -', 'Step', 'Step 1', 'Grandma’s Pie', "Mom's Best Lasagna",
    'A recipe from my grandmother, passed down for generations.', 'Easy weeknight dinner',
    'This is a very long description line that goes on and on about how good this recipe is and why you should make it',
    'continued description in lowercase that wraps from the previous line', 'and more wrapping text here.',
    'Mix the flour and sugar together in a large bowl until well combined and',
    'smooth.', 'Pour into the prepared pan and bake for 30 minutes, until golden brown and',
    'set in the middle.', 'Serve warm with ice cream.', 'Enjoy!', 'Whisk eggs.', 'whisk eggs', 'Fold in the berries',
    'Cut into squares', 'Let cool completely before serving', 'Store in an airtight container for up to 3 days.',
]

base = []
seen = set()
for s in ingredient_lines + timer_texts + paste_lines:
    if s not in seen:
        seen.add(s); base.append(s)

def variants(s):
    out = []
    out.append(s.upper())
    out.append(s.replace('s', LONG_S))
    out.append(s.replace('i', DOTLESS_I))
    out.append(s.replace('i', DOTTED_I).replace('I', DOTTED_I))
    out.append(s.replace('k', KELVIN).replace('K', KELVIN))
    out.append(s + NEL)
    out.append(s + LS)
    out.append(s.replace(' ', NBSP))
    out.append(s.replace(' ', THIN))
    out.append(s.replace(' ', chr(9)))
    out.append('  ' + s + ' ' + chr(13))
    out.append(unicodedata.normalize('NFD', s))
    out.append(s.title())
    return out

strings = list(base)
rng = random.Random(20261124)
for i, s in enumerate(base):
    vs = [v for v in variants(s) if v != s]
    if full:
        picks = vs
    else:
        picks = rng.sample(vs, min(2, len(vs)))
    for v in picks:
        if v not in seen:
            seen.add(v); strings.append(v)

# ---- pastes
with_headings = chr(10).join([
    'Jump to Recipe', 'Print', "Grandma's Tomato Soup", 'A cozy weeknight soup that tastes like summer.',
    'Prep time: 15 minutes', 'Cook: 1 hr', 'Total time 1 hour 15 minutes', 'Servings: 6', '', 'INGREDIENTS:',
    '• 3 lb ripe tomatoes, halved', '• 1 onion, chopped', '- 6 cloves garlic, peeled', '* 2 tbsp olive oil',
    '▢ ½ cup heavy cream', 'Advertisement', 'Kosher salt, to taste', '', 'Directions',
    '1. Preheat the oven to 400°F and toss the tomatoes, onion and garlic with the olive',
    'oil on a sheet pan.', '2) Roast for 35 minutes, until soft and browned at the edges.',
    'Step 3: Blend everything until smooth, then stir in the cream.', 'Step 4 Season with salt and serve hot.'])
without_headings = chr(10).join([
    'Buttermilk Biscuits', 'Makes 12 biscuits', '2 cups all-purpose flour', '1 tbsp baking powder', '1 tsp kosher salt',
    '½ cup cold butter, cubed', '¾ cup buttermilk', 'Whisk the flour, baking powder and salt together in a large bowl.',
    'Cut in the butter until it looks like coarse crumbs.',
    'Stir in the buttermilk until just combined, then pat the dough out and cut into rounds.',
    'Bake at 425°F for 12 to 15 minutes, until golden.'])
pastes = [
    with_headings, without_headings,
    'Soup\nServes 4\nIngredients\n1 cup water\nSteps\nBoil it.', 'Pie\nYield: 8\nIngredients\n1 crust',
    'Cookies\nYield: 24 cookies\nIngredients\n1 cup flour', 'Toast\ningredients:\n1 slice bread\nMETHOD\nToast the bread.',
    '  \n\n ', '', chr(10), 'Just a title', 'A title that ends with a period.',
    '1 cup flour\nsalt', '1.5 cups milk',
    chr(10).join(['• 1 cup flour', '- 2 eggs', '', '* 1 tsp salt', '▢ 1 cup milk',
                  '1. Whisk everything together in a large bowl until it is', 'completely smooth and lump free.',
                  '2) Rest 10 minutes.', 'Step 3: Cook in a hot pan.']),
    with_headings.replace(chr(10), chr(13) + chr(10)), with_headings.replace(chr(10), chr(13)),
    without_headings.replace(chr(10), chr(13) + chr(10)), with_headings.replace(chr(10), LS),
    with_headings.replace(chr(10), NEL), with_headings.replace(' ', NBSP), with_headings.upper(),
    without_headings.upper(), without_headings.replace('s', LONG_S),
]
pool_meta = [p for p in paste_lines if p[:1].isalpha() and (':' in p or p.lower().startswith(('serv', 'yield', 'make', 'prep', 'cook', 'bake', 'total')))]
pool_head = ['Ingredients', 'INGREDIENTS:', "You'll need:", 'What you need', 'Ingredient list', 'Directions:',
             'Method', 'How to make it', 'Instructions', 'Steps:', 'Preparation', 'directions', 'METHOD:']
pool_junk = ['Print', 'Print Recipe', 'Jump to Recipe', 'Pin', 'Save Recipe', 'Share', 'Advertisement',
             'ADVERTISEMENT - CONTINUE READING', 'Rate this recipe!', 'Skip to content.', 'Watch the video', 'Ad']
pool_ing = [s for s in ingredient_lines if s.strip()]
pool_steps = [s for s in timer_texts] + [p for p in paste_lines if len(p) > 25]
pool_titles = ['Banana Bread', "Grandma's Apple Pie", 'Quick Chicken Curry', 'Best Ever Brownies', 'soup',
               'Lemon Bars', 'A very long title that is definitely more than eighty characters long so it is not a title',
               '2 Minute Mug Cake', 'Tacos.', 'Pasta alla Norma', '½ Batch Cookies']
pool_sub = ['For the sauce:', 'For the dough:', 'Topping:', 'Glaze:', 'Step 1:', 'For 2 people:']
bullets = ['', '', '', '• ', '- ', '* ', '▢ ', '1. ', '2) ', 'Step 3: ', '✓ ', '— ']
prng = random.Random(7)
n_random = 600 if full else 160
for k in range(n_random):
    lines = []
    if prng.random() < 0.3:
        lines.append(prng.choice(pool_junk))
    lines.append(prng.choice(pool_titles))
    if prng.random() < 0.5:
        lines.append(prng.choice(pool_steps))
    for _ in range(prng.randint(0, 4)):
        lines.append(prng.choice(pool_meta))
    headed = prng.random() < 0.6
    if headed:
        lines.append(prng.choice(pool_head[:5]))
    for _ in range(prng.randint(1, 8)):
        r = prng.random()
        if r < 0.1:
            lines.append(prng.choice(pool_sub))
        elif r < 0.15:
            lines.append(prng.choice(pool_junk))
        elif r < 0.2:
            lines.append('')
        else:
            lines.append(prng.choice(bullets) + prng.choice(pool_ing))
    if headed or prng.random() < 0.3:
        lines.append(prng.choice(pool_head[5:]))
    for _ in range(prng.randint(0, 6)):
        r = prng.random()
        if r < 0.1:
            lines.append(prng.choice(pool_sub))
        elif r < 0.15:
            lines.append(prng.choice(pool_meta))
        else:
            lines.append(prng.choice(bullets) + prng.choice(pool_steps))
    sep = prng.choice([chr(10), chr(10), chr(10), chr(13) + chr(10), chr(13)])
    pastes.append(sep.join(lines))

# ---- step links
links = []
test_ings = ['1 cup unsalted butter, softened', '1 cup brown sugar', '½ cup granulated sugar', '2 large eggs',
             '1½ cups all-purpose flour', '1 tsp kosher salt', '3 ripe tomatoes']
test_steps = ['Melt the butter.', 'Beat the eggs, then fold in the flour.', 'Use unsalted butter for best results.',
              'Season with salt.', 'Slice the tomato.', 'Cream the butter and brown sugar.', 'Whisk the sugars together.',
              'Add the flour.']
links.append({'ingredients': test_ings, 'steps': test_steps})
lrng = random.Random(11)
for k in range(200 if full else 60):
    ings = lrng.sample(pool_ing, lrng.randint(0, 10))
    steps = [lrng.choice(pool_steps + ingredient_lines) for _ in range(lrng.randint(0, 6))]
    # steps that mention ingredient names
    for _ in range(lrng.randint(0, 3)):
        if ings:
            a = lrng.choice(ings); b = lrng.choice(ings)
            steps.append('Mix the ' + a + ' with ' + b + ' and cook 5 minutes.')
    links.append({'ingredients': ings, 'steps': steps})

# ---- grocery items
names = ['eggs', 'Large Eggs', 'egg', 'milk', 'whole milk', 'Milk', 'flour', 'all-purpose flour', 'butter',
         'unsalted butter', 'salt', 'Kosher salt', 'garlic', 'Garlic cloves', 'tomatoes', 'Roma tomatoes', 'sugar',
         'brown sugar', 'olive oil', 'water', 'lemon', 'lemons', 'chicken thighs', 'rice', 'peanut butter', 'Eggs',
         'onion', 'onions', 'black pepper', 'pepper', 'cream cheese', 'heavy cream', 'basil', 'vanilla extract']
units = [None, None, None, 'TSP', 'TBSP', 'CUP', 'FL_OZ', 'PINT', 'QUART', 'GALLON', 'ML', 'L', 'OZ', 'LB', 'G', 'KG',
         'INCH', 'CM']
utexts = [None, None, None, 'cloves', 'clove', 'Cloves.', 'can', 'cans', ' ', '', 'pinch', 'Pinches', 'stick',
          'sticks', 'loaf', 'loaves', 'bunch', 'weird', 'weirds']
cats = ['PRODUCE', 'BAKERY', 'MEAT_SEAFOOD', 'DAIRY_EGGS', 'BAKING', 'SPICES', 'CANNED_JARRED', 'PASTA_GRAINS',
        'CONDIMENTS', 'SNACKS', 'FROZEN', 'BEVERAGES', 'OTHER']
grng = random.Random(23)
nid = [0]
def amount():
    r = grng.random()
    if r < 0.2:
        return None
    vals = [0.25, 0.5, 1.0, 1.5, 2.0, 3.0, 0.333, 1.125, 4.5, 8.0, 12.0, 250.0, 0.1, 2.5, 16.0, 1.0 / 3, 0.0]
    lo = grng.choice(vals)
    if grng.random() < 0.25:
        return {'min': lo, 'max': lo + grng.choice([0.5, 1.0, 2.0, 0.0])}
    return {'min': lo}
def item():
    nid[0] += 1
    u = grng.choice(units)
    return {
        'id': 'i%d' % nid[0], 'name': grng.choice(names), 'amount': amount(), 'unit': u,
        'unitText': None if u else grng.choice(utexts), 'category': grng.choice(cats),
        'fromRecipes': grng.sample(['A', 'B', 'C', 'Soup', ''], grng.randint(0, 2)),
        'checked': grng.random() < 0.15, 'manual': grng.random() < 0.1,
        'pantryNote': grng.choice([None, None, None, 'From your pantry: out', 'note']),
        'sources': grng.sample(['plan:p1', 'plan:p2', 'recipe:r1', 'recipe:r2'], grng.randint(0, 2)),
    }
merges = []
for k in range(300 if full else 80):
    merges.append({'existing': [item() for _ in range(grng.randint(0, 6))],
                   'incoming': [item() for _ in range(grng.randint(0, 6))]})
displays = [item() for _ in range(400 if full else 120)]
shares = [[item() for _ in range(grng.randint(0, 8))] for _ in range(60 if full else 20)]
pantry_names = ['Kosher salt', 'Butter', 'Eggs', 'Flour', 'Peanut butter', 'Black pepper', 'Milk', 'Garlic',
                'Olive oil', 'Sugar', 'Brown sugar', 'Cream cheese', 'Tomatoes', 'Rice', 'Basil', 'Lemons']
levels = ['FULL', 'HALF', 'LOW', 'OUT']
skips = []
for k in range(100 if full else 40):
    pantry = [{'id': 'p%d' % j, 'name': grng.choice(pantry_names), 'level': grng.choice(levels)}
              for j in range(grng.randint(0, 6))]
    skips.append({'items': [item() for _ in range(grng.randint(0, 8))], 'pantry': pantry})
recipes = []
for k in range(120 if full else 40):
    recipes.append({'title': grng.choice(['Soup', 'Cake', '', '  ', 'Pancakes']),
                    'lines': grng.sample(pool_ing, grng.randint(0, 6)),
                    'factor': grng.choice([1.0, 1.5, 0.5, 2.0, 0.333, 3.0]),
                    'source': grng.choice([None, 'plan:p1', 'recipe:r9'])})

json.dump({'strings': strings, 'pastes': pastes, 'links': links, 'merges': merges, 'displays': displays,
           'shares': shares, 'skips': skips, 'recipes': recipes},
          open(sys.argv[1], 'w', encoding='ascii'), ensure_ascii=True)
print(len(strings), 'strings,', len(pastes), 'pastes,', len(links), 'links,', len(merges), 'merges,',
      len(displays), 'displays,', len(shares), 'shares,', len(skips), 'skips,', len(recipes), 'recipes')
