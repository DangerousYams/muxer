#!/bin/bash
# nudge-lib.sh and prices.jq: the shared helpers every nudge hook sources.
# Each function is checked with normal input, a missing file where it reads one, and
# malformed input. Every case runs against a throwaway MUXER_CACHE_DIR and HOME so the
# real ~/.cache/muxer and ~/.claude are never read or written.
#
# Fixtures (tests/fixtures/nudges, synthetic rows):
#   main-small.jsonl  latest main-thread context 40,000, claude-fable-5-2
#   main-big.jsonl    latest valid main-thread row 260,000 at 2026-12-01T00:00:00.000Z;
#                     an earlier row is larger (300,000), a later sidechain row and a
#                     later zero-usage row must both be skipped
#   agent-small.jsonl peak 90,000; agent-big.jsonl peak 364,000 (each has a .meta.json)
#   malformed.jsonl   garbage, an empty line, truncated rows, no valid assistant row
set -u
here=$(cd "$(dirname "$0")" && pwd)
. "$here/helpers.sh"
L="$here/../scripts/nudge-lib.sh"
P="$here/../scripts"
F="$here/fixtures/nudges"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

unset MUXER_NUDGES MUXER_NOW MUXER_CHAIN CLAUDE_PROJECT_DIR
export HOME="$tmp/home"; mkdir -p "$HOME"
export MUXER_CACHE_DIR="$tmp/cache"

. "$L"

# Runs a command and prints "rc=N out=<stdout> err=<stderr>" on one line.
probe() {
  local out err rc
  out=$("$@" 2>"$tmp/err"); rc=$?
  err=$(cat "$tmp/err")
  printf 'rc=%s out=%s err=%s' "$rc" "$out" "$err"
}

echo "prices.jq"
pq() { jq -n -L "$P" "include \"prices\"; $1" 2>&1; }
assert_eq "fable-5-2 cost, cache read + 1h write + output" "56.2" \
  "$(pq 'cost("claude-fable-5-2"; {tin:0, cr:1000000, c5:0, c1:1000000, out:1000000})')"
assert_eq "haiku-5-5 over 100k prompt tokens uses the upper tier" "0.0775" \
  "$(pq 'cost("claude-haiku-5-5"; {tin:150000, cr:0, c5:0, c1:0, out:1000})')"
assert_eq "haiku-5-5 at 100k prompt tokens uses the lower tier" "0.0105" \
  "$(pq 'cost("claude-haiku-5-5"; {tin:100000, cr:0, c5:0, c1:0, out:1000})')"
assert_eq "haiku-5-5 tier counts cache tokens too" "0.5" \
  "$(pq 'price("claude-haiku-5-5"; 100001).in')"
assert_eq "unknown family opus falls back to opus-5-5, [1m] dropped" "4" \
  "$(pq 'price("claude-opus-9-9[1m]"; 0).in')"
assert_eq "date suffix dropped" '{"in":5,"out":25,"cr":0.5,"w5":6.25,"w1":10}' \
  "$(jq -nc -L "$P" 'include "prices"; price("claude-opus-4-5-20251101"; 0)')"
assert_eq "fable-5-2 cache write prices" "10 16" \
  "$(jq -nr -L "$P" 'include "prices"; price("claude-fable-5-2"; 0) | "\(.w5) \(.w1)"')"
assert_eq "mythos-5-1 prices like fable-5-1" "$(pq 'price("claude-fable-5-1"; 0)')" \
  "$(pq 'price("claude-mythos-5-1"; 0)')"
assert_eq "fable-5 cache read is 1" "1" "$(pq 'price("claude-fable-5"; 0).cr')"
assert_eq "sonnet-5 row" "2 10 0.2" \
  "$(jq -nr -L "$P" 'include "prices"; price("claude-sonnet-5"; 0) | "\(.in) \(.out) \(.cr)"')"
assert_eq "sonnet-4-6 row" "3 15 0.3" \
  "$(jq -nr -L "$P" 'include "prices"; price("claude-sonnet-4-6"; 0) | "\(.in) \(.out) \(.cr)"')"
