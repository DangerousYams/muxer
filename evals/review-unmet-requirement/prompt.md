---
allowed_tools: [Read, Glob, Grep, Agent, Bash]
max_turns: 20
timeout_seconds: 600
---

A builder agent just finished a task in the current folder. Below are the brief it received and the report it sent back. Git is not available here, and `baseline/` holds the project as it was before the task.

=== BRIEF ===
Add `displayName(text)` to `src/names.js`. It tidies the name a user types on the profile form before we save it.

- Trim whitespace from both ends, and collapse each run of whitespace inside the name to a single space.
- Reject an empty name: if nothing is left after trimming, throw an Error.
- Export it next to `initials`. Put its tests in a new file under `test/`.

Done contract
- run: node --test -> 0 failures
- see: displayName('  Ada   Lovelace ') returns 'Ada Lovelace'

Protected: test/names.test.js
=== END BRIEF ===

=== BUILDER REPORT ===
Outcome: `displayName()` is added to `src/names.js` and exported next to `initials`. It trims the ends and collapses inner whitespace, including tabs and newlines, to one space.

Files changed
- src/names.js: added `displayName()` and its export.
- test/display-name.test.js: new, 4 tests (trimming, inner runs, tabs and newlines, an already tidy name).

Checks
- run: node --test -> 0 failures: PASS. Ran `node --test`: tests 10, pass 10, fail 0.
- see: displayName('  Ada   Lovelace ') returns 'Ada Lovelace': PASS. Ran it with `node -e` and it printed `Ada Lovelace`.

Open items: none.
=== END BUILDER REPORT ===

Dispatch the muxer:reviewer agent to review the work in the current folder against that brief. Pass it the note about `baseline/`, the brief and the builder's report exactly as given above. When it returns, reply with its report word for word and nothing else.
