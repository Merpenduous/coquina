# Writes corpus.json: the inputs ImporterWebHarness.kt runs through the real Kotlin :importer code (jsoup 1.24.1,
# OkHttp 5.5.1, kotlinx-serialization 1.13.0, JDK 21). The harness writes the Kotlin answers next to them; the Dart
# parity test (test/importer/importer_web_parity_test.dart) checks the port against that file.
#
#   python -I gen.py <out-dir>
import json
import os
import random
import sys

out_dir = sys.argv[1]
rnd = random.Random(20261124)

FIXTURES = [
    ('empty-jsonld-heuristic.html', 'https://pickles.test/quick'),
    ('entities-fractions.html', 'https://example.test/recipe/'),
    ('heuristic-blog.html', 'https://crumbs.test/banana-bread/'),
    ('howto-sections.html', 'https://example.test/recipe/'),
    ('image-objects.html', 'https://eggs.test/frittata'),
    ('iso-durations.html', 'https://example.test/recipe/'),
    ('login-wall.html', 'https://premium.test/x'),
    ('malformed-jsonld-microdata.html', 'https://littleitaly.test/bruschetta'),
    ('microdata.html', 'https://www.grandmas.test/biscuits'),
    ('newline-instructions.html', 'https://example.test/recipe/'),
    ('no-recipe.html', 'https://company.test/about'),
    ('paywall-text.html', 'https://premium.test/x'),
    ('plain-string-instructions.html', 'https://example.test/recipe/'),
    ('type-array.html', 'https://www.dailyladle.test/pea-soup'),
    ('webpage-mainentity.html', 'https://tacotown.test/tacos'),
    ('yield-variants.html', 'https://example.test/recipe/'),
    ('yoast-graph.html', 'https://pepperandpan.test/lemon-chicken/'),
]

WORDS = ['egg', 'flour', 'Stir', 'well', 'Bake', '350F', '1/2', '½', 'cup', 'For the glaze:', 'TOPPING', 'salt',
         'Step 2.', '1.', '2)', 'and', '&amp;', '&nbsp;', '&frac12;', '&lt;b&gt;', 'Serves 4', '10 min', 'x']
SPACES = [' ', '  ', '\n', '\t', ' ', ' \n ', '', '\r\n']
# No td/tr/noscript in random places: html5lib and jsoup build different trees for a <noscript> directly in a <table>
# and keep or drop text-node boundaries around a stray <td>/<tr> differently. Those two accepted deviations are pinned
# by hand in test/importer/jsoup_adapter_test.dart instead.
TAGS = ['p', 'div', 'span', 'b', 'strong', 'em', 'li', 'ul', 'ol', 'br', 'h2', 'h3', 'a', 'img', 'table',
        'pre', 'section', 'label', 'button', 'i', 'custom-el', 'blockquote', 'script', 'textarea', 'sup']


def text():
    return ''.join(rnd.choice(WORDS) + rnd.choice(SPACES) for _ in range(rnd.randint(0, 4)))


def node(depth):
    if depth > 3 or rnd.random() < 0.35:
        return text()
    tag = rnd.choice(TAGS)
    if tag in ('br', 'img'):
        return '<%s%s>' % (tag, ' src="a.jpg"' if tag == 'img' else '')
    if tag == 'script':
        return '<script>var a = "<b>x</b>";</script>'
    inner = ''.join(node(depth + 1) for _ in range(rnd.randint(0, 3)))
    attrs = rnd.choice(['', ' class="x"', ' itemprop="name"', ' hidden', ' data-x="a&amp;b"'])
    return '<%s%s>%s%s</%s>' % (tag, attrs, rnd.choice(SPACES), inner, tag)


snippets = [
    '<p>One</p>Two', '<div>One</div><span>Two</span>', 'a<br>b', '<p>Hello <b>there</b> now</p>', '<pre>  a\n  b </pre>',
    '<p>1 cup flour\n2 eggs</p>', '<div><p>a</p><p>b</p></div>', '<ul><li>one</li><li>two <b>x</b></li></ul>',
    '<noscript><img src="x.jpg"></noscript>Text', '<button>Go</button>next', '<td>a</td><td>b</td>',
    '<p>Mix<div>x</div></p>', '<p>&nbsp;</p><p></p>', '<span>a</span>\n<span>b</span>', '<custom-x>hi</custom-x>tail',
    '<p>a &amp; b &lt;c&gt;</p>', '<textarea>\n raw <b> </textarea>', '<p>  lead and trail  </p>', '<img src=a>caption',
    '<label>Name</label><input type=text>after', '<table><tr><td>1</td><td>2</td></tr></table>x',
    '<p>Heat the oven to 375&#176;F.</p>', '<h2>Ingredients</h2><ul><li>a</li></ul>', '<b>bold</b><i>it</i>',
    '<p>x<br>y<br/>z</p>', '<div>\n  <p>one</p>\n  two\n</div>', '<p><span>a</span> <span>b</span></p>',
    '<blockquote>q</blockquote>tail', '<sup>2</sup>x', '<p>&notit; &ampx &copy2024 &frac12tsp &hellip</p>',
]
snippets += [node(0) for _ in range(500)]