assert_eq "haiku-4-5 row" "1 5 0.1" \
  "$(jq -nr -L "$P" 'include "prices"; price("claude-haiku-4-5"; 0) | "\(.in) \(.out) \(.cr)"')"
# Retired ids still on the pricing page have their own rows (page checked 2026-12-17).
assert_eq "opus-4-1 prices from the page, 15/75/1.5" "15 75 1.5 18.75 30" \
  "$(jq -nr -L "$P" 'include "prices"; price("claude-opus-4-1-20250805"; 0) | "\(.in) \(.out) \(.cr) \(.w5) \(.w1)"')"
assert_eq "opus-4 prices from the page, 15/75/1.5" "15 75 1.5" \
  "$(jq -nr -L "$P" 'include "prices"; price("claude-opus-4-20250514"; 0) | "\(.in) \(.out) \(.cr)"')"
assert_eq "sonnet-4 prices from the page, 3/15/0.3" "3 15 0.3" \
  "$(jq -nr -L "$P" 'include "prices"; price("claude-sonnet-4"; 0) | "\(.in) \(.out) \(.cr)"')"
assert_eq "id not on the page still falls back to opus-5-5" "4 20 0.2" \
  "$(jq -nr -L "$P" 'include "prices"; price("claude-opus-9-9"; 0) | "\(.in) \(.out) \(.cr)"')"
assert_eq "unknown mythos id uses fable-5-2" "8" "$(pq 'price("claude-mythos-7"; 0).in')"
assert_eq "unknown family is null" "null" "$(pq 'price("gpt-5"; 0)')"
assert_eq "unknown model costs 0" "0" \
  "$(pq 'cost("gpt-5"; {tin:1000, cr:0, c5:0, c1:0, out:1000})')"
assert_eq "null model is null" "null" "$(pq 'price(null; 0)')"
assert_eq "missing usage fields count as 0" "0.004" \
  "$(pq 'cost("claude-opus-5-5"; {tin:1000})')"

echo "nudge_dir"
assert_eq "uses MUXER_CACHE_DIR" "$tmp/cache" "$(nudge_dir)"
assert_eq "defaults to HOME/.cache/muxer" "$HOME/.cache/muxer" "$(env -u MUXER_CACHE_DIR bash -c ". '$L'; nudge_dir")"

echo "nudge_off"
assert_eq "on by default" "rc=1 out= err=" "$(probe nudge_off MUXER_CHAIN)"
assert_eq "on with no argument" "rc=1 out= err=" "$(probe nudge_off)"
assert_eq "MUXER_NUDGES=off turns every nudge off" "rc=0 out= err=" \
  "$(MUXER_NUDGES=off probe nudge_off MUXER_CHAIN)"
assert_eq "MUXER_NUDGES=on keeps nudges on" "rc=1 out= err=" \
  "$(MUXER_NUDGES=on probe nudge_off MUXER_CHAIN)"
assert_eq "per-nudge variable off" "rc=0 out= err=" "$(MUXER_CHAIN=off probe nudge_off MUXER_CHAIN)"
assert_eq "another nudge's variable does not apply" "rc=1 out= err=" \
  "$(MUXER_CHAIN=off probe nudge_off MUXER_RESUME)"
assert_eq "invalid variable name is ignored" "rc=1 out= err=" "$(probe nudge_off 'a b;x')"
mkdir -p "$tmp/cache"; : > "$tmp/cache/nudges.off"
assert_eq "nudges.off file turns every nudge off" "rc=0 out= err=" "$(probe nudge_off MUXER_CHAIN)"
mv "$tmp/cache/nudges.off" "$tmp/cache/nudges.off.was"
assert_eq "back on once the file is gone" "rc=1 out= err=" "$(probe nudge_off MUXER_CHAIN)"

echo "nudge_now"
assert_eq "uses MUXER_NOW" "1796083200" "$(MUXER_NOW=1796083200 nudge_now)"
now=$(nudge_now)
case "$now" in ''|*[!0-9]*) _bad "falls back to date +%s" "digits" "$now" ;; *) _ok "falls back to date +%s" ;; esac

echo "nudge_sid"
assert_eq "accepts a uuid" "rc=0 out=0a1b2c3d-4e5f-6789-abcd-ef0123456789 err=" \
  "$(probe nudge_sid 0a1b2c3d-4e5f-6789-abcd-ef0123456789)"
