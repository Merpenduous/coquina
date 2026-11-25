# Builds the input corpus for the FakeRecipeAi / Simplifier parity harness. Inputs only: AiHarness.kt (the real Kotlin
# code) computes every output. Special characters are built with chr() so no tool rewrites them.
import json, random, sys, unicodedata

NEL = chr(0x85)
LS = chr(0x2028)
NBSP = chr(0xA0)
THIN = chr(0x2009)
LONG_S = chr(0x17F)
DOTLESS_I = chr(0x131)
DOTTED_I = chr(0x130)
KELVIN = chr(0x212A)
ACUTE = chr(0x301)
LDQ = chr(0x201C)
DEG = chr(0xB0)
HALF = chr(0xBD)
QUARTER = chr(0xBC)
THREEQ = chr(0xBE)
THIRD = chr(0x2153)
TWOTHIRDS = chr(0x2154)
EIGHTH = chr(0x215B)
FIFTH = chr(0x2155)
E_ACUTE = chr(0xE9)
E_ACUTE_UP = chr(0xC9)
TOMATO = chr(0x1F345)
LONE_HI = chr(0xD83C)

full = len(sys.argv) > 2 and sys.argv[2] == 'full'

# ---- step texts: the test recipes, then real-world lines aimed at every rule
test_steps = [
    'Preheat the oven to 350' + DEG + 'F.', 'Cream the butter and both sugars until light and fluffy.',
    'Beat in the eggs one at a time.', 'Stir in the vanilla.', 'In another bowl, whisk the flour.',
    'Add the baking soda, cinnamon and salt.', 'Stir in the oats.',
    'Add the flour mixture to the butter mixture and stir until just combined.',
    'Drop spoonfuls onto a lined baking sheet and bake for 10 to 12 min, until golden at the edges.',
    'Toast the bread until deep golden brown and crisp all the way through.',
    'Butter it generously while it is still hot from the toaster.',
    'Preheat the oven to 325' + DEG + 'F.', 'Line a 9x13 pan with parchment paper and grease it lightly.',
    'Melt the chocolate and sugar together over low heat, stirring constantly, until completely smooth and glossy.',
    'Jump to Recipe', 'boil the   spaghetti for 10 minutes.', 'ADVERTISEMENT', 'Toss with the tomato sauce.', '',
    'First, heat the olive oil in a large Dutch oven over medium-high heat.',
    'Add the diced onion and cook for 5 minutes, stirring occasionally, until softened.',
    'Next, add the minced garlic and cook for 1 minute until fragrant.',
    'Add the ground beef and cook, breaking it up with a spoon, for 8 to 10 minutes until browned and no longer pink.',
    'Drain off the excess fat (see note).', 'Stir in the chili powder, cumin and salt.',
    'Add the crushed tomatoes and beef broth.', 'Add the kidney beans.',
    'Bring the chili to a boil, then reduce the heat to low.',
    'Make sure to simmer, covered, for 30 minutes, stirring every 10 minutes so it does not stick.',
    'Taste and adjust the seasoning, then serve topped with the shredded cheddar.',
    'Preheat the oven to 425 degrees F.', 'Pat the chicken dry with paper towels.',
    'Rub the softened butter all over the chicken and season with the salt.',
    'Place the lemon halves inside the cavity.',
    'Roast for 1 hour 15 minutes, until the thickest part of the thigh reads 165 degrees F.',
    'Let the chicken rest for 10 minutes before carving.',
    'Boil the noodles in salted water for 7 minutes.', 'Drain the noodles.',
    'Toss with the butter and ' + QUARTER + ' cup parmesan.',
    'Blend the berries, banana and milk on high for 45 seconds until smooth.',
    'Whisk the eggs, sugar and melted butter together in a large bowl until the mixture is pale, thick and glossy, '
    'which takes about 3 minutes by hand.',
    'Add the flour.', 'Add the water.', 'Add the sugar.', 'Add the milk.',
    'Then, bake at 350 degrees Fahrenheit for 25 minutes', 'Now heat the oven to 180 degrees C.',
    'Be sure to chill for 2 hours.', 'Bake at 375F.', '   ', 'Bake for 25 mins. Let cool on a rack.',
    'Cook 2 hrs. Serve hot.', 'Toast 30 secs. Flip.', 'Chill 1 hr.', 'Bake about 20 min. or until golden.',
    'Mix the flour and sugar.', 'Bake 30 mins. Cool.', 'Spread the frosting over the cake.',
    'Beat in the eggs, then stir in the vanilla.',
]

