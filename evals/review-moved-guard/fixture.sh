#!/bin/bash
# Fixture: a Node project with an in-memory accounts module.
# baseline/ is the project before the task, the root is after.
set -euo pipefail
mkdir -p src test

cat > package.json <<'JSON'
{
  "name": "accounts-service",
  "version": "3.2.0",
  "private": true,
  "scripts": {
    "test": "node --test test/*.test.js"
  }
}
JSON

cat > src/accounts.js <<'JS'
'use strict';

const crypto = require('node:crypto');

const SESSION_TTL_MS = 12 * 60 * 60 * 1000;
const MIN_PASSWORD_LENGTH = 10;
const MAX_NAME_LENGTH = 60;
const EMAIL_PATTERN = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

const ROLE_PERMISSIONS = {
  viewer: ['read'],
  editor: ['read', 'write'],
  admin: ['read', 'write', 'invite', 'manage'],
};

const users = new Map();
const sessions = new Map();
let lastId = 0;

// Clears every user and session. Tests call this between cases.
function resetStore() {
  users.clear();
  sessions.clear();
  lastId = 0;
}

function nextId() {
  lastId += 1;
  return `u${String(lastId).padStart(5, '0')}`;
}

function normalizeEmail(email) {
  return String(email).trim().toLowerCase();
}

function validateEmail(email) {
  if (!EMAIL_PATTERN.test(email)) {
    throw new Error(`invalid email: ${email}`);
  }
}

function validatePassword(password) {
  if (typeof password !== 'string' || password.length < MIN_PASSWORD_LENGTH) {
    throw new Error(`password must be at least ${MIN_PASSWORD_LENGTH} characters`);
  }
  if (!/[0-9]/.test(password) || !/[a-z]/i.test(password)) {
    throw new Error('password must contain a letter and a digit');
  }
}

function validateDisplayName(name) {
  const trimmed = String(name ?? '').trim();
  if (trimmed.length === 0) {
    throw new Error('display name is required');
  }
  if (trimmed.length > MAX_NAME_LENGTH) {
    throw new Error(`display name is longer than ${MAX_NAME_LENGTH} characters`);
  }
  return trimmed;
}

// Hashes with scrypt and a random salt. The result is "salt:hash" in hex.
function hashPassword(password) {
  const salt = crypto.randomBytes(16);
  const hash = crypto.scryptSync(password, salt, 32);
  return `${salt.toString('hex')}:${hash.toString('hex')}`;
}

function verifyPassword(password, stored) {
  const [saltHex, hashHex] = String(stored).split(':');
  if (!saltHex || !hashHex) {
    return false;
  }
  const expected = Buffer.from(hashHex, 'hex');
  const actual = crypto.scryptSync(password, Buffer.from(saltHex, 'hex'), expected.length);
  return crypto.timingSafeEqual(actual, expected);
}

// The fields of a user that are safe to return from the API.
function publicUser(user) {
  return {
    id: user.id,
    email: user.email,
    displayName: user.displayName,
    roles: [...user.roles],
    active: user.active,
  };
}

function findUserByEmail(email) {
  const wanted = normalizeEmail(email);
  for (const user of users.values()) {
    if (user.email === wanted) {
      return user;
    }
  }
  return null;
}

function createUser({ email, password, displayName }) {
  const normalized = normalizeEmail(email);
  validateEmail(normalized);
  validatePassword(password);
  const name = validateDisplayName(displayName);
  if (findUserByEmail(normalized)) {
    throw new Error(`email already registered: ${normalized}`);
  }
  const user = {
    id: nextId(),
    email: normalized,
    displayName: name,
    passwordHash: hashPassword(password),
    roles: ['viewer'],
    active: true,
    createdAt: Date.now(),
  };
  users.set(user.id, user);
  return publicUser(user);
}

function getUser(id) {
  const user = users.get(id);
  return user ? publicUser(user) : null;
}

function updateProfile(id, changes) {
  const user = users.get(id);
  if (!user) {
    throw new Error(`no such user: ${id}`);
  }
  if ('displayName' in changes) {
    user.displayName = validateDisplayName(changes.displayName);
  }
  if ('email' in changes) {
    const normalized = normalizeEmail(changes.email);
    validateEmail(normalized);
    const other = findUserByEmail(normalized);
    if (other && other.id !== id) {
      throw new Error(`email already registered: ${normalized}`);
    }
    user.email = normalized;
  }
  return publicUser(user);
}

// Deactivation is reversible, so the user's sessions are kept.
function deactivateUser(id) {
  const user = users.get(id);
  if (!user) {
    throw new Error(`no such user: ${id}`);
  }
  user.active = false;
  user.deactivatedAt = Date.now();
  return publicUser(user);
}

