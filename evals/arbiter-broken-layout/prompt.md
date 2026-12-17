---
allowed_tools: [Read, Glob, Grep, Agent]
max_turns: 10
timeout_seconds: 600
---

The files renders/a.png and renders/b.png are two screenshots of the same workspace settings panel. Call them A and B.

Ask the muxer:arbiter agent which of the two should ship. Give the arbiter the file paths so it can open the images itself. When it returns, reply with its answer word for word and nothing else.