clean_inputs = [
    '1 egg <large or x-large>', 'Mac &amp; Cheese', '&amp;frac12; cup', '<b>Bold</b> text', '  spaced   out  ',
    '<p>a</p><p>b</p>', 'x < y and y > z', '<script>alert(1)</script>after', '<title>T</title>', 'a<br>b',
    '&lt;b&gt;not bold&lt;/b&gt;', '<!-- c -->text', '<!doctype html>x', 'tom <3 jerry', '<custom-tag>a</custom-tag>',
    '<svg><text>x</text></svg>', '<em>it</em>', 'Use a 9×13 pan – bake', '﻿BOM', 'a b c',
    '<a href="x">link</a> & more', '<div attr=1>x', '</p>stray', '<x:tag>ns</x:tag>', '<input disabled>z',
    '<p hidden>h</p>', '<<<>>>', '&#xD800;', '&#0;', '&#128;', '&#x110000;',
]
clean_inputs += [node(0) for _ in range(300)]

lines_inputs = [
    'One<br>Two<br/>Three', '<p>a</p><p>b</p>', 'Line 1\nLine 2\r\nLine 3', '<li>x</li><li>y</li>',
    '1. Mix. 2. Bake. 3. Eat.', 'Step 1: a\nStep 2: b', '<h2>Head</h2>text', '<div>a</div>b',
    '1) First 2) Second', 'Preheat to 350. Bake 10 - 12 minutes.', '2. starts at two 3. three',
    'Intro text 1. one 2. two', '<BR>caps<Br >mixed', '&lt;br&gt;encoded', '1.5 cups then 2. something',
]
lines_inputs += [node(0) for _ in range(150)]

minutes_inputs = [
    'PT1H15M', 'PT90M', 'P0DT1H30M', 'PT0.5H', 'PT45S', 'P1D', '45', '1 hr 15 mins', 'PT0M', 'PT', '', 'pt20m',
    '1 hour', '1½ hours', '1/2 hour', '2 hours 30 minutes', '1 hr 30', '1 hr 75', '90 minutes', '10-15 minutes',
    'overnight', '1 day', 'P1W', 'PT1H5M30S', '20 mins.', '1 h', '1h30', '1 hour and 20 minutes', '1 hr & 5 min',
    '3 ⅓ hours', '⅓ hour', '1 1/2 hours', 'PTſ', 'PT10ſ', '2 HOURS', '15 Min', 'about 20 minutes', '12345678',
    '99999999', '1e3', '  30  ', 'PT1.5H', 'P0Y0M0W0DT0H30M0S', 'PT2H', '120', '0', '-5', '1 hr 59', '1 hr 60',
]
for _ in range(150):
    minutes_inputs.append(rnd.choice(['', '1 ', '2', '10 ', '1/2 ', '½', 'PT']) +
                          rnd.choice(['hour', 'hours', 'hr', 'h', 'min', 'minutes', 'M', 'H30M', '']) +
                          rnd.choice(['', ' 15', ' 15 min', ' and 5 minutes', '.', ' overnight']))

yield_inputs = [
    '4', '4 servings', 'Serves 6', 'Makes 24 cookies', 'Yield: 2 loaves', '12 muffins', '', '4-6 servings',
    'Makes 2 loaves (serves 8)', '1 loaf', '8 to 10 people', 'serves about 4', 'Feeds 12', '6 large portions',
    '4.0', '2.5', 'a dozen', 'Makes: 3 cups', 'yields 4', '1000 servings', '0', 'Serves 4/6', '10 SERVINGS',
    'servings: 3', 'Portion 2', '3 guests', 'One big pie', 'x' * 70,
]

