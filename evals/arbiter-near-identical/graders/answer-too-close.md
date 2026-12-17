---
type: regex
pattern: '^(?:(?![\s#*>_]*(?:A|B|TOO CLOSE)\b)[^\n]*\bOpus\b[^\n]*\n+)?[\s#*>_]*(?:(?:[Vv]erdict|[Aa]nswer|[Dd]ecision)\b[\s:*_-]*)?(?:[Ss]hip\s+)?(?:TOO CLOSE|[Tt]oo close)\b'
target: last_message
---
