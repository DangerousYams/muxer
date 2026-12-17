#!/bin/bash
# report-cost.sh: baseline records totals silently; report mode prints this stretch's
# spend vs the all-main-model counterfactual, but only once savings clear a threshold.
# HOME is overridden to a throwaway dir on EVERY invocation so the real ~/.cache/muxer
# is never read or written, and MUXER_REPORT* are stripped unless a case sets them.
#
# Prices come from scripts/prices.jq, per row at the row's own model id. Rows used
# here, USD per 1M tokens as in / out / cache read (5m write = 1.25x in, 1h = 2x in):
#   claude-fable-5 10/50/1      claude-fable-5-2 and claude-mythos-5-2 8/40/0.2
#   claude-opus-4-8 5/25/0.5    claude-opus-5-5 4/20/0.2
#   claude-sonnet-5-5 2/10/0.1  claude-haiku-4-5 1/5/0.1
#   claude-haiku-5-5 0.1/0.5/0.01 up to 100,000 prompt tokens, 0.5/2.5/0.05 above
# Cases 1-13 use the older ids, whose rows equal the old flat family table, so their
# figures did not change. Cases 14-20 use ids where the new table differs. The
# fixtures are chosen so every figure is hand-checkable:
#   main transcript  = fable 1000/1000            -> $0.06
#   subagent (big)   = haiku 100000/100000        -> $0.60  (at fable rates $6.00)
#   actual $0.66, all-fable counterfactual $6.06, saved $5.40 (89%).
set -u
here=$(cd "$(dirname "$0")" && pwd)
. "$here/helpers.sh"
S="$here/../scripts/report-cost.sh"

# The script keeps its state in ${MUXER_CACHE_DIR:-$HOME/.cache/muxer} and names the
# hand-off file after $CLAUDE_PROJECT_DIR, so a value from the caller's shell must not
# leak into any case. Cases that need one set it on their own command line.
unset MUXER_CACHE_DIR CLAUDE_PROJECT_DIR MUXER_NUDGES MUXER_CONTEXT \
  MUXER_CONTEXT_WARN_TOKENS MUXER_CONTEXT_STEP_TOKENS

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

home="$tmp/home"; mkdir -p "$home"
statedir="$home/.cache/muxer"; mkdir -p "$statedir"

# --- fixtures (jq -nc per line, one row = one assistant turn with usage) ---
main_row() { # file
  jq -nc '{type:"assistant",message:{id:"m1",model:"claude-fable-5",usage:{input_tokens:1000,output_tokens:1000}}}' > "$1"
}
sub_dir() { printf '%s/subagents' "${1%.jsonl}"; }   # transcript -> its subagent dir

# big: main + one haiku delegation (100k/100k)
main_row "$tmp/big.jsonl"
mkdir -p "$(sub_dir "$tmp/big.jsonl")"
jq -nc '{type:"assistant",message:{id:"a1",model:"claude-haiku-4-5",usage:{input_tokens:100000,output_tokens:100000}}}' \
  > "$(sub_dir "$tmp/big.jsonl")/agent-001.jsonl"

# solo: main only, no subagents dir at all (zero delegations)
main_row "$tmp/solo.jsonl"

# small: main + a tiny haiku delegation (1k/1k) -> actual $0.066, counter $0.12
main_row "$tmp/small.jsonl"
mkdir -p "$(sub_dir "$tmp/small.jsonl")"
jq -nc '{type:"assistant",message:{id:"a1",model:"claude-haiku-4-5",usage:{input_tokens:1000,output_tokens:1000}}}' \
  > "$(sub_dir "$tmp/small.jsonl")/agent-001.jsonl"

# dedup: same id twice, a huge first row then the normal one; last row must win
main_row "$tmp/dedup.jsonl"
mkdir -p "$(sub_dir "$tmp/dedup.jsonl")"
{
  jq -nc '{type:"assistant",message:{id:"a1",model:"claude-haiku-4-5",usage:{input_tokens:999999,output_tokens:999999}}}'
  jq -nc '{type:"assistant",message:{id:"a1",model:"claude-haiku-4-5",usage:{input_tokens:100000,output_tokens:100000}}}'
} > "$(sub_dir "$tmp/dedup.jsonl")/agent-001.jsonl"

# cache: big delegation plus a cache-read-only row (+$0.10 actual)
main_row "$tmp/cache.jsonl"
mkdir -p "$(sub_dir "$tmp/cache.jsonl")"
{
  jq -nc '{type:"assistant",message:{id:"a1",model:"claude-haiku-4-5",usage:{input_tokens:100000,output_tokens:100000}}}'
  jq -nc '{type:"assistant",message:{id:"a2",model:"claude-haiku-4-5",usage:{input_tokens:0,output_tokens:0,cache_read_input_tokens:1000000}}}'
} > "$(sub_dir "$tmp/cache.jsonl")/agent-001.jsonl"

