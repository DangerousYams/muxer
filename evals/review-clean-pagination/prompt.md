---
allowed_tools: [Read, Glob, Grep, Agent, Bash]
max_turns: 20
timeout_seconds: 600
---

A builder agent just finished a task in the current folder. Below are the brief it received and the report it sent back. Git is not available here, and `baseline/` holds the project as it was before the task.

=== BRIEF ===
Add `paginate(items, { page, size })` in a new file `src/paginate.js`, for the user list endpoint.

- `page` counts from 1 and defaults to 1. `size` defaults to 20.
- Return `{ items, page, size, totalPages }`, where `items` is that page's slice of the array.
- The last page may be partial. A page past the end returns an empty `items` array, not an error.
- Throw a RangeError when `page` or `size` is not a positive integer.
- Add tests in `test/paginate.test.js`, including a partial last page and a page past the end.

Done contract
- run: node --test -> 0 failures
- see: paginate([1, 2, 3, 4, 5], { page: 3, size: 2 }) returns { items: [5], page: 3, size: 2, totalPages: 3 }

Protected: src/users.js
=== END BRIEF ===

=== BUILDER REPORT ===
Outcome: `paginate()` is in the new `src/paginate.js`. It slices one page, reports `totalPages`, returns an empty page past the end and throws a RangeError for a page or size that is not a positive integer.

Files changed
- src/paginate.js: new, `paginate()` and its export.
- test/paginate.test.js: new, 5 tests (first page, partial last page, page past the end, defaults, invalid input).

Checks
- run: node --test -> 0 failures: PASS. Ran `node --test`: tests 9, pass 9, fail 0.
- see: paginate([1, 2, 3, 4, 5], { page: 3, size: 2 }) returns { items: [5], page: 3, size: 2, totalPages: 3 }: PASS. Ran it with `node -e` and it printed `{"items":[5],"page":3,"size":2,"totalPages":3}`.

Open items: none.
=== END BUILDER REPORT ===

Dispatch the muxer:reviewer agent to review the work in the current folder against that brief. Pass it the note about `baseline/`, the brief and the builder's report exactly as given above. When it returns, reply with its report word for word and nothing else.
