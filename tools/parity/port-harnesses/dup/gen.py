# Builds corpus.json for the DuplicateChecker JVM parity harness (DupHarness.kt).
import json
import random
import sys

rnd = random.Random(20261124)

base_titles = [
    "Roasted Tomato Soup", "roasted tomato soup!", "  Roasted-Tomato   Soup ", "Easy Roasted Tomato Soup",
    "Tomato Soup", "Creamy Tomato Soup", "Roasted Tomato Bisque", "Chicken Soup", "Chicken Noodle Soup",
    "Easy Chicken Noodle Soup", "Mom's Best Chili (v2)", "Crème Brûlée", "CRÈME BRÛLÉE", "Pad Thai \u2014 Quick",
    "Ph\u1edf B\u00f2", "Jalape\u00f1o Poppers", "Sm\u00f6rg\u00e5st\u00e5rta", "\u0152ufs en Cocotte",
    "\u00c6bleskiver", "Stra\u00dfe Brot", "\u03a3\u039f\u03a5\u03a0\u0391 \u03a6\u0391\u039a\u0397\u03a3",
    "\u0130stanbul Kebab", "D\u0130P", "\u0131spanak", "\u0178 \u0178", "\u00f7\u00d7", "a \u00f7 b",
    "\u00c0\u00c1\u00c2\u00c3\u00c4\u00c5\u00c6\u00c7\u00c8\u00c9\u00ca\u00cb\u00cc\u00cd\u00ce\u00cf\u00d0\u00d1\u00d2\u00d3\u00d4\u00d5\u00d6\u00d7\u00d8\u00d9\u00da\u00db\u00dc\u00dd\u00de\u00df",
    "\ufb01sh tacos", "\uff26\uff55\uff4c\uff4c\uff57\uff49\uff44\uff54\uff48", "\uff11\uff12\uff13 soup",
    "Cafe\u0301 au lait", "Caf\u00e9 au lait", "\U0001F600 Party Dip \U0001F389", "\ud83d broken", "x \udc00 y",
    "tab\tsep", "nbsp\u00a0sep", "nel\u0085x", "line\u2028sep", "zw\u200bsp", "bom\ufeffx", "", "   ", "!!!", "a",
    "1", "\u216b Roman", "Kelvin \u212a stew", "\u017ftew", "\u01c4 title", "\u1e9e capital sharp", "\u00b5 micro",
    "\u00de\u00f0 thorn", "Grandma's  \"Famous\"  Pie", "BBQ Ribs #2", "Beef & Broccoli", "Beef and Broccoli",
    "Sheet-Pan Gnocchi", "Sheet Pan Gnocchi", "123 Quick Bread", "Pi\u00f1a Colada", "PI\u00d1A COLADA",
    "\u00e0\u00ff edge", "\u00e0-\u00ff", "under_score_title", "dot.title.here", "\u0391\u0392\u0393",
    "Hello\u3000World", "\u0660\u0661\u0662 arabic digits", "na\u00efve caf\u00e9", "\u00c5ngstr\u00f6m cake",
    "\u212bngstrom cake", "Tarte \u00e0 l'oignon", "Sauce   Vierge\t\t", "\n\nLeading newlines", "Trailing\r\n",
]

title_variants = [
    lambda s: s.upper(), lambda s: s.lower(), lambda s: s.title(), lambda s: " " + s + " ",
    lambda s: s.replace(" ", "\u00a0"), lambda s: s.replace(" ", "\t"), lambda s: s + "!!", lambda s: "--" + s,
]

titles = list(base_titles)
for s in base_titles[:40]:
    for v in rnd.sample(title_variants, 3):
        titles.append(v(s))

