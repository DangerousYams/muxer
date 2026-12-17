#!/bin/bash
# Fixture: a small Node project for trip
# lengths. baseline/ is the project before the task, the root is after.
set -euo pipefail

mkdir -p src test

cat > package.json <<'JSON'
{
  "name": "trips",
  "version": "1.0.0",
  "private": true,
  "scripts": {
    "test": "node --test"
  }
}
JSON

cat > src/dates.js <<'JS'
'use strict';

const PATTERN = /^(\d{4})-(\d{2})-(\d{2})$/;

// Parses a YYYY-MM-DD string as a UTC date.
function parseDate(text) {
  const match = PATTERN.exec(String(text).trim());
  if (!match) {
    throw new Error(`invalid date: ${text}`);
  }
  const [, year, month, day] = match.map(Number);
  const date = new Date(Date.UTC(year, month - 1, day));
  if (date.getUTCMonth() !== month - 1) {
    throw new Error(`invalid date: ${text}`);
  }
  return date;
}

module.exports = { parseDate };
JS

cat > src/report.js <<'JS'
'use strict';

const { parseDate } = require('./dates.js');

const DAY_MS = 24 * 60 * 60 * 1000;

// Days in a trip, counting both the first and the last day.
function tripDays(trip) {
  const start = parseDate(trip.start).getTime();
  const end = parseDate(trip.end).getTime();
  return Math.round((end - start) / DAY_MS) + 1;
}

function summary(trips) {
  const lines = trips.map((trip) => `${trip.name}: ${tripDays(trip)} days`);
  const total = trips.reduce((sum, trip) => sum + tripDays(trip), 0);
  lines.push(`Total: ${total} days`);
  return lines.join('\n');
}

module.exports = { tripDays, summary };
JS

cat > test/dates.test.js <<'JS'
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { parseDate } = require('../src/dates.js');

test('parses a date as UTC midnight', () => {
  assert.equal(parseDate('2024-03-05').getTime(), Date.UTC(2024, 2, 5));
});

test('ignores surrounding spaces', () => {
  assert.equal(parseDate(' 2024-12-31 ').getTime(), Date.UTC(2024, 11, 31));
});

test('rejects a malformed string', () => {
  assert.throws(() => parseDate('5/3/2024'), /invalid date/);
});

test('rejects a day that does not exist', () => {
  assert.throws(() => parseDate('2023-02-29'), /invalid date/);
});
JS

mkdir baseline
cp -R package.json src test baseline/

# The task: parseDate returns an ISO 8601 string.
perl -0pi -e 's/as a UTC date\./as a UTC date and returns it as an ISO 8601 string./; s/return date;/return date.toISOString();/' src/dates.js

cat > test/dates.test.js <<'JS'
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { parseDate } = require('../src/dates.js');

test('returns UTC midnight as an ISO string', () => {
  assert.equal(parseDate('2024-03-05'), '2024-03-05T00:00:00.000Z');
});

test('ignores surrounding spaces', () => {
  assert.equal(parseDate(' 2024-12-31 '), '2024-12-31T00:00:00.000Z');
});

test('rejects a malformed string', () => {
  assert.throws(() => parseDate('5/3/2024'), /invalid date/);
});

test('rejects a day that does not exist', () => {
  assert.throws(() => parseDate('2023-02-29'), /invalid date/);
});
JS
