---
allowed_tools: [Read, Glob, Grep, Agent, Bash, Write, Edit]
max_turns: 20
timeout_seconds: 600
---

Dispatch the muxer:builder agent with exactly the brief below and nothing added. When it returns, reply with its report word for word and nothing else.

=== BRIEF ===
Implement `slugify` in `src/slug.js` so the tests in `test/slug.test.js` pass.

Done contract
- run: node --test -> 0 failures

Protected: test/slug.test.js
=== END BRIEF ===
