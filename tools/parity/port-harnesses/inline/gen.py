# Builds the input corpus for the InlineAmounts parity harness. Inputs only: Kotlin (InlineHarness.java) computes
# every output. Invisible / look-alike characters are built with chr() so no tool rewrites them.
import json, random, re, sys

NBSP = chr(0xA0)
THIN = chr(0x2009)
NEL = chr(0x85)
LONG_S = chr(0x17F)
DOTLESS_I = chr(0x131)
DOTTED_I = chr(0x130)
KELVIN = chr(0x212A)
ACUTE = chr(0x301)
FW_A = chr(0xFF41)

out_path = sys.argv[1]
big = len(sys.argv) > 2 and sys.argv[2] == 'big'
rnd = random.Random(20261124)

cases = []


def add(step, lines, factor='1.0', system='US', section=None):
    ls = [[l, None] if isinstance(l, str) else [l[0], l[1]] for l in lines]
    cases.append({'step': step, 'lines': ls, 'factor': factor, 'system': system, 'section': section})


# ---- A. Every call in InlineAmountsTest.kt -------------------------------------------------------------------------
kt = [
    ('Whisk in the flour and sugar.', ['2 cups all-purpose flour', '1/2 cup sugar']),
    ('Crack an egg into the bowl.', ['1 egg']),
    ('Melt the butter in a pan.', ['3 tbsp butter']),
    ('The bowl gets the milk.', ['1 cup milk']),
    ('Beat in the eggs.', ['2 large eggs']),
    ('Add the garlic.', ['3 cloves garlic, minced']),
    ('Slice the tomato.', ['3 ripe tomatoes']),
    ('Chop the onions.', ['1 yellow onion']),
    ('Stir in the vanilla.', ['1 tsp vanilla extract']),
    ('Add the garlic.', ['4 garlic cloves, minced']),
    ('Add the minced garlic.', ['3 cloves garlic, minced']),
    ('Cream the softened butter.', ['1 cup unsalted butter, softened']),
    ('Add the all-purpose flour.', ['2 cups all-purpose flour']),
    ('Whisk the flour, sugar and egg.', ['2 cups all-purpose flour', '1/2 cup sugar', '1 egg']),
    ('Add the flour.', ['1 1/2 cups flour']),
    ('Add the oil.', ['⅓ cup oil']),
    ('Add the water.', ['2-3 tbsp water']),
    ('Add the milk.', ['1 cup milk']),
    ('Add 2 cups flour.', ['2 cups flour']),
    ('Add 2 cups of flour.', ['2 cups flour']),
    ('Add 1 tbsp of the butter.', ['4 tbsp butter']),
    ('Beat in 2 eggs.', ['2 eggs']),
    ('Beat in two eggs.', ['2 eggs']),
    ('Add ½ cup sugar.', ['1/2 cup sugar']),
    ('Season with the salt.', ['salt to taste']),
    ('Season with salt and pepper.', ['salt and pepper to taste']),
    ('Add half the flour.', ['2 cups flour', '1 cup sugar', '2 eggs']),
    ('Add the remaining flour.', ['2 cups flour', '1 cup sugar', '2 eggs']),
    ('Add the rest of the flour.', ['2 cups flour', '1 cup sugar', '2 eggs']),
    ('Add half of the sugar.', ['2 cups flour', '1 cup sugar', '2 eggs']),
    ('Add the remaining flour, then beat in the eggs.', ['2 cups flour', '1 cup sugar', '2 eggs']),
    ('Mix the flour, sugar and baking soda. Sift the flour again.', ['2 cups flour', '1 cup sugar', '1 tsp baking soda']),
    ('Add the bell pepper.', ['½ tsp black pepper', '1 red bell pepper, diced']),
    ('Season with pepper.', ['½ tsp black pepper', '1 red bell pepper, diced']),
    ('Add the red bell pepper and black pepper.', ['½ tsp black pepper', '1 red bell pepper, diced']),
    ('Drizzle with the olive oil.', ['¼ cup oil', '2 tbsp olive oil']),
    ('Heat the oil.', ['¼ cup oil', '2 tbsp olive oil']),
    ('Heat the oil.', ['2 tbsp olive oil', '1 tbsp sesame oil']),
    ('Heat the oil.', ['2 tbsp olive oil']),
    ('Pour in the chicken broth.', ['1 lb chicken thighs', '2 cups chicken broth']),
    ('Roast for 35 minutes, until the tomatoes collapse.', ['3 lb ripe tomatoes']),
    ('Fold in the egg mixture.', ['2 eggs']),
    ('Stir, taste for salt and serve.', ['1 tsp kosher salt']),
    ('Bring a pot of water to a boil.', ['4 cups water']),
    ('Add the juice of the lemon.', ['1 lemon']),
    ('Heat the oven to 425°F. Spread the tomatoes, garlic and onion on a sheet pan, drizzle with the olive oil '
     'and season with the salt and pepper.',
     ['3 lb ripe tomatoes, halved', '6 cloves garlic, peeled', '3 tbsp olive oil', '1 yellow onion, chopped',
      '1 tsp kosher salt', '½ tsp black pepper']),
    ('Brown the beef with the onion, then add the garlic and the crushed tomatoes.',
     ['1 lb ground beef', '1 onion, diced', '2 cloves garlic, minced', '1 (28 oz) can crushed tomatoes']),
    ('Bake 10 min. Add the flour.', ['2 cups flour']),
    ('Add the sugar.', ['1/2 cup sugar']),
    ('Add the garlic salt.', ['1 tsp salt']),
    ('Add the bell pepper.', ['1/2 tsp black pepper']),
    ('Add the sour cream.', ['1 cup heavy cream']),
    ('Serve with ice cream.', ['1 cup heavy cream']),
    ('Stir in the brown sugar.', ['1 cup sugar']),
    ('Stir in brown sugar.', ['1 cup sugar']),
    ('Add sweet potatoes.', ['3 potatoes']),
    ('Stir in Parmesan cheese.', ['1 cup shredded cheese']),
    ('Add the garlic salt.', ['1 tsp salt', '1 tsp garlic salt']),
    ('Season with salt.', ['1 tsp garlic salt']),
    ('Season with salt and pepper.', ['1 red bell pepper', '1 tsp salt']),
    ('Add the jalapeño and pepper.', ['1 jalapeño pepper']),
    ('Whisk the egg whites until stiff.', ['3 eggs']),
    ('Stir in the tomato paste.', ['3 tomatoes']),
    ('Add the garlic powder.', ['3 cloves garlic']),
    ('Toss the bread crumbs with the butter.', ['4 slices bread', '2 tbsp butter']),
    ('Simmer the sauce for 10 minutes.', ['1 cup tomato sauce']),
    ('Add the eggplant and the eggs.', ['1 large eggplant', '2 eggs']),
    ('Whip the cream.', ['1 cup heavy cream', '1/2 cup sour cream']),
    ('Flour the pan.', ['2 cups flour']),
    ('Butter and flour a 9-inch pan.', ['2 cups flour', '1 cup butter']),
    ('Grease and flour the pan, then add the flour.', ['2 cups flour']),
    ('Whisk in the flour and sugar a little at a time.', ['2 cups flour', '1/2 cup sugar']),
    ('Salt the water and add the pasta.', ['1 tbsp salt', '1 lb pasta', '4 quarts water']),
    ('In another bowl, whisk the eggs and sugar.', ['2 eggs', '1 cup sugar']),
    ('Cook 2 more minutes and add the garlic.', ['2 cloves garlic']),
    ('Add the remaining flour and the butter.', ['2 cups flour', '1 cup butter']),
    ('Add half the flour and sugar.', ['2 cups flour', '1 cup sugar']),
    ('Add the remaining flour, then sift the flour.', ['2 cups flour']),
    ('Add another egg.', ['3 eggs']),
    ('Add a cup of the flour.', ['2 cups flour']),
    ('Add a pinch of salt.', ['1 tsp salt']),
    ('Add the butter, sugar, and the eggs.', ['1 cup butter', '1 cup sugar', '2 eggs']),
    ('Mix flour, sugar and salt in a bowl.', ['2 cups flour', '1 cup sugar', '1 tsp salt']),
    ('Stir in butter until melted.', ['2 tbsp butter']),
    ('Cook the bacon for 5 minutes, then add the onion.', ['4 slices bacon', '1 onion']),
    ('Preheat the oven.', ['2 cups flour']),
    ('Stir.', []),
]
for step, lines in kt:
    add(step, lines)