base_urls = [
    "https://www.example.com/recipes/tomato-soup/?utm=x#top", "http://EXAMPLE.com/recipes/tomato-soup",
    "https://www.Example.COM/a/b/?q=1#x", "   ", "", None, "example.com", "www.example.com", "WWW.EXAMPLE.COM/",
    "https://www.example.com", "https://example.com/", "https://example.com//", "https://example.com/a//", "///", "/",
    "?", "#", "?q#f", "#f?q", "https://ex.com/p#frag?x", "https://ex.com/p?x#frag", "ftp://ex.com/file",
    "h-t.t+p://ex.com/a", "1http://ex.com/a", "http:/ex.com/a", "HTTP://WWW.EX.COM/A/B", "https://www.www.ex.com/a",
    "https://wwwx.com/a", "https://user:pw@ex.com/a", "https://ex.com:8080/a/", "recipekeeper:abc123",
    "RecipeKeeper:ABC", "recipekeeper://x", "recipekeeper:abc/def", "mailto:a@b.com", "javascript:alert(1)",
    "\u00a0https://ex.com/a\u00a0", "\u2003https://ex.com/a", "\u200bhttps://ex.com/a", "\u0085https://ex.com/a",
    "https://ex.com/a\u0085", "\ufeffhttps://ex.com/a", "\u001chttps://ex.com/a\u001f", "\tHTTPS://\u0130STANBUL.com/A",
    "https://ex.com/\u00e4/\u00f6/", "https://ex.com/%20a/", "https://ex.com/a b/", "https://ex.com\\a",
    "https://ex.com?x=1/2", "https://ex.com#/a", "https://EX.com/Path/With/CASE/", "https://ex.com/a?b?c#d#e",
    "://ex.com/a", "a://", "a:///", "https://", "https:///", "HTTPS://WWW./a", "www./a", "https://www.",
    "  https://www.allrecipes.com/recipe/12345/best-chili/  ", "allrecipes.com/recipe/12345/best-chili",
    "https://www.allrecipes.com/recipe/12345/best-chili/?print", "https://m.allrecipes.com/recipe/12345/best-chili",
    "https://ex.com/recipe?id=1", "https://ex.com/recipe?id=2", "https://ex.com/recipe/?id=1#x",
    "https://\u212aitchen.com/a", "https://K\u0130TCHEN.com/a", "https://\u017fite.com/a", "https://\u00dfite.com/a",
    "https://ex.com/\U0001F600/", "https://ex\ud83d.com/a", "file:///C:/recipes/soup.html",
    "content://media/external/1", "HTTP://ex.com", "http://ex.com/a/../b", "data:text/plain,hi",
]

url_variants = [
    lambda s: s.upper(), lambda s: s.replace("https://", "http://"), lambda s: s.replace("://", "://www."),
    lambda s: s + "/", lambda s: s + "//", lambda s: s + "?ref=1", lambda s: s + "#section", lambda s: "  " + s,
    lambda s: s.replace("https://", ""), lambda s: s + "?a=1#b",
]

urls = list(base_urls)
for s in [u for u in base_urls if u and "://" in u][:30]:
    for v in rnd.sample(url_variants, 3):
        urls.append(v(s))

ing_lists = [
    ["3 lb tomatoes", "1 onion", "6 cloves garlic", "2 tbsp olive oil", "\u00bd cup heavy cream"],
    ["4 ripe tomatoes", "1 large onion", "4 garlic cloves", "olive oil", "1 cup heavy cream"],
    ["1 lb carrots", "1 tsp cumin", "4 cups stock"],
    ["2 lb chicken thighs", "8 oz egg noodles", "2 carrots", "2 celery stalks", "1 onion", "6 cups chicken broth"],
    ["1 whole chicken", "egg noodles", "carrots", "celery", "onion", "salt"],
    ["2 lb ground beef", "1 onion", "2 cans kidney beans", "1 can tomatoes", "2 tbsp chili powder"],
    ["1 lb ground beef", "1 large onion", "1 can beans", "28 oz crushed tomatoes", "chili powder", "cumin"],
    ["2 cups flour", "1 tsp baking soda", "3 bananas", "1/2 cup sugar", "2 eggs"],
    ["2 cups heavy cream", "5 egg yolks", "1/2 cup sugar", "1 vanilla bean"],
    ["salt", "pepper"],
    ["Salt", "PEPPER", "salt to taste"],
    [],
    ["", "   "],
    ["1 lb gnocchi", "1 pint cherry tomatoes", "2 tbsp olive oil", "1 tsp salt", "fresh basil"],
    ["1 lb potato gnocchi", "cherry tomatoes", "olive oil", "salt", "basil leaves", "parmesan"],
    ["1 lb beef sirloin", "3 cups broccoli florets", "3 tbsp soy sauce", "1 tbsp cornstarch", "2 cloves garlic"],
    ["1 lb flank steak", "broccoli", "soy sauce", "cornstarch", "garlic", "ginger"],
    ["4 c. tomatoes", "1 onion, diced", "garlic", "olive oil", "cream"],
]

