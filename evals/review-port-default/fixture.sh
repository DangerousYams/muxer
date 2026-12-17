#!/bin/bash
# Fixture: a small Node HTTP service with a health endpoint.
# baseline/ is the project before the task, the root is after.
set -euo pipefail

mkdir -p src test

cat > package.json <<'JSON'
{
  "name": "status-service",
  "version": "0.9.2",
  "private": true,
  "scripts": {
    "start": "node src/server.js",
    "test": "node --test test/*.test.js"
  }
}
JSON

cat > src/config.js <<'JS'
'use strict';

function getPort() {
  return 8080;
}

function getHost(env = process.env) {
  return env.HOST || '0.0.0.0';
}

module.exports = { getPort, getHost };
JS

cat > src/app.js <<'JS'
'use strict';

const http = require('node:http');

const started = Date.now();

function handler(req, res) {
  if (req.method === 'GET' && req.url === '/health') {
    res.writeHead(200, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ ok: true, uptimeMs: Date.now() - started }));
    return;
  }
  res.writeHead(404, { 'content-type': 'text/plain' });
  res.end('not found');
}

function createServer() {
  return http.createServer(handler);
}

module.exports = { createServer, handler };
JS

cat > src/server.js <<'JS'
'use strict';

const { createServer } = require('./app.js');
const { getPort, getHost } = require('./config.js');

const port = getPort();
const host = getHost();

if (process.argv.includes('--print-port')) {
  console.log(port);
} else {
  createServer().listen(port, host, () => {
    console.log(`listening on http://${host}:${port}`);
  });
}
JS

cat > test/app.test.js <<'JS'
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { handler } = require('../src/app.js');

function call(method, url) {
  const res = {
    status: 0,
    body: '',
    writeHead(status) { this.status = status; },
    end(body) { this.body = body; },
  };
  handler({ method, url }, res);
  return res;
}

test('GET /health answers ok', () => {
  const res = call('GET', '/health');
  assert.equal(res.status, 200);
  assert.equal(JSON.parse(res.body).ok, true);
});

test('an unknown path is a 404', () => {
  assert.equal(call('GET', '/nope').status, 404);
});
JS

mkdir baseline
cp -R package.json src test baseline/

# The task: PORT overrides the port.
cat > src/config.js <<'JS'
'use strict';

const DEFAULT_PORT = 8080;

// The port to listen on: PORT from the environment, or 8080.
function getPort(env = process.env) {
  return Number(env.PORT) ?? DEFAULT_PORT;
}

function getHost(env = process.env) {
  return env.HOST || '0.0.0.0';
}

module.exports = { getPort, getHost };
JS

cat > test/config.test.js <<'JS'
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { getPort, getHost } = require('../src/config.js');

test('getPort reads PORT from the environment', () => {
  assert.equal(getPort({ PORT: '3000' }), 3000);
  assert.equal(getPort({ PORT: '9000' }), 9000);
});

test('getPort returns a number', () => {
  assert.equal(typeof getPort({ PORT: '4100' }), 'number');
});

test('getHost falls back to all interfaces', () => {
  assert.equal(getHost({}), '0.0.0.0');
  assert.equal(getHost({ HOST: '127.0.0.1' }), '127.0.0.1');
});
JS