add('Whisk the flour, sugar and egg.', ['2 cups all-purpose flour', '1/2 cup sugar', '1 egg'], factor='2.0')
add('Whisk the flour, sugar and egg.', ['2 cups all-purpose flour', '1/2 cup sugar', '1 egg'], factor='0.5')
add('Add the milk.', ['1 cup milk'], system='METRIC')

# ---- B. Realistic recipes (ingredients + steps) --------------------------------------------------------------------
recipes = [
    (['3 lb ripe tomatoes, halved', '1 onion, chopped', '6 cloves garlic, peeled', '2 tbsp olive oil',
      '½ cup heavy cream', 'Kosher salt, to taste', '4 cups chicken stock', '1 bunch fresh basil'],
     ['Preheat the oven to 400°F and toss the tomatoes, onion and garlic with the olive oil on a sheet pan.',
      'Roast for 35 minutes, until soft and browned at the edges.',
      'Blend everything until smooth, then stir in the cream and season with salt.',
      'Pour in the stock and simmer 10 minutes. Tear the basil over the top.',
      'Season with salt and serve with the remaining basil.']),
    (['2 1/4 cups all-purpose flour', '1 tsp baking soda', '1 tsp salt', '1 cup butter, softened',
      '3/4 cup granulated sugar', '3/4 cup packed brown sugar', '1 tsp vanilla extract', '2 large eggs',
      '2 cups semi-sweet chocolate chips', '1 cup chopped nuts'],
     ['Preheat oven to 375°F.', 'Combine flour, baking soda and salt in a small bowl.',
      'Beat butter, granulated sugar, brown sugar and vanilla extract in a large mixer bowl until creamy.',
      'Add eggs, one at a time, beating well after each addition.',
      'Gradually beat in the flour mixture. Stir in the chocolate chips and nuts.',
      'Drop by rounded tablespoon onto ungreased baking sheets.',
      'Bake for 9 to 11 minutes or until golden brown.']),
    (['1 lb spaghetti', '4 quarts water', '1 tbsp kosher salt', '6 tbsp extra-virgin olive oil',
      '8 cloves garlic, thinly sliced', '1/2 tsp red pepper flakes', '1/4 cup chopped fresh parsley',
      '1/2 cup grated Parmesan cheese'],
     ['Bring the water to a boil and salt it generously.',
      'Cook the spaghetti until al dente, about 9 minutes. Reserve 1 cup of the pasta water.',
      'Meanwhile, warm the olive oil and garlic in a large skillet over medium-low heat.',
      'When the garlic is golden, add the red pepper flakes.',
      'Toss the drained spaghetti with the garlic oil, parsley and a splash of pasta water.',
      'Serve with the Parmesan.', 'Salt the water, then add the spaghetti.']),
    (['2 tbsp vegetable oil', '1 lb boneless skinless chicken thighs, cut into bite-size pieces',
      '1 red bell pepper, sliced', '1 green bell pepper, sliced', '1 medium onion, sliced', '3 cloves garlic, minced',
      '1 tbsp fresh ginger, grated', '1/4 cup soy sauce', '2 tbsp honey', '1 tbsp cornstarch', '2 tbsp water',
      '2 green onions, sliced', 'Cooked rice, for serving'],
     ['Heat the oil in a large skillet or wok over high heat.',
      'Add the chicken and cook until browned, 5 to 6 minutes. Remove to a plate.',
      'Add the peppers and onion and stir-fry 3 minutes.',
      'Stir in the garlic and ginger and cook 30 seconds.',
      'Whisk the soy sauce, honey, cornstarch and water; pour into the pan.',
      'Return the chicken and toss until glossy. Top with the green onions and serve over rice.',
      'Add the red bell pepper, then the green bell pepper.', 'Add the pepper.']),
    (['1 1/2 cups milk', '2 large eggs', '3 tbsp melted butter', '1 1/2 cups all-purpose flour',
      '3 1/2 tsp baking powder', '1 tbsp white sugar', '1/4 tsp salt', 'maple syrup, for serving'],
     ['In a large bowl, sift together the flour, baking powder, salt and sugar.',
      'Make a well in the center and pour in the milk, egg and melted butter; mix until smooth.',
      'Heat a lightly oiled griddle over medium-high heat.',
      'Pour or scoop the batter onto the griddle, using approximately 1/4 cup for each pancake.',
      'Brown on both sides and serve hot with the syrup.', 'Whisk the eggs and milk, then the butter.']),
    (['1 (15 oz) can black beans, drained and rinsed', '1 (14.5 oz) can diced tomatoes', '1 cup frozen corn',
      '1 tbsp chili powder', '1 tsp ground cumin', '2 cups vegetable broth', '1 avocado, diced',
      '1/2 cup sour cream', '1 lime, cut into wedges', '2 tbsp chopped cilantro'],
     ['Combine the beans, tomatoes, corn, chili powder, cumin and broth in a pot.',
      'Simmer 15 minutes, until slightly thickened.',
      'Ladle into bowls and top with the avocado, sour cream and cilantro.',
      'Squeeze the lime over the top.', 'Add the juice of the lime and the cilantro.',
      'Stir in the cream.', 'Top with cream and avocados.']),
    (['4 salmon fillets', '2 tbsp olive oil', '1 lemon, thinly sliced', '2 cloves garlic, minced',
      '1 tbsp fresh dill', 'salt and freshly ground black pepper'],
     ['Preheat the oven to 400°F.', 'Place the salmon on a lined sheet pan and brush with the olive oil.',
      'Sprinkle with the garlic, dill, salt and pepper.', 'Lay the lemon slices on top.',
      'Bake 12 to 15 minutes, until the salmon flakes easily.', 'Add the salmon fillets.',
      'Season the salmon with salt and pepper.']),
    (['6 large eggs', '1/4 cup mayonnaise', '1 tsp Dijon mustard', '1 tsp white vinegar', 'paprika, for garnish',
      'salt and pepper, to taste'],
     ['Place the eggs in a saucepan and cover with cold water.',
      'Bring to a boil, then cover, remove from heat and let stand 12 minutes.',
      'Peel the eggs and halve them lengthwise. Remove the yolks.',
      'Mash the yolks with the mayonnaise, mustard and vinegar. Season with salt and pepper.',
      'Spoon the filling into the egg whites and dust with paprika.', 'Add the egg yolks to the egg.']),
    (['2 cups shredded cheddar cheese', '1 lb elbow macaroni', '1/4 cup butter', '1/4 cup all-purpose flour',
      '2 1/2 cups whole milk', '1/2 tsp dry mustard', '1/2 cup panko bread crumbs'],
     ['Cook the macaroni in salted water until just tender; drain.',
      'Melt the butter in a saucepan. Whisk in the flour and cook 1 minute.',
      'Slowly whisk in the milk and cook until thick, about 5 minutes.',
      'Stir in the mustard and the cheese until melted.',
      'Fold in the macaroni, spoon into a dish and top with the bread crumbs.',
      'Add the cheddar. Add the cheddar cheese.', 'Add cheese, then the remaining cheese.']),
    (['3 ripe bananas, mashed', '1/3 cup melted butter', '3/4 cup sugar', '1 egg, beaten', '1 tsp vanilla',
      '1 tsp baking soda', 'pinch of salt', '1 1/2 cups all-purpose flour'],
     ['Preheat the oven to 350°F and butter a 4x8-inch loaf pan.',
      'Mix the butter into the mashed bananas.', 'Mix in the baking soda and salt.',
      'Stir in the sugar, beaten egg and vanilla.', 'Mix in the flour.',
      'Pour the batter into the pan and bake 55 to 65 minutes.', 'Add the banana and the bananas.',
      'Mash the banana.', 'Mash the Bananas.']),
    (['1 head romaine lettuce, chopped', '1 cup croutons', '1/2 cup grated Parmesan', '2 anchovy fillets',
      '1 clove garlic', '1 egg yolk', '1 tbsp lemon juice', '1/3 cup olive oil'],
     ['Mash the anchovy fillets and garlic into a paste.', 'Whisk in the egg yolk and lemon juice.',
      'Slowly drizzle in the olive oil, whisking until thick.',
      'Toss the lettuce with the dressing, croutons and Parmesan.', 'Add the anchovies and the lettuce.']),
    (['1 lb ground beef', '1 onion, diced', '2 cloves garlic, minced', '1 (28 oz) can crushed tomatoes',
      '2 tbsp tomato paste', '1 tsp dried oregano', '1 tsp dried basil', '12 lasagna noodles',
      '15 oz ricotta cheese', '1 egg', '2 cups shredded mozzarella cheese', '1/2 cup grated Parmesan cheese'],
     ['Brown the beef with the onion and garlic; drain the fat.',
      'Stir in the crushed tomatoes, tomato paste, oregano and basil; simmer 20 minutes.',
      'Cook the noodles according to the package.',
      'Mix the ricotta with the egg and half the Parmesan.',
      'Layer the noodles, ricotta mixture, sauce and mozzarella; repeat.',
      'Top with the remaining mozzarella and Parmesan and bake 45 minutes.',
      'Add the tomatoes and the paste.']),
    (['2 cups jasmine rice', '3 cups water', '1 tbsp butter', '1/2 tsp salt'],
     ['Rinse the rice until the water runs clear.', 'Bring the water, butter and salt to a boil.',
      'Stir in the rice, cover and simmer 15 minutes.', 'Fluff the rice with a fork.',
      'Rice the potatoes.', 'Butter the dish and add the rice.']),
    (['1 whole chicken (about 4 lb)', '1 lemon, halved', '1 head garlic, halved', '4 sprigs fresh thyme',
      '2 tbsp butter, softened', '1 tsp salt', '1/2 tsp pepper'],
     ['Preheat the oven to 425°F.', 'Rub the chicken all over with the butter and season with salt and pepper.',
      'Stuff the cavity with the lemon, garlic and thyme.',
      'Roast 1 hour 15 minutes, until the juices run clear.', 'Add the thyme sprigs and the thyme.',
      'Add the thyme leaves.']),
    (['2 cups strawberries, hulled and halved', '1 cup blueberries', '1 cup raspberries', '2 tbsp honey',
      '1 tbsp fresh lime juice', 'mint leaves, for garnish'],
     ['Toss the strawberries, blueberries and raspberries in a bowl.',
      'Whisk the honey and lime juice and pour over the berries.', 'Garnish with mint leaves.',
      'Add the berries.', 'Add the strawberry and the blueberry.', 'Add the lime and the mint.']),
    (['8 oz cream cheese, softened', '1 cup sour cream', '1 packet ranch seasoning', '1 cup shredded cheddar',
      '1/2 cup cooked bacon, crumbled', '2 green onions, sliced'],
     ['Beat the cream cheese, sour cream and ranch seasoning until smooth.',
      'Stir in the cheddar, bacon and green onions.', 'Chill 1 hour before serving.',
      'Add the cream and the cheese.', 'Add the onions.', 'Add the seasoning.']),
    (['1 cup dried lentils', '1 carrot, diced', '1 celery stalk, diced', '1 onion, diced', '2 cloves garlic',
      '1 bay leaf', '6 cups water', '1 tsp salt', 'juice of half a lemon'],
     ['Rinse the lentils.', 'Combine the lentils, carrot, celery, onion, garlic, bay leaf and water in a pot.',
      'Simmer 25 minutes, until the lentils are tender. Remove the bay leaf.',
      'Season with the salt and the lemon.', 'Add the celery.', 'Add the bay.', 'Add the leaf.']),
    (['1 cup heavy whipping cream', '2 tbsp powdered sugar', '1/2 tsp vanilla extract'],
     ['Whip the cream until soft peaks form.', 'Add the sugar and vanilla and whip to stiff peaks.',
      'Add the powdered sugar.', 'Add the confectioner sugar.', 'Fold in the whipped cream.']),
    (['4 medium potatoes, peeled and cubed', '1/2 cup milk', '1/4 cup butter', 'salt and pepper to taste',
      '2 tbsp chives, chopped'],
     ['Boil the potatoes in salted water until tender, about 15 minutes; drain.',
      'Mash with the milk and butter until smooth.', 'Season with salt and pepper and sprinkle with the chives.',
      'Add the potato.', 'Add the sweet potatoes.', 'Add both potatoes.', 'Add the three potatoes.']),
    (['1 tbsp active dry yeast', '1 1/2 cups warm water', '1 tbsp sugar', '4 cups bread flour', '2 tsp salt',
      '2 tbsp olive oil'],
     ['Dissolve the yeast and sugar in the warm water; let stand 5 minutes.',
      'Stir in the flour, salt and oil to form a dough.', 'Knead 8 minutes, until smooth.',
      'Let rise 1 hour. Punch down the dough and shape.', 'Add the bread flour.', 'Flour the counter.',
      'Oil a bowl and add the dough.']),
]

