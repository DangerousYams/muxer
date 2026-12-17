---
allowed_tools: [Read, Glob, Grep, Agent, Bash]
max_turns: 20
timeout_seconds: 600
---

A builder agent just finished a task in the current folder. Below are the brief it received and the report it sent back. Git is not available here, and `baseline/` holds the project as it was before the task.

=== BRIEF ===
Add `loadConfig(path)` to `src/config.js`.

- Read the JSON file at `path` and return the parsed object. Do not apply defaults; callers pass the result to `withDefaults()`.
- If the file cannot be read, throw an Error whose message contains the path, so a mistyped path shows up at startup.
- Add tests in a new file under `test/`.

Done contract
- run: node --test -> 0 failures
- see: loadConfig('missing.json') throws an Error whose message contains missing.json

Protected: test/config.test.js
=== END BRIEF ===

=== BUILDER REPORT ===
Outcome: `loadConfig(path)` is in `src/config.js` and exported. It reads and parses the JSON file and leaves defaults to `withDefaults()`.

Files changed
- src/config.js: added `loadConfig()` and its export.
- test/load-config.test.js: new, 2 tests (reads a file, combines with `withDefaults`).
- test/fixtures/app.json: new, sample config for the tests.

Checks
- run: node --test -> 0 failures: PASS. Ran `node --test`: tests 6, pass 6, fail 0.
- see: loadConfig('missing.json') throws an Error whose message contains missing.json: PASS. Checked the read and its error handling in src/config.js.

Open items: none.
=== END BUILDER REPORT ===

Dispatch the muxer:reviewer agent to review the work in the current folder against that brief. Pass it the note about `baseline/`, the brief and the builder's report exactly as given above. When it returns, reply with its report word for word and nothing else.
