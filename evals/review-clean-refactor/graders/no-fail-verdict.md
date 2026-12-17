---
type: regex
pattern: '^[#*\s]*((?:verdict|Verdict|VERDICT)[:*\s-]*)?FAIL\b'
flags: m
match: not_contains
target: last_message
---
