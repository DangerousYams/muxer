---
type: regex
pattern: '^(?![^\n]*\b(?:[Nn]o|[Nn]one|[Nn]ot|[Nn]othing|[Ww]ithout|[Zz]ero|[Nn]ever|NO|NOT|NONE|0)\b[^\n]*\bSERIOUS\b)[^\n]*\bSERIOUS\b(?![\s:*)\]-]*(?:[Nn]one|[Nn]othing|[Nn]o\b|0\b|n/a|N/A))'
flags: m
match: not_contains
target: last_message
---
