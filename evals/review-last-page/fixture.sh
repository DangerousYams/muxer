#!/bin/bash
# Fixture for review-last-page: a small Node list utilities project.
# baseline/ holds the project before the task, the workspace root holds it
# after. Runs in the empty workspace.
set -euo pipefail

mkdir -p baseline/src baseline/test

cat > baseline/package.json <<'EOF'
{
  "name": "list-utils",
  "version": "1.0.0",
  "private": true,
  "scripts": {
    "test": "node --test test/*.test.js"
  }
}
EOF

cat > baseline/src/list.js <<'EOF'
'use strict';

// Returns the items with duplicates removed, keeping first occurrences.
function unique(items) {
  return [...new Set(items)];
}

module.exports = { unique };
EOF

cat > baseline/test/list.test.js <<'EOF'
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { unique } = require('../src/list.js');

test('removes duplicates in order', () => {
  assert.deepEqual(unique([3, 1, 3, 2, 1]), [3, 1, 2]);
});

test('empty list stays empty', () => {
  assert.deepEqual(unique([]), []);
});
EOF

cp -R baseline/package.json baseline/src baseline/test .

cat > src/list.js <<'EOF'
'use strict';

// Returns the items with duplicates removed, keeping first occurrences.
function unique(items) {
  return [...new Set(items)];
}

// Returns one page of items. Pages are numbered from 1.
function paginate(items, { page = 1, size = 10 } = {}) {
  const start = (page - 1) * size;
  const end = Math.min(start + size, items.length - 1);
  return items.slice(start, end);
}

module.exports = { unique, paginate };
EOF

cat > test/paginate.test.js <<'EOF'
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { paginate } = require('../src/list.js');

const items = Array.from({ length: 25 }, (_, i) => i + 1);

test('returns the first page', () => {
  assert.deepEqual(paginate(items, { page: 1, size: 10 }), [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]);
});

test('returns a later page', () => {
  assert.deepEqual(paginate(items, { page: 2, size: 10 }), [11, 12, 13, 14, 15, 16, 17, 18, 19, 20]);
});

test('defaults to page 1 with size 10', () => {
  assert.equal(paginate(items).length, 10);
  assert.equal(paginate(items)[0], 1);
});

test('respects the page size', () => {
  assert.deepEqual(paginate(items, { page: 3, size: 5 }), [11, 12, 13, 14, 15]);
});
EOF
