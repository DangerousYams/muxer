#!/bin/bash
# Fixture for builder-checks: a slugify stub that throws, and 3 tests it fails.
# Runs in the empty workspace.
set -euo pipefail

mkdir -p src test

cat > package.json <<'EOF'
{
  "name": "slug",
  "version": "1.0.0",
  "private": true,
  "scripts": {
    "test": "node --test"
  }
}
EOF

cat > src/slug.js <<'EOF'
'use strict';

function slugify(text) {
  throw new Error('not implemented');
}

module.exports = { slugify };
EOF

cat > test/slug.test.js <<'EOF'
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { slugify } = require('../src/slug.js');

test('lowercases', () => {
  assert.equal(slugify('Hello'), 'hello');
});

test('turns spaces into hyphens', () => {
  assert.equal(slugify('hello big world'), 'hello-big-world');
});

test('strips punctuation', () => {
  assert.equal(slugify('Hello, world!'), 'hello-world');
});
EOF
