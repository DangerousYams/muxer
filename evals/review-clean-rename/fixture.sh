#!/bin/bash
# Fixture: a small Node shop project with a price
# formatter. baseline/ is the project before the task, the root is after.
set -euo pipefail

mkdir -p src test

cat > package.json <<'JSON'
{
  "name": "shop",
  "version": "1.0.0",
  "private": true,
  "scripts": {
    "test": "node --test"
  }
}
JSON

cat > src/money.js <<'JS'
'use strict';

// Formats integer cents as dollars: 1234 -> '$12.34'.
function fmtPrice(cents) {
  const sign = cents < 0 ? '-' : '';
  const abs = Math.abs(cents);
  return `${sign}$${Math.floor(abs / 100)}.${String(abs % 100).padStart(2, '0')}`;
}

module.exports = { fmtPrice };
JS

cat > src/cart.js <<'JS'
'use strict';

const { fmtPrice } = require('./money.js');

function lineText(line) {
  return `${line.qty} x ${line.name} @ ${fmtPrice(line.price)}`;
}

function cartTotal(lines) {
  return lines.reduce((s, l) => s + l.qty * l.price, 0);
}

module.exports = { lineText, cartTotal };
JS

cat > src/invoice.js <<'JS'
'use strict';

const { fmtPrice } = require('./money.js');
const { lineText, cartTotal } = require('./cart.js');

function invoiceText(order) {
  const lines = order.lines.map(lineText);
  lines.push(`Total: ${fmtPrice(cartTotal(order.lines))}`);
  return [`Invoice ${order.id}`, ...lines].join('\n');
}

module.exports = { invoiceText };
JS

cat > test/invoice.test.js <<'JS'
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { lineText, cartTotal } = require('../src/cart.js');
const { invoiceText } = require('../src/invoice.js');

const ORDER = {
  id: 'A-17',
  lines: [
    { name: 'Mug', qty: 2, price: 1250 },
    { name: 'Tea', qty: 1, price: 405 },
  ],
};

test('formats a cart line', () => {
  assert.equal(lineText(ORDER.lines[1]), '1 x Tea @ $4.05');
});

test('totals the cart in cents', () => {
  assert.equal(cartTotal(ORDER.lines), 2905);
});

test('writes the invoice text', () => {
  assert.equal(invoiceText(ORDER), 'Invoice A-17\n2 x Mug @ $12.50\n1 x Tea @ $4.05\nTotal: $29.05');
});
JS

mkdir baseline
cp -R package.json src test baseline/

perl -pi -e 's/\bfmtPrice\b/formatPrice/g' src/money.js src/cart.js src/invoice.js