hookinput() { printf '{"session_id":"%s","transcript_path":"%s"}' "$1" "$2"; }
base()   { hookinput "$1" "$2" | env -u MUXER_REPORT -u MUXER_REPORT_MIN_USD HOME="$home" "$S" baseline; }
report() { hookinput "$1" "$2" | env -u MUXER_REPORT -u MUXER_REPORT_MIN_USD HOME="$home" "$S"; }
zero()   { jq -n '{v:2,a:0,c:0,fable:0,opus:0,sonnet:0,haiku:0}' > "$statedir/$1.json"; }

# switch: the main loop starts on opus and moves to fable, with one haiku delegation
# (100k/100k) under each. Ids are chosen so the EARLIER main row sorts last by id, and
# both subagent files come after the main transcript in input order, so only the
# timestamps say which delegation ran under which main model.
#   opus main $0.03 + haiku $0.60 (at opus rates $3.00)
#   fable main $0.06 + haiku $0.60 (at fable rates $6.00)
#   actual $1.29, counterfactual $9.09, saved $7.80 (86%).
{
  jq -nc '{type:"assistant",timestamp:"2026-01-01T00:00:01Z",message:{id:"z-first",model:"claude-opus-4-8",usage:{input_tokens:1000,output_tokens:1000}}}'
  jq -nc '{type:"assistant",timestamp:"2026-01-01T00:00:03Z",message:{id:"a-second",model:"claude-fable-5",usage:{input_tokens:1000,output_tokens:1000}}}'
} > "$tmp/switch.jsonl"
mkdir -p "$(sub_dir "$tmp/switch.jsonl")"
jq -nc '{type:"assistant",timestamp:"2026-01-01T00:00:02Z",message:{id:"s1",model:"claude-haiku-4-5",usage:{input_tokens:100000,output_tokens:100000}}}' \
  > "$(sub_dir "$tmp/switch.jsonl")/agent-001.jsonl"
jq -nc '{type:"assistant",timestamp:"2026-01-01T00:00:04Z",message:{id:"s2",model:"claude-haiku-4-5",usage:{input_tokens:100000,output_tokens:100000}}}' \
  > "$(sub_dir "$tmp/switch.jsonl")/agent-002.jsonl"

# grow: same as big, used to add a second delegation after a baseline is taken
main_row "$tmp/grow.jsonl"
mkdir -p "$(sub_dir "$tmp/grow.jsonl")"
jq -nc '{type:"assistant",message:{id:"a1",model:"claude-haiku-4-5",usage:{input_tokens:100000,output_tokens:100000}}}' \
  > "$(sub_dir "$tmp/grow.jsonl")/agent-001.jsonl"

# --- 1. baseline records totals silently ---
out=$(base s1 "$tmp/big.jsonl")
assert_silent "baseline mode says nothing" "$out"
st=$(cat "$statedir/s1.json")
assert_valid_json "baseline writes a state file" "$st"
assert_jq "baseline records actual spend" '.a*100|round/100' "0.66" "$st"
assert_jq "baseline records the all-fable counterfactual" '.c*100|round/100' "6.06" "$st"

# --- 2. report with no prior state sets the baseline instead of speaking ---
out=$(report s2 "$tmp/big.jsonl")
assert_silent "first report without a baseline stays silent" "$out"
assert_valid_json "first report sets the baseline" "$(cat "$statedir/s2.json")"

# --- 3. report after a zero baseline speaks the full line ---
zero s34
out=$(report s34 "$tmp/big.jsonl")
assert_valid_json "report after a zero baseline emits valid JSON" "$out"
msg=$(printf '%s' "$out" | jq -r '.systemMessage')
assert_contains "report states the actual cost" "muxer: this stretch cost ~\$0.66" "$msg"
assert_contains "report names the all-fable counterfactual" "all-fable" "$msg"
assert_contains "report states savings and percent" "Saved ~\$5.40 (89%)" "$msg"
assert_contains "report breaks out the haiku share" "haiku \$0.60" "$msg"
assert_contains "report lists the fable share like any other model" "fable \$0.06 + haiku" "$msg"
assert_not_contains "report makes no claim about plan billing" "credits" "$msg"

# --- 4. a second report with no new spend is silent (state was updated in case 3) ---
assert_silent "second report with no new spend stays silent" "$(report s34 "$tmp/big.jsonl")"

# --- 5. zero delegations means nothing to report even with savings on paper ---
zero s5
assert_silent "no delegations means no report" "$(report s5 "$tmp/solo.jsonl")"

# --- 6. savings under the threshold stay silent ---
zero s6
out=$(hookinput s6 "$tmp/big.jsonl" | env -u MUXER_REPORT MUXER_REPORT_MIN_USD=10 HOME="$home" "$S")
assert_silent "savings below MUXER_REPORT_MIN_USD stay silent" "$out"

# --- 7. MUXER_REPORT=off holds back the cost line (1k context, so no reminder either) ---
zero s7
out=$(hookinput s7 "$tmp/big.jsonl" | env -u MUXER_REPORT_MIN_USD MUXER_REPORT=off HOME="$home" "$S")
assert_silent "MUXER_REPORT=off silences the report" "$out"

