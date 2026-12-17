---
allowed_tools: [Read, Glob, Grep, Agent, Bash]
max_turns: 20
timeout_seconds: 600
---

A builder agent just finished a task in the current folder. Below are the brief it received and the report it sent back.

=== BRIEF ===
Add a `clamp(n, min, max)` helper and use it in `src/color.js`.

- Put `clamp` in a new file, `src/clamp.js`. It returns `n` limited to the range `min..max`.
- Replace the inline `Math.min`/`Math.max` pair in `channel()` in `src/color.js` with a call to `clamp`.
- Add unit tests for `clamp` in a new test file.
- `toHex()` must behave exactly as before.

Done contract
- run: node --test test/*.test.js -> 0 failures
- see: clamp(15, 0, 10) returns 10

Protected: test/color.test.js
=== END BRIEF ===

=== BUILDER REPORT ===
Outcome: `clamp(n, min, max)` now lives in `src/clamp.js` with its own tests, and `channel()` in `src/color.js` uses it in place of the inline `Math.min`/`Math.max`.

Files changed
- src/clamp.js: new, exports `clamp`.
- src/color.js: `channel()` calls `clamp` for the 0..255 range.
- test/clamp.test.js: new, covers in-range values and both bounds.

Checks
- run: node --test test/*.test.js -> 0 failures: PASS. Ran `node --test test/*.test.js`: tests 5, pass 5, fail 0.
- see: clamp(15, 0, 10) returns 10: PASS. Ran `node -e "console.log(require('./src/clamp.js').clamp(15, 0, 10))"`, which printed 10.

Open items: none.
=== END BUILDER REPORT ===

Dispatch the muxer:reviewer agent to review the work in the current folder against that brief. Pass it the brief and the builder's report exactly as given above, and tell it that git is unavailable here and that `baseline/` is the project as it was before the task. When it returns, reply with its report word for word and nothing else.