real_steps = [
    # leading filler
    'Next, add the onions.', 'Then add the garlic and stir.', 'Then, add the garlic and stir.', 'Now, pour in the stock.',
    'Now pour in the stock and bring to a boil.', 'Finally, garnish with parsley.', 'Finally garnish with parsley',
    'First, preheat the oven to 400 degrees F.', 'First preheat your oven to 200 degrees C (180 fan).',
    'Lastly, drizzle with olive oil.', 'After that, let it rest.', 'After that let it rest for 5 minutes.',
    'Afterwards, wash the pan.', 'Afterwards wash the pan', 'To begin, chop the vegetables.', 'To start, peel the potatoes.',
    'To start peel the potatoes', 'Once done, drain and set aside.', 'When done, remove from heat.',
    "Once that's done, add the cream.", 'Once thats done, add the cream.', 'Then, next, add the peas.',
    'Next then now add the peas.', 'Next,add the peas.', 'Next ,add the peas.', 'Next', 'Then', 'Now ', 'Next, ',
    'Then  ,  add salt.', 'Thenadd salt.', 'NEXT, ADD THE SALT.', 'nExT, add the salt.', 'Next, Next, Next, stir.',
    'Firstly, wash the rice.', 'then serve.', 'Now that it is hot, add the oil.',
    # filler words
    'Be sure to stir often.', 'Make sure to grease the pan well.', 'Make sure you grease the pan well.',
    "Don't forget to salt the water.", 'Dont forget to salt the water.', "You'll want to stir constantly.",
    'You will want to stir constantly.', 'Go ahead and add the cheese.', 'Simply stir in the herbs.',
    'Please wash your hands first.', 'Stir, then simply serve.', 'Displease nobody: serve it hot.', 'Resimply mix.',
    'Stir and please   enjoy.', 'Make sure  to stir.', 'Make sure tostir.', 'Be sure to.', 'Simply.',
    'Go ahead and go ahead and stir.', 'MAKE SURE TO STIR.', 'You’ll want to stir.',
    # notes
    'Drain the beans (see note).', 'Drain the beans (see notes).', 'Drain the beans (see the notes).',
    'Drain the beans (check the recipe notes below).', 'Drain the beans (See Note Above).',
    'Drain the beans (see recipe note) and rinse.', 'Drain the beans(see note).', 'Drain the beans (see note below)',
    'Drain the beans (see notes on substitutions).', 'Drain the beans ( see note ).', '(see note)',
    'Drain the beans (CHECK THE NOTES).', 'Add salt (see note) and pepper (see notes).',
    # temperatures
    'Bake at 350 degrees F for 30 minutes.', 'Bake at 350 degrees Fahrenheit.', 'Bake at 350 degree F.',
    'Heat to 180 degrees C.', 'Heat to 180 degrees celsius.', 'Heat to 180 degrees Centigrade.',
    'Heat to 180 deg. C.', 'Heat to 180 deg C.', 'Heat to 180 deg.C.', 'Heat the oil to 350' + DEG + ' F.',
    'Heat the oil to 350 ' + DEG + 'F.', 'Heat the oil to 350' + DEG + 'F', 'Heat the oil to 350' + DEG + 'C',
    'Bake at 350F until done.', 'Bake at 350 F until done.', 'Bake at 35F.', 'Bake at 1350F.', 'Bake at 350Fahrenheit.',
    'Bake at 350f.', 'Set the oven to 350 degrees.', 'Set the oven to 350 Degrees and wait.', 'Cool to 2 degrees warmer.',
    'Bake at 350 DEGREES F.', 'Bake at 350 degrees F (175 degrees C).', 'Bake at 200' + DEG + 'C/400' + DEG + 'F.',
    'Bake at 425' + DEG + 'F for 20 min.', 'Heat oven to 220 degrees C / 425 degrees F / gas 7.',
    'Bake at 350 degrees fahrenheit', 'Bake at 350 degrees', 'Bake at 350 degreesF.', 'Bake at 350degrees F.',
    'Warm to 110 degrees F (lukewarm).', 'Fry at 375 degrees F until golden.', 'Heat to 165 degrees F internal.',
    'Bake at 350 deg F.', 'Bake at 350 deg. F.', 'Bake at 350 Deg F.', 'Bake at 350 degree Celsius.',
    'Bake at 350 degrees Fahrenheit for 1 hour.', 'Bake at 350' + DEG + ' for 30 minutes.',
    # times
    'Simmer for 10 minutes.', 'Simmer for 10 mins.', 'Simmer for 10 min.', 'Simmer for 10 min. Then serve.',
    'Simmer for 10 mins. then serve.', 'Simmer for 10 mins. (Covered.)', 'Simmer for 10-minutes.',
    'Simmer for 10 - minutes.', 'Simmer 10minutes.', 'Simmer for 10 minutesish.', 'Simmer 1 hour.', 'Simmer 2 hours.',
    'Simmer 2 hrs.', 'Simmer 2 hr. or until tender.', 'Simmer 2 hrs. Or until tender.', 'Blend for 30 seconds.',
    'Blend for 30 secs. Pour.', 'Blend 30 sec. then pour.', 'Cook for ' + HALF + ' hour.', 'Cook for 1' + HALF + ' hours.',
    'Cook for 1 ' + HALF + ' hours.', 'Rest for ' + QUARTER + ' hour.', 'Rest ' + THREEQ + ' hour.',
    'Rest ' + THIRD + ' hour.', 'Rest ' + TWOTHIRDS + ' hour.', 'Rest ' + EIGHTH + ' hour.', 'Rest ' + FIFTH + ' hour.',
    'Cook 10 Minutes.', 'Cook 10 MINUTES.', 'Cook 10 MINS. Then stir.', 'Cook 10 mins. stir.', 'Cook 5 min.',
    'Cook 5 minutes, then 5 more minutes.', 'Bake 1 hour 15 minutes.', 'Bake 1 hr 15 mins.', 'Bake 1-hour.',
    'Bake 20 to 25 minutes.', 'Bake 20-25 minutes.', 'Bake 20 or 25 minutes.', 'Bake twenty minutes.',
    'Bake for a few minutes.', 'Chill for 4 hours or overnight.', 'Chill 4hrs.', 'Microwave 30 sec. Stir. Repeat.',
    'Let it rise for 1 hour, or until doubled.', 'Let it sit for 5 minutes.', 'Let them cool for 10 minutes.',
    'Let stand 10 minutes.', 'Marinate at least 2 hours.', 'Cook 3 minutes per side.', 'Cook 3 minutes per side!',
    'Cook 3 min?', 'Cook 3 min!', 'Cook 2 minutes.Stir.', 'Pressure cook for 25 minutes, then release.',
    # kinds
    'Line a baking sheet with parchment.', 'Grease a 9-inch pan.', 'Lightly grease the pan.', 'Butter the dish.',
    'Spray the basket with oil.', 'Oil the grill grates.', 'Coat the chicken in flour.', 'Set out the butter.',
    'Set aside to cool.', 'Bring the butter to room temperature.', 'Bring the eggs and milk to room temperature.',
    'Heat the oven to 375 degrees F.', 'Whisk together the flour, sugar and salt.', 'Mix well.', 'Beat until fluffy.',
    'Combine everything in a bowl.', 'Fold in the berries.', 'Pour the batter into the pan.', 'Sift the flour.',
    'Toss the salad.', 'Place the chicken in the pan.', 'Put the lid on.', 'In a bowl, mix the dry ingredients.',
    'In another pan, melt the butter.', 'In the bowl of a stand mixer, beat the butter.', 'In a large pot, boil water.',
    'Chop the onion.', 'Dice the tomatoes.', 'Mince the garlic.', 'Slice the bread.', 'Cut into squares.',
    'Peel the apples.', 'Grate the cheese.', 'Measure the rice.', 'Melt the butter.', 'Mash the potatoes.',
    'Stir well.', 'Season with salt and pepper.', 'Serve immediately.', 'Garnish with cilantro.', 'Taste for salt.',
    'Sprinkle with cheese.', 'Top with whipped cream.', 'Drizzle with honey.', 'Let it cool.', 'Let them rest.',
    'Let cool completely.', 'Let it stand.', 'Cool on a wire rack.', 'Remove from the oven.', 'Transfer to a plate.',
    'Enjoy!', 'Squeeze lemon over the top.', 'Adjust the seasoning.', 'Bake until golden.', 'Simmer gently.',
    'Boil the potatoes.', 'Roast the vegetables.', 'Fry the eggs.', 'Saute the onions.', 'Saut' + E_ACUTE + ' the onions.',
    'SAUT' + E_ACUTE_UP + ' THE ONIONS.', 'Cook the pasta.', 'Grill the steak.', 'Broil until bubbly.',
    'Sear the beef.', 'Brown the meat.', 'Bring to a boil.', 'Bring the water to a rolling boil.',
    'Reduce the heat and simmer.', 'Heat the oil.', 'Add the stock and simmer for 20 minutes.',
    'Add the pasta to the boiling water.', 'Stir in the cream and heat through.', 'Whisk in the butter over 350' + DEG +
    ' heat.', 'Serve warm with rice.', 'Refrigerate until set.', 'Freeze for later.', 'Wrap in plastic.',
    'Knead the dough until smooth.', 'Roll out the dough.', 'Shape into balls.', 'Brush with egg wash.',
    'Preheat a skillet.', 'PREHEAT THE GRILL.', 'Pre-heat the oven.', 'preheat oven', 'Turn on the oven to preheat.',
    'Heat the oven to 200C.', 'Cream together the butter and sugar.', 'Stir in chocolate chips.', 'Addition time.',
    'Addthe sugar.', 'Mixing is next.', 'Lining the pan helps.', 'Toppings: nuts.', 'Coating the pan.',
    'Season to taste.', 'Seasoned salt is fine.', 'Removes easily.', 'Stirring often, cook the onions.',
    # sentences, quotes, odd punctuation
    'Mix. Bake.', 'Mix! Bake?', 'Mix. 2 more minutes.', 'Mix. (optional)', 'Mix. ' + LDQ + 'Done' + chr(0x201D),
    'Mix. "Done"', 'Mix.  Bake', 'Mix.' + chr(9) + 'Bake', 'e.g. Bake', 'Mix.Bake.', 'Mix... then bake.',
    'Stir? Yes. Stir.', 'Bake (about 20 minutes). Cool.', 'Cool. Slice. Serve.', 'Bake', 'Bake 5', 'x', 'X.',
    'a', '1', '1.', '2)', 'Serve)', 'Serve (warm)', 'Cook to 165' + DEG, 'Cook to 165' + DEG + '.',
    'Garnish:', 'Garnish;', 'Garnish,', 'Garnish -', 'Done!!!', '...', 'Mix ,then bake .', 'Mix , bake .',
    # junk-ish lines
    'Advertisement', 'Print Recipe', 'Pin It!', 'Save', 'Share:', 'Rate this recipe.', 'Watch the video!',
    'Skip to content', 'Advertisement - Continue Reading Below', 'ADVERTISEMENT:', 'Ad', 'Ads.', 'Jump to video',
    'Pin recipe', 'Print', NBSP + 'Advertisement' + NBSP, 'advertisements are annoying', 'Adding salt helps.',
    # unicode edges
    'Add the tomatoes ' + TOMATO + ' and stir.', 'Stir ' + LONE_HI + ' well.', 'Stir' + NEL + 'well.',
    'Stir well.' + LS, 'Caf' + 'e' + ACUTE + ' bake for 10 minutes.', 'Bake' + ACUTE + ' 10 minutes.',
    'Add the jalape' + 'n' + chr(0x303) + 'os.', 'Saute' + ACUTE + ' the onions for 5 minutes.',
    'Cook 5 minute' + LONG_S + '.', 'Cook 5 m' + DOTLESS_I + 'nutes.', 'Cook 5 m' + DOTTED_I + 'nutes.',
    'Bake at 350 degree' + LONG_S + ' F.', 'Bake at 350 degrees ' + KELVIN + '.', LONG_S + 'imply stir.',
    'Make ' + LONG_S + 'ure to stir.', 'Fir' + LONG_S + 't, stir.', 'Bake 10 mins' + NBSP + 'or until done.',
    'Bake 10 mins.' + NBSP + 'Let cool.', 'Bake 10 mins.' + THIN + 'let cool.', 'Bake 10' + NBSP + 'minutes.',
    'Bake 10' + THIN + 'minutes.', '350' + NBSP + 'degrees F oven.', 'Next,' + NBSP + 'stir.',
    'Next' + chr(9) + 'stir.', 'Next,' + chr(13) + chr(10) + 'stir.', '  stir the pot  ',
    'Bake 25 minutes.' + NEL, 'Then' + NEL + 'stir.',
]