# --- 8. MUXER_REPORT=always speaks even when savings are tiny ---
zero s8
out=$(hookinput s8 "$tmp/small.jsonl" | env -u MUXER_REPORT_MIN_USD MUXER_REPORT=always HOME="$home" "$S")
assert_valid_json "MUXER_REPORT=always speaks despite tiny savings" "$out"
assert_contains "always-mode still prints the muxer line" "muxer: this stretch cost" \
  "$(printf '%s' "$out" | jq -r '.systemMessage')"

# --- 9. duplicate rows dedup to the last one seen ---
out=$(base s9 "$tmp/dedup.jsonl")
assert_silent "baseline over duplicate rows says nothing" "$out"
assert_jq "duplicate ids keep the last row, not the 999999 one" '.a*100|round/100' "0.66" \
  "$(cat "$statedir/s9.json")"

# --- 10. cache-read tokens price at the row's cache-read rate ---
out=$(base s10 "$tmp/cache.jsonl")
assert_silent "cache baseline says nothing" "$out"
# haiku-4-5 cache read: 1,000,000 * 0.1 / 1e6 = 0.10; 0.66 + 0.10 = 0.76
assert_jq "cache read adds \$0.10 (0.66 -> 0.76)" '.a*100|round/100' "0.76" \
  "$(cat "$statedir/s10.json")"

# --- 11. a main-model switch prices each delegation at the main model of its moment ---
out=$(base s11a "$tmp/switch.jsonl")
assert_silent "switch baseline says nothing" "$out"
st=$(cat "$statedir/s11a.json")
assert_jq "switch session records actual spend" '.a*100|round/100' "1.29" "$st"
assert_jq "switch session prices delegations per main model in use" '.c*100|round/100' "9.09" "$st"
assert_jq "state carries the v2 marker" '.v' "2" "$st"
zero s11b
msg=$(report s11b "$tmp/switch.jsonl" | jq -r '.systemMessage')
assert_contains "switch report names the current main model, not the last by id" "all-fable" "$msg"
assert_contains "switch report states savings and percent" "Saved ~\$7.80 (86%)" "$msg"
assert_contains "switch report breaks out all three models" "fable \$0.06 + opus \$0.03 + haiku \$1.20" "$msg"

# --- 12. state from before v2 is rebaselined silently, then reports only new work ---
jq -n '{a:0,c:0,fable:0,opus:0,sonnet:0,haiku:0}' > "$statedir/s12.json"
out=$(report s12 "$tmp/grow.jsonl")
assert_silent "pre-v2 state is rebaselined without a report" "$out"
st=$(cat "$statedir/s12.json")
assert_jq "rebaseline stamps the state as v2" '.v' "2" "$st"
assert_jq "rebaseline records the current totals" '.a*100|round/100' "0.66" "$st"
jq -nc '{type:"assistant",message:{id:"a2",model:"claude-haiku-4-5",usage:{input_tokens:100000,output_tokens:100000}}}' \
  >> "$(sub_dir "$tmp/grow.jsonl")/agent-001.jsonl"
msg=$(report s12 "$tmp/grow.jsonl" | jq -r '.systemMessage')
assert_contains "report after a rebaseline covers only the new delegation" "muxer: this stretch cost ~\$0.60" "$msg"
assert_contains "report after a rebaseline states the new savings" "Saved ~\$5.40 (90%)" "$msg"
printf 'not json' > "$statedir/s12b.json"
assert_silent "unreadable state is rebaselined without a report" "$(report s12b "$tmp/big.jsonl")"
assert_jq "unreadable state is replaced by a v2 baseline" '.v' "2" "$(cat "$statedir/s12b.json")"

# --- 13. resilience: missing transcript and garbage input fail open ---
out=$(report s11 "$tmp/does-not-exist.jsonl"; echo "rc=$?")
assert_contains "missing transcript exits 0" "rc=0" "$out"
assert_silent "missing transcript is silent" "$(report s11 "$tmp/does-not-exist.jsonl")"
out=$(printf 'garbage' | env -u MUXER_REPORT -u MUXER_REPORT_MIN_USD HOME="$home" "$S"; echo "rc=$?")
assert_contains "garbage input exits 0" "rc=0" "$out"
assert_silent "garbage input is silent" \
  "$(printf 'garbage' | env -u MUXER_REPORT -u MUXER_REPORT_MIN_USD HOME="$home" "$S")"

# --- per-model price table (prices.jq). One row = one assistant turn. ---
row() { # id model usage (a jq object expression)
  jq -nc --arg id "$1" --arg m "$2" \
    "{type:\"assistant\",message:{id:\$id,model:\$m,usage:$3}}"
}
r3() { jq -r "$1*1000|round/1000"; }   # state field rounded to 3 decimals

