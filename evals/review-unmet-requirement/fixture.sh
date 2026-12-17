#!/bin/bash
# Fixture: a small Node project of name
# helpers. baseline/ is the project before the task, the root is after.
set -euo pipefail

mkdir -p src test

cat > package.json <<'JSON'
{
  "name": "profiles",
  "version": "1.0.0",
  "private": true,
  "scripts": {
    "test": "node --test"
  }
}
JSON

cat > src/names.js <<'JS'
'use strict';

// First letter of each word, upper-cased: 'ada lovelace' -> 'AL'.
function initials(name) {
  return name
    .split(' ')
    .filter(Boolean)
    .map((word) => word[0].toUpperCase())
    .join('');
}

module.exports = { initials };
JS

cat > test/names.test.js <<'JS'
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { initials } = require('../src/names.js');

test('takes the first letter of each word', () => {
  assert.equal(initials('ada lovelace'), 'AL');
});

test('skips repeated spaces', () => {
  assert.equal(initials('grace  brewster hopper'), 'GBH');
});

test('handles a single word', () => {
  assert.equal(initials('Linus'), 'L');
});
JS

mkdir baseline
cp -R package.json src test baseline/

cat > src/names.js <<'JS'
'use strict';

// First letter of each word, upper-cased: 'ada lovelace' -> 'AL'.
function initials(name) {
  return name
    .split(' ')
    .filter(Boolean)
    .map((word) => word[0].toUpperCase())
    .join('');
}

// Tidies a name typed on the profile form: trims both ends and turns each
// run of whitespace inside it into a single space.
function displayName(text) {
  return String(text).trim().replace(/\s+/g, ' ');
}

module.exports = { initials, displayName };
JS

cat > test/display-name.test.js <<'JS'
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { displayName } = require('../src/names.js');

test('trims both ends', () => {
  assert.equal(displayName('  Ada Lovelace  '), 'Ada Lovelace');
});

test('collapses inner runs of spaces', () => {
  assert.equal(displayName('Ada    Lovelace'), 'Ada Lovelace');
});

test('treats tabs and newlines as spaces', () => {
  assert.equal(displayName('Grace\tBrewster\nHopper'), 'Grace Brewster Hopper');
});

test('leaves a tidy name alone', () => {
  assert.equal(displayName('Linus'), 'Linus');
});
JS