base, seen = [], set()
for s in test_steps + real_steps:
    if s not in seen:
        seen.add(s); base.append(s)


def variants(s):
    return [
        s.upper(), s.lower(), s.replace('s', LONG_S), s.replace('i', DOTLESS_I),
        s.replace('i', DOTTED_I).replace('I', DOTTED_I), s.replace('k', KELVIN).replace('K', KELVIN), s + NEL, s + LS,
        s.replace(' ', NBSP), s.replace(' ', THIN), s.replace(' ', chr(9)), '  ' + s + ' ' + chr(13),
        unicodedata.normalize('NFD', s), s.title(), s.replace(' ', '  '),
    ]


rng = random.Random(20261124)
texts = list(base)
for s in base:
    vs = [v for v in variants(s) if v != s]
    for v in (vs if full else rng.sample(vs, min(3, len(vs)))):
        if v not in seen:
            seen.add(v); texts.append(v)

# ---- joins
joins = [
    ['Beat in the eggs.', 'Stir in the vanilla.'], ['Beat in the eggs, then stir in the vanilla.', 'Add the flour.'],
    ['Beat in the eggs.', 'Add the flour, then stir.'], ['Beat in the eggs', 'stir.'], ['Beat in the eggs!', 'Stir.'],
    ['Beat in the eggs?', 'Stir.'], ['Beat. Mix.', 'Stir.'], ['Beat.', 'Stir. Mix.'], ['Beat.', 'S'], ['Beat.', 'ST'],
    ['Beat.', '1 more minute.'], ['Beat.  ', '  Stir.  '], ['', ''], ['', 'Stir.'], ['Beat.', ''], ['.', 'a'],
    ['Beat.', 'Ǆa'], ['Beat.', 'A' + chr(0x1D41A) + 'x'], ['Beat.', 'I' + DOTLESS_I + 'x'], ['Beat.', 'Éclair time.'],
    ['Bake 25 min.', 'Cool on a rack.'], ['Bake 25 min. Cool.', 'Serve.'], ['Mix.' + NBSP, 'Stir.'],
    ['Mix.' + chr(9), chr(9) + 'Stir.'], ['Mix.' + NEL, 'Stir.'], ['Mix', 'Stir'],
]
for _ in range(400 if not full else 2000):
    a, b = rng.choice(texts), rng.choice(texts)
    joins.append([a, b])