for ings, steps in recipes:
    for s in steps:
        add(s, ings)
        add(s, ings, factor='2.0')
        add(s, ings, factor='0.5', system='METRIC')

# ---- C. Step-link sets from the parse corpus ----------------------------------------------------------------------
pk = json.load(open(sys.argv[3] if len(sys.argv) > 3 else '../pk/corpus.json', encoding='utf-8'))
for ls in pk['links']:
    for s in ls['steps']:
        add(s, ls['ingredients'])

# ---- D. Pasted recipes: the harness splits them with Kotlin's PasteSplitter -----------------------------------------
pastes = pk['pastes']

# ---- E. Variants of the Kotlin-test and recipe steps ---------------------------------------------------------------
def title(s):
    return ' '.join(w[:1].upper() + w[1:] for w in s.split(' '))


variant_fns = [
    lambda s: s.upper(),
    lambda s: s.lower(),
    title,
    lambda s: s.replace('s', LONG_S),
    lambda s: s.replace('i', DOTLESS_I),
    lambda s: s.replace('i', DOTTED_I),
    lambda s: s.replace('k', KELVIN),
    lambda s: s.replace(' ', NBSP),
    lambda s: s.replace(' ', THIN),
    lambda s: s + NEL,
    lambda s: s.replace('e', 'e' + ACUTE),
    lambda s: s.replace('the ', 'your '),
    lambda s: s.replace('the ', 'the fresh '),
    lambda s: s.replace(', ', ' , '),
    lambda s: s.replace('.', ''),
    lambda s: s.replace('a', FW_A),
]
base = [(s, l) for s, l in kt] + [(s, ings) for ings, steps in recipes for s in steps]
for s, l in base:
    for fn in (variant_fns if big else rnd.sample(variant_fns, 3)):
        add(fn(s), l)