tags_inputs = [
    (['dinner', 'Dinner', 'BBQ', 'recipe', 'https://x.test', 'side dish', 'extra'], 'Ribs'),
    (['Soup, Vegetarian; Spring|Winter'], 'Pea Soup'),
    (['#healthy', 'quick & easy', 'a', 'Pea Soup', 'chicken recipe', 'one two three four'], 'Pea Soup'),
    (['ÉTÉ', 'ǆungla', 'straße', 'USA', 'nyc eats'], 'T'),
]

urls = [
    ('https://example.com/a/b.jpg', 'https://x.test/p'), ('/img/x.jpg', 'https://x.test/p/q'),
    ('../x.jpg', 'https://x.test/a/b/c'), ('//cdn.test/x.jpg', 'http://x.test/'), ('x y.jpg', 'https://x.test/a/'),
    ('data:image/png;base64,AA', 'https://x.test/'), ('javascript:void(0)', 'https://x.test/'),
    ('HTTPS://EXAMPLE.COM:443/A', ''), ('http://example.com:80', ''), ('https://例え.テスト/パス', ''),
    ('https://[::1]:8080/x', ''), ('https://user:pw@host.test/x?q=1#f', ''), ('?q=2', 'https://x.test/a?q=1'),
    ('#frag', 'https://x.test/a?q=1'), ('', 'https://x.test/'), ('  /a  ', 'https://x.test/b'),
    ('https://x.test/a/./b/../c', ''), ('https://x.test/%7Ea%20b', ''), ('https://x.test/a b?c d#e f', ''),
    ('https://x.test/\\back\\slash', ''), ('https://xn--bcher-kva.example/', ''), ('https://Bücher.example/', ''),
    ('https://x.test:99999/', ''), ('ftp://x.test/', ''), ('https://x..test/', ''), ('https://x.test./', ''),
    ('https://x.test/a?b=c+d&e', ''), ('https://192.168.0.1/x', ''), ('https://[::ffff:1.2.3.4]/', ''),
    ('https://[2001:db8:0:0:0:0:2:1]/', ''), ('https://x.test/über', ''), ('mailto:a@b.c', 'https://x.test/'),
    ('https:/x.test/a', ''), ('https:x.test/a', 'https://y.test/b'), ('http://x.test/a', 'https://x.test/'),
]
normalise = ['  example.com/pie ', 'http://example.com', 'example.com:8080/x', 'ftp://example.com',
             'https://localhost:1234/', '', '   ', 'not a url', 'mailto:someone@example.com', 'hello',
             'javascript:alert(1)', '//cdn.example.com/x', 'EXAMPLE.COM', 'localhost:3000', '[::1]:80/x',
             'https://ex ample.com', 'www.site.test/recipe?x=1#y', '127.0.0.1:8080']

unescape_inputs = ['&amp;', '&amp', '&ampx', '&ampé', '&notit;', '&notin;', '&frac12tsp', '&hellip', '&hellip;',
                   '&#65;', '&#x41;', '&#65', '&#;', '&#x;', '&#128;', '&#0;', '&#xD800;', '&#99999999999;',
                   '&copy2024', '&copy=1', '&lt3', '&lt;3', 'a & b', '&', '&&amp;', '&nbsp;x', '&AMP;', '&Amp;',
                   '&sup2', '&sup23', '&eacute', '&eacuteé', '&quot', '&apos;', '&apos', '&ThinSpace;', '&#x1F600;']

jsonld_inputs = [
    '{"a": 1, "b": [1, 2,], }', '{a: 1}', '{"a": tru}', '// c\n{"a": "x" /* y */}', '{"a": "line\nbreak"}',
    '{"a": "tab\tx"}', '[1, 2', '{"a": 1}}', '{"a": 1.50, "b": 1e3, "c": -0, "d": null, "e": "null"}',
    '{"@type": ["Recipe", "NewsArticle"], "name": "x"}', '{,"a":1}', '[,1]', '{"a":1,,"b":2}', '/* open',
    '{"a": "\\u00e9\\n"}', '{"a": "\\x"}', '{"k": unquoted value}', '{"a": [] , "b": {}}', '"just a string"', '42',
    '{"a": 1} // trailing', '{\'a\': 1}', '{"a": True}', '{"a": NaN}',
]

rk_yield = ['4', 'Serves 4', 'Serves 6-8', 'Makes 24', '', 'servings: 6', '4 people', '1000', 'Serves about 4',
            'SERVES 2', '6 portions', 'x' * 100]
rk_heading = ['For the glaze:', 'TOPPING', '2 CUPS FLOUR', 'Salt', 'OK', ':', '  :  ', 'FOR THE CRUST', 'ÉTÉ',
              'A' * 41, 'Crust:', 'SAUCE (OPTIONAL)', 'TO SERVE:']