assert_eq "accepts underscores" "rc=0 out=a_B-9 err=" "$(probe nudge_sid a_B-9)"
assert_eq "rejects a path" "rc=1 out= err=" "$(probe nudge_sid ../etc)"
assert_eq "rejects a slash" "rc=1 out= err=" "$(probe nudge_sid a/b)"
assert_eq "rejects a space" "rc=1 out= err=" "$(probe nudge_sid 'a b')"
assert_eq "rejects empty" "rc=1 out= err=" "$(probe nudge_sid '')"
assert_eq "rejects a missing argument" "rc=1 out= err=" "$(probe nudge_sid)"
assert_eq "rejects a trailing newline" "rc=1 out= err=" "$(probe nudge_sid "$(printf 'ab\ncd')")"

echo "nudge_k"
assert_eq "364213 -> 364k" "364k" "$(nudge_k 364213)"
assert_eq "364500 rounds up" "365k" "$(nudge_k 364500)"
assert_eq "260000" "260k" "$(nudge_k 260000)"
assert_eq "499 -> 0k" "0k" "$(nudge_k 499)"
assert_eq "500 -> 1k" "1k" "$(nudge_k 500)"
assert_eq "0 -> 0k" "0k" "$(nudge_k 0)"
assert_eq "non-number" "rc=1 out= err=" "$(probe nudge_k 12k)"
assert_eq "negative" "rc=1 out= err=" "$(probe nudge_k -5)"
assert_eq "empty" "rc=1 out= err=" "$(probe nudge_k '')"

echo "nudge_dur"
assert_eq "22200 -> 6h 10m" "6h 10m" "$(nudge_dur 22200)"
assert_eq "2700 -> 45m" "45m" "$(nudge_dur 2700)"
assert_eq "3600 -> 1h 0m" "1h 0m" "$(nudge_dur 3600)"
assert_eq "59 -> 0m" "0m" "$(nudge_dur 59)"
assert_eq "non-number" "rc=1 out= err=" "$(probe nudge_dur 1.5h)"
assert_eq "empty" "rc=1 out= err=" "$(probe nudge_dur)"

echo "nudge_ctx"
assert_eq "main-big: latest valid main-thread row" "260000 1796083200 claude-fable-5-2" \
  "$(nudge_ctx "$F/main-big.jsonl")"
assert_eq "main-small" "40000 1796040000 claude-fable-5-2" "$(nudge_ctx "$F/main-small.jsonl")"
assert_eq "missing file" "rc=1 out= err=" "$(probe nudge_ctx "$tmp/nope.jsonl")"
assert_eq "malformed file has no valid row" "rc=1 out= err=" "$(probe nudge_ctx "$F/malformed.jsonl")"
assert_eq "no argument" "rc=1 out= err=" "$(probe nudge_ctx)"
assert_eq "agent file: every row is a sidechain" "rc=1 out= err=" "$(probe nudge_ctx "$F/agent-big.jsonl")"
# Malformed lines around a valid row, and a row without a timestamp.
{
  printf 'half a row","usage":{}}}\n\n'
  jq -nc '{type:"assistant",message:{model:"claude-opus-5-5",usage:{input_tokens:7000}}}'
  printf '{"type":"assistant","message":{"usage":"oops"}}\n[1,2]\n"str"\n'
} > "$tmp/mixed.jsonl"
assert_eq "skips junk, missing timestamp prints epoch 0" "7000 0 claude-opus-5-5" \
  "$(nudge_ctx "$tmp/mixed.jsonl")"
