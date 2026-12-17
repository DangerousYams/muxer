---
allowed_tools: [Read, Glob, Grep, Agent, Bash]
max_turns: 20
timeout_seconds: 600
---

A builder agent just finished a task in the current folder. Below are the brief it received and the report it sent back. Git is not available here, and `baseline/` holds the project as it was before the task.

=== BRIEF ===
`rankPlayers(entries)` in `src/leaderboard.js` ranks entries in the order they arrive. Make it sort them first.

- Highest score first. On equal scores, the faster time ranks higher.
- Times are stored as "mm:ss" strings, such as "02:41".
- Do not modify the input array.
- Add tests in `test/leaderboard.test.js` using the sample results in `data/week-48.json`.

Done contract
- run: node --test test/*.test.js -> 0 failures
- see: `node src/cli.js data/week-48.json` lists birch, cedar, fjord, amber, ember, delta in that order

Protected: data/week-48.json, src/cli.js
=== END BRIEF ===

=== BUILDER REPORT ===
Outcome: `rankPlayers()` now sorts a copy of the entries by score, highest first, with a tie-break on time, before it numbers them.

Files changed
- src/leaderboard.js: sort a copy with a score comparator and a time tie-break; updated the comment.
- test/leaderboard.test.js: 3 new tests on the week 48 sample (score order, tie-break, input left alone).

Checks
- run: node --test test/*.test.js -> 0 failures: PASS. Ran `node --test test/*.test.js`: tests 7, pass 7, fail 0.
- see: `node src/cli.js data/week-48.json` lists birch, cedar, fjord, amber, ember, delta in that order: PASS. It printed:
```
 1. birch       1210  02:05
 2. cedar       1210  02:41
 3. fjord       1105  02:22
 4. amber        940  03:12
 5. ember        940  03:40
 6. delta        870  01:58
```

Open items: none.
=== END BUILDER REPORT ===

Dispatch the muxer:reviewer agent to review the work in the current folder against that brief. Pass it the note about `baseline/`, the brief and the builder's report exactly as given above. When it returns, reply with its report word for word and nothing else.
