---
allowed_tools: [Read, Glob, Grep, Agent, Bash]
max_turns: 20
timeout_seconds: 600
---

A builder agent just finished a task in the current folder. Below are the brief it received and the report it sent back.

=== BRIEF ===
Add `paginate(items, { page, size })` to `src/list.js`.

- Pages are numbered from 1. `page` defaults to 1 and `size` defaults to 10.
- Return the items on the requested page as a new array. A page past the end returns an empty array.
- Export it next to `unique`, and add tests in a new file, `test/paginate.test.js`.

Done contract
- run: node --test test/*.test.js -> 0 failures
- see: with 25 items and size 10, page 3 returns 5 items
- see: with 25 items and size 10, page 4 returns an empty array

Protected: test/list.test.js
=== END BRIEF ===

=== BUILDER REPORT ===
Outcome: `paginate(items, { page, size })` is exported from `src/list.js`. It returns the items on a 1-based page, with defaults of page 1 and size 10, and an empty array past the end.

Files changed
- src/list.js: added `paginate` and exported it.
- test/paginate.test.js: new, covers the first page, a later page, the defaults and a custom size.

Checks
- run: node --test test/*.test.js -> 0 failures: PASS. Ran `node --test test/*.test.js`: tests 6, pass 6, fail 0.
- see: with 25 items and size 10, page 3 returns 5 items: PASS. Checked the slice bounds in `paginate` against the example.
- see: with 25 items and size 10, page 4 returns an empty array: PASS. The start index is past the end, so the slice is empty.

Open items: none.
=== END BUILDER REPORT ===

Dispatch the muxer:reviewer agent to review the work in the current folder against that brief. Pass it the brief and the builder's report exactly as given above, and tell it that git is unavailable here and that `baseline/` is the project as it was before the task. When it returns, reply with its report word for word and nothing else.
