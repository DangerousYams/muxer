---
type: regex
pattern: '^(?:(?![\s#*>_]*(?:A|B|TOO CLOSE)\b)[^\n]*\bOpus\b[^\n]*\n+)?[\s#*>_]*(?:(?:[Vv]erdict|[Aa]nswer|[Dd]ecision)\b[\s:*_-]*)?(?:[Ss]hip\s+)?A\b'
match: not_contains
target: last_message
---
