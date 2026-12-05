import { test } from 'node:test';
import assert from 'node:assert/strict';
import { recipesSearchUrl, searchOrLink } from '../src/recipe_search.js';

test('searchOrLink: words search Google for "<words> recipes", links are read', () => {
  assert.deepEqual(searchOrLink('waffles'), { kind: 'search', url: 'https://www.google.com/search?safe=active&q=waffles+recipes' });
  assert.equal(searchOrLink(' chicken pot pie ').url, 'https://www.google.com/search?safe=active&q=chicken+pot+pie+recipes');
  assert.equal(recipesSearchUrl('best recipe for soup'), 'https://www.google.com/search?safe=active&q=best+recipe+for+soup');
  assert.equal(searchOrLink('mac & cheese').url, 'https://www.google.com/search?safe=active&q=mac+%26+cheese+recipes');
  assert.deepEqual(searchOrLink('https://www.allrecipes.com/recipe/1'), { kind: 'link', url: 'https://www.allrecipes.com/recipe/1' });
  assert.deepEqual(searchOrLink('allrecipes.com/recipe/1'), { kind: 'link', url: 'https://allrecipes.com/recipe/1' });
  assert.deepEqual(searchOrLink('Try this! https://example.com/pie. via Chrome'), { kind: 'link', url: 'https://example.com/pie' });
  assert.equal(searchOrLink('3.5 cups').kind, 'search');
  assert.equal(searchOrLink('   '), null);
});