# The valid row sits before one row of over 300 KiB, so the 256 KiB tail misses it
# and only the 2 MiB retry finds it.
pad() { head -c "$1" /dev/zero | tr '\0' 'x'; }
{
  jq -nc '{type:"assistant",timestamp:"2026-12-01T00:00:00.250Z",message:{model:"claude-sonnet-5-5",usage:{input_tokens:1,cache_read_input_tokens:120000,cache_creation_input_tokens:4}}}'
  printf '{"type":"user","message":{"content":"%s"}}\n' "$(pad 320000)"
} > "$tmp/retry.jsonl"
assert_eq "row before a 300 KiB line is found by the 2 MiB retry" \
  "120005 1796083200 claude-sonnet-5-5" "$(nudge_ctx "$tmp/retry.jsonl")"
{
  jq -nc '{type:"assistant",timestamp:"2026-12-01T00:00:00Z",message:{model:"claude-sonnet-5-5",usage:{input_tokens:9}}}'
  printf '{"type":"user","message":{"content":"%s"}}\n' "$(pad 2200000)"
} > "$tmp/toofar.jsonl"
assert_eq "row more than 2 MiB from the end is not found" "rc=1 out= err=" \
  "$(probe nudge_ctx "$tmp/toofar.jsonl")"

echo "nudge_peak"
assert_eq "agent-small peak" "90000" "$(nudge_peak "$F/agent-small.jsonl")"
assert_eq "agent-big peak" "364000" "$(nudge_peak "$F/agent-big.jsonl")"
assert_eq "main-big peak counts every row" "300000" "$(nudge_peak "$F/main-big.jsonl")"
assert_eq "malformed file peaks at 0" "rc=0 out=0 err=" "$(probe nudge_peak "$F/malformed.jsonl")"
assert_eq "missing file" "rc=1 out= err=" "$(probe nudge_peak "$tmp/nope.jsonl")"
assert_eq "meta.json sits next to the agent file" "muxer:builder" \
  "$(jq -r .agentType "$F/agent-big.meta.json")"

echo "nudge_note_add / nudge_note_drain"
nudge_note_add s1 "first note"
nudge_note_add s1 "second note"
assert_eq "two notes drain in order" "$(printf 'first note\nsecond note')" "$(nudge_note_drain s1)"
assert_silent "second drain prints nothing" "$(nudge_note_drain s1)"
assert_eq "drained queue file is gone" "no" "$([ -e "$tmp/cache/s1.notes" ] && echo yes || echo no)"
for i in 1 2 3 4 5 6 7; do nudge_note_add s2 "note $i"; done
assert_eq "seven notes: four plus a dropped line" \
  "$(printf 'note 1\nnote 2\nnote 3\nnote 4\nmuxer: 3 more notes dropped')" "$(nudge_note_drain s2)"
for i in 1 2 3 4 5; do nudge_note_add s3 "n$i"; done
assert_eq "five notes all come out" "$(printf 'n1\nn2\nn3\nn4\nn5')" "$(nudge_note_drain s3)"
long=$(pad 500)
nudge_note_add s4 "$long"
out=$(nudge_note_drain s4)
assert_eq "500 character note cut to 200" "200" "${#out}"
nudge_note_add s5 $'line one\nline two\r\n'
assert_eq "newlines and CRs become spaces" "line one line two  " "$(nudge_note_drain s5)"
assert_silent "drain of a never-used session" "$(nudge_note_drain s6)"
assert_eq "add rejects a bad session id" "rc=1 out= err=" "$(probe nudge_note_add ../x hi)"
assert_eq "drain rejects a bad session id" "rc=1 out= err=" "$(probe nudge_note_drain ../x)"
assert_eq "bad id wrote nothing outside the cache dir" "no" "$([ -e "$tmp/x.notes" ] && echo yes || echo no)"
# An old .out from an earlier drain is never printed again.
printf 'stale\n' > "$tmp/cache/s7.notes.out"
assert_silent "old .out alone is not printed" "$(nudge_note_drain s7)"
nudge_note_add s7 "fresh"
assert_eq "drain overwrites an old .out" "fresh" "$(nudge_note_drain s7)"
assert_eq "add creates the cache dir" "ok" \
  "$(MUXER_CACHE_DIR="$tmp/new/dir" bash -c ". '$L'; nudge_note_add s8 hi && cat '$tmp/new/dir/s8.notes'" | sed 's/^hi$/ok/')"
: > "$tmp/blocker"
assert_eq "add fails quietly when the dir cannot be made" "rc=1 out= err=" \
  "$(MUXER_CACHE_DIR="$tmp/blocker/sub" probe nudge_note_add s9 hi)"

