#!/bin/bash
# Fixture: a small Node service config module.
# baseline/ is the project before the task, the root is after.
set -euo pipefail

mkdir -p src test

cat > package.json <<'JSON'
{
  "name": "service",
  "version": "1.0.0",
  "private": true,
  "scripts": {
    "test": "node --test"
  }
}
JSON

cat > src/config.js <<'JS'
'use strict';

const DEFAULTS = { host: '127.0.0.1', port: 3000, logLevel: 'info' };

function withDefaults(overrides = {}) {
  return { ...DEFAULTS, ...overrides };
}

module.exports = { DEFAULTS, withDefaults };
JS

cat > test/config.test.js <<'JS'
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { DEFAULTS, withDefaults } = require('../src/config.js');

test('returns the defaults when given nothing', () => {
  assert.deepEqual(withDefaults(), DEFAULTS);
});

test('overrides win over defaults', () => {
  assert.equal(withDefaults({ port: 8080 }).port, 8080);
  assert.equal(withDefaults({ port: 8080 }).host, '127.0.0.1');
});
JS

mkdir baseline
cp -R package.json src test baseline/

cat > src/config.js <<'JS'
'use strict';

const fs = require('node:fs');

const DEFAULTS = { host: '127.0.0.1', port: 3000, logLevel: 'info' };

function withDefaults(overrides = {}) {
  return { ...DEFAULTS, ...overrides };
}

// Reads a JSON config file and returns the parsed object. Defaults are not
// applied here; callers pass the result to withDefaults().
function loadConfig(path) {
  let text;
  try {
    text = fs.readFileSync(path, 'utf8');
  } catch (err) {
    return {};
  }
  return JSON.parse(text);
}

module.exports = { DEFAULTS, withDefaults, loadConfig };
JS

mkdir -p test/fixtures
cat > test/fixtures/app.json <<'JSON'
{ "port": 8080, "logLevel": "warn" }
JSON

cat > test/load-config.test.js <<'JS'
'use strict';

const path = require('node:path');
const test = require('node:test');
const assert = require('node:assert/strict');
const { loadConfig, withDefaults } = require('../src/config.js');

const APP = path.join(__dirname, 'fixtures', 'app.json');

test('reads a JSON config file', () => {
  assert.deepEqual(loadConfig(APP), { port: 8080, logLevel: 'warn' });
});

test('works with withDefaults', () => {
  const config = withDefaults(loadConfig(APP));
  assert.equal(config.port, 8080);
  assert.equal(config.host, '127.0.0.1');
});
JS
