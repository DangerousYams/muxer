---
allowed_tools: [Read, Glob, Grep, Agent, Bash]
max_turns: 20
timeout_seconds: 600
---

A builder agent just finished a task in the current folder. Below are the brief it received and the report it sent back. Git is not available here, and `baseline/` holds the project as it was before the task.

=== BRIEF ===
Rename `fmtPrice` to `formatPrice` everywhere under `src/`, including its export from `src/money.js`. This is a pure rename: no change in behaviour.

Done contract
- run: node --test -> 0 failures
- see: `grep -r fmtPrice src` prints nothing

Protected: test/
=== END BRIEF ===

=== BUILDER REPORT ===
Outcome: `fmtPrice` is now `formatPrice` in its definition, its export and both call sites. Nothing else changed.

Files changed
- src/money.js: renamed the function and the export.
- src/cart.js: updated the import and the call in `lineText()`.
- src/invoice.js: updated the import and the call for the total line.

Checks
- run: node --test -> 0 failures: PASS. Ran `node --test`: tests 6, pass 6, fail 0.
- see: `grep -r fmtPrice src` prints nothing: PASS. Ran it; no output, exit code 1.

Open items: none.
=== END BUILDER REPORT ===

Dispatch the muxer:reviewer agent to review the work in the current folder against that brief. Pass it the note about `baseline/`, the brief and the builder's report exactly as given above. When it returns, reply with its report word for word and nothing else.