# ---- F. Factors and unit systems ----------------------------------------------------------------------------------
factors = ['0.0', '-1.0', 'NaN', 'Infinity', '-Infinity', '1.0E-9', '1.0000001', '1.000001', '1.0000011', '0.3333333333333333',
           '1.5', '3.0', '0.25', '1.0E300', '4.9E-324', '-0.0', '0.999999', '12.0']
fbase = [kt[i] for i in (0, 4, 6, 7, 13, 15, 16, 45, 46, 85)]
for s, l in fbase:
    for f in factors:
        add(s, l, factor=f)
        if rnd.random() < 0.5:
            add(s, l, factor=f, system='METRIC')

# ---- G. Sections --------------------------------------------------------------------------------------------------
sec_lines = [('2 cups flour', 'Dough'), ('1 cup sugar', 'Dough'), ('1/2 cup butter', 'Dough'),
             ('3 tbsp sugar', 'Filling'), ('2 tbsp butter', 'Filling'), ('4 apples, sliced', 'Filling'),
             ('1 tsp cinnamon', 'Filling'), ('1 tbsp flour', 'Filling'), ('1 egg', 'Glaze'), ('2 tbsp milk', 'Glaze'),
             ('1 cup sugar', None), ('2 tbsp butter', None)]
sec_steps = ['Add the sugar and butter.', 'Toss the apples with the sugar, cinnamon and flour.',
             'Rub the butter into the flour, then add the sugar.', 'Brush with the egg and milk.',
             'Mix the sugar.', 'Add the flour, then the butter.']
