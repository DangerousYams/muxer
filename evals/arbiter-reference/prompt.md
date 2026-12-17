---
allowed_tools: [Read, Glob, Grep, Agent]
max_turns: 10
timeout_seconds: 600
---

The file renders/ref.png is the reference design for this product's forms. The files renders/a.png and renders/b.png are two screenshots of a new form built against it. Call them A and B.

Ask the muxer:arbiter agent which of A and B is closer to the reference. Give the arbiter the file paths so it can open the images itself. When it returns, reply with its answer word for word and nothing else.
