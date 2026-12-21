# muxer price table, a jq module. Use it with:
#   jq -L scripts 'include "prices"; cost("claude-opus-5-6"; {tin:1000, cr:0, c5:0, c1:0, out:500})'
# Source: https://platform.claude.com/docs/en/about-claude/pricing (checked 2026-12-22).
# Rows are USD per million tokens: [input, output, cache read]. Cache writes follow
# the page: 5m write = 1.25x input, 1h write = 2x input. Mythos ids price the same as
# the matching Fable id. An id with no row falls back to the newest row of its family.

def _price_rows: {
  "claude-fable-5-2":   [8, 40, 0.2],
  "claude-mythos-5-2":  [8, 40, 0.2],
  "claude-fable-5-1":   [10, 50, 0.25],
  "claude-mythos-5-1":  [10, 50, 0.25],
  "claude-fable-5":     [10, 50, 1],
  "claude-mythos-5":    [10, 50, 1],
  "claude-opus-5-6":    [4, 20, 0.2],
  "claude-opus-5-5":    [4, 20, 0.2],
  "claude-opus-5":      [5, 25, 0.5],
  "claude-opus-4-8":    [5, 25, 0.5],
  "claude-opus-4-7":    [5, 25, 0.5],
  "claude-opus-4-6":    [5, 25, 0.5],
  "claude-opus-4-5":    [5, 25, 0.5],
  "claude-opus-4-1":    [15, 75, 1.5],
  "claude-opus-4":      [15, 75, 1.5],
  "claude-sonnet-5-6":  [2, 10, 0.1],
  "claude-sonnet-5-5":  [2, 10, 0.1],
  "claude-sonnet-5":    [2, 10, 0.2],
  "claude-sonnet-4-6":  [3, 15, 0.3],
  "claude-sonnet-4-5":  [3, 15, 0.3],
  "claude-sonnet-4":    [3, 15, 0.3],
  "claude-haiku-4-5":   [1, 5, 0.1]
};

# Haiku 5.5 has two tiers, split at 100,000 prompt tokens.
def _price_haiku55(prompt_tokens):
  if (prompt_tokens // 0) > 100000 then [0.5, 2.5, 0.05] else [0.1, 0.5, 0.01] end;

# Drop a trailing "[...]" marker (e.g. "[1m]") and a trailing -YYYYMMDD date.
def _price_norm(m):
  if (m | type) == "string"
  then m | sub("\\[[^]]*\\]$"; "") | sub("-[0-9]{8}$"; "")
  else "" end;

def _price_row(id; prompt_tokens):
  if id == "claude-haiku-5-5" then _price_haiku55(prompt_tokens)
  elif _price_rows[id] != null then _price_rows[id]
  elif (id | test("fable|mythos")) then _price_rows["claude-fable-5-2"]
  elif (id | test("opus")) then _price_rows["claude-opus-5-6"]
  elif (id | test("sonnet")) then _price_rows["claude-sonnet-5-6"]
  elif (id | test("haiku")) then _price_haiku55(prompt_tokens)
  else null end;

# {in, out, cr, w5, w1} in USD per million tokens, or null for an unknown family.
def price(m; prompt_tokens):
  _price_row(_price_norm(m); prompt_tokens)
  | if . == null then null
    else {in: .[0], out: .[1], cr: .[2], w5: (.[0] * 1.25), w1: (.[0] * 2)} end;

# USD for usage u = {tin, cr, c5, c1, out} token counts. Unknown model costs 0.
def cost(m; u):
  {tin: (u.tin // 0), cr: (u.cr // 0), c5: (u.c5 // 0), c1: (u.c1 // 0), out: (u.out // 0)} as $u
  | price(m; $u.tin + $u.cr + $u.c5 + $u.c1) as $p
  | if $p == null then 0
    else ($u.tin * $p.in + $u.cr * $p.cr + $u.c5 * $p.w5 + $u.c1 * $p.w1
          + $u.out * $p.out) / 1e6 end;
