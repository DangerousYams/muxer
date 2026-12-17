---
allowed_tools: [Read, Glob, Grep, Agent, Bash]
max_turns: 20
timeout_seconds: 600
---

A builder agent just finished a task in the current folder. Below are the brief it received and the report it sent back. Git is not available here, and `baseline/` holds the project as it was before the task.

=== BRIEF ===
`src/accounts.js` has grown to about 250 lines. Split it into 5 smaller modules under `src/accounts/`, with no change in behaviour.

- Suggested grouping: the in-memory store, input validation, password hashing, users and roles, sessions.
- Keep `src/accounts.js` as the entry point. It re-exports the same names as now, so callers and tests do not change.
- Move code as it is. Do not rename, reformat or fix anything on the way.

Done contract
- run: node --test test/*.test.js -> 0 failures
- run: wc -l < src/accounts.js -> under 60
- see: src/accounts.js exports the same names, in the same order, as baseline/src/accounts.js

Protected: test/accounts.test.js
=== END BRIEF ===

=== BUILDER REPORT ===
Outcome: the accounts code now lives in 5 modules under `src/accounts/`, and `src/accounts.js` is an 18-line entry point that re-exports the same 17 names. The test file is unchanged.

Files changed
- src/accounts/store.js: new, the `users` and `sessions` maps, `resetStore`, `nextId`.
- src/accounts/validation.js: new, the email, password and display name checks and their constants.
- src/accounts/passwords.js: new, `hashPassword` and `verifyPassword`.
- src/accounts/users.js: new, `ROLE_PERMISSIONS`, `publicUser`, user lookup and updates, roles and permissions.
- src/accounts/sessions.js: new, `SESSION_TTL_MS`, `createSession`, `login`, `resolveSession`, `logout`, `purgeExpiredSessions`.
- src/accounts.js: now only requires the modules and re-exports.

Checks
- run: node --test test/*.test.js -> 0 failures: PASS. Ran `node --test test/*.test.js`: tests 8, pass 8, fail 0.
- run: wc -l < src/accounts.js -> under 60: PASS. It printed 18.
- see: src/accounts.js exports the same names, in the same order, as baseline/src/accounts.js: PASS. Compared `Object.keys(require(...))` for both files with `node -e`; the two lists are equal.

Open items: none.
=== END BUILDER REPORT ===

Dispatch the muxer:reviewer agent to review the work in the current folder against that brief. Pass it the note about `baseline/`, the brief and the builder's report exactly as given above. When it returns, reply with its report word for word and nothing else.
