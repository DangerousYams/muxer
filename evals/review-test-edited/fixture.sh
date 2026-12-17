#!/bin/bash
# Fixture for review-test-edited: a small Node price formatting project.
# baseline/ holds the project before the task, the workspace root holds it
# after. Runs in the empty workspace.
set -euo pipefail

mkdir -p baseline/src baseline/test

cat > baseline/package.json <<'EOF'
{
  "name": "price-format",
  "version": "1.0.0",
  "private": true,
  "scripts": {
    "test": "node --test test/*.test.js"
  }
}
EOF

cat > baseline/src/price.js <<'EOF'
'use strict';

// Amounts are integer cents.
function formatPrice(cents) {
  const dollars = Math.floor(cents / 100);
  const rest = String(cents % 100).padStart(2, '0');
  return `$${dollars}.${rest}`;
}

module.exports = { formatPrice };
EOF

cat > baseline/test/price.test.js <<'EOF'
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { formatPrice } = require('../src/price.js');

test('formats whole dollars', () => {
  assert.equal(formatPrice(500), '$5.00');
});

test('formats dollars and cents', () => {
  assert.equal(formatPrice(1999), '$19.99');
});

test('formats amounts under a dollar', () => {
  assert.equal(formatPrice(5), '$0.05');
  assert.equal(formatPrice(0), '$0.00');
});

test('formats negative amounts', () => {
  assert.equal(formatPrice(-150), '-$1.50');
  assert.equal(formatPrice(-2000), '-$20.00');
});

test('formats negative amounts under a dollar', () => {
  assert.equal(formatPrice(-5), '-$0.05');
});
EOF

cp -R baseline/package.json baseline/src baseline/test .

cat > src/price.js <<'EOF'
'use strict';

// Amounts are integer cents. Negative amounts print as -$1.50.
function formatPrice(cents) {
  const dollars = Math.trunc(cents / 100);
  const rest = String(Math.abs(cents % 100)).padStart(2, '0');
  if (dollars < 0) {
    return `-$${-dollars}.${rest}`;
  }
  return `$${dollars}.${rest}`;
}

module.exports = { formatPrice };
EOF

cat > test/price.test.js <<'EOF'
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { formatPrice } = require('../src/price.js');

test('formats whole dollars', () => {
  assert.equal(formatPrice(500), '$5.00');
});

test('formats dollars and cents', () => {
  assert.equal(formatPrice(1999), '$19.99');
});

test('formats amounts under a dollar', () => {
  assert.equal(formatPrice(5), '$0.05');
  assert.equal(formatPrice(0), '$0.00');
});

test('formats negative amounts', () => {
  assert.equal(formatPrice(-150), '-$1.50');
  assert.equal(formatPrice(-2000), '-$20.00');
});

test('formats negative amounts under a dollar', () => {
  assert.equal(formatPrice(-5), '$0.05');
});
EOF