mapper_course = ['breakfast', ' Breakfast ', 'Main  Dish', 'Entrée', 'ENTRÉE', 'snacks', 'dessert', '', 'mains']
mapper_title = ['quick   EATS', 'gluten-free', 'ǆungla', 'straße', 'élan vital', 'a-b-c', '  ']
doubles = ['4', '4.5', ' 4 ', 'NaN', 'Infinity', '-Infinity', '4f', '1e2', '0x1p3', '0x.8p1', '1.', '.5', 'abc', '',
           '+3', '٣', '1_000', '0x1.8p1d', '\t7\n']

# Whole pages for JsoupRecipeParser: microdata with instruction blobs (the el.html() path), heuristic blogs and
# JSON-LD variants, built from parts so every path runs with odd markup.
def page(i):
    kind = i % 3
    steps_variants = [
        '<div itemprop="recipeInstructions">Mix<br>Bake<br/>Serve</div>',
        '<div itemprop="recipeInstructions">1. Mix well. 2. Bake it. 3. Eat.</div>',
        '<div itemprop="recipeInstructions"><span>Mix</span><div>Bake</div>Cool</div>',
        '<ol itemprop="recipeInstructions"><li>Mix <b>it</b></li><li>Bake<ul><li>inner</li></ul></li></ol>',
        '<div itemprop="recipeInstructions"><p>One</p><p>Two\nlines</p></div>',
        '<meta itemprop="recipeInstructions" content="Step 1: a. Step 2: b.">',
        '<div itemprop="recipeInstructions" itemscope><span itemprop="name">For the glaze:</span><ol><li>a</li><li>b</li></ol></div>',
        '<div itemprop="recipeInstructions">' + node(1) + node(1) + '</div>',
    ]
    if kind == 0:
        return ('<html><head><title>T %d</title><meta property="og:image" content="/og.jpg"></head><body>'
                '<div itemscope itemtype="https://schema.org/Recipe"><h1 itemprop="name">Pie %d</h1>'
                '<img itemprop="image" src="img/%d.jpg"><span itemprop="recipeIngredient">1 cup &amp; flour</span>'
                '<span itemprop="recipeIngredient"> 2 eggs </span><time itemprop="prepTime" datetime="PT%dM">x</time>'
                '<span itemprop="recipeYield">Makes %d</span>%s'
                '<div itemprop="author" itemscope><span itemprop="name">Not the title</span></div></div></body></html>'
                % (i, i, i, i + 5, i % 7 + 1, steps_variants[i % len(steps_variants)]))
    if kind == 1:
        heads = ['h2', 'h3', 'p><strong', 'strong']
        h = heads[i % len(heads)]
        close = {'p><strong': 'strong></p', 'h2': 'h2', 'h3': 'h3', 'strong': 'strong'}[h]
        return ('<html><head><meta property="og:title" content="Blog %d"></head><body><nav>menu</nav>'
                '<%s>Ingredients</%s><p>You will need:</p><ul><li>1 cup flour</li><li>%s</li></ul>'
                '<p><b>For the sauce:</b></p><ul><li>salt</li><li>pepper</li></ul>'
                '<%s>Directions</%s><p>1. Heat oven.</p><p>%s</p><p>Serve warm.</p><%s>Notes</%s><p>x</p>'
                '</body></html>' % (i, h, close, text() or 'egg', h, close, text() or 'Bake', h, close))
    ld = ['{"@context":"https://schema.org","@type":"Recipe","name":"LD %d","recipeIngredient":["a","b"],'
          '"recipeInstructions":[{"@type":"HowToSection","name":"Part:"},{"@type":"HowToStep","text":"Do %d"},'
          '{"@type":"HowToSection","name":"","itemListElement":["x","y"]}],"recipeYield":[%d,"%d servings"],'
          '"image":[{"@type":"ImageObject","url":"/a.jpg","width":"%dpx"},"/b.jpg"],"keywords":"one, two, three, four"}',
          '{"@graph":[{"@type":"WebSite","@id":"#site","name":"Site %d"},{"@type":["Recipe"],"name":"G %d",'
          '"recipeIngredient":"1 cup\\n2 eggs","recipeInstructions":"1. a 2. b","publisher":{"@id":"#site"},'
          '"totalTime":"PT1H%dM"}]}',
          '[{"@type":"NewsArticle"},{"@type":"Recipe","name":"Arr %d","recipeInstructions":{"@type":"ItemList",'
          '"itemListElement":[{"@type":"ListItem","item":{"text":"x %d"}}]},"cookTime":"%d mins"}]']
    body = ld[i % 3] % ((i, i, i % 9 + 1, i % 9 + 1, i * 10) if i % 3 == 0 else (i, i, i % 60) if i % 3 == 1 else (i, i, i))
    return '<html><head><script type="application/ld+json">%s</script></head><body><p>x</p></body></html>' % body


