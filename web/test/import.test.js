import { test } from 'node:test';
import assert from 'node:assert/strict';
import { extractRecipe, isoMinutes, clean } from '../src/import.js';

const page = (ld) => `<html><head><script type="application/ld+json">${JSON.stringify(ld)}</script></head><body></body></html>`;

test('reads a plain Recipe', () => {
  const r = extractRecipe(page({
    '@context': 'https://schema.org', '@type': 'Recipe', name: 'Lemon &amp; Herb Chicken',
    recipeIngredient: ['2 lemons', '1 <b>lb</b> chicken'], recipeInstructions: [{ '@type': 'HowToStep', text: 'Zest.' }, 'Roast.'],
    prepTime: 'PT15M', cookTime: 'PT1H', recipeYield: ['4', '4 servings'], image: { url: 'https://x.test/a.jpg' },
    recipeCategory: 'Main course', author: { name: 'Sam' },
  }), 'https://www.example.com/r');
  assert.equal(r.title, 'Lemon & Herb Chicken');
  assert.deepEqual(r.ingredients, ['2 lemons', '1 lb chicken']);
  assert.deepEqual(r.steps.map((s) => s.text), ['Zest.', 'Roast.']);
  assert.equal(r.prepMinutes, 15);
  assert.equal(r.cookMinutes, 60);
  assert.equal(r.servings, 4);
  assert.equal(r.photo, 'https://x.test/a.jpg');
  assert.deepEqual(r.courses, ['DINNER']);
  assert.equal(r.sourceName, 'Sam');
});

test('finds a Recipe inside @graph with sections', () => {
  const r = extractRecipe(page({ '@graph': [{ '@type': 'WebPage' }, { '@type': ['Recipe'], name: 'Pie',
    recipeInstructions: [{ '@type': 'HowToSection', name: 'Crust', itemListElement: [{ text: 'Mix.' }] }] }] }), 'https://a.b/c');
  assert.equal(r.title, 'Pie');
  assert.deepEqual(r.steps, [{ text: 'Mix.', section: 'Crust' }]);
});

test('no recipe, broken json', () => {
  assert.equal(extractRecipe('<script type="application/ld+json">{oops</script>', 'https://a.b'), null);
  assert.equal(extractRecipe(page({ '@type': 'Article', name: 'x' }), 'https://a.b'), null);
});

test('helpers', () => {
  assert.equal(isoMinutes('PT1H30M'), 90);
  assert.equal(isoMinutes('nope'), null);
  assert.equal(clean(' a&#39;b &nbsp; <i>c</i> '), "a'b c");
});