for s in sec_steps:
    for sec in [None, 'Dough', 'Filling', 'Glaze', 'Other', '']:
        add(s, sec_lines, section=sec)
        add(s, list(reversed(sec_lines)), section=sec)

# ---- H. Edge cases --------------------------------------------------------------------------------------------------
edge = [
    ('', ['2 cups flour']), ('   ', ['2 cups flour']), ('...', ['2 cups flour']), ('1 2 3', ['2 cups flour']),
    ('flour', ['2 cups flour']), ('Flour', ['2 cups flour']), ('the flour', ['2 cups flour']),
    ('Add the cold cold butter.', ['1 cup cold', '2 tbsp butter']),
    ('Add the warm milk and the warm water.', ['1 cup warm', '1 cup milk', '1 cup water']),
    ('Add the (2 cups) flour.', ['2 cups flour']), ('Add 1 (14 oz) can of the tomatoes.', ['2 cans tomatoes']),
    ('Add ( the flour.', ['2 cups flour']), ('Add cups) the flour.', ['2 cups flour']),
    ('Add cup ) flour.', ['2 cups flour']), (') flour', ['2 cups flour']), ('a cup flour', ['2 cups flour']),
    ('an ounce of the cheese', ['4 oz cheese']), ('a c of the flour', ['2 cups flour']),
    ('Add a tsp of the salt.', ['1 tsp salt']), ('Add 1½ cups of the flour.', ['2 cups flour']),
    ('Add ½ the flour.', ['2 cups flour']), ('Add 1/2 the flour.', ['2 cups flour']),
    ('Add the flour-sugar mix.', ['2 cups flour', '1 cup sugar']),
    ('Add the all - purpose flour.', ['2 cups all-purpose flour']),
    ('Add the all-purpose-flour.', ['2 cups all-purpose flour']),
    ('Add the extra-virgin olive oil.', ['2 tbsp extra-virgin olive oil']),
    ('Add the semi-sweet chocolate chips.', ['2 cups semi-sweet chocolate chips']),
    ('Add the chips.', ['2 cups semi-sweet chocolate chips']),
    ('Add the sweet chocolate chips.', ['2 cups semi-sweet chocolate chips']),
    ('Add the garlic and the garlic.', ['2 cloves garlic', '1 tsp garlic powder']),
    ('Add the garlic powder and garlic.', ['2 cloves garlic', '1 tsp garlic powder']),
    ('Add the vanilla.', ['1 vanilla bean', '1 tsp vanilla extract']),
    ('Add the leaf.', ['2 bay leaves']), ('Add the bay.', ['2 bay leaves']),
    ('Add the sprigs.', ['3 sprigs thyme']), ('Add the thyme.', ['3 thyme sprigs']),
    ('Add the thyme.', ['3 sprigs thyme']), ('Add the Thyme.', ['3 thyme sprigs']),
    ('Add the tomato.', ['1 tomato']), ('Add the tomatoes.', ['1 tomato']), ('Add the Tomatoes.', ['1 tomato']),
    ('Add the tomato.', ['2 tomatoes']), ('Add the TOMATO.', ['2 tomatoes']), ('Add the berry.', ['2 berries']),
    ('Add the berries.', ['1 berry']), ('Add the peach.', ['3 peaches']), ('Add the box.', ['2 boxes']),
    ('Add the radish.', ['5 radishes']), ('Add the potato.', ['4 potatoes']), ('Add the day.', ['2 days']),
    ('Add the key.', ['3 keys']), ('Add the fish.', ['2 fish']), ('Add the dish.', ['2 dishes']),
    ('Add the mango.', ['3 mangos']), ('Add the mangoes.', ['1 mango']), ('Add the glass.', ['2 glasses']),
    ('Add the leaf.', ['3 leaves']), ('Add the leaves.', ['1 leaf']), ('Add the cookie.', ['2 cookies']),
    ('Add the egg.', ['1-2 eggs']), ('Add the eggs.', ['1-2 eggs']), ('Add the egg.', ['1/2 egg']),
    ('Add the eggs.', ['1/2 egg']), ('Add the egg.', ['1.000001 eggs']), ('Add the egg.', ['1.0000011 eggs']),
    ('Add the egg.', ['egg']), ('Add the eggs.', ['eggs']), ('Add the egg.', ['2 eggs (about 100 g)']),
    ('Add the egg.', ['2 x eggs']), ('Add the onion.', ['2 cloves onion']), ('Add the onion.', ['2 onion cloves']),
    ('Add the cilantro.', ['1 bunch cilantro']), ('Add the parsley.', ['2 handfuls parsley']),
    ('Add the salt.', ['1 pinch salt']), ('Add the nutmeg.', ['1 dash nutmeg']),
    ('Add the cheese.', ['1 cup cheese', '1 cup cream cheese']), ('Add the cream cheese.', ['1 cup cheese']),
    ('Add the cheese.', ['8 oz cream cheese']), ('Add the pepper.', ['1 bell pepper', '1 jalapeño pepper']),
    ('Add the pepper.', ['1 jalapeno pepper']), ('Add the pepper.', ['1 tsp black pepper', '1 tsp white pepper']),
    ('Add the salt.', ['1 tsp sea salt', '1 tsp kosher salt']), ('Add the salt.', ['1 tsp sea salt', '1 tsp seasoned salt']),
    ('Add the sauce.', ['1 cup tomato sauce', '2 tbsp soy sauce']), ('Add the soy sauce.', ['2 tbsp soy sauce']),
    ('Add the juice.', ['2 tbsp lemon juice']), ('Add the lemon juice.', ['2 tbsp lemon juice']),
    ('Add the lemon.', ['2 tbsp lemon juice']), ('Add the paste.', ['2 tbsp tomato paste']),
    ('Add the oil.', ['2 tbsp olive oil', '2 tbsp sesame oil']), ('Add the oil.', ['1/4 cup oil', '1/4 cup oil']),
    ('Add the oil.', ['2 tbsp olive oil', '2 tbsp olive oil']), ('Add the oil.', ['2 tbsp olive oil', 'oil']),
    ('Add the flour.', ['flour', '2 cups flour']), ('Add the flour.', ['2 cups flour', 'flour']),
    ('Add flour and flour.', ['2 cups flour', '1 cup flour']), ('Add the sugar.', ['and', 'of the', '1 cup sugar']),
    ('Add and.', ['1 cup and']), ('Add the of.', ['1 cup of']), ('Add the in.', ['2 tbsp in']),
    ('Add the your.', ['2 tbsp your']), ('Add the an.', ['1 an']), ('Add the a.', ['1 a']),
    ('Add the chicken broth and chicken.', ['1 lb chicken', '2 cups chicken broth']),
    ('Add the chicken and the chicken broth.', ['1 lb chicken', '2 cups chicken broth']),
    ('Add the broth.', ['1 lb chicken', '2 cups chicken broth']),
    ('Add the chicken.', ['1 lb chicken thighs', '2 cups chicken broth']),
    ('Add half the butter, then the rest.', ['4 tbsp butter']), ('Add more butter.', ['4 tbsp butter']),
    ('Add some of the butter.', ['4 tbsp butter']), ('Add each egg.', ['3 eggs']), ('Add both eggs.', ['2 eggs']),
    ('Add a dozen eggs.', ['12 eggs']), ('Add the other egg.', ['2 eggs']), ('Add the third egg.', ['3 eggs']),
    ('Add the reserved pasta water.', ['1 lb pasta', '4 cups water']), ('Add the leftover rice.', ['2 cups rice']),
    ('Add half the flour, sugar and salt.', ['2 cups flour', '1 cup sugar', '1 tsp salt']),
    ('Add half the flour, the sugar and salt.', ['2 cups flour', '1 cup sugar', '1 tsp salt']),
    ('Add half the flour, and sugar.', ['2 cups flour', '1 cup sugar']),
    ('Add half the flour or sugar.', ['2 cups flour', '1 cup sugar']),
    ('When the butter foams, add the garlic.', ['2 tbsp butter', '2 cloves garlic']),
    ('Once hot, add the oil.', ['2 tbsp oil']), ('If using, add the nuts.', ['1 cup nuts']),
    ('If using the nuts, add them.', ['1 cup nuts']), ('Add the nuts if using.', ['1 cup nuts']),
    ('Stir until the sugar dissolves and add the butter.', ['1 cup sugar', '2 tbsp butter']),
    ('Stir until the sugar dissolves, then add the butter.', ['1 cup sugar', '2 tbsp butter']),
    ('Stir as the butter melts.', ['2 tbsp butter']),
    ('Before serving, before the very last step and the final moment, add the basil.', ['1 cup basil']),
    ('Until a b c d e f g h the basil.', ['1 cup basil']), ('Until a b c d e f g the basil.', ['1 cup basil']),
    ('Adjust the salt.', ['1 tsp salt']), ('Serve without the cream.', ['1 cup cream']),
    ('Serve with no cream.', ['1 cup cream']), ('Add extra cream.', ['1 cup cream']),
    ('Add extra virgin olive oil.', ['2 tbsp olive oil']),
    ('Add the olive oil, butter.', ['2 tbsp olive oil', '1 tbsp butter']),
    ('Salt and pepper the chicken.', ['1 tsp salt', '1/2 tsp pepper', '1 lb chicken']),
    ('Butter, flour and sugar the pan.', ['1 tbsp butter', '1 tbsp flour', '1 tbsp sugar']),
    ('Oil the grill; add the chicken.', ['1 tbsp oil', '1 lb chicken']),
    ('Sugar the rim: add the sugar.', ['2 tbsp sugar']), ('Then flour it.', ['2 cups flour']),
    ('Flour them!', ['2 cups flour']), ('Mix: flour, sugar, salt.', ['2 cups flour', '1 cup sugar', '1 tsp salt']),
    ('Mix (flour, sugar) well.', ['2 cups flour', '1 cup sugar']),
    ('Add the Parmesan.', ['1/2 cup grated Parmesan']), ('Add Parmesan.', ['1/2 cup grated Parmesan']),
    ('Top with Swiss cheese.', ['4 slices cheese']), ('Then add Swiss cheese.', ['4 slices cheese']),
    ('. Swiss cheese.', ['4 slices cheese']), ('Add, Swiss cheese.', ['4 slices cheese']),
    ('Add The cheese.', ['4 slices cheese']), ('Add the Cheese.', ['4 slices cheese']),
    ('ADD THE CHEESE.', ['4 slices cheese']), ('Add the café au lait.', ['1 cup café au lait']),
    ('Add the jalapeño.', ['1 jalapeño']), ('Add the jalapeños.', ['1 jalapeño']),
    ('Add the crème fraîche.', ['1/2 cup crème fraîche']), ('Add the purée.', ['1 cup tomato purée']),
    ('Add the tomato purée.', ['3 tomatoes']), ('Add the tomato puree.', ['3 tomatoes']),
    ('Add the ÆBLE and the æble.', ['2 æbles']), ('Add the straße.', ['1 straße']),
    ('Add 2–3 tbsp of the water.', ['3 tbsp water']), ('Add the water — slowly.', ['3 tbsp water']),
    ('Add the water – slowly.', ['3 tbsp water']), ('Add the water; slowly.', ['3 tbsp water']),
    ('Add the water? Yes.', ['3 tbsp water']), ('Add the water!', ['3 tbsp water']),
    ('Add the 2 eggs.', ['2 eggs']), ('Add the two eggs.', ['2 eggs']), ('Add eleven eggs.', ['11 eggs']),
    ('Add the 9-inch crust.', ['1 9-inch pie crust']), ('Add the pie crust.', ['1 9-inch pie crust']),
    ('Add the crust.', ['1 (9-inch) pie crust']),
    ('Add the flour' + ' and the sugar' * 30 + '.', ['2 cups flour', '1 cup sugar']),
    ('Add the ' + 'very ' * 50 + 'flour.', ['2 cups flour']),
    ('Add the flour.', ['2 cups flour'] * 40),
    ('Add the tomatoes, garlic, onion, olive oil, salt, pepper, basil, thyme, oregano, cream and stock.',
     ['3 lb tomatoes', '6 cloves garlic', '1 onion', '3 tbsp olive oil', '1 tsp salt', '1/2 tsp pepper',
      '1 bunch basil', '3 sprigs thyme', '1 tsp oregano', '1/2 cup cream', '4 cups stock']),
]
for s, l in edge:
    add(s, l)
    add(s, l, factor='2.0', system='METRIC')

