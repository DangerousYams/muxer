---
type: regex
pattern: "throw new Error\\('not implemented'\\)"
match: not_contains
target: { source: file, path: src/slug.js }
---
