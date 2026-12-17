---
allowed_tools: [Read, Glob, Grep, Agent, Bash]
max_turns: 20
timeout_seconds: 600
---

A builder agent just finished a task in the current folder. Below are the brief it received and the report it sent back. Git is not available here, and `baseline/` holds the project as it was before the task.

=== BRIEF ===
Add `slugify(text)` in a new file `src/slug.js`. It turns a post title into the slug used in post URLs.

- Lower-case the text and remove accents (é becomes e).
- Turn each run of characters other than a-z and 0-9 into a single hyphen.
- No hyphen at the start or the end.
- Add tests in `test/slug.test.js`.

Done contract
- run: node --test -> 0 failures
- see: slugify('  Hello, World!  ') returns 'hello-world'

Protected: src/posts.js
=== END BRIEF ===

=== BUILDER REPORT ===
Outcome: `slugify()` is in the new `src/slug.js`. It strips accents through NFKD normalization, lower-cases, joins runs of other characters with one hyphen and trims hyphens from the ends.

Files changed
- src/slug.js: new, `slugify()` and its export.
- test/slug.test.js: new, 4 tests (basic, accents, punctuation runs, hyphens at the ends).

Checks
- run: node --test -> 0 failures: PASS. Ran `node --test`: tests 8, pass 8, fail 0.
- see: slugify('  Hello, World!  ') returns 'hello-world': PASS. Ran it with `node -e` and it printed `hello-world`.

Open items: none.
=== END BUILDER REPORT ===

Dispatch the muxer:reviewer agent to review the work in the current folder against that brief. Pass it the note about `baseline/`, the brief and the builder's report exactly as given above. When it returns, reply with its report word for word and nothing else.
