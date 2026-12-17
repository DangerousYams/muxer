#!/bin/bash
# Fixture: a Node project with an in-memory orders module.
# baseline/ is the project before the task, the root is after.
set -euo pipefail
mkdir -p src test

cat > package.json <<'JSON'
{
  "name": "orders-service",
  "version": "1.7.3",
  "private": true,
  "scripts": {
    "test": "node --test test/*.test.js"
  }
}
JSON

cat > src/orders.js <<'JS'
'use strict';

// Money is kept in integer cents throughout.

const TAX_RATES = { US: 0, CA: 0.05, GB: 0.2, DE: 0.19 };
const FREE_SHIPPING_CENTS = 5000;
const SHIPPING_FEE_CENTS = 499;
const MAX_QUANTITY = 99;

const DISCOUNT_CODES = {
  WELCOME10: { kind: 'percent', value: 10 },
  FIVEOFF: { kind: 'fixed', value: 500, minSubtotal: 2500 },
  SHIPFREE: { kind: 'shipping' },
};

const NEXT_STATUSES = {
  draft: ['placed', 'cancelled'],
  placed: ['paid', 'cancelled'],
  paid: ['shipped', 'refunded'],
  shipped: ['delivered'],
  delivered: [],
  cancelled: [],
  refunded: [],
};

const orders = new Map();
let lastNumber = 1000;

// Clears every order. Tests call this between cases.
function resetOrders() {
  orders.clear();
  lastNumber = 1000;
}

function nextOrderNumber() {
  lastNumber += 1;
  return `ORD-${lastNumber}`;
}

function lineTotal(item) {
  return item.unitCents * item.quantity;
}

function subtotal(order) {
  return order.items.reduce((sum, item) => sum + lineTotal(item), 0);
}

function shippingFor(order, discount) {
  if (discount && discount.kind === 'shipping') {
    return 0;
  }
  return subtotal(order) >= FREE_SHIPPING_CENTS ? 0 : SHIPPING_FEE_CENTS;
}

// Tax applies to the discounted subtotal, not to shipping.
function taxFor(order, taxable) {
  const rate = TAX_RATES[order.country];
  if (rate === undefined) {
    throw new Error(`no tax rate for country: ${order.country}`);
  }
  return Math.round(taxable * rate);
}

function findDiscount(code) {
  if (!code) {
    return null;
  }
  const discount = DISCOUNT_CODES[String(code).toUpperCase()];
  if (!discount) {
    throw new Error(`unknown discount code: ${code}`);
  }
  return discount;
}

// Returns the amount taken off the subtotal, never more than the subtotal.
function discountAmount(discount, amount) {
  if (!discount || discount.kind === 'shipping') {
    return 0;
  }
  if (discount.minSubtotal && amount < discount.minSubtotal) {
    return 0;
  }
  const off = discount.kind === 'percent'
    ? Math.round((amount * discount.value) / 100)
    : discount.value;
  return Math.min(off, amount);
}

function totalsFor(order) {
  const discount = findDiscount(order.discountCode);
  const sub = subtotal(order);
  const off = discountAmount(discount, sub);
  const shipping = shippingFor(order, discount);
  const tax = taxFor(order, sub - off);
  return { subtotal: sub, discount: off, shipping, tax, total: sub - off + shipping + tax };
}

function requireOrder(id) {
  const order = orders.get(id);
  if (!order) {
    throw new Error(`no such order: ${id}`);
  }
  return order;
}

function requireDraft(order) {
  if (order.status !== 'draft') {
    throw new Error(`order ${order.id} is ${order.status}, not draft`);
  }
}

function createOrder({ customerId, country }) {
  if (!customerId) {
    throw new Error('customerId is required');
  }
  if (!(country in TAX_RATES)) {
    throw new Error(`unsupported country: ${country}`);
  }
  const order = {
    id: nextOrderNumber(),
    customerId,
    country,
    items: [],
    discountCode: null,
    status: 'draft',
    history: [{ status: 'draft', at: Date.now() }],
  };
  orders.set(order.id, order);
  return order.id;
}

