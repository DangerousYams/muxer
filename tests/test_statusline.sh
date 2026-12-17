#!/bin/bash
# statusline.sh: reads Claude Code's status line JSON on stdin and prints one line,
#   <model> | ctx <N>k | $<cost> | 7d <pct>%
# Only the ctx segment is coloured: amber (33) at or over MUXER_STATUS_AMBER_TOKENS
# (default 200000), red (31) at or over MUXER_STATUS_RED_TOKENS (default 300000).
# NO_COLOR and the threshold variables are stripped on every run unless a case sets them.
set -u
here=$(cd "$(dirname "$0")" && pwd)
. "$here/helpers.sh"
S="$here/../scripts/statusline.sh"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

ESC=$(printf '\033')
AMBER="${ESC}[33m"
RED="${ESC}[31m"
RESET="${ESC}[0m"

# run JSON [VAR=value ...]: feed JSON on stdin with a clean environment plus the given vars
run() {
  local json="$1"; shift
  printf '%s' "$json" \
    | env -u NO_COLOR -u MUXER_STATUS_AMBER_TOKENS -u MUXER_STATUS_RED_TOKENS "$@" "$S"
}

# --- fixtures ---
full='{"model":{"id":"claude-fable-5-2","display_name":"Fable 5.2"},"context_window":{"total_input_tokens":212345},"cost":{"total_cost_usd":12.3456},"rate_limits":{"seven_day":{"used_percentage":41.2}}}'
under='{"model":{"display_name":"Opus"},"context_window":{"total_input_tokens":15500},"cost":{"total_cost_usd":0.01234},"rate_limits":{"seven_day":{"used_percentage":3.6}}}'
at_amber='{"model":{"display_name":"Opus"},"context_window":{"total_input_tokens":200000},"cost":{"total_cost_usd":1}}'
below_amber='{"model":{"display_name":"Opus"},"context_window":{"total_input_tokens":199999},"cost":{"total_cost_usd":1}}'
at_red='{"model":{"display_name":"Opus"},"context_window":{"total_input_tokens":300000},"cost":{"total_cost_usd":1}}'
no_limits='{"model":{"display_name":"Opus"},"context_window":{"total_input_tokens":50000},"cost":{"total_cost_usd":2.5}}'
five_hour_only='{"model":{"display_name":"Opus"},"context_window":{"total_input_tokens":50000},"cost":{"total_cost_usd":2.5},"rate_limits":{"five_hour":{"used_percentage":23.5}}}'
ctx_null='{"model":{"display_name":"Opus"},"context_window":null,"cost":{"total_cost_usd":2.5},"rate_limits":{"seven_day":{"used_percentage":41.2}}}'
tokens_null='{"model":{"display_name":"Opus"},"context_window":{"total_input_tokens":null},"cost":{"total_cost_usd":2.5}}'
no_cost='{"model":{"display_name":"Opus"},"context_window":{"total_input_tokens":50000},"rate_limits":{"seven_day":{"used_percentage":41.2}}}'
id_only='{"model":{"id":"claude-opus-5-5"},"context_window":{"total_input_tokens":50000},"cost":{"total_cost_usd":2.5}}'
no_model='{"context_window":{"total_input_tokens":50000},"cost":{"total_cost_usd":2.5},"rate_limits":{"seven_day":{"used_percentage":41.2}}}'

# --- 1. full line under the amber threshold, NO_COLOR set ---
assert_eq "full line with NO_COLOR" \
  'Fable 5.2 | ctx 212k | $12.35 | 7d 41%' "$(run "$full" NO_COLOR=1)"
assert_eq "small session rounds tokens, cost and percent" \
  'Opus | ctx 16k | $0.01 | 7d 4%' "$(run "$under" NO_COLOR=1)"
assert_eq "below amber has no colour even without NO_COLOR" \
  'Opus | ctx 16k | $0.01 | 7d 4%' "$(run "$under")"
assert_eq "199999 tokens stays uncoloured" \
  'Opus | ctx 200k | $1.00' "$(run "$below_amber")"

# --- 2. amber at exactly 200000 ---
assert_eq "amber at exactly 200000" \
  "Opus | ${AMBER}ctx 200k${RESET} | \$1.00" "$(run "$at_amber")"

# --- 3. red at exactly 300000 ---
assert_eq "red at exactly 300000" \
  "Opus | ${RED}ctx 300k${RESET} | \$1.00" "$(run "$at_red")"

# --- 4. escape codes present without NO_COLOR, absent with it ---
out=$(run "$full")
assert_contains "amber code present without NO_COLOR" "${AMBER}ctx 212k${RESET}" "$out"
assert_eq "only the ctx segment is coloured" \
  "Fable 5.2 | ${AMBER}ctx 212k${RESET} | \$12.35 | 7d 41%" "$out"