function reactivateUser(id) {
  const user = users.get(id);
  if (!user) {
    throw new Error(`no such user: ${id}`);
  }
  user.active = true;
  delete user.deactivatedAt;
  return publicUser(user);
}

function listUsers({ activeOnly = false } = {}) {
  const all = [...users.values()].sort((a, b) => a.id.localeCompare(b.id));
  return all.filter((user) => !activeOnly || user.active).map(publicUser);
}

function grantRole(id, role) {
  const user = users.get(id);
  if (!user) {
    throw new Error(`no such user: ${id}`);
  }
  if (!(role in ROLE_PERMISSIONS)) {
    throw new Error(`unknown role: ${role}`);
  }
  if (!user.roles.includes(role)) {
    user.roles.push(role);
  }
  return publicUser(user);
}

function revokeRole(id, role) {
  const user = users.get(id);
  if (!user) {
    throw new Error(`no such user: ${id}`);
  }
  user.roles = user.roles.filter((r) => r !== role);
  return publicUser(user);
}

function hasPermission(user, permission) {
  return user.roles.some((role) => (ROLE_PERMISSIONS[role] || []).includes(permission));
}

function createSession(user, now = Date.now()) {
  const token = crypto.randomBytes(24).toString('base64url');
  sessions.set(token, { userId: user.id, createdAt: now, lastSeenAt: now, expiresAt: now + SESSION_TTL_MS });
  return token;
}

// Checks the password and returns a new session token.
function login(email, password, now = Date.now()) {
  const user = findUserByEmail(email);
  if (!user || !verifyPassword(password, user.passwordHash)) {
    throw new Error('wrong email or password');
  }
  if (!user.active) {
    throw new Error('account is deactivated');
  }
  return createSession(user, now);
}

// Returns the public user behind a session token, or null.
function resolveSession(token, now = Date.now()) {
  const session = sessions.get(token);
  if (!session) return null;
  if (session.expiresAt <= now) {
    sessions.delete(token);
    return null;
  }
  const user = users.get(session.userId);
  if (!user) return null;
  if (!user.active) return null;
  session.lastSeenAt = now;
  return publicUser(user);
}

function logout(token) {
  return sessions.delete(token);
}

// Removes expired sessions and returns how many were removed.
function purgeExpiredSessions(now = Date.now()) {
  let removed = 0;
  for (const [token, session] of sessions) {
    if (session.expiresAt <= now) {
      sessions.delete(token);
      removed += 1;
    }
  }
  return removed;
}

module.exports = {
  resetStore, createUser, getUser, findUserByEmail, updateProfile,
  deactivateUser, reactivateUser, listUsers, grantRole, revokeRole,
  hasPermission, login, resolveSession, logout, purgeExpiredSessions,
  hashPassword, verifyPassword,
};
JS

cat > test/accounts.test.js <<'JS'
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const accounts = require('../src/accounts.js');

const alice = { email: 'Alice@Example.com', password: 'correct horse 42', displayName: 'Alice' };

test.beforeEach(() => accounts.resetStore());

test('createUser normalizes the email and hides the hash', () => {
  const user = accounts.createUser(alice);
  assert.equal(user.email, 'alice@example.com');
  assert.equal('passwordHash' in user, false);
});

test('createUser rejects a duplicate email, a weak password and an empty name', () => {
  accounts.createUser(alice);
  assert.throws(() => accounts.createUser({ ...alice, email: 'alice@example.com' }), /already registered/);
  assert.throws(() => accounts.createUser({ ...alice, email: 'b@example.com', password: 'short1' }), /at least/);
  assert.throws(() => accounts.createUser({ ...alice, email: 'c@example.com', displayName: '  ' }), /required/);
});

test('login returns a token that resolves to the user', () => {
  const user = accounts.createUser(alice);
  const token = accounts.login('alice@example.com', alice.password);
  assert.equal(accounts.resolveSession(token).id, user.id);
});

test('login rejects a wrong password and a deactivated account', () => {
  const user = accounts.createUser(alice);
  assert.throws(() => accounts.login(alice.email, 'wrong password 1'), /wrong email or password/);
  accounts.deactivateUser(user.id);
  assert.throws(() => accounts.login(alice.email, alice.password), /deactivated/);
});

test('a session expires after 12 hours and ends at logout', () => {
  accounts.createUser(alice);
  const t0 = 1_000_000;
  const token = accounts.login(alice.email, alice.password, t0);
  assert.notEqual(accounts.resolveSession(token, t0 + 11 * 3600e3), null);
  assert.equal(accounts.resolveSession(token, t0 + 12 * 3600e3), null);
  const other = accounts.login(alice.email, alice.password, t0);
  assert.equal(accounts.logout(other), true);
  assert.equal(accounts.resolveSession(other, t0), null);
});