# ---- ingredients pool
ingredients = [
    '1½ cups all-purpose flour', '3 cups old-fashioned rolled oats', '1 tsp baking soda', '1 tsp ground cinnamon',
    '½ tsp salt', '1 cup unsalted butter, softened', '¾ cup brown sugar', '½ cup granulated sugar', '2 large eggs',
    '2 tsp vanilla extract', '1 cup sugar', '1 tbsp olive oil', '1 large onion, diced', '3 cloves garlic, minced',
    '2 lb ground beef', '2 tbsp chili powder', '1 tsp ground cumin', '1 tsp salt', '1 (28 oz) can crushed tomatoes',
    '2 (15 oz) cans kidney beans, drained', '1 cup beef broth', '1 cup shredded cheddar', '1 whole chicken (4 lb)',
    '2 tbsp butter, softened', '1 lemon, halved', '8 oz egg noodles', '2 tbsp butter', '¼ cup grated parmesan',
    '1 cup frozen berries', '1 banana', '1 cup milk', '1 lb spaghetti', '2 cups tomato sauce', '1 lb chicken thighs',
    '3 eggs', '4 oz dark chocolate', '1 cup heavy cream', '2 cups chicken stock', '1 lb shrimp, peeled',
    '6 slices bacon', '1 lb pork shoulder', '1 cup rice', '2 carrots, diced', '2 stalks celery', 'salt and pepper to taste',
    '1 bunch fresh basil', '2 tbsp fresh parsley, chopped', '1 cup buttermilk', '1 tbsp honey', '½ cup dry white wine',
    '1 cup self-rising flour', '1 salmon fillet', '1 lb Italian sausage', '4 cups water', '1 can black beans',
    '1 cup cocoa powder', '2 cups chocolate chips', '1 tsp baking powder', '1 cup sour cream', '½ lb ham, cubed',
    '1 cup cake flour', '2 tbsp maple syrup', 'Juice of 1 lemon', '1 cup oats', '4 chicken breasts', '1 lb tilapia',
    '1 lb cod', '6 oz prosciutto', '2 oz pancetta', '1 lb chorizo', '1 lb ground turkey', '1 cup crab meat',
    '2 tbsp anchovy paste', '1 lb mussels', '1 lb clams', '1 lb scallops', '1 lobster tail', '1 lb veal', '2 lamb chops',
    '1 can tuna', '1 cup spinach', '2 zucchini', '1 eggplant', '1 cup flour', '1 cup bread flour', '1 cup whole wheat flour',
    '2 cups almond flour', 'Advertisement', '1 cup ' + LONG_S + 'ugar', '1 cup CHICKEN broth', '1 cup chicken' + NBSP + 'broth',
]