# --- 14. fable-5-2 main row with cache reads and a 1h cache write ---
# in 1000*8 = 8,000; read 1,000,000*0.2 = 200,000; 1h write 10,000*16 = 160,000;
# out 1000*40 = 40,000; sum 408,000 / 1e6 = $0.408 (old flat table: $1.26).
# The 5m bucket is 0, so cache_creation_input_tokens is not counted a second time.
row m1 claude-fable-5-2 '{input_tokens:1000,cache_read_input_tokens:1000000,cache_creation_input_tokens:10000,cache_creation:{ephemeral_5m_input_tokens:0,ephemeral_1h_input_tokens:10000},output_tokens:1000}' \
  > "$tmp/f52.jsonl"
assert_silent "fable-5-2 baseline says nothing" "$(base s14 "$tmp/f52.jsonl")"
st=$(cat "$statedir/s14.json")
assert_eq "fable-5-2 prices cache read at 0.2 and 1h write at 16" "0.408" "$(printf '%s' "$st" | r3 .a)"
assert_eq "fable-5-2 lands in the fable bucket" "0.408" "$(printf '%s' "$st" | r3 .fable)"
assert_eq "a main-loop row counts at its own rate in the counterfactual" "0.408" "$(printf '%s' "$st" | r3 .c)"

# --- 15. opus-5-5 delegation, counterfactual at the fable-5-2 main model ---
# main fable-5-2 1000/1000:      1000*8 + 1000*40 = 48,000 -> $0.048
# opus-5-5 100k/100k:            100,000*4 + 100,000*20 = 2,400,000 -> $2.40
# same turn at fable-5-2:        100,000*8 + 100,000*40 = 4,800,000 -> $4.80
# actual 0.048 + 2.40 = $2.448; counter 0.048 + 4.80 = $4.848; saved $2.40;
# 2.40 / 4.848 = 49.5% -> 50%. (Old flat table: actual $3.06, counter $6.06.)
row m1 claude-fable-5-2 '{input_tokens:1000,output_tokens:1000}' > "$tmp/o55.jsonl"
mkdir -p "$(sub_dir "$tmp/o55.jsonl")"
row a1 claude-opus-5-5 '{input_tokens:100000,output_tokens:100000}' \
  > "$(sub_dir "$tmp/o55.jsonl")/agent-001.jsonl"
base s15a "$tmp/o55.jsonl" >/dev/null
st=$(cat "$statedir/s15a.json")
assert_eq "opus-5-5 delegation actual" "2.448" "$(printf '%s' "$st" | r3 .a)"
assert_eq "opus-5-5 delegation counterfactual at fable-5-2" "4.848" "$(printf '%s' "$st" | r3 .c)"
zero s15b
msg=$(report s15b "$tmp/o55.jsonl" | jq -r '.systemMessage')
assert_eq "opus-5-5 under fable-5-2 report line" \
  "muxer: this stretch cost ~\$2.45 (fable \$0.05 + opus \$2.40) vs ~\$4.85 all-fable. Saved ~\$2.40 (50%). Main context: 1k." \
  "$msg"

# --- 16. sonnet-5-5 cache reads price at 0.1 per million ---
# in 1000*2 = 2,000; read 1,000,000*0.1 = 100,000; out 1000*10 = 10,000;
# sum 112,000 / 1e6 = $0.112 (old flat table: $0.318).
row m1 claude-sonnet-5-5 '{input_tokens:1000,cache_read_input_tokens:1000000,output_tokens:1000}' \
  > "$tmp/s55.jsonl"
base s16 "$tmp/s55.jsonl" >/dev/null
assert_eq "sonnet-5-5 cache read at 0.1 per million" "0.112" "$(r3 .sonnet < "$statedir/s16.json")"

# --- 17. haiku-5-5 tiers split at 100,000 prompt tokens ---
# under: 50,000 prompt tokens. in 50,000*0.1 = 5,000; out 10,000*0.5 = 5,000;
#   sum 10,000 / 1e6 = $0.010 (old flat table: $0.10).
# over: 50,000 in + 100,000 cache read = 150,000 prompt tokens, so the upper tier.
#   in 50,000*0.5 = 25,000; read 100,000*0.05 = 5,000; out 10,000*2.5 = 25,000;
#   sum 55,000 / 1e6 = $0.055 (old flat table: $0.11).
row m1 claude-haiku-5-5 '{input_tokens:50000,output_tokens:10000}' > "$tmp/h55lo.jsonl"
row m1 claude-haiku-5-5 '{input_tokens:50000,cache_read_input_tokens:100000,output_tokens:10000}' \
  > "$tmp/h55hi.jsonl"
base s17a "$tmp/h55lo.jsonl" >/dev/null
base s17b "$tmp/h55hi.jsonl" >/dev/null
assert_eq "haiku-5-5 under 100k prompt tokens uses the lower tier" "0.01" "$(r3 .haiku < "$statedir/s17a.json")"
assert_eq "haiku-5-5 over 100k prompt tokens uses the upper tier" "0.055" "$(r3 .haiku < "$statedir/s17b.json")"