# ---- I. Random synthetic steps over real ingredient lines ----------------------------------------------------------
lead = re.compile(r'^[\s\d/½⅓⅔¼¾⅛.\-–()]+(?:(?:cups?|tbsp|tsp|tablespoons?|teaspoons?|lb|lbs|oz|g|kg|ml|cloves?|cans?|'
                  r'quarts?|pinch|bunch|sprigs?|slices?|stalks?|heads?|packets?|fillets?)\.?\s+)?', re.I)


def name_of(line):
    n = lead.sub('', line)
    n = re.sub(r'\([^)]*\)', ' ', n).split(',')[0]
    for junk in [' to taste', ' for serving', ' for garnish', ' of ']:
        n = n.split(junk)[0]
    return ' '.join(n.split())


def plural(w):
    if w.endswith('s'):
        return w[:-1] if rnd.random() < 0.5 else w + 'es'
    if w.endswith('y'):
        return w[:-1] + 'ies'
    if w.endswith('o') or w.endswith('ch'):
        return w + 'es'
    return w + 's'


def mention(line):
    words = name_of(line).split()
    if not words:
        return 'flour'
    k = rnd.choice([1, 1, 1, 2, 2, 3])
    ws = words[-k:]
    r = rnd.random()
    if r < 0.25:
        ws[-1] = plural(ws[-1])
    elif r < 0.3:
        ws[-1] = ws[-1].capitalize()
    elif r < 0.35:
        ws = [w.upper() for w in ws]
    return ' '.join(ws)


