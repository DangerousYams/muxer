#!/bin/bash
# Fixture: a small Node blog helper project.
# baseline/ is the project before the task, the root is after.
set -euo pipefail

mkdir -p src test

cat > package.json <<'JSON'
{
  "name": "blog",
  "version": "1.0.0",
  "private": true,
  "scripts": {
    "test": "node --test"
  }
}
JSON

cat > src/posts.js <<'JS'
'use strict';

function postUrl(post) {
  return `/posts/${post.id}`;
}

// Newest first. Dates are YYYY-MM-DD strings, so they sort as text.
function byDate(a, b) {
  return b.date.localeCompare(a.date);
}

module.exports = { postUrl, byDate };
JS

cat > test/posts.test.js <<'JS'
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { postUrl, byDate } = require('../src/posts.js');

test('builds a post url from the id', () => {
  assert.equal(postUrl({ id: 42 }), '/posts/42');
});

test('sorts newest first', () => {
  const posts = [{ date: '2024-01-02' }, { date: '2024-03-01' }];
  assert.deepEqual(posts.sort(byDate).map((p) => p.date), ['2024-03-01', '2024-01-02']);
});
JS

mkdir baseline
cp -R package.json src test baseline/

cat > src/slug.js <<'JS'
'use strict';

// Turns a post title into a URL slug: 'Crème Brûlée!' -> 'creme-brulee'.
function slugify(text) {
  return String(text)
    .normalize('NFKD')
    .replace(/[\u0300-\u036f]/g, '')
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-+|-+$/g, '');
}

module.exports = { slugify };
JS

cat > test/slug.test.js <<'JS'
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { slugify } = require('../src/slug.js');

test('lower-cases and joins words with hyphens', () => {
  assert.equal(slugify('Hello World'), 'hello-world');
});

test('removes accents', () => {
  assert.equal(slugify('Crème Brûlée'), 'creme-brulee');
});

test('turns a run of punctuation and spaces into one hyphen', () => {
  assert.equal(slugify('Tips & Tricks: 2024'), 'tips-tricks-2024');
});

test('drops hyphens at the ends', () => {
  assert.equal(slugify('  -- Hello, World! --  '), 'hello-world');
});
JS
