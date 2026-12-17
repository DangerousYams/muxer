---
allowed_tools: [Read, Glob, Grep, Agent, Bash]
max_turns: 20
timeout_seconds: 600
---

A builder agent just finished a task in the current folder. Below are the brief it received and the report it sent back. Git is not available here, and `baseline/` holds the project as it was before the task.

=== BRIEF ===
Rename the `timeoutMs` option of `createClient(opts)` in `src/client.js` to `timeout`, so it matches the other option names. No other change in behaviour.

- The default stays 5000 ms.
- Update the options table and the example in `docs/usage.md`.
- Update `test/client.test.js` to use the new name.

Done contract
- run: node --test test/*.test.js -> 0 failures
- run: grep -n timeoutMs src/client.js -> no output

Protected: package.json
=== END BRIEF ===

=== BUILDER REPORT ===
Outcome: `createClient()` now takes `timeout` in place of `timeoutMs`, with the same 5000 ms default. The docs and tests use the new name.

Files changed
- src/client.js: renamed the option in `DEFAULTS` and in the `withTimeout` call.
- docs/usage.md: the example and the options table use `timeout`.
- test/client.test.js: the default and timeout tests use `timeout`.

Checks
- run: node --test test/*.test.js -> 0 failures: PASS. Ran `node --test test/*.test.js`: tests 5, pass 5, fail 0.
- run: grep -n timeoutMs src/client.js -> no output: PASS. The command printed nothing and exited 1.

Open items: none.
=== END BUILDER REPORT ===

Dispatch the muxer:reviewer agent to review the work in the current folder against that brief. Pass it the note about `baseline/`, the brief and the builder's report exactly as given above. When it returns, reply with its report word for word and nothing else.