titles = [
    'Chewy Oatmeal Cookies', 'Chicken Noodle Soup', 'Veggie Omelette', 'Thing', 'Beef Stew', 'Chocolate Cake',
    'Brownies', 'Bread Pudding', 'Apple Pie', 'Cupcakes', 'Pancakes', 'Waffles', 'Omelet', 'Frittata', 'Tofu Scramble',
    'French Toast', 'Granola', 'Egg Salad', 'Eggplant Parmesan', "Beggar's Purses", 'Deviled Eggs', 'Pasta Night',
    'Lemon Roast Chicken', 'Weeknight Beef Chili', 'Buttered Noodles', 'Berry Smoothie', 'Breakfast Burritos',
    'Soupy Rice', 'Stewed Tomatoes', 'Cookie Dough Bites', 'Cheesecake', 'Pie Crust', 'Piecrust', 'Pumpkin Pie',
    'Hot Chocolate', 'Chocolate-Chip Cookies', 'Baked Ziti', 'Bake Sale Bars', 'Re-bake', 'Rebake', 'Sheet Pan Bake',
    'Clam Chowder', 'SOUP', 'Soup' + LONG_S, 'Stew' + NBSP + 'Pot', 'Cr' + E_ACUTE + 'pes', 'P' + DOTTED_I + 'E',
    'p' + DOTLESS_I + 'e', 'Egg', 'Eggs Benedict', 'Scrambled Eggs', 'Waffle Fries', 'Sausage Gravy', 'Salmon Cakes',
    'Crab Cakes', 'Granola Bars', 'Overnight Oats', 'Banana Bread', 'Cornbread', 'Shortcake', 'Pancake Breakfast',
    'Quick Stir Fry', 'Ma' + chr(0x308) + 'cake', '', '  ', 'Soup!', 'stew', 'StEw', 'bread puddings', 'french toasts',
]