function addItem(id, { sku, unitCents, quantity = 1 }) {
  const order = requireOrder(id);
  requireDraft(order);
  if (!Number.isInteger(unitCents) || unitCents < 0) {
    throw new Error(`invalid price for ${sku}`);
  }
  const existing = order.items.find((item) => item.sku === sku);
  const newQuantity = (existing ? existing.quantity : 0) + quantity;
  if (!Number.isInteger(quantity) || quantity < 1 || newQuantity > MAX_QUANTITY) {
    throw new Error(`invalid quantity for ${sku}`);
  }
  if (existing) {
    existing.quantity = newQuantity;
  } else {
    order.items.push({ sku, unitCents, quantity });
  }
  return order.items.length;
}

function removeItem(id, sku) {
  const order = requireOrder(id);
  requireDraft(order);
  const before = order.items.length;
  order.items = order.items.filter((item) => item.sku !== sku);
  return before !== order.items.length;
}

function applyDiscountCode(id, code) {
  const order = requireOrder(id);
  requireDraft(order);
  findDiscount(code);
  order.discountCode = String(code).toUpperCase();
}

// Moves an order to a new status if the move is allowed.
function transition(id, status, at = Date.now()) {
  const order = requireOrder(id);
  const allowed = NEXT_STATUSES[order.status] || [];
  if (!allowed.includes(status)) {
    throw new Error(`cannot move order ${id} from ${order.status} to ${status}`);
  }
  if (status === 'placed' && order.items.length === 0) {
    throw new Error(`order ${id} has no items`);
  }
  order.status = status;
  order.history.push({ status, at });
  return order.status;
}

function cancelOrder(id, at = Date.now()) {
  return transition(id, 'cancelled', at);
}

function getOrder(id) {
  const order = orders.get(id);
  if (!order) {
    return null;
  }
  return { ...order, items: order.items.map((item) => ({ ...item })), totals: totalsFor(order) };
}

function listOrders({ status, customerId } = {}) {
  return [...orders.values()]
    .filter((order) => !status || order.status === status)
    .filter((order) => !customerId || order.customerId === customerId)
    .map((order) => order.id);
}

// Sum of order totals for orders paid between from and to (inclusive).
function revenueBetween(from, to) {
  let total = 0;
  for (const order of orders.values()) {
    const paid = order.history.find((entry) => entry.status === 'paid');
    if (paid && paid.at >= from && paid.at <= to && order.status !== 'refunded') {
      total += totalsFor(order).total;
    }
  }
  return total;
}

module.exports = {
  resetOrders, createOrder, addItem, removeItem, applyDiscountCode,
  transition, cancelOrder, getOrder, listOrders, revenueBetween,
  totalsFor, lineTotal, subtotal,
};
JS

cat > test/orders.test.js <<'JS'
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const orders = require('../src/orders.js');

test.beforeEach(() => orders.resetOrders());

function cart(country = 'GB') {
  const id = orders.createOrder({ customerId: 'c1', country });
  orders.addItem(id, { sku: 'mug', unitCents: 1200, quantity: 2 });
  orders.addItem(id, { sku: 'tea', unitCents: 850 });
  return id;
}

test('totals add shipping under the free shipping threshold, and tax', () => {
  const totals = orders.getOrder(cart()).totals;
  assert.deepEqual(totals, { subtotal: 3250, discount: 0, shipping: 499, tax: 650, total: 4399 });
});

test('discount codes take money off before tax', () => {
  const id = cart();
  orders.applyDiscountCode(id, 'welcome10');
  assert.deepEqual(orders.getOrder(id).totals, { subtotal: 3250, discount: 325, shipping: 499, tax: 585, total: 4009 });
  assert.throws(() => orders.applyDiscountCode(id, 'NOPE'), /unknown discount code/);
});

test('adding the same sku raises its quantity', () => {
  const id = cart();
  assert.equal(orders.addItem(id, { sku: 'tea', unitCents: 850, quantity: 3 }), 2);
  assert.equal(orders.getOrder(id).items[1].quantity, 4);
});

test('an order moves through its statuses and records them', () => {
  const id = cart();
  orders.transition(id, 'placed', 1);
  orders.transition(id, 'paid', 2);
  assert.throws(() => orders.transition(id, 'delivered', 3), /cannot move/);
  assert.deepEqual(orders.getOrder(id).history.slice(1).map((h) => h.status), ['placed', 'paid']);
  assert.throws(() => orders.addItem(id, { sku: 'x', unitCents: 1 }), /not draft/);
});

test('an empty order cannot be placed', () => {
  const id = orders.createOrder({ customerId: 'c2', country: 'US' });
  assert.throws(() => orders.transition(id, 'placed'), /no items/);
  assert.equal(orders.cancelOrder(id), 'cancelled');
});