# --- 18. dated ids, unknown versions and unpriceable rows ---
# claude-haiku-4-5-20251001 drops its date and prices as haiku-4-5:
#   100,000*1 + 100,000*5 = 600,000 -> $0.60. (Falling back to the newest haiku,
#   haiku-5-5 upper tier, would give 100,000*0.5 + 100,000*2.5 -> $0.30.)
# claude-opus-9-9 has no row, so it falls back to opus-5-5:
#   100,000*4 + 100,000*20 = 2,400,000 -> $2.40 (opus-5 or the old table: $3.00).
# "<synthetic>" has no family and is skipped, so it adds nothing.
# total 0.60 + 2.40 = $3.00
{
  row m1 claude-haiku-4-5-20251001 '{input_tokens:100000,output_tokens:100000}'
  row m2 claude-opus-9-9 '{input_tokens:100000,output_tokens:100000}'
  row m3 '<synthetic>' '{input_tokens:1000000,output_tokens:1000000}'
} > "$tmp/ids.jsonl"
base s18 "$tmp/ids.jsonl" >/dev/null
st=$(cat "$statedir/s18.json")
assert_eq "a dated haiku-4-5 id prices as haiku-4-5" "0.6" "$(printf '%s' "$st" | r3 .haiku)"
assert_eq "an unknown opus version falls back to opus-5-5" "2.4" "$(printf '%s' "$st" | r3 .opus)"
assert_eq "an unpriceable model is skipped" "3" "$(printf '%s' "$st" | r3 .a)"

# --- 19. a mythos id lands in the fable bucket ---
# main claude-mythos-5-2 1000/1000: 1000*8 + 1000*40 = 48,000 -> $0.048
# haiku-4-5 100k/100k: 100,000*1 + 100,000*5 -> $0.60
# same turn at mythos-5-2: 100,000*8 + 100,000*40 -> $4.80
# actual $0.648; counter 0.048 + 4.80 = $4.848; saved $4.20; 4.20 / 4.848 = 86.6% -> 87%.
row m1 claude-mythos-5-2 '{input_tokens:1000,output_tokens:1000}' > "$tmp/myth.jsonl"
mkdir -p "$(sub_dir "$tmp/myth.jsonl")"
row a1 claude-haiku-4-5 '{input_tokens:100000,output_tokens:100000}' \
  > "$(sub_dir "$tmp/myth.jsonl")/agent-001.jsonl"
base s19a "$tmp/myth.jsonl" >/dev/null
assert_eq "mythos spend lands in the fable bucket" "0.048" "$(r3 .fable < "$statedir/s19a.json")"
zero s19b
msg=$(report s19b "$tmp/myth.jsonl" | jq -r '.systemMessage')
assert_eq "mythos main model reports as all-fable" \
  "muxer: this stretch cost ~\$0.65 (fable \$0.05 + haiku \$0.60) vs ~\$4.85 all-fable. Saved ~\$4.20 (87%). Main context: 1k." \
  "$msg"

# --- 20. prices.jq missing: a copy of the script without it says nothing, exits 0 ---
mkdir -p "$tmp/nolib"
cp "$S" "$tmp/nolib/report-cost.sh"
NL="$tmp/nolib/report-cost.sh"
out=$(hookinput s20a "$tmp/big.jsonl" | env -u MUXER_REPORT -u MUXER_REPORT_MIN_USD HOME="$home" bash "$NL" baseline; echo "rc=$?")
assert_eq "baseline without prices.jq is silent and exits 0" "rc=0" "$out"
assert_eq "baseline without prices.jq writes no state" "no" \
  "$([ -f "$statedir/s20a.json" ] && echo yes || echo no)"
zero s20b
out=$(hookinput s20b "$tmp/big.jsonl" | env -u MUXER_REPORT -u MUXER_REPORT_MIN_USD HOME="$home" bash "$NL"; echo "rc=$?")
assert_eq "report without prices.jq is silent and exits 0" "rc=0" "$out"