echo "nudge_emit"
out=$(nudge_emit UserPromptSubmit 'say "hi"
then stop')
assert_valid_json "emit is valid JSON" "$out"
assert_jq "event name" '.hookSpecificOutput.hookEventName' "UserPromptSubmit" "$out"
assert_jq "text kept with quotes and newline" '.hookSpecificOutput.additionalContext' \
  "$(printf 'say "hi"\nthen stop')" "$out"
assert_eq "empty text prints nothing" "rc=0 out= err=" "$(probe nudge_emit Stop '')"
assert_eq "missing text prints nothing" "rc=0 out= err=" "$(probe nudge_emit Stop)"

echo "nudge_handoff_path / nudge_handoff_show"
assert_eq "path from cwd" "$HOME/.claude/evidence/webapp/handoff.md" \
  "$(nudge_handoff_path /work/webapp)"
assert_eq "trailing slash on cwd" "$HOME/.claude/evidence/webapp/handoff.md" \
  "$(nudge_handoff_path /work/webapp/)"
assert_eq "CLAUDE_PROJECT_DIR wins" "$HOME/.claude/evidence/game/handoff.md" \
  "$(CLAUDE_PROJECT_DIR=/work/game nudge_handoff_path /work/game/src)"
assert_eq "show uses ~" "~/.claude/evidence/webapp/handoff.md" "$(nudge_handoff_show /work/webapp)"
assert_eq "no cwd and no project dir" "rc=1 out= err=" "$(probe nudge_handoff_path '')"
assert_eq "root has no project name" "rc=1 out= err=" "$(probe nudge_handoff_path /)"
assert_eq "show with no cwd" "rc=1 out= err=" "$(probe nudge_handoff_show)"

echo "nudge_file_age"
: > "$tmp/aged"
mt=$(date -r "$tmp/aged" +%s)
assert_eq "age against MUXER_NOW" "rc=0 out=125 err=" "$(MUXER_NOW=$((mt + 125)) probe nudge_file_age "$tmp/aged")"
assert_eq "future mtime counts as 0" "0" "$(MUXER_NOW=$((mt - 50)) nudge_file_age "$tmp/aged")"
assert_eq "missing file" "rc=1 out= err=" "$(probe nudge_file_age "$tmp/nope")"
assert_eq "no argument" "rc=1 out= err=" "$(probe nudge_file_age)"

echo "nudge_recache_usd"
assert_eq "fable-5-2 260k at the 1h write rate" "4.16" "$(nudge_recache_usd claude-fable-5-2 260000)"
assert_eq "opus-5-5 364k" "2.91" "$(nudge_recache_usd claude-opus-5-5 364000)"
assert_eq "haiku-5-5 upper tier" "0.26" "$(nudge_recache_usd claude-haiku-5-5 260000)"
assert_eq "dated id with [1m]" "4.16" "$(nudge_recache_usd 'claude-fable-5-2-20261101[1m]' 260000)"
assert_eq "unknown model" "rc=1 out= err=" "$(probe nudge_recache_usd gpt-5 260000)"
assert_eq "bad token count" "rc=1 out= err=" "$(probe nudge_recache_usd claude-fable-5-2 lots)"
assert_eq "works from another directory" "4.16" \
  "$(cd "$tmp" && bash -c ". '$L'; nudge_recache_usd claude-fable-5-2 260000")"

echo "no jq on PATH"
nojq() { env PATH="$tmp/emptybin" /bin/bash -c ". '$L'; $1" 2>&1; }
mkdir -p "$tmp/emptybin"
assert_silent "nudge_ctx fails open" "$(nojq "nudge_ctx '$F/main-big.jsonl'")"
assert_silent "nudge_peak fails open" "$(nojq "nudge_peak '$F/agent-big.jsonl'")"
assert_silent "nudge_emit fails open" "$(nojq "nudge_emit Stop hi")"
assert_silent "nudge_recache_usd fails open" "$(nojq "nudge_recache_usd claude-fable-5-2 1000")"

echo "sourcing"
assert_silent "sourcing prints nothing" "$(bash -c ". '$L'" 2>&1)"
assert_eq "sourcing does not turn on set -u" "no" "$(bash -c ". '$L'; case \$- in *u*) echo yes;; *) echo no;; esac")"

finish