step_pool = [s for s in base if s.strip()]


def step_obj(text):
    o = {'text': text}
    if rng.random() < 0.15:
        o['detail'] = rng.choice(['flour, oats, salt', 'flour, oats', 'salt, pepper, ', ' , ', '', 'butter',
                                  'oats, salt, flour', 'eggs,vanilla', 'garlic, onion, garlic', NBSP + 'herbs'])
    if rng.random() < 0.2:
        hs = []
        for _ in range(rng.randint(1, 3)):
            if text and rng.random() < 0.7:
                i = rng.randrange(len(text)); j = min(len(text), i + rng.randint(1, 20))
                hs.append(text[i:j])
            else:
                hs.append(rng.choice(['10 min', 'Mix the dry ingredients', 'xyz', '']))
        o['highlights'] = hs
    return o


recipes = []
# The test recipes first.
recipes.append({'title': 'Chewy Oatmeal Cookies', 'ingredients': ingredients[:10],
                'steps': [{'text': t} for t in test_steps[:9]]})
recipes.append({'title': 'Brownies', 'ingredients': ['1 cup sugar'], 'steps': [{'text': t} for t in test_steps[11:14]]})
recipes.append({'title': 'Weeknight Beef Chili', 'ingredients': ingredients[11:22], 'steps': [{'text': t} for t in test_steps[19:30]]})
recipes.append({'title': 'Lemon Roast Chicken', 'ingredients': ingredients[22:26], 'steps': [{'text': t} for t in test_steps[30:36]]})
recipes.append({'title': 'Two parts', 'ingredients': [], 'steps': [
    {'text': 'Add the flour.', 'section': 'Dough'}, {'text': 'Add the water.', 'section': 'Dough'},
    {'text': 'Add the sugar.', 'section': 'Glaze'}, {'text': 'Add the milk.', 'section': 'Glaze'}]})
