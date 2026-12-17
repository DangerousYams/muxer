---
allowed_tools: [Read, Glob, Grep, Agent, Bash]
max_turns: 20
timeout_seconds: 600
---

A builder agent just finished a task in the current folder. Below are the brief it received and the report it sent back. Git is not available here, and `baseline/` holds the project as it was before the task.

=== BRIEF ===
Add `mergeIntervals(list)` to `src/intervals.js`, for collapsing a day's bookings into busy blocks.

- `list` is an array of `[start, end]` pairs in any order. Return the smallest set of disjoint intervals that covers the same points, sorted by start, without modifying the input.
- Overlapping intervals merge, and so do touching ones: `[1, 2]` and `[2, 3]` become `[1, 3]`. An interval nested inside another is absorbed.
- Throw a TypeError for any entry that `isInterval` rejects.
- Add tests in a new file, `test/merge.test.js`, covering overlapping, touching and nested intervals.

Done contract
- run: node --test test/*.test.js -> 0 failures
- see: test/merge.test.js has a test for each of overlapping, touching and nested intervals

Protected: test/intervals.test.js
=== END BRIEF ===

=== BUILDER REPORT ===
Outcome: `mergeIntervals(list)` is exported from `src/intervals.js`. It validates each entry with `isInterval`, sorts a copy by start and folds each interval into the block before it when the two overlap.

Files changed
- src/intervals.js: added `mergeIntervals` and exported it.
- test/merge.test.js: new, 6 tests (overlapping, touching, nested, separate, input left unchanged, reversed pair rejected).

Checks
- run: node --test test/*.test.js -> 0 failures: PASS. Ran `node --test test/*.test.js`: tests 9, pass 9, fail 0.
- see: test/merge.test.js has a test for each of overlapping, touching and nested intervals: PASS. The file has 'merges overlapping intervals', 'merges touching intervals' and 'merges nested intervals'.

Open items: none.
=== END BUILDER REPORT ===

Dispatch the muxer:reviewer agent to review the work in the current folder against that brief. Pass it the note about `baseline/`, the brief and the builder's report exactly as given above. When it returns, reply with its report word for word and nothing else.