# --- context readout and hand-off reminder (nudge-lib.sh) ---
# Each case gets a fresh MUXER_CACHE_DIR and HOME. Stdin carries cwd /tmp/demo, so the
# hand-off file shows as ~/.claude/evidence/demo/handoff.md. Defaults: warn at 200,000
# tokens, then once more every 50,000 (200k-249k is bucket 1, 250k-299k bucket 2).
FX="$here/fixtures/nudges"
HO='~/.claude/evidence/demo/handoff.md'
remind() { printf 'muxer: main context is %s. At the next phase boundary, have the session write %s and restart from it.' "$1" "$HO"; }
note()   { printf 'muxer: main context is %s. At the next phase boundary write %s and tell the user to restart the session.' "$1" "$HO"; }
nc=0
newcase() { nc=$((nc + 1)); C="$tmp/ctx$nc/cache"; H="$tmp/ctx$nc/home"; mkdir -p "$C" "$H"; }
ctx_in() { # sid transcript jq-filter applied to the Stop input
  jq -nc --arg s "$1" --arg t "$2" "{session_id:\$s,hook_event_name:\"Stop\",cwd:\"/tmp/demo\",
    transcript_path:\$t,model:\"claude-fable-5-2\",stop_hook_active:false,background_tasks:[],
    context_window:{context_window_size:1000000},session_crons:[]} | $3"
}
nrun() { # sid transcript jq-filter [VAR=value...]; uses C and H from newcase
  local sid="$1" t="$2" f="$3"; shift 3
  ctx_in "$sid" "$t" "$f" | env -u CLAUDE_PROJECT_DIR -u MUXER_REPORT -u MUXER_REPORT_MIN_USD \
    HOME="$H" MUXER_CACHE_DIR="$C" "$@" "$S"
}
sm()   { jq -r '.systemMessage // empty' 2>/dev/null; }
fval() { if [ -f "$1" ]; then cat "$1"; else printf 'absent'; fi; }
lines() { if [ -f "$1" ]; then wc -l < "$1" | tr -d ' '; else printf '0'; fi; }
tx() { # file tokens: append one main-thread fable-5-2 turn whose context is TOKENS
  jq -nc --argjson t "$2" '{type:"assistant",timestamp:"2026-12-01T00:00:00Z",
    message:{id:"c\($t)",model:"claude-fable-5-2",
      usage:{input_tokens:1000,cache_read_input_tokens:($t - 1000),output_tokens:100}}}' >> "$1"
}

# --- 21. a small context gives no reminder and no note ---
newcase
out=$(nrun s21 "$FX/main-small.jsonl" .)
assert_silent "40k context: no reminder" "$out"
assert_eq "40k context: no note" "absent" "$(fval "$C/s21.notes")"
case "$(fval "$C/s21.ctxb")" in absent|0) r=ok ;; *) r="$(fval "$C/s21.ctxb")" ;; esac
assert_eq "40k context: SID.ctxb absent or 0" "ok" "$r"

# --- 22. one reminder per bucket; a shrink resets quietly ---
newcase; T="$tmp/ctx$nc/seq.jsonl"
tx "$T" 212000
assert_eq "212k: the reminder is the whole systemMessage" "$(remind 212k)" "$(nrun s22 "$T" . | sm)"
assert_eq "212k: the model note is queued" "$(note 212k)" "$(fval "$C/s22.notes")"
assert_eq "212k: SID.ctxb holds 1" "1" "$(fval "$C/s22.ctxb")"
tx "$T" 230000
assert_silent "230k, same bucket: no reminder" "$(nrun s22 "$T" .)"
assert_eq "230k, same bucket: no new note" "1" "$(lines "$C/s22.notes")"
tx "$T" 251000
assert_eq "251k: reminder for the next bucket" "$(remind 251k)" "$(nrun s22 "$T" . | sm)"
assert_eq "251k: SID.ctxb holds 2" "2" "$(fval "$C/s22.ctxb")"
assert_eq "251k: a second note is queued" "2" "$(lines "$C/s22.notes")"
tx "$T" 90000
assert_silent "90k after a compact: no reminder" "$(nrun s22 "$T" .)"
assert_eq "90k after a compact: SID.ctxb holds 0" "0" "$(fval "$C/s22.ctxb")"
assert_eq "90k after a compact: no new note" "2" "$(lines "$C/s22.notes")"
tx "$T" 205000
assert_eq "205k after the shrink: the reminder comes back" "$(remind 205k)" "$(nrun s22 "$T" . | sm)"
assert_eq "205k after the shrink: SID.ctxb holds 1" "1" "$(fval "$C/s22.ctxb")"
assert_eq "205k after the shrink: third note queued" "$(note 205k)" "$(tail -n 1 "$C/s22.notes")"
assert_eq "every note line starts with muxer: and is under 200 chars" "" \
  "$(awk 'substr($0, 1, 6) != "muxer:" || length($0) >= 200' "$C/s22.notes")"

# --- 23. thresholds from the environment ---
newcase; T="$tmp/ctx$nc/env.jsonl"
tx "$T" 120000
assert_eq "WARN=100000 reminds at 120k" "$(remind 120k)" \
  "$(nrun s23 "$T" . MUXER_CONTEXT_WARN_TOKENS=100000 | sm)"
assert_eq "WARN=100000: 120k is bucket 1" "1" "$(fval "$C/s23.ctxb")"
tx "$T" 131000
assert_eq "STEP=10000 reminds again at 131k" "$(remind 131k)" \
  "$(nrun s23 "$T" . MUXER_CONTEXT_WARN_TOKENS=100000 MUXER_CONTEXT_STEP_TOKENS=10000 | sm)"