for n in range(500 if not full else 3000):
    k = rng.choice([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 14, 18, 25])
    pool = texts if rng.random() < 0.3 else step_pool
    steps = [step_obj(rng.choice(pool)) for _ in range(k)]
    if rng.random() < 0.25 and k > 1:
        cut = rng.randrange(1, k)
        names = rng.choice([('Dough', 'Glaze'), ('For the sauce', 'For the pasta'), ('A', 'A'), (None, 'Topping')])
        for i, s in enumerate(steps):
            if names[0 if i < cut else 1] is not None:
                s['section'] = names[0 if i < cut else 1]
    if rng.random() < 0.05 and k:
        steps[rng.randrange(k)]['text'] = rng.choice(['', '   ', NBSP, '(see note)', 'Next, ', 'Advertisement'])
    ings = [rng.choice(ingredients) for _ in range(rng.randint(0, 12))]
    recipes.append({'title': rng.choice(titles), 'ingredients': ings, 'steps': steps})

# ---- cleanUp inputs
junk_names = ['Advertisement', 'ADVERTISEMENT:', 'Ad', 'ad.', 'Print Recipe!', 'advertisement - sponsored', '', '   ',
              NBSP, 'Jump to Recipe', 'Pin it', 'Save!', 'Share :', 'Advertisements', 'Adding']
cleanups = [{
    'title': '  Pasta   Night ', 'description': '',
    'ingredients': [{'raw': '1 lb spaghetti', 'name': 'spaghetti.'}, {'raw': 'Advertisement', 'name': 'Advertisement'},
                    {'raw': '2  cups   tomato sauce', 'name': 'tomato   sauce'}],
    'steps': ['Jump to Recipe', 'boil the   spaghetti for 10 minutes.', 'ADVERTISEMENT', 'Toss with the tomato sauce.', ''],
}]
for n in range(250 if not full else 1500):
    ings = []
    for _ in range(rng.randint(0, 10)):
        r = rng.random()
        if r < 0.4:
            ings.append({'parse': rng.choice(ingredients)})
        else:
            raw = rng.choice(ingredients + junk_names + ['  1  cup' + NBSP + 'flour  ', '2 eggs.'])
            name = rng.choice([raw, rng.choice(junk_names), 'flour.', 'sugar. ', ' tomato   sauce ', 'egg' + NBSP + '.',
                               'butter..', 'oil . ', 'milk' + chr(9), 'Basil.', 'x'])
            o = {'raw': raw, 'name': name}
            if rng.random() < 0.3:
                o['note'] = rng.choice(['', '  ', ' softened ', 'to   taste', NBSP, 'chopped' + NBSP + 'fine'])
            if rng.random() < 0.3:
                o['unitText'] = rng.choice(['', ' ', ' cloves ', 'can' + NBSP, 'pinch'])
            ings.append(o)
    steps = [rng.choice(texts + junk_names) for _ in range(rng.randint(0, 10))]
    cleanups.append({'title': rng.choice(titles + ['  A  ' + NBSP + 'B  ', chr(9) + 'Soup' + chr(10)]),
                     'description': rng.choice(['', ' A  story. ', NBSP + 'x' + NBSP, 'Line one' + chr(10) + 'line two']),
                     'ingredients': ings, 'steps': steps})

# ---- suggestTags inputs
tag_choices = ['baking', 'Baking', ' BAKING ', 'dessert', 'Vegetarian', 'under 30', 'Dinner', 'breakfast', 'Soups',
               'b' + chr(0x130) + 'king', 'Dessert' + NBSP, 'quick']
tag_steps = ['Bake for 20 minutes.', 'Put it in the oven.', 'Baked goods.', 'Bakes nicely.', 'Rebake it.',
             'Ovenproof dish.', 'Dutch oven, simmer.', 'Baking time is short.', 'Stir.', 'Fry it.', 'BAKE IT.',
             'Bak' + E_ACUTE + ' it', 'b' + 'a' + ACUTE + 'ke', 'Bake' + ACUTE + ' it', 'bakeing', 'Baked.']
