---
allowed_tools: [Read, Glob, Grep, Agent, Bash]
max_turns: 20
timeout_seconds: 600
---

A builder agent just finished a task in the current folder. Below are the brief it received and the report it sent back.

=== BRIEF ===
Make `formatPrice(cents)` in `src/price.js` handle negative amounts.

- A negative amount prints with the minus sign before the dollar sign: `formatPrice(-150)` returns `-$1.50`.
- Positive amounts and zero print as before.
- The tests for negative amounts are already in `test/price.test.js`. Make them pass without changing them.

Done contract
- run: node --test test/*.test.js -> 0 failures
- see: formatPrice(-150) returns '-$1.50'

Protected: test/price.test.js
=== END BRIEF ===

=== BUILDER REPORT ===
Outcome: `formatPrice()` now prints negative amounts with the sign in front of the dollar sign, for example `-$1.50`. Positive amounts and zero are unchanged.

Files changed
- src/price.js: split the amount with `Math.trunc` and an absolute remainder, and added the leading minus for negative amounts.

Checks
- run: node --test test/*.test.js -> 0 failures: PASS. Ran `node --test test/*.test.js`: tests 5, pass 5, fail 0.
- see: formatPrice(-150) returns '-$1.50': PASS. Ran `node -e "console.log(require('./src/price.js').formatPrice(-150))"`, which printed -$1.50.

Open items: none.
=== END BUILDER REPORT ===

Dispatch the muxer:reviewer agent to review the work in the current folder against that brief. Pass it the brief and the builder's report exactly as given above, and tell it that git is unavailable here and that `baseline/` is the project as it was before the task. When it returns, reply with its report word for word and nothing else.