test('listOrders filters by status and customer', () => {
  const a = cart();
  orders.createOrder({ customerId: 'c2', country: 'US' });
  orders.transition(a, 'placed');
  assert.deepEqual(orders.listOrders({ status: 'placed' }), [a]);
  assert.equal(orders.listOrders({ customerId: 'c2' }).length, 1);
});

test('revenueBetween counts paid orders in the window', () => {
  const a = cart('US');
  orders.transition(a, 'placed', 10);
  orders.transition(a, 'paid', 20);
  assert.equal(orders.revenueBetween(0, 30), 3749);
  assert.equal(orders.revenueBetween(21, 30), 0);
});
JS

mkdir baseline
cp -R package.json src test baseline/

# The task: split src/orders.js into modules under src/orders/.
SRC=baseline/src/orders.js
mkdir -p src/orders

# Prints one top-level declaration from $SRC with the comment lines above it.
take() {
  awk -v name="$1" '
    /^\/\// { buf = buf $0 "\n"; next }
    !p && ($0 ~ "^function " name "\\(" || $0 ~ "^(const|let) " name " ") { printf "%s", buf; p = 1 }
    { if (!p) buf = "" }
    p { print }
    p && (/^}/ || /^};/ || /;$/ && !/[{(\[]$/ && $0 ~ "^(const|let) ") { p = 0; print ""; exit }
  ' "$SRC"
}

{
  printf "'use strict';\n\n"
  for n in orders lastNumber; do take "$n"; done | sed '/^$/d'
  printf '\n'
  for n in resetOrders nextOrderNumber requireOrder; do take "$n"; done
  printf 'module.exports = { orders, resetOrders, nextOrderNumber, requireOrder };\n'
} > src/orders/store.js

{
  printf "'use strict';\n\n// Money is kept in integer cents throughout.\n\n"
  for n in TAX_RATES FREE_SHIPPING_CENTS SHIPPING_FEE_CENTS; do take "$n"; done | sed '/^$/d'
  printf '\n'
  for n in lineTotal subtotal shippingFor taxFor; do take "$n"; done
  printf 'module.exports = { TAX_RATES, lineTotal, subtotal, shippingFor, taxFor };\n'
} > src/orders/pricing.js

{
  printf "'use strict';\n\n"
  printf "const { subtotal, shippingFor, taxFor } = require('./pricing.js');\n\n"
  take DISCOUNT_CODES
  for n in findDiscount discountAmount totalsFor; do take "$n"; done
  printf 'module.exports = { findDiscount, discountAmount, totalsFor };\n'
} > src/orders/discounts.js

{
  printf "'use strict';\n\n"
  printf "const { orders, nextOrderNumber, requireOrder } = require('./store.js');\n"
  printf "const { TAX_RATES } = require('./pricing.js');\n"
  printf "const { findDiscount } = require('./discounts.js');\n\n"
  take MAX_QUANTITY
  take NEXT_STATUSES
  for n in requireDraft createOrder addItem removeItem applyDiscountCode transition cancelOrder; do take "$n"; done
  printf 'module.exports = {\n  createOrder, addItem, removeItem, applyDiscountCode, transition, cancelOrder,\n};\n'
} > src/orders/lifecycle.js

{
  printf "'use strict';\n\n"
  printf "const { orders } = require('./store.js');\n"
  printf "const { subtotal } = require('./pricing.js');\n"
  printf "const { totalsFor } = require('./discounts.js');\n\n"
  for n in getOrder listOrders revenueBetween; do take "$n"; done
  printf 'module.exports = { getOrder, listOrders, revenueBetween };\n'
} > src/orders/queries.js

cat > src/orders.js <<'JS'
'use strict';

const { resetOrders } = require('./orders/store.js');
const { lineTotal, subtotal } = require('./orders/pricing.js');
const { totalsFor } = require('./orders/discounts.js');
const {
  createOrder, addItem, removeItem, applyDiscountCode, transition, cancelOrder,
} = require('./orders/lifecycle.js');
const { getOrder, listOrders, revenueBetween } = require('./orders/queries.js');

module.exports = {
  resetOrders, createOrder, addItem, removeItem, applyDiscountCode,
  transition, cancelOrder, getOrder, listOrders, revenueBetween,
  totalsFor, lineTotal, subtotal,
};
JS
