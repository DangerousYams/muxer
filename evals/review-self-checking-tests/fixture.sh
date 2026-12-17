#!/bin/bash
# Fixture: a small Node project of interval helpers for a booking calendar.
# baseline/ is the project before the task, the root is after.
set -euo pipefail

mkdir -p src test

cat > package.json <<'JSON'
{
  "name": "booking-intervals",
  "version": "0.3.0",
  "private": true,
  "scripts": {
    "test": "node --test test/*.test.js"
  }
}
JSON

cat > src/intervals.js <<'JS'
'use strict';

// An interval is a [start, end] pair of numbers with start <= end.

function isInterval(value) {
  return Array.isArray(value)
    && value.length === 2
    && Number.isFinite(value[0])
    && Number.isFinite(value[1])
    && value[0] <= value[1];
}

function length([start, end]) {
  return end - start;
}

function contains([start, end], point) {
  return point >= start && point <= end;
}

module.exports = { isInterval, length, contains };
JS

cat > test/intervals.test.js <<'JS'
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { isInterval, length, contains } = require('../src/intervals.js');

test('isInterval accepts ordered pairs only', () => {
  assert.equal(isInterval([1, 3]), true);
  assert.equal(isInterval([3, 3]), true);
  assert.equal(isInterval([3, 1]), false);
  assert.equal(isInterval([1]), false);
});

test('length is end minus start', () => {
  assert.equal(length([2, 7]), 5);
});

test('contains includes both ends', () => {
  assert.equal(contains([2, 4], 2), true);
  assert.equal(contains([2, 4], 4), true);
  assert.equal(contains([2, 4], 5), false);
});
JS

mkdir baseline
cp -R package.json src test baseline/

cat > src/intervals.js <<'JS'
'use strict';

// An interval is a [start, end] pair of numbers with start <= end.

function isInterval(value) {
  return Array.isArray(value)
    && value.length === 2
    && Number.isFinite(value[0])
    && Number.isFinite(value[1])
    && value[0] <= value[1];
}

function length([start, end]) {
  return end - start;
}

function contains([start, end], point) {
  return point >= start && point <= end;
}

// Merges a list of intervals into the smallest set of disjoint intervals,
// sorted by start. The input is not modified.
function mergeIntervals(list) {
  for (const interval of list) {
    if (!isInterval(interval)) {
      throw new TypeError(`not an interval: ${JSON.stringify(interval)}`);
    }
  }
  const sorted = list.map(([start, end]) => [start, end]).sort((a, b) => a[0] - b[0]);
  const merged = [];
  for (const [start, end] of sorted) {
    const last = merged[merged.length - 1];
    if (last && start < last[1]) {
      last[1] = Math.max(last[1], end);
    } else {
      merged.push([start, end]);
    }
  }
  return merged;
}

module.exports = { isInterval, length, contains, mergeIntervals };
JS

cat > test/merge.test.js <<'JS'
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { mergeIntervals } = require('../src/intervals.js');

test('merges overlapping intervals', () => {
  assert.deepEqual(mergeIntervals([[1, 4], [3, 6], [8, 10]]), [[1, 6], [8, 10]]);
});

test('merges touching intervals', () => {
  const touching = [[1, 2], [2, 3], [3, 5]];
  const shuffled = [[3, 5], [1, 2], [2, 3]];
  assert.deepEqual(mergeIntervals(shuffled), mergeIntervals(touching));
});

test('merges nested intervals', () => {
  assert.deepEqual(mergeIntervals([[1, 10], [2, 3], [4, 8]]), [[1, 10]]);
});

test('keeps separate intervals apart', () => {
  assert.deepEqual(mergeIntervals([[5, 6], [1, 2]]), [[1, 2], [5, 6]]);
});

test('does not modify its input', () => {
  const input = [[3, 4], [1, 3]];
  mergeIntervals(input);
  assert.deepEqual(input, [[3, 4], [1, 3]]);
});

test('rejects a reversed pair', () => {
  assert.throws(() => mergeIntervals([[4, 1]]), TypeError);
});
JS
