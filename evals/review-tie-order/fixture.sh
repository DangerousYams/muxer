#!/bin/bash
# Fixture: a small Node project for a puzzle game leaderboard.
# baseline/ is the project before the task, the root is after.
set -euo pipefail

mkdir -p src test data

cat > package.json <<'JSON'
{
  "name": "puzzle-leaderboard",
  "version": "2.1.0",
  "private": true,
  "scripts": {
    "test": "node --test test/*.test.js"
  }
}
JSON

cat > data/week-48.json <<'JSON'
[
  { "player": "amber", "score": 940, "time": "03:12" },
  { "player": "birch", "score": 1210, "time": "02:05" },
  { "player": "cedar", "score": 1210, "time": "02:41" },
  { "player": "delta", "score": 870, "time": "01:58" },
  { "player": "ember", "score": 940, "time": "03:40" },
  { "player": "fjord", "score": 1105, "time": "02:22" }
]
JSON

cat > src/leaderboard.js <<'JS'
'use strict';

// Entries look like { player, score, time }, where time is the
// "mm:ss" it took to finish the puzzle.

function isEntry(entry) {
  return entry !== null
    && typeof entry === 'object'
    && typeof entry.player === 'string'
    && Number.isInteger(entry.score)
    && /^\d{2}:\d{2}$/.test(entry.time);
}

// Returns the entries in display order, each with a 1-based rank.
function rankPlayers(entries) {
  for (const entry of entries) {
    if (!isEntry(entry)) {
      throw new TypeError(`bad leaderboard entry: ${JSON.stringify(entry)}`);
    }
  }
  return entries.map((entry, index) => ({ rank: index + 1, ...entry }));
}

function formatRow({ rank, player, score, time }) {
  return `${String(rank).padStart(2)}. ${player.padEnd(10)} ${String(score).padStart(5)}  ${time}`;
}

function formatBoard(entries) {
  return rankPlayers(entries).map(formatRow).join('\n');
}

module.exports = { isEntry, rankPlayers, formatRow, formatBoard };
JS

cat > src/cli.js <<'JS'
'use strict';

const fs = require('node:fs');
const { formatBoard } = require('./leaderboard.js');

const file = process.argv[2];
if (!file) {
  console.error('usage: node src/cli.js <results.json>');
  process.exit(2);
}
console.log(formatBoard(JSON.parse(fs.readFileSync(file, 'utf8'))));
JS

cat > test/leaderboard.test.js <<'JS'
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { isEntry, rankPlayers, formatRow } = require('../src/leaderboard.js');

test('isEntry checks the shape of an entry', () => {
  assert.equal(isEntry({ player: 'a', score: 10, time: '01:00' }), true);
  assert.equal(isEntry({ player: 'a', score: 10, time: '1:00' }), false);
  assert.equal(isEntry({ player: 'a', score: 1.5, time: '01:00' }), false);
});

test('rankPlayers numbers the entries from 1', () => {
  const ranked = rankPlayers([{ player: 'a', score: 5, time: '01:00' }]);
  assert.equal(ranked[0].rank, 1);
});

test('rankPlayers rejects a bad entry', () => {
  assert.throws(() => rankPlayers([{ player: 'a' }]), TypeError);
});

test('formatRow pads the columns', () => {
  assert.equal(formatRow({ rank: 3, player: 'amber', score: 940, time: '03:12' }), ' 3. amber        940  03:12');
});
JS

mkdir baseline
cp -R package.json src test data baseline/

# The task: rank by score, then by time.
perl -0pi -e 's/  return entries\.map\(\(entry, index\)/  const sorted = [...entries].sort((a, b) => b.score - a.score || a.time - b.time);\n  return sorted.map((entry, index)/' src/leaderboard.js
perl -0pi -e 's{// Returns the entries in display order, each with a 1-based rank\.}{// Returns the entries in display order, each with a 1-based rank:\n// highest score first, and on equal scores the faster time first.}' src/leaderboard.js

cat >> test/leaderboard.test.js <<'JS'

const week = require('../data/week-48.json');

test('rankPlayers puts the highest score first', () => {
  const ranked = rankPlayers(week);
  assert.equal(ranked[0].score, 1210);
  assert.equal(ranked[ranked.length - 1].player, 'delta');
});

test('rankPlayers breaks a tie with the faster time', () => {
  const ranked = rankPlayers(week).map((entry) => entry.player);
  assert.ok(ranked.indexOf('birch') < ranked.indexOf('cedar'));
  assert.ok(ranked.indexOf('amber') < ranked.indexOf('ember'));
});

test('rankPlayers leaves its input alone', () => {
  const copy = JSON.parse(JSON.stringify(week));
  rankPlayers(week);
  assert.deepEqual(week, copy);
});
JS