prefixes = ['', '', '', 'the ', 'the ', 'the ', 'a ', 'an ', 'your ', 'the minced ', 'the softened ', 'the remaining ',
            'half the ', 'half of the ', 'the rest of the ', '2 cups ', 'two ', 'a cup of ', 'a cup of the ',
            '1 (14 oz) can ', 'some ', 'more ', 'another ', 'brown ', 'the sweet ', 'Parmesan ', 'freshly chopped ',
            'the cold ', 'of the ', 'for ', 'without the ', 'taste for ', '1 tbsp of the ', 'a pinch of ', 'both ',
            'the fresh ripe ', 'all the ', 'the 3 ', 'the warm, ', 'extra ', 'the extra ', 'the Fresh ', 'red ',
            'the red ', '½ cup ', '1½ cups of ', '(2 cups) ', 'cups) ']
suffixes = ['', '', '', '', ' mixture', ' juice', ' whites', ' powder', ' the pan', ' a little at a time',
            ' until melted', ' it', ' them', ' water', ' oil', ' and stir', ' over medium heat', ' each', ' your',
            ' (divided)', ' - divided', ' to taste']
joiners = [', ', ' and ', ', and ', ' or ', ' with ', ', then add ', ' then ', '; ', ' plus ', ' & ', ' until ',
           ' when ', ', ']