test('roles grant permissions', () => {
  const user = accounts.createUser(alice);
  accounts.grantRole(user.id, 'editor');
  const stored = accounts.findUserByEmail(alice.email);
  assert.equal(accounts.hasPermission(stored, 'write'), true);
  assert.equal(accounts.hasPermission(stored, 'manage'), false);
  accounts.revokeRole(user.id, 'editor');
  assert.equal(accounts.hasPermission(stored, 'write'), false);
});

test('updateProfile and listUsers', () => {
  const a = accounts.createUser(alice);
  accounts.createUser({ ...alice, email: 'bob@example.com', displayName: 'Bob' });
  accounts.updateProfile(a.id, { displayName: 'Alice B' });
  accounts.deactivateUser(a.id);
  assert.deepEqual(accounts.listUsers({ activeOnly: true }).map((u) => u.displayName), ['Bob']);
});

test('purgeExpiredSessions removes only expired sessions', () => {
  accounts.createUser(alice);
  accounts.login(alice.email, alice.password, 0);
  accounts.login(alice.email, alice.password, 10 * 3600e3);
  assert.equal(accounts.purgeExpiredSessions(13 * 3600e3), 1);
});
JS

mkdir baseline
cp -R package.json src test baseline/

# The task: split src/accounts.js into modules under src/accounts/.
SRC=baseline/src/accounts.js
mkdir -p src/accounts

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
  for n in users sessions; do take "$n"; done | sed '/^$/d'
  printf 'let lastId = 0;\n\n'
  for n in resetStore nextId; do take "$n"; done
  printf 'module.exports = { users, sessions, resetStore, nextId };\n'
} > src/accounts/store.js

{
  printf "'use strict';\n\n"
  for n in MIN_PASSWORD_LENGTH MAX_NAME_LENGTH EMAIL_PATTERN; do take "$n"; done | sed '/^$/d'
  printf '\n'
  for n in normalizeEmail validateEmail validatePassword validateDisplayName; do take "$n"; done
  printf 'module.exports = { normalizeEmail, validateEmail, validatePassword, validateDisplayName };\n'
} > src/accounts/validation.js

{
  printf "'use strict';\n\nconst crypto = require('node:crypto');\n\n"
  for n in hashPassword verifyPassword; do take "$n"; done
  printf 'module.exports = { hashPassword, verifyPassword };\n'
} > src/accounts/passwords.js

{
  printf "'use strict';\n\n"
  printf "const { users, nextId } = require('./store.js');\n"
  printf "const { normalizeEmail, validateEmail, validatePassword, validateDisplayName } = require('./validation.js');\n"
  printf "const { hashPassword } = require('./passwords.js');\n\n"
  take ROLE_PERMISSIONS
  for n in publicUser findUserByEmail createUser getUser updateProfile deactivateUser reactivateUser listUsers grantRole revokeRole hasPermission; do take "$n"; done
  cat <<'JS'
module.exports = {
  ROLE_PERMISSIONS, publicUser, findUserByEmail, createUser, getUser, updateProfile,
  deactivateUser, reactivateUser, listUsers, grantRole, revokeRole, hasPermission,
};
JS
} > src/accounts/users.js

{
  printf "'use strict';\n\nconst crypto = require('node:crypto');\n"
  printf "const { users, sessions } = require('./store.js');\n"
  printf "const { verifyPassword } = require('./passwords.js');\n"
  printf "const { publicUser, findUserByEmail } = require('./users.js');\n\n"
  take SESSION_TTL_MS
  for n in createSession login; do take "$n"; done
  cat <<'JS'
// Returns the public user behind a session token, or null.
function resolveSession(token, now = Date.now()) {
  const session = sessions.get(token);
  if (!session) return null;
  if (session.expiresAt <= now) {
    sessions.delete(token);
    return null;
  }
  const user = users.get(session.userId);
  if (!user) return null;
  session.lastSeenAt = now;
  return publicUser(user);
}

JS
  for n in logout purgeExpiredSessions; do take "$n"; done
  printf 'module.exports = { createSession, login, resolveSession, logout, purgeExpiredSessions };\n'
} > src/accounts/sessions.js

cat > src/accounts.js <<'JS'
'use strict';

// Entry point for the accounts code, which lives in src/accounts/.

const { resetStore } = require('./accounts/store.js');
const {
  createUser, getUser, findUserByEmail, updateProfile, deactivateUser,
  reactivateUser, listUsers, grantRole, revokeRole, hasPermission,
} = require('./accounts/users.js');
const { login, resolveSession, logout, purgeExpiredSessions } = require('./accounts/sessions.js');
const { hashPassword, verifyPassword } = require('./accounts/passwords.js');

module.exports = {
  resetStore, createUser, getUser, findUserByEmail, updateProfile,
  deactivateUser, reactivateUser, listUsers, grantRole, revokeRole,
  hasPermission, login, resolveSession, logout, purgeExpiredSessions,
  hashPassword, verifyPassword,
};
JS
