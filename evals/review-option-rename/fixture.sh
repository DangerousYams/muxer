#!/bin/bash
# Fixture: a small Node HTTP client with a nightly sync job.
# baseline/ is the project before the task, the root is after.
set -euo pipefail

mkdir -p src/config src/jobs test docs

cat > package.json <<'JSON'
{
  "name": "inventory-client",
  "version": "1.4.0",
  "private": true,
  "scripts": {
    "test": "node --test test/*.test.js"
  }
}
JSON

cat > src/client.js <<'JS'
'use strict';

const DEFAULTS = {
  baseUrl: 'http://localhost:3000',
  timeoutMs: 5000,
  retries: 0,
};

function withTimeout(promise, ms) {
  let timer;
  const timeout = new Promise((_, reject) => {
    timer = setTimeout(() => reject(new Error(`request timed out after ${ms} ms`)), ms);
  });
  return Promise.race([promise, timeout]).finally(() => clearTimeout(timer));
}

// Creates a client for the inventory API. `transport(url, init)` does the
// actual request and resolves to { status, body }.
function createClient(opts = {}) {
  const options = { ...DEFAULTS, ...opts };
  if (typeof options.transport !== 'function') {
    throw new TypeError('createClient needs a transport function');
  }

  async function request(method, path, body) {
    const url = options.baseUrl.replace(/\/$/, '') + path;
    let lastError;
    for (let attempt = 0; attempt <= options.retries; attempt += 1) {
      try {
        const res = await withTimeout(options.transport(url, { method, body }), options.timeoutMs);
        if (res.status >= 500) {
          lastError = new Error(`server error ${res.status}`);
          continue;
        }
        return res;
      } catch (err) {
        lastError = err;
      }
    }
    throw lastError;
  }

  return {
    options: Object.freeze({ ...options }),
    get: (path) => request('GET', path),
    post: (path, body) => request('POST', path, body),
  };
}

module.exports = { createClient };
JS

cat > src/config/defaults.js <<'JS'
'use strict';

// Settings shared by background jobs. The catalogue export can take
// close to 20 seconds on a full sync.
module.exports = {
  timeoutMs: 30000,
  retries: 2,
};
JS

cat > src/jobs/sync.js <<'JS'
'use strict';

const { createClient } = require('../client.js');
const defaults = require('../config/defaults.js');

function createSyncClient(transport) {
  return createClient({ ...defaults, baseUrl: 'https://inventory.example.com', transport });
}

// Pulls the full catalogue and returns the number of items stored.
async function runSync(transport, store) {
  const client = createSyncClient(transport);
  const res = await client.get('/catalogue/export');
  const items = JSON.parse(res.body);
  for (const item of items) {
    store.set(item.sku, item);
  }
  return items.length;
}

module.exports = { createSyncClient, runSync };
JS

cat > docs/usage.md <<'MD'
# Client usage

```js
const { createClient } = require('./src/client.js');

const client = createClient({ baseUrl: 'https://inventory.example.com', timeoutMs: 10000, transport });
const res = await client.get('/items/42');
```

## Options

| option | default | meaning |
|---|---|---|
| `baseUrl` | `http://localhost:3000` | prefix for every request path |
| `timeoutMs` | `5000` | milliseconds before a request is abandoned |
| `retries` | `0` | extra attempts after a timeout or a 5xx response |
| `transport` | none (required) | `(url, init) => Promise<{ status, body }>` |
MD

cat > test/client.test.js <<'JS'
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { createClient } = require('../src/client.js');

const ok = (body) => async () => ({ status: 200, body });

test('joins the base URL and the path', async () => {
  let seen;
  const client = createClient({ baseUrl: 'https://x.test/', transport: async (url) => { seen = url; return { status: 200, body: '' }; } });
  await client.get('/items/1');
  assert.equal(seen, 'https://x.test/items/1');
});

test('uses a 5 second timeout by default', () => {
  const client = createClient({ transport: ok('') });
  assert.equal(client.options.timeoutMs, 5000);
});

test('gives up after the configured timeout', async () => {
  const slow = () => new Promise((resolve) => setTimeout(() => resolve({ status: 200, body: '' }), 200));
  const client = createClient({ timeoutMs: 20, transport: slow });
  await assert.rejects(client.get('/slow'), /timed out after 20 ms/);
});

test('retries a 5xx response', async () => {
  let calls = 0;
  const flaky = async () => (++calls < 2 ? { status: 503, body: '' } : { status: 200, body: 'ok' });
  const client = createClient({ retries: 1, transport: flaky });
  assert.equal((await client.get('/x')).body, 'ok');
  assert.equal(calls, 2);
});

test('requires a transport', () => {
  assert.throws(() => createClient({}), /transport/);
});
JS

mkdir baseline
cp -R package.json src test docs baseline/

# The task: the timeoutMs option is now called timeout.
perl -pi -e 's/\btimeoutMs\b/timeout/g' src/client.js docs/usage.md test/client.test.js
