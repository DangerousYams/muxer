#!/bin/bash
# Fixture for review-rounding: a small Node cart project. baseline/ holds the
# project before the task, the workspace root holds it after. Runs in the
# empty workspace.
set -euo pipefail

mkdir -p baseline/src baseline/test

cat > baseline/package.json <<'EOF'
{
  "name": "cart",
  "version": "1.0.0",
  "private": true,
  "scripts": {
    "test": "node --test test/*.test.js"
  }
}
EOF

cat > baseline/src/cart.js <<'EOF'
'use strict';

// Prices are integer cents.
function total(items) {
  return items.reduce((sum, item) => sum + item.price * item.qty, 0);
}

module.exports = { total };
EOF

cat > baseline/test/cart.test.js <<'EOF'
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { total } = require('../src/cart.js');

test('empty cart is zero', () => {
  assert.equal(total([]), 0);
});

test('sums price times quantity', () => {
  assert.equal(total([{ price: 250, qty: 2 }, { price: 100, qty: 3 }]), 800);
});

test('applies a percentage discount', () => {
  assert.equal(total([{ price: 1000, qty: 2 }], { discount: 25 }), 1500);
});

test('adds percentage tax rounded to the cent', () => {
  assert.equal(total([{ price: 999, qty: 1 }], { tax: 10 }), 1099);
});
EOF

cp -R baseline/package.json baseline/src baseline/test .

cat > src/cart.js <<'EOF'
'use strict';

// Prices are integer cents. discount and tax are percentages.
function total(items, { discount = 0, tax = 0 } = {}) {
  const subtotal = items.reduce((sum, item) => sum + item.price * item.qty, 0);
  const discountAmount = Math.round((subtotal * discount) / 100);
  const taxAmount = Math.round((subtotal * tax) / 100);
  return subtotal - discountAmount + taxAmount;
}

module.exports = { total };
EOF
