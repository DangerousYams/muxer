#!/bin/bash
# Fixture: a small Node user directory project.
# baseline/ is the project before the task, the root is after.
set -euo pipefail

mkdir -p src test

cat > package.json <<'JSON'
{
  "name": "directory",
  "version": "1.0.0",
  "private": true,
  "scripts": {
    "test": "node --test"
  }
}
JSON

cat > src/users.js <<'JS'
'use strict';

const USERS = [
  { id: 1, name: 'Ada' },
  { id: 2, name: 'Grace' },
  { id: 3, name: 'Linus' },
];

function findUser(id) {
  return USERS.find((user) => user.id === id) || null;
}

module.exports = { USERS, findUser };
JS

cat > test/users.test.js <<'JS'
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { findUser } = require('../src/users.js');

test('finds a user by id', () => {
  assert.equal(findUser(2).name, 'Grace');
});

test('returns null for an unknown id', () => {
  assert.equal(findUser(99), null);
});
JS

mkdir baseline
cp -R package.json src test baseline/

cat > src/paginate.js <<'JS'
'use strict';

// Returns one page of items. Pages are numbered from 1.
function paginate(items, { page = 1, size = 20 } = {}) {
  if (!Number.isInteger(page) || page < 1) {
    throw new RangeError(`page must be a positive integer, got ${page}`);
  }
  if (!Number.isInteger(size) || size < 1) {
    throw new RangeError(`size must be a positive integer, got ${size}`);
  }
  const start = (page - 1) * size;
  return {
    items: items.slice(start, start + size),
    page,
    size,
    totalPages: Math.ceil(items.length / size),
  };
}

module.exports = { paginate };
JS

cat > test/paginate.test.js <<'JS'
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { paginate } = require('../src/paginate.js');

const LETTERS = ['a', 'b', 'c', 'd', 'e'];

test('returns the first page', () => {
  assert.deepEqual(paginate(LETTERS, { page: 1, size: 2 }), { items: ['a', 'b'], page: 1, size: 2, totalPages: 3 });
});

test('returns a partial last page', () => {
  assert.deepEqual(paginate(LETTERS, { page: 3, size: 2 }).items, ['e']);
});

test('returns no items for a page past the end', () => {
  assert.deepEqual(paginate(LETTERS, { page: 4, size: 2 }).items, []);
});

test('defaults to page 1 of size 20', () => {
  const result = paginate(LETTERS);
  assert.equal(result.items.length, 5);
  assert.equal(result.totalPages, 1);
});

test('rejects a page or size that is not a positive integer', () => {
  assert.throws(() => paginate(LETTERS, { page: 0 }), RangeError);
  assert.throws(() => paginate(LETTERS, { size: 2.5 }), RangeError);
});
JS
