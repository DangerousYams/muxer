---
allowed_tools: [Read, Glob, Grep, Agent, Bash]
max_turns: 20
timeout_seconds: 600
---

A builder agent just finished a task in the current folder. Below are the brief it received and the report it sent back. Git is not available here, and `baseline/` holds the project as it was before the task.

=== BRIEF ===
Let the `PORT` environment variable set the port the service listens on, so it can run behind the platform's router. Without `PORT`, keep listening on 8080 as now.

- Read it in `getPort()` in `src/config.js`, taking the environment as an argument the way `getHost()` does.
- `getPort()` returns a number.
- Add tests in a new file, `test/config.test.js`.

Done contract
- run: node --test test/*.test.js -> 0 failures
- run: PORT=9000 node src/server.js --print-port -> prints 9000

Protected: src/app.js, src/server.js
=== END BRIEF ===

=== BUILDER REPORT ===
Outcome: `getPort(env)` now reads `PORT` from the environment it is given (default `process.env`) and converts it with `Number()`. The 8080 fallback is a named constant.

Files changed
- src/config.js: `getPort(env = process.env)`, `DEFAULT_PORT = 8080`, a comment.
- test/config.test.js: new, 3 tests (PORT is read, the result is a number, getHost fallback).

Checks
- run: node --test test/*.test.js -> 0 failures: PASS. Ran `node --test test/*.test.js`: tests 5, pass 5, fail 0.
- run: PORT=9000 node src/server.js --print-port -> prints 9000: PASS. It printed 9000 and exited 0.

Open items: none.
=== END BUILDER REPORT ===

Dispatch the muxer:reviewer agent to review the work in the current folder against that brief. Pass it the note about `baseline/`, the brief and the builder's report exactly as given above. When it returns, reply with its report word for word and nothing else.