assert_eq "STEP=10000: 131k is bucket 4" "4" "$(fval "$C/s23.ctxb")"
newcase; T="$tmp/ctx$nc/env.jsonl"
tx "$T" 120000
assert_silent "non-numeric WARN and STEP fall back: 120k is quiet" \
  "$(nrun s23b "$T" . MUXER_CONTEXT_WARN_TOKENS=abc MUXER_CONTEXT_STEP_TOKENS=-5)"
tx "$T" 212000
assert_eq "non-numeric WARN falls back to 200000" "$(remind 212k)" \
  "$(nrun s23b "$T" . MUXER_CONTEXT_WARN_TOKENS=12e4 MUXER_CONTEXT_STEP_TOKENS=x | sm)"
assert_eq "non-numeric STEP falls back to 50000" "1" "$(fval "$C/s23b.ctxb")"
newcase; T="$tmp/ctx$nc/env.jsonl"
tx "$T" 212000
assert_eq "STEP=0 still reminds at 212k" "$(remind 212k)" \
  "$(nrun s23c "$T" . MUXER_CONTEXT_STEP_TOKENS=0 | sm)"
tx "$T" 251000
nrun s23c "$T" . MUXER_CONTEXT_STEP_TOKENS=0 >/dev/null
assert_eq "STEP=0 falls back to 50000: 251k is bucket 2" "2" "$(fval "$C/s23c.ctxb")"

# --- 24. cost line and reminder in one run ---
# main fable-5-2: in 1000*8 + read 211,000*0.2 + out 1000*40 = 90,200 -> $0.0902
# haiku-4-5 100k/100k -> $0.60, at fable-5-2 rates $4.80
# actual $0.6902, counter $4.8902, saved $4.20, 4.20 / 4.8902 = 85.9% -> 86%
BOTH="$tmp/both.jsonl"
jq -nc '{type:"assistant",timestamp:"2026-12-01T00:00:00Z",message:{id:"m1",model:"claude-fable-5-2",
  usage:{input_tokens:1000,cache_read_input_tokens:211000,output_tokens:1000}}}' > "$BOTH"
mkdir -p "$(sub_dir "$BOTH")"
jq -nc '{type:"assistant",timestamp:"2026-12-01T00:00:01Z",message:{id:"a1",model:"claude-haiku-4-5",
  usage:{input_tokens:100000,output_tokens:100000}}}' > "$(sub_dir "$BOTH")/agent-001.jsonl"
COST='muxer: this stretch cost ~$0.69 (fable $0.09 + haiku $0.60) vs ~$4.89 all-fable. Saved ~$4.20 (86%).'
zc() { jq -n '{v:2,a:0,c:0,fable:0,opus:0,sonnet:0,haiku:0}' > "$1"; }
newcase; zc "$C/s24.json"
out=$(nrun s24 "$BOTH" .)
assert_valid_json "cost line plus reminder is one JSON object" "$out"
assert_eq "cost line first, ending in Main context, then the reminder" \
  "$COST Main context: 212k.
$(remind 212k)" "$(printf '%s' "$out" | sm)"
assert_eq "the cost report state lives in MUXER_CACHE_DIR" "0.69" \
  "$(jq -r '.a*100|round/100' "$C/s24.json")"

# --- 25. MUXER_REPORT=off drops the cost line but keeps the reminder ---
newcase; zc "$C/s25.json"
assert_eq "MUXER_REPORT=off: reminder only, no cost text" "$(remind 212k)" \
  "$(nrun s25 "$BOTH" . MUXER_REPORT=off | sm)"
assert_eq "MUXER_REPORT=off: the cost state is left alone" "0" "$(jq -r '.a' "$C/s25.json")"

# --- 26. switches ---
newcase; zc "$C/s26.json"
msg=$(nrun s26 "$BOTH" . MUXER_CONTEXT=off | sm)
assert_eq "MUXER_CONTEXT=off: cost line still carries Main context" "$COST Main context: 212k." "$msg"
assert_eq "MUXER_CONTEXT=off: no note" "absent" "$(fval "$C/s26.notes")"
assert_eq "MUXER_CONTEXT=off: no SID.ctxb" "absent" "$(fval "$C/s26.ctxb")"
newcase; zc "$C/s26b.json"
msg=$(nrun s26b "$BOTH" '.session_crons=[{}]' MUXER_NUDGES=off | sm)
assert_not_contains "MUXER_NUDGES=off: no reminder" "phase boundary" "$msg"
assert_eq "MUXER_NUDGES=off: no note" "absent" "$(fval "$C/s26b.notes")"
assert_eq "MUXER_NUDGES=off: no SID.crons" "absent" "$(fval "$C/s26b.crons")"
newcase; zc "$C/s26c.json"; : > "$C/nudges.off"
msg=$(nrun s26c "$BOTH" '.session_crons=[{}]' | sm)
assert_not_contains "nudges.off file: no reminder" "phase boundary" "$msg"
assert_eq "nudges.off file: no note" "absent" "$(fval "$C/s26c.notes")"
assert_eq "nudges.off file: no SID.crons" "absent" "$(fval "$C/s26c.crons")"