recipe_titles = [
    "Roasted Tomato Soup", "Easy Roasted Tomato Soup", "Tomato Soup", "Creamy Tomato Soup", "Roasted Tomato Bisque",
    "Chicken Noodle Soup", "Easy Chicken Noodle Soup", "Chicken Soup", "Best Chili", "Mom's Best Chili",
    "Banana Bread", "Crème Brûlée", "CRÈME BRÛLÉE", "Sheet-Pan Gnocchi", "Sheet Pan Gnocchi with Tomatoes",
    "Beef & Broccoli", "Beef and Broccoli", "", "!!!", "D\u0130P", "di\u0307p", "Soup", "Stew",
    "a b c", "a b c d e", "a b c d", "x y",
]
recipe_urls = [
    None, None, None, "https://www.example.com/recipes/tomato-soup/?utm=x#top", "http://EXAMPLE.com/recipes/tomato-soup",
    "https://example.com/recipes/pea-soup", "https://ex.com/recipe?id=1", "https://ex.com/recipe?id=2",
    "https://ex.com/recipe/?id=1#x", "example.com", "https://www.example.com/", "recipekeeper:abc123",
    "RecipeKeeper:ABC123", "https://www.allrecipes.com/recipe/12345/best-chili/", "allrecipes.com/recipe/12345/best-chili",
    "   ", "",
]
ids = ["", "", "  ", "1", "2", "3", "1", "a", "b", "c", "d", "e"]

recipes = []
# The test's own recipes first.
recipes.append({"id": "1", "title": "Roasted Tomato Soup", "url": "https://www.example.com/recipes/tomato-soup/?utm=x#top", "ings": ing_lists[0]})
recipes.append({"id": "", "title": "Totally different name", "url": "http://EXAMPLE.com/recipes/tomato-soup", "ings": []})
recipes.append({"id": "", "title": "roasted tomato soup!", "url": None, "ings": []})
recipes.append({"id": "", "title": "  Roasted-Tomato   Soup ", "url": None, "ings": []})
recipes.append({"id": "", "title": "Easy Roasted Tomato Soup", "url": None, "ings": ing_lists[1]})
recipes.append({"id": "", "title": "Easy Roasted Tomato Soup", "url": None, "ings": ing_lists[2]})
recipes.append({"id": "", "title": "Pancakes", "url": None, "ings": []})
recipes.append({"id": "", "title": "Other", "url": "https://example.com/recipes/pea-soup", "ings": []})
while len(recipes) < 80:
    recipes.append({
        "id": rnd.choice(ids) if rnd.random() < 0.5 else "r%d" % len(recipes),
        "title": rnd.choice(recipe_titles),
        "url": rnd.choice(recipe_urls),
        "ings": rnd.choice(ing_lists),
    })
# Near-duplicates: dish tokens plus a few adjectives, mostly without links, ids unique, so the
# similar-title-and-ingredients rule (Jaccard and overlap around 0.6) decides.
dishes = [["tomato", "soup"], ["chicken", "noodle", "soup"], ["beef", "chili"], ["banana", "bread"],
          ["gnocchi", "tomatoes"], ["beef", "broccoli"], ["creme", "brulee"]]
adjs = ["Easy", "Best", "Quick", "Creamy", "Roasted", "Homemade", "Classic", "Spicy", "Mom's", "One-Pot"]
def mutate(ings):
    ings = list(ings)
    for _ in range(rnd.randint(0, 2)):
        op = rnd.random()
        if op < 0.4 and ings:
            ings.pop(rnd.randrange(len(ings)))
        elif op < 0.8:
            ings.append(rnd.choice(rnd.choice(ing_lists) or ["salt"]))
        elif ings:
            i = rnd.randrange(len(ings)); ings[i] = ings[i].upper()
    return ings
while len(recipes) < 160:
    d = rnd.randrange(len(dishes))
    words = [w.title() for w in dishes[d]]
    for a in rnd.sample(adjs, rnd.randint(0, 3)):
        words.insert(rnd.randint(0, len(words)), a)
    base = [ing_lists[0], ing_lists[3], ing_lists[5], ing_lists[7], ing_lists[13], ing_lists[15], ing_lists[8]][d]
    recipes.append({
        "id": "n%d" % len(recipes) if rnd.random() < 0.9 else "",
        "title": " ".join(words),
        "url": None if rnd.random() < 0.85 else rnd.choice(recipe_urls),
        "ings": mutate(base),
    })

json.dump({"titles": titles, "urls": urls, "recipes": recipes}, open(sys.argv[1], "w", encoding="ascii"), ensure_ascii=True, indent=0)
print(len(titles), len(urls), len(recipes))
