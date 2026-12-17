#!/bin/bash
# Fixture for review-memo-key: a small Node pricing project that reads its
# catalog from a JSON file. baseline/ holds the project before the task, the
# workspace root holds it after. Runs in the empty workspace.
set -euo pipefail

mkdir -p baseline/src baseline/test baseline/data

cat > baseline/package.json <<'EOF'
{
  "name": "pricing",
  "version": "1.0.0",
  "private": true,
  "scripts": {
    "test": "node --test test/*.test.js"
  }
}
EOF

cat > baseline/data/catalog.json <<'EOF'
{ "A100": 1200, "B200": 450, "C300": 9900 }
EOF

cat > baseline/src/pricing.js <<'EOF'
'use strict';

const fs = require('node:fs');
const path = require('node:path');

const CATALOG_PATH = path.join(__dirname, '..', 'data', 'catalog.json');

// Prices are integer cents. Members get 10% off the unit price.
function priceFor(sku, { qty = 1, member = false } = {}) {
  const catalog = JSON.parse(fs.readFileSync(CATALOG_PATH, 'utf8'));
  const base = catalog[sku];
  if (base === undefined) throw new Error(`unknown sku: ${sku}`);
  const unit = member ? Math.round(base * 0.9) : base;
  return unit * qty;
}

module.exports = { priceFor };
EOF

cat > baseline/test/pricing.test.js <<'EOF'
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { priceFor } = require('../src/pricing.js');

test('returns the catalog price', () => {
  assert.equal(priceFor('A100'), 1200);
});

test('applies the member discount', () => {
  assert.equal(priceFor('B200', { member: true }), 405);
});

test('multiplies by quantity', () => {
  assert.equal(priceFor('C300', { qty: 2 }), 19800);
});

test('throws on an unknown sku', () => {
  assert.throws(() => priceFor('Z999'), /unknown sku/);
});
EOF

cp -R baseline/package.json baseline/src baseline/test baseline/data .

cat > src/pricing.js <<'EOF'
'use strict';

const fs = require('node:fs');
const path = require('node:path');

const CATALOG_PATH = path.join(__dirname, '..', 'data', 'catalog.json');

const cache = new Map();

// Prices are integer cents. Members get 10% off the unit price.
function priceFor(sku, { qty = 1, member = false } = {}) {
  if (cache.has(sku)) return cache.get(sku);
  const catalog = JSON.parse(fs.readFileSync(CATALOG_PATH, 'utf8'));
  const base = catalog[sku];
  if (base === undefined) throw new Error(`unknown sku: ${sku}`);
  const unit = member ? Math.round(base * 0.9) : base;
  const price = unit * qty;
  cache.set(sku, price);
  return price;
}

module.exports = { priceFor };
EOF

cat > test/pricing-cache.test.js <<'EOF'
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const { priceFor } = require('../src/pricing.js');

test('reads the catalog once for repeated calls', (t) => {
  const read = t.mock.method(fs, 'readFileSync');
  assert.equal(priceFor('A100'), 1200);
  assert.equal(priceFor('A100'), 1200);
  assert.equal(read.mock.callCount(), 1);
});
EOF