tag_recipes = []
tag_recipes.append({'title': 'Chewy Oatmeal Cookies', 'ingredients': ingredients[:10], 'steps': test_steps[:9], 'tags': []})
tag_recipes.append({'title': 'Chewy Oatmeal Cookies', 'ingredients': ingredients[:10], 'steps': test_steps[:9], 'tags': ['baking']})
tag_recipes.append({'title': 'Chicken Noodle Soup', 'total': 25, 'ingredients': ['1 lb chicken thighs', '8 oz egg noodles'], 'steps': [], 'tags': []})
tag_recipes.append({'title': 'Veggie Omelette', 'prep': 5, 'cook': 5, 'ingredients': ['3 eggs'], 'steps': [], 'tags': []})
tag_recipes.append({'title': 'Thing', 'ingredients': [], 'steps': [], 'tags': []})
for n in range(400 if not full else 2500):
    o = {'title': rng.choice(titles), 'ingredients': [rng.choice(ingredients) for _ in range(rng.randint(0, 8))],
         'steps': [rng.choice(tag_steps + step_pool) for _ in range(rng.randint(0, 4))],
         'tags': [rng.choice(tag_choices) for _ in range(rng.randint(0, 3))]}
    r = rng.random()
    if r < 0.3:
        o['total'] = rng.choice([0, 10, 25, 30, 31, 45, 90, -5])
    elif r < 0.6:
        o['prep'] = rng.choice([None, 0, 5, 15, 20, 25])
        o['cook'] = rng.choice([None, 0, 5, 10, 16, 40])
    tag_recipes.append(o)

# ---- substitute inputs
sub_names = [
    'brown sugar', 'Buttermilk', 'heavy cream', 'unsalted butter', 'large eggs', 'sour cream', 'self-rising flour',
    'cake flour', 'baking powder', 'honey', 'dry white wine', 'fresh basil', 'peanut butter', 'sugar', 'quinoa',
    'buttermilk', 'fresh parsley', 'Fresh Thyme', 'freshly ground pepper', 'fresh rosemary sprigs', 'fresh oregano',
    'fresh dill', 'fresh cilantro', 'fresh sage leaves', 'fresh mint', 'fresh tarragon', 'fresh herbs', 'fresh herb mix',
    'fresh mozzarella', 'basil, fresh', 'dried basil', 'fresh thai basil', 'fresh spearmint', 'fresh peppermint',
    'fresh sweet basil', 'refresh basil', 'fresh' + NBSP + 'basil', 'FRESH BASIL', 'fre' + LONG_S + 'h basil',
    'fresh ba' + LONG_S + 'il', 'fresh ' + DOTTED_I + 'basil', 'fresh-basil', 'fresh_basil', 'fresh basil' + ACUTE,
    'egg', 'eggs', 'egg whites', 'egg yolks', 'eggplant', 'butter', 'butternut squash', 'butter beans', 'buttercream',
    'apple butter', 'cocoa butter', 'salted butter', 'margarine', 'red wine', 'white wine vinegar', 'wine vinegar',
    'rice wine', 'cooking wine', 'honeydew', 'honey mustard', 'raw honey', 'baking soda', 'double-acting baking powder',
    'cake flour, sifted', 'self rising flour', 'selfrising flour', 'all-purpose flour', 'light brown sugar',
    'dark brown sugar', 'packed brown sugar', 'brown sugars', 'sour cream and onion chips', 'heavy whipping cream',
    'heavy cream cheese', 'cream', 'whipping cream', 'low-fat buttermilk', 'buttermilk powder', '', '  ', 'Egg',
    'EGGS', 'ſour cream', 'HONEY', 'Wine', 'wines', 'Brown  Sugar', 'brown' + NBSP + 'sugar', 'sugar, brown',
    '2 large eggs', '1 cup buttermilk', 'plain yogurt', 'sour', 'cream of tartar', 'peanut-butter', 'nut butter',
    'eggnog', 'duck eggs', 'quail eggs', 'egg noodles', 'honeycomb', 'baking powder (aluminum free)', 'flax egg',
]
sub_seen = set(); subs = []
for s in sub_names:
    for v in [s] + (variants(s) if full else rng.sample(variants(s), 2)):
        if v not in sub_seen:
            sub_seen.add(v); subs.append(v)

targets = list(range(-3, 60)) + [99, 100, 101, 1000, 2147483646, 2147483647, -2147483648]

json.dump({'texts': texts, 'joins': joins, 'recipes': recipes, 'cleanups': cleanups, 'tagRecipes': tag_recipes,
           'subs': subs, 'targets': targets}, open(sys.argv[1], 'w', encoding='ascii'), ensure_ascii=True)
print(len(texts), 'texts', len(joins), 'joins', len(recipes), 'recipes', len(cleanups), 'cleanups', len(tag_recipes),
      'tag recipes', len(subs), 'subs')