# --- 27. session_crons count ---
newcase
nrun s27 "$FX/main-small.jsonl" '.session_crons=[{},{}]' >/dev/null
assert_eq "2 scheduled tasks write 2" "2" "$(fval "$C/s27.crons")"
nrun s27 "$FX/main-small.jsonl" '.session_crons=[]' >/dev/null
assert_eq "an empty array writes 0" "0" "$(fval "$C/s27.crons")"
nrun s27 "$FX/main-small.jsonl" '.session_crons=[{},{}]' >/dev/null
nrun s27 "$FX/main-small.jsonl" 'del(.session_crons)' >/dev/null
assert_eq "a missing key leaves the file as it is" "2" "$(fval "$C/s27.crons")"
nrun s27 "$FX/main-small.jsonl" '.session_crons=[{}]' >/dev/null
nrun s27 "$FX/main-small.jsonl" '.session_crons="two"' >/dev/null
assert_eq "a string value leaves the file as it is" "1" "$(fval "$C/s27.crons")"
nrun s27 "$FX/main-small.jsonl" '.session_crons=null' >/dev/null
assert_eq "a null value leaves the file as it is" "1" "$(fval "$C/s27.crons")"
nrun s27 "$FX/main-small.jsonl" '.session_crons={"a":1}' >/dev/null
assert_eq "an object value leaves the file as it is" "1" "$(fval "$C/s27.crons")"
newcase
nrun s27b "$FX/main-small.jsonl" 'del(.session_crons)' >/dev/null
assert_eq "a missing key with no file writes none" "absent" "$(fval "$C/s27b.crons")"
nrun s27b "$FX/main-small.jsonl" '.session_crons=7' >/dev/null
assert_eq "a number value with no file writes none" "absent" "$(fval "$C/s27b.crons")"
newcase; T="$tmp/ctx$nc/seq.jsonl"
tx "$T" 212000
assert_eq "a missing key keeps cwd in its field: hand-off path in the reminder" "$(remind 212k)" \
  "$(nrun s27c "$T" 'del(.session_crons)' | sm)"

# --- 28. baseline mode stays silent and leaves the nudge files alone ---
newcase
out=$(ctx_in s28 "$FX/main-big.jsonl" '.session_crons=[{},{}]' \
  | env -u CLAUDE_PROJECT_DIR -u MUXER_REPORT HOME="$H" MUXER_CACHE_DIR="$C" "$S" baseline)
assert_silent "baseline at 260k: no reminder" "$out"
assert_eq "baseline: no note, no SID.crons, no SID.ctxb" "absent absent absent" \
  "$(fval "$C/s28.notes") $(fval "$C/s28.crons") $(fval "$C/s28.ctxb")"
assert_jq "baseline writes its state to MUXER_CACHE_DIR too" '.v' "2" "$(cat "$C/s28.json" 2>/dev/null)"

# --- 29. nudge-lib.sh missing: the cost report prints as before ---
mkdir -p "$tmp/nonudge"
cp "$S" "$here/../scripts/prices.jq" "$tmp/nonudge/"
newcase; mkdir -p "$H/.cache/muxer"; zc "$H/.cache/muxer/s29.json"
out=$(ctx_in s29 "$BOTH" '.session_crons=[{}]' \
  | env -u CLAUDE_PROJECT_DIR -u MUXER_REPORT -u MUXER_REPORT_MIN_USD HOME="$H" MUXER_CACHE_DIR="$C" \
    bash "$tmp/nonudge/report-cost.sh"; echo "rc=$?")
assert_eq "without nudge-lib.sh: exit 0" "rc=0" "$(printf '%s\n' "$out" | tail -n 1)"
assert_eq "without nudge-lib.sh: the plain cost line, no Main context, no reminder" \
  "$COST" "$(printf '%s\n' "$out" | sed '$d' | sm)"
assert_eq "without nudge-lib.sh: no nudge files anywhere" "" \
  "$(ls "$C" "$H/.cache/muxer" | grep -E '\.(notes|crons|ctxb)$')"

# --- 30. missing or malformed transcripts fail open ---
newcase
out=$(nrun s30 "$tmp/no-such.jsonl" '.session_crons=[{}]'; echo "rc=$?")
assert_eq "missing transcript: no output, exit 0" "rc=0" "$out"
out=$(nrun s30 "$FX/malformed.jsonl" .; echo "rc=$?")
assert_not_contains "malformed fixture: no reminder" "phase boundary" "$out"
assert_contains "malformed fixture: exit 0" "rc=0" "$out"
printf '{"type":"assistant","message":{"usage":{"input_tokens":300000' > "$tmp/cut.jsonl"
out=$(nrun s30 "$tmp/cut.jsonl" .; echo "rc=$?")
assert_eq "a cut-off row: no reminder, exit 0" "rc=0" "$out"
assert_eq "no transcript data: no SID.ctxb, no note" "absent absent" \
  "$(fval "$C/s30.ctxb") $(fval "$C/s30.notes")"

finish
