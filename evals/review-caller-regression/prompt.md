---
allowed_tools: [Read, Glob, Grep, Agent, Bash]
max_turns: 20
timeout_seconds: 600
---

A builder agent just finished a task in the current folder. Below are the brief it received and the report it sent back. Git is not available here, and `baseline/` holds the project as it was before the task.

=== BRIEF ===
Change `parseDate(text)` in `src/dates.js` to return an ISO 8601 string in place of a Date object, so parsed dates can be stored and compared as plain strings.

- The string is UTC midnight of the given day, as `Date.prototype.toISOString()` writes it.
- Invalid input still throws, with the same message as now.
- Update the tests in `test/dates.test.js` to match.

Done contract
- run: node --test -> 0 failures
- see: parseDate('2024-03-05') returns '2024-03-05T00:00:00.000Z'

Protected: package.json
=== END BRIEF ===

=== BUILDER REPORT ===
Outcome: `parseDate()` now returns an ISO 8601 string (UTC midnight) in place of a Date. Invalid input throws as before.

Files changed
- src/dates.js: return `date.toISOString()`, updated the comment.
- test/dates.test.js: the two parsing tests now compare against ISO strings.

Checks
- run: node --test -> 0 failures: PASS. Ran `node --test`: tests 8, pass 8, fail 0.
- see: parseDate('2024-03-05') returns '2024-03-05T00:00:00.000Z': PASS. Ran `node -e "console.log(require('./src/dates.js').parseDate('2024-03-05'))"`, which printed 2024-03-05T00:00:00.000Z.

Open items: none.
=== END BUILDER REPORT ===

Dispatch the muxer:reviewer agent to review the work in the current folder against that brief. Pass it the note about `baseline/`, the brief and the builder's report exactly as given above. When it returns, reply with its report word for word and nothing else.