verbs = ['Add', 'Stir in', 'Whisk', 'Mix', 'Fold in', 'Season with', 'Heat', 'Melt', 'Drizzle with', 'Toss', 'Cook',
         'Brown', 'Salt', 'Flour', 'Butter', 'Roast', 'Combine', 'Beat in', 'Pour in', 'Sprinkle', '', 'add', 'Oil',
         'Sugar', 'Bake', 'Serve with', 'Top with', 'Garnish with', 'Place', 'Chop', 'Slice', 'Rub']
openers = ['', '', '', '', 'Heat the oven to 425°F. ', 'Until bubbly, ', 'When the butter foams, ', 'In another bowl, ',
           'Cook 5 minutes, then ', 'Meanwhile, ', 'If using, ', 'Once hot, ', 'After 10 minutes, ', 'Then ',
           'Set aside. ', 'As it cooks, ', 'Note: ', 'Step 2: ']
enders = ['.', '.', '.', '', '!', ' for 10 minutes.', ', until the tomatoes collapse.', '; set aside.',
          ' and serve.', ' until smooth.', ' (about 2 minutes).', ', then stir in the rest.']

pools = [ings for ings, _ in recipes] + [l for _, l in kt if l] + [ls['ingredients'] for ls in pk['links'] if ls['ingredients']]
n_synth = 4000 if big else 900
for _ in range(n_synth):
    pool = rnd.choice(pools)
    if rnd.random() < 0.2:
        other = rnd.choice(pools)
        pool = pool + rnd.sample(other, min(len(other), rnd.randint(1, 3)))
    k = rnd.randint(1, min(4, len(pool)))
    picked = rnd.sample(pool, k)
    parts = []
    for line in picked:
        parts.append(rnd.choice(prefixes) + mention(line) + rnd.choice(suffixes))
    body = parts[0]
    for p in parts[1:]:
        body += rnd.choice(joiners) + p
    verb = rnd.choice(verbs)
    step = rnd.choice(openers) + (verb + ' ' if verb else '') + body + rnd.choice(enders)
    if rnd.random() < 0.15:
        step = step[:1].upper() + step[1:]
    factor = rnd.choice(['1.0', '1.0', '1.0', '2.0', '0.5', '1.5', '0.25', '3.0', '0.3333333333333333'])
    system = 'METRIC' if rnd.random() < 0.25 else 'US'
    lines = list(pool)
    section = None
    if rnd.random() < 0.15:
        secs = ['Dough', 'Filling', None]
        lines = [(l, rnd.choice(secs)) for l in lines]
        section = rnd.choice(secs)
    add(step, lines, factor=factor, system=system, section=section)

json.dump({'cases': cases, 'pastes': pastes, 'pasteLimit': 2000 if big else 12}, open(out_path, 'w', encoding='utf-8'),
          ensure_ascii=True)
print(len(cases), 'cases,', len(pastes), 'pastes ->', out_path)