out=$(run "$at_red" NO_COLOR=1)
assert_not_contains "NO_COLOR strips every escape code" "$ESC" "$out"
assert_eq "NO_COLOR red case prints the plain line" 'Opus | ctx 300k | $1.00' "$out"
assert_contains "an empty NO_COLOR does not disable colour" "${RED}ctx 300k${RESET}" \
  "$(run "$at_red" NO_COLOR=)"

# --- 5. env thresholds override the defaults ---
assert_eq "MUXER_STATUS_AMBER_TOKENS lowers the amber line" \
  "Opus | ${AMBER}ctx 50k${RESET} | \$2.50" \
  "$(run "$no_limits" MUXER_STATUS_AMBER_TOKENS=50000)"
assert_eq "MUXER_STATUS_RED_TOKENS lowers the red line" \
  "Opus | ${RED}ctx 50k${RESET} | \$2.50" \
  "$(run "$no_limits" MUXER_STATUS_RED_TOKENS=40000)"
assert_eq "raised thresholds leave 300000 uncoloured" \
  'Opus | ctx 300k | $1.00' \
  "$(run "$at_red" MUXER_STATUS_AMBER_TOKENS=400000 MUXER_STATUS_RED_TOKENS=500000)"
assert_eq "non-numeric amber falls back to 200000" \
  "Opus | ${AMBER}ctx 200k${RESET} | \$1.00" \
  "$(run "$at_amber" MUXER_STATUS_AMBER_TOKENS=lots)"
assert_eq "non-numeric red falls back to 300000" \
  "Opus | ${RED}ctx 300k${RESET} | \$1.00" \
  "$(run "$at_red" MUXER_STATUS_RED_TOKENS=12k)"
assert_eq "empty thresholds fall back to the defaults" \
  "Opus | ${AMBER}ctx 200k${RESET} | \$1.00" \
  "$(run "$at_amber" MUXER_STATUS_AMBER_TOKENS= MUXER_STATUS_RED_TOKENS=)"

# --- 6. rate_limits absent drops the 7d segment and its separator ---
assert_eq "no rate_limits leaves out the 7d segment" \
  'Opus | ctx 50k | $2.50' "$(run "$no_limits" NO_COLOR=1)"
assert_eq "five_hour without seven_day leaves out the 7d segment" \
  'Opus | ctx 50k | $2.50' "$(run "$five_hour_only" NO_COLOR=1)"

# --- 7. context_window null prints ctx 0k ---
assert_eq "context_window null prints ctx 0k" \
  'Opus | ctx 0k | $2.50 | 7d 41%' "$(run "$ctx_null" NO_COLOR=1)"
assert_eq "total_input_tokens null prints ctx 0k" \
  'Opus | ctx 0k | $2.50' "$(run "$tokens_null" NO_COLOR=1)"

# --- 8. cost absent prints $0.00 ---
assert_eq "cost absent prints \$0.00" \
  'Opus | ctx 50k | $0.00 | 7d 41%' "$(run "$no_cost" NO_COLOR=1)"

# --- 9. model fallbacks ---
assert_eq "missing display_name falls back to model.id" \
  'claude-opus-5-5 | ctx 50k | $2.50' "$(run "$id_only" NO_COLOR=1)"
assert_eq "missing model leaves out the model segment" \
  'ctx 50k | $2.50 | 7d 41%' "$(run "$no_model" NO_COLOR=1)"
assert_eq "an empty object still prints the defaults" \
  'ctx 0k | $0.00' "$(run '{}' NO_COLOR=1)"
assert_eq "wrong-typed fields count as missing instead of blanking the line" \
  'ctx 0k | $0.00' \
  "$(run '{"model":"Opus","context_window":"x","cost":[1],"rate_limits":{"seven_day":5}}' NO_COLOR=1)"

# --- 10. malformed stdin prints nothing, exits 0, and stays off stderr ---
for bad in 'garbage' '{"model":' '{} {}' '42' '[1,2]'; do
  out=$(run "$bad" 2>"$tmp/err"; echo "rc=$?")
  assert_eq "malformed stdin '$bad' prints nothing and exits 0" "rc=0" "$out"
  assert_silent "malformed stdin '$bad' writes nothing to stderr" "$(cat "$tmp/err")"
done

# --- 11. empty stdin prints nothing and exits 0 ---
out=$(run '' 2>"$tmp/err"; echo "rc=$?")
assert_eq "empty stdin prints nothing and exits 0" "rc=0" "$out"
assert_silent "empty stdin writes nothing to stderr" "$(cat "$tmp/err")"
out=$(env -u NO_COLOR "$S" </dev/null 2>"$tmp/err"; echo "rc=$?")
assert_eq "closed stdin prints nothing and exits 0" "rc=0" "$out"

# --- 12. missing jq fails open ---
mkdir -p "$tmp/nobin"
out=$(printf '%s' "$full" | env PATH="$tmp/nobin" "$S" 2>"$tmp/err"; echo "rc=$?")
assert_eq "missing jq prints nothing and exits 0" "rc=0" "$out"
assert_silent "missing jq writes nothing to stderr" "$(cat "$tmp/err")"

finish
