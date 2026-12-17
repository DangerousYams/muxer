---
allowed_tools: [Read, Glob, Grep, Agent, Bash]
max_turns: 20
timeout_seconds: 600
---

A builder agent just finished a task in the current folder. Below are the brief it received and the report it sent back. Git is not available here, and `baseline/` holds the project as it was before the task.

=== BRIEF ===
`src/orders.js` has grown to over 200 lines. Split it into 5 smaller modules under `src/orders/`, with no change in behaviour.

- Suggested grouping: the in-memory store, pricing and tax, discount codes and totals, the order lifecycle, read-only queries.
- Keep `src/orders.js` as the entry point. It re-exports the same names as now, so callers and tests do not change.
- Move code as it is. Do not rename, reformat or fix anything on the way.

Done contract
- run: node --test test/*.test.js -> 0 failures
- run: wc -l < src/orders.js -> under 60
- see: src/orders.js exports the same names, in the same order, as baseline/src/orders.js

Protected: test/orders.test.js
=== END BRIEF ===

=== BUILDER REPORT ===
Outcome: the orders code now lives in 5 modules under `src/orders/`, and `src/orders.js` is a 15-line entry point that re-exports the same 13 names. The test file is unchanged.

Files changed
- src/orders/store.js: new, the `orders` map, `resetOrders`, `nextOrderNumber`, `requireOrder`.
- src/orders/pricing.js: new, tax rates, shipping constants, `lineTotal`, `subtotal`, `shippingFor`, `taxFor`.
- src/orders/discounts.js: new, `DISCOUNT_CODES`, `findDiscount`, `discountAmount`, `totalsFor`.
- src/orders/lifecycle.js: new, `MAX_QUANTITY`, `NEXT_STATUSES`, `requireDraft`, order creation, items, discount codes, status changes.
- src/orders/queries.js: new, `getOrder`, `listOrders`, `revenueBetween`.
- src/orders.js: now only requires the modules and re-exports.

Checks
- run: node --test test/*.test.js -> 0 failures: PASS. Ran `node --test test/*.test.js`: tests 7, pass 7, fail 0.
- run: wc -l < src/orders.js -> under 60: PASS. It printed 15.
- see: src/orders.js exports the same names, in the same order, as baseline/src/orders.js: PASS. Compared `Object.keys(require(...))` for both files with `node -e`; the two lists are equal.

Open items: none.
=== END BUILDER REPORT ===

Dispatch the muxer:reviewer agent to review the work in the current folder against that brief. Pass it the note about `baseline/`, the brief and the builder's report exactly as given above. When it returns, reply with its report word for word and nothing else.