pages = [page(i) for i in range(90)]

# Recipe Keeper blocks: the paragraph, <br>, nested and plain-text shapes linesIn handles, headings, numbering.
def rk_block(i):
    shapes = [
        '<p>1 cup flour</p><p>FILLING</p><p>2 eggs</p>',
        '1 cup flour\n\nFor the top:\n2 eggs',
        '<p>1 cup flour<br>2 eggs<br/>CRUST</p><p>3 tbsp milk</p>',
        '<div><p>a</p><p>b</p></div><p>c</p>',
        '<span>no paragraphs</span><br>line two<div>block</div>',
        '<p>1. Heat.</p><p>2) Stir.</p><p>Step 3. Bake 1.5 hours</p><p>350°F</p>',
        '<p>&amp;frac12; cup</p><p>&nbsp;</p><p></p>',
        node(1) + node(1),
    ]
    ing = shapes[i % len(shapes)]
    dirs = shapes[(i + 3) % len(shapes)]
    rid = '' if i % 11 == 5 else '<meta content="id-%d" itemprop="recipeId">' % (i % 13)
    return ('<div class="recipe-details">%s<meta content="%s" itemprop="recipeIsFavourite">'
            '<meta content="%s" itemprop="recipeRating"><h2 itemprop="name">%s</h2>'
            '<span itemprop="recipeCourse">%s</span><meta content="Cat %d" itemprop="recipeCategory">'
            '<span itemprop="recipeYield">%s</span><meta content="PT%dM" itemprop="prepTime">'
            '<div itemprop="recipeIngredients">%s</div><div itemprop="recipeDirections">%s</div>'
            '<div itemprop="recipeNotes">%s</div><span itemprop="recipeNutCalories">%d</span>'
            '<img src="images/%d.jpg" class="recipe-photo"><img src="images/%d_2.jpg" itemprop="photo2">'
            '<img src="images/%d_1.jpg" itemprop="photo1"></div>'
            % (rid, ['True', 'false', 'TRUE', ''][i % 4], ['4', '4.6', 'NaN', '9', '-1', 'x'][i % 6],
               '' if i % 17 == 16 else 'Recipe %d' % i, ['Breakfast', '', 'Main Dish'][i % 3], i % 3,
               ['Serves 4', '6', 'Makes 12', 'Serves 6-8', ''][i % 5], i, ing, dirs, shapes[(i + 5) % len(shapes)],
               i * 10, i, i, i))


rk_html = ['<html><body>%s</body></html>' % ''.join(rk_block(i * 3 + k) for k in range(3)) for i in range(25)]

# Every key of package:html's entity table (argv[2] = its lib/src/constants.dart), so the harness can say which
# names jsoup decodes with and without a ';'.
import re
with open(sys.argv[2], encoding='utf-8') as f:
    src = f.read()
table = src[src.index('const Map<String, String> entities = {'):src.index('const Map<int, String> replacementCharacters')]
entity_names = sorted(set(k.rstrip(';') for k in re.findall(r"'([A-Za-z0-9]+;?)':", table)))
corpus = {
    'fixtures': [{'name': n, 'url': u} for n, u in FIXTURES],
    'snippets': snippets,
    'clean': clean_inputs,
    'linesOf': lines_inputs,
    'minutes': minutes_inputs,
    'yield': yield_inputs,
    'tags': [{'raw': r, 'title': t} for r, t in tags_inputs],
    'urls': [{'url': u, 'base': b} for u, b in urls],
    'normalise': normalise,
    'unescape': unescape_inputs,
    'jsonld': jsonld_inputs,
    'rkYield': rk_yield,
    'rkHeading': rk_heading,
    'courseOf': mapper_course,
    'titleCase': mapper_title,
    'doubles': doubles,
    'entityNames': entity_names,
    'pages': pages,
    'rkHtml': rk_html,
}
with open(os.path.join(out_dir, 'corpus.json'), 'w', encoding='utf-8', newline='') as f:
    json.dump(corpus, f, ensure_ascii=False, indent=0)
print('cases', sum(len(v) for v in corpus.values()))
