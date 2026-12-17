#!/bin/bash
# nudge-batch.sh: the PostToolBatch hook that counts lookup-only turns in the main
# loop, nudges every MUXER_CHAIN_WARN of them, and delivers queued notes.
# Every case runs against its own throwaway MUXER_CACHE_DIR, and HOME points into the
# temp dir, so the real ~/.cache/muxer is never read or written. All data is synthetic.
set -u
here=$(cd "$(dirname "$0")" && pwd)
. "$here/helpers.sh"
S="$here/../scripts/nudge-batch.sh"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

unset MUXER_NUDGES MUXER_CHAIN MUXER_CHAIN_WARN MUXER_CHAIN_TOOLS MUXER_CHAIN_NEUTRAL
export HOME="$tmp/home"; mkdir -p "$HOME"

n_case=0
# Starts a case: a fresh cache dir, exported as MUXER_CACHE_DIR.
fresh() {
  n_case=$((n_case + 1))
  export MUXER_CACHE_DIR="$tmp/cache$n_case"
  mkdir -p "$MUXER_CACHE_DIR"
}

# One turn's stdin. Arguments are tool names; set AGENT=1 to add agent_id/agent_type.
turn() {
  local calls="" t i=0 extra=""
  for t in "$@"; do
    i=$((i + 1))
    [ -n "$calls" ] && calls="$calls,"
    calls="$calls{\"tool_name\":\"$t\",\"tool_input\":{\"file_path\":\"/x/f$i.py\"},\"tool_use_id\":\"toolu_0$i\",\"tool_response\":\"ok\"}"
  done
  [ "${AGENT:-0}" = 1 ] && extra='"agent_id":"a1","agent_type":"muxer:scout",'
  printf '{"session_id":"s1","transcript_path":"/x/y.jsonl","cwd":"/x",%s"hook_event_name":"PostToolBatch","tool_calls":[%s]}' \
    "$extra" "$calls"
}

# Runs the hook with stdin from $1. Sets OUT to stdout and RES to "rc=N err=<stderr>".
OUT=""; RES=""
run() { # STDIN
  local rc
  OUT=$(printf '%s' "$1" | bash "$S" 2>"$tmp/err"); rc=$?
  RES="rc=$rc err=$(cat "$tmp/err")"
}

ctx() { printf '%s' "$1" | jq -r '.hookSpecificOutput.additionalContext' 2>/dev/null; }
chain() { cat "$MUXER_CACHE_DIR/s1.chain" 2>/dev/null || printf 'absent'; }

# Every emitted additionalContext line, across all cases, for the final format check.
ALL_LINES="$tmp/all-lines"
: > "$ALL_LINES"
keep() { [ -n "$1" ] && ctx "$1" >> "$ALL_LINES"; }

echo "chain counter on the main thread"
fresh
for i in 1 2 3; do
  run "$(turn Read)"; assert_eq "turn $i: clean run" "rc=0 err=" "$RES"
  assert_silent "turn $i: no output" "$OUT"
done
run "$(turn Read)" >/dev/null
keep "$OUT"
assert_valid_json "turn 4: valid JSON" "$OUT"
assert_jq "turn 4: event name" '.hookSpecificOutput.hookEventName' "PostToolBatch" "$OUT"
assert_contains "turn 4: nudge" "muxer: 4 lookup turns in a row in the main loop." "$(ctx "$OUT")"
assert_contains "turn 4: names scout and runner" "muxer:scout or muxer:runner" "$(ctx "$OUT")"
for i in 5 6 7; do
  run "$(turn Grep)" >/dev/null
  assert_silent "turn $i: no output" "$OUT"
done
run "$(turn Glob)" >/dev/null
keep "$OUT"
assert_contains "turn 8: nudge" "muxer: 8 lookup turns in a row" "$(ctx "$OUT")"
assert_eq "counter file holds a bare integer" "8" "$(chain)"

echo "the nudge fires only on a turn that raised the counter"
fresh
for i in 1 2 3; do run "$(turn Read)" >/dev/null; done
run "$(turn Read)" >/dev/null
assert_contains "turn 4: nudge" "muxer: 4 lookup turns in a row" "$(ctx "$OUT")"
run "$(turn TodoWrite)" >/dev/null
assert_eq "TodoWrite after the nudge: clean run" "rc=0 err=" "$RES"
assert_silent "TodoWrite after the nudge: no repeat" "$OUT"
assert_eq "TodoWrite after the nudge: counter still 4" "4" "$(chain)"
run '{"session_id":"s1","hook_event_name":"PostToolBatch","tool_calls":[]}'
assert_eq "empty tool_calls after the nudge: clean run" "rc=0 err=" "$RES"
assert_silent "empty tool_calls after the nudge: no repeat" "$OUT"
printf '%s\n' "muxer: note on a neutral turn" >> "$MUXER_CACHE_DIR/s1.notes"
run "$(turn TaskList)" >/dev/null
assert_eq "neutral turn with a note: note only" "muxer: note on a neutral turn" "$(ctx "$OUT")"
run "$(turn Read)" >/dev/null
assert_silent "turn 5: no output" "$OUT"
fresh
printf '8\n' > "$MUXER_CACHE_DIR/s1.chain"
run "$(turn ToolSearch)" >/dev/null
assert_silent "counter already at 8, neutral turn: no nudge" "$OUT"

echo "what counts as one turn"
fresh
run "$(turn Read Read)" >/dev/null
assert_eq "two parallel Reads count as 1 turn" "1" "$(chain)"
run "$(turn Bash Edit)" >/dev/null
assert_eq "Bash and Edit reset the counter" "0" "$(chain)"
run "$(turn Read)" >/dev/null; run "$(turn Read)" >/dev/null
assert_eq "two lookup turns" "2" "$(chain)"
run "$(turn TodoWrite)" >/dev/null
assert_eq "only TodoWrite leaves it unchanged" "2" "$(chain)"
assert_silent "TodoWrite turn prints nothing" "$OUT"
run "$(turn Read TodoWrite)" >/dev/null
assert_eq "Read with TodoWrite counts" "3" "$(chain)"
run "$(turn Agent)" >/dev/null
assert_eq "an Agent call resets" "0" "$(chain)"
run "$(turn ToolSearch TaskList)" >/dev/null
assert_eq "neutral-only turn at 0 leaves 0" "0" "$(chain)"

echo "counter file is written only on change"
fresh
run "$(turn TodoWrite)" >/dev/null
assert_eq "neutral turn from nothing writes no file" "absent" "$(chain)"
run "$(turn Edit)" >/dev/null
assert_eq "reset from nothing writes no file" "absent" "$(chain)"
run "$(turn Read)" >/dev/null
touch -t 202001010000 "$MUXER_CACHE_DIR/s1.chain"
run "$(turn TaskUpdate)" >/dev/null
m=$(stat -f %Sm -t %Y "$MUXER_CACHE_DIR/s1.chain" 2>/dev/null || date -r "$MUXER_CACHE_DIR/s1.chain" +%Y)
assert_eq "neutral turn leaves the file untouched" "2020" "$m"
printf 'junk\n' > "$MUXER_CACHE_DIR/s1.chain"
run "$(turn Read)" >/dev/null
assert_eq "a corrupt counter counts from 0" "1" "$(chain)"

echo "subagents"
fresh
for i in 1 2 3 4; do
  run "$(AGENT=1 turn Read)" >/dev/null
  assert_silent "subagent turn $i: no output" "$OUT"
done
assert_eq "subagent turns leave no counter" "absent" "$(chain)"
run "$(turn Read)" >/dev/null; run "$(turn Read)" >/dev/null
run "$(AGENT=1 turn Edit)" >/dev/null
assert_eq "subagent Edit does not reset the main counter" "2" "$(chain)"
run "$(turn Read | sed 's/"hook_event_name"/"agent_id":"","hook_event_name"/')"; assert_eq "empty agent_id counts as main thread" "rc=0 err=" "$RES"
assert_eq "empty agent_id turn counted" "3" "$(chain)"
nudge_q() { printf '%s\n' "$1" >> "$MUXER_CACHE_DIR/s1.notes"; }
nudge_q "muxer: queued for later"
run "$(AGENT=1 turn Edit)" >/dev/null
assert_silent "subagent turn does not deliver notes" "$OUT"
assert_eq "note stays queued" "muxer: queued for later" "$(cat "$MUXER_CACHE_DIR/s1.notes")"

echo "threshold"
fresh
export MUXER_CHAIN_WARN=2
run "$(turn Read)" >/dev/null; assert_silent "warn=2, turn 1 silent" "$OUT"
run "$(turn Read)" >/dev/null; keep "$OUT"
assert_contains "warn=2 fires at 2" "muxer: 2 lookup turns" "$(ctx "$OUT")"
run "$(turn Read)" >/dev/null; assert_silent "warn=2, turn 3 silent" "$OUT"
run "$(turn Read)" >/dev/null
assert_contains "warn=2 fires at 4" "muxer: 4 lookup turns" "$(ctx "$OUT")"
for w in abc 0 -3 1.5 ""; do
  fresh
  export MUXER_CHAIN_WARN="$w"
  for i in 1 2 3; do run "$(turn Read)" >/dev/null; done
  assert_silent "warn='$w', turn 3 silent" "$OUT"
  run "$(turn Read)" >/dev/null
  assert_contains "warn='$w' behaves as 4" "muxer: 4 lookup turns" "$(ctx "$OUT")"
done
fresh
export MUXER_CHAIN_WARN=1
run "$(turn Read)" >/dev/null
assert_contains "warn=1 fires on every lookup turn" "muxer: 1 lookup turns" "$(ctx "$OUT")"
unset MUXER_CHAIN_WARN

echo "tool patterns"
fresh
export MUXER_CHAIN_TOOLS=Read
run "$(turn Read)" >/dev/null
run "$(turn Bash)" >/dev/null
assert_eq "MUXER_CHAIN_TOOLS=Read makes Bash a reset" "0" "$(chain)"
run "$(turn ReadMore)" >/dev/null; run "$(turn Read)" >/dev/null
assert_eq "pattern is anchored: ReadMore is not Read" "1" "$(chain)"
export MUXER_CHAIN_TOOLS='Read|Bash'
run "$(turn Bash)" >/dev/null
assert_eq "alternation is anchored as a whole" "2" "$(chain)"
run "$(turn XBash)" >/dev/null
assert_eq "XBash does not match Read|Bash" "0" "$(chain)"
fresh
export MUXER_CHAIN_TOOLS='('
run "$(turn Read)"; assert_eq "invalid lookup pattern: exit 0, no stderr" "rc=0 err=" "$RES"
assert_silent "invalid lookup pattern: no output" "$OUT"
assert_eq "invalid lookup pattern: no counter" "absent" "$(chain)"
run '{"session_id":"s1","tool_calls":[]}'; assert_eq "invalid lookup pattern, empty tool_calls: exit 0" "rc=0 err=" "$RES"
unset MUXER_CHAIN_TOOLS
export MUXER_CHAIN_NEUTRAL='['
run "$(turn Read)"; assert_eq "invalid neutral pattern: exit 0, no stderr" "rc=0 err=" "$RES"
assert_silent "invalid neutral pattern: no output" "$OUT"
unset MUXER_CHAIN_NEUTRAL
fresh
export MUXER_CHAIN_NEUTRAL='TodoWrite|Edit'
run "$(turn Read)" >/dev/null; run "$(turn Edit)" >/dev/null
assert_eq "MUXER_CHAIN_NEUTRAL=TodoWrite|Edit makes Edit neutral" "1" "$(chain)"
unset MUXER_CHAIN_NEUTRAL

echo "switches"
fresh
export MUXER_CHAIN=off
for i in 1 2 3 4; do run "$(turn Read)" >/dev/null; done
assert_silent "MUXER_CHAIN=off: no nudge" "$OUT"
assert_eq "MUXER_CHAIN=off: no counter change" "absent" "$(chain)"
nudge_q "muxer: note while chain is off"
run "$(turn Read)" >/dev/null; keep "$OUT"
assert_eq "MUXER_CHAIN=off: queued note still delivered" "muxer: note while chain is off" "$(ctx "$OUT")"
unset MUXER_CHAIN
fresh
nudge_q "muxer: held note"
export MUXER_NUDGES=off
for i in 1 2 3 4; do run "$(turn Read)" >/dev/null; done
assert_silent "MUXER_NUDGES=off: no output" "$OUT"
assert_eq "MUXER_NUDGES=off: note stays queued" "muxer: held note" "$(cat "$MUXER_CACHE_DIR/s1.notes")"
assert_eq "MUXER_NUDGES=off: no counter" "absent" "$(chain)"
unset MUXER_NUDGES
touch "$MUXER_CACHE_DIR/nudges.off"
for i in 1 2 3 4; do run "$(turn Read)" >/dev/null; done
assert_silent "nudges.off file: no output" "$OUT"
assert_eq "nudges.off file: note stays queued" "muxer: held note" "$(cat "$MUXER_CACHE_DIR/s1.notes")"
assert_eq "nudges.off file: no counter" "absent" "$(chain)"

echo "queued notes"
fresh
nudge_q "muxer: first note"
nudge_q "muxer: second note"
run "$(turn Edit)"; assert_eq "note turn: clean run" "rc=0 err=" "$RES"
keep "$OUT"
assert_valid_json "note on a non-lookup turn is valid JSON" "$OUT"
assert_jq "note turn: event name" '.hookSpecificOutput.hookEventName' "PostToolBatch" "$OUT"
assert_eq "both notes delivered in order" "muxer: first note
muxer: second note" "$(ctx "$OUT")"
assert_eq "queue is empty afterwards" "" "$(cat "$MUXER_CACHE_DIR/s1.notes" 2>/dev/null)"
run "$(turn Edit)" >/dev/null
assert_silent "notes are delivered once" "$OUT"
: > "$MUXER_CACHE_DIR/s1.notes"
run "$(turn Edit)" >/dev/null
assert_silent "an empty notes file prints nothing" "$OUT"
fresh
for i in 1 2 3; do run "$(turn Read)" >/dev/null; done
nudge_q "muxer: note before the nudge"
run "$(turn Read)" >/dev/null; keep "$OUT"
assert_eq "note and nudge in one JSON object" "1" "$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')"
assert_eq "note comes first" "muxer: note before the nudge" "$(ctx "$OUT" | sed -n 1p)"
assert_contains "nudge comes second" "muxer: 4 lookup turns" "$(ctx "$OUT" | sed -n 2p)"
assert_eq "exactly two lines" "2" "$(ctx "$OUT" | wc -l | tr -d ' ')"
fresh
printf '{"session_id":"s2","tool_calls":[{"tool_name":"Edit"}]}' > "$tmp/s2"
nudge_q "muxer: for s1 only"
run "$(cat "$tmp/s2")" >/dev/null
assert_silent "another session does not get s1's note" "$OUT"

echo "malformed input"
fresh
nudge_q "muxer: must stay"
run 'garbage {'; assert_eq "malformed stdin" "rc=0 err=" "$RES"
assert_silent "malformed stdin: no output" "$OUT"
run ''; assert_eq "empty stdin" "rc=0 err=" "$RES"
assert_silent "empty stdin: no output" "$OUT"
run '[1,2]'; assert_eq "JSON that is not an object" "rc=0 err=" "$RES"
assert_silent "JSON array: no output" "$OUT"
run '{"tool_calls":[{"tool_name":"Read"}]}'; assert_eq "missing session_id" "rc=0 err=" "$RES"
assert_silent "missing session_id: no output" "$OUT"
run '{"session_id":7,"tool_calls":[{"tool_name":"Read"}]}'; assert_eq "numeric session_id" "rc=0 err=" "$RES"
assert_silent "numeric session_id: no output" "$OUT"
run '{"session_id":"../s1","tool_calls":[{"tool_name":"Read"}]}'; assert_eq "session_id with a slash" "rc=0 err=" "$RES"
assert_silent "session_id with a slash: no output" "$OUT"
run '{"session_id":"s\t1","tool_calls":[{"tool_name":"Read"}]}'; assert_eq "session_id with a tab" "rc=0 err=" "$RES"
assert_silent "session_id with a tab: no output" "$OUT"
run '{"session_id":"s1"}'; assert_eq "tool_calls missing" "rc=0 err=" "$RES"
assert_silent "tool_calls missing: no output" "$OUT"
run '{"session_id":"s1","tool_calls":{"tool_name":"Read"}}'; assert_eq "tool_calls not an array" "rc=0 err=" "$RES"
assert_silent "tool_calls not an array: no output" "$OUT"
assert_eq "note survived every malformed run" "muxer: must stay" "$(cat "$MUXER_CACHE_DIR/s1.notes")"
assert_eq "no counter from malformed runs" "absent" "$(chain)"
run "$(turn Read)"
assert_eq "the next valid turn delivers the note" "muxer: must stay" "$(ctx "$OUT")"
run '{"session_id":"s1","tool_calls":["Read",3,null]}'; assert_eq "tool_calls entries not objects" "rc=0 err=" "$RES"
assert_eq "entries that are not objects count as other calls and reset" "0" "$(chain)"
run "$(turn Read)"
run '{"session_id":"s1","tool_calls":[{"tool_name":["Read"]}]}'; assert_eq "tool_name not a string" "rc=0 err=" "$RES"
assert_eq "tool_name not a string resets" "0" "$(chain)"
assert_eq "missing lib: exit 0, no stderr, no output" "rc=0 err=" \
  "$(mkdir -p "$tmp/nolib"; cp "$S" "$tmp/nolib/"; OUT=$(printf '%s' "$(turn Read)" | bash "$tmp/nolib/nudge-batch.sh" 2>"$tmp/err"); printf 'rc=%s err=%s%s' "$?" "$(cat "$tmp/err")" "$OUT")"
assert_eq "missing jq: exit 0, no stderr, no output" "rc=0 err=" \
  "$(OUT=$(printf '%s' "$(turn Read)" | PATH=/nonexistent /bin/bash "$S" 2>"$tmp/err"); printf 'rc=%s err=%s%s' "$?" "$(cat "$tmp/err")" "$OUT")"
fresh
chmod 500 "$MUXER_CACHE_DIR"
run "$(turn Read)"; assert_eq "read-only cache dir: exit 0, no stderr" "rc=0 err=" "$RES"
chmod 700 "$MUXER_CACHE_DIR"
export MUXER_CACHE_DIR="$tmp/not-yet/created"
run "$(turn Read)" >/dev/null
assert_eq "cache dir is created when missing" "1" "$(chain)"

echo "never sources nudge-lib.sh from the working directory"
# "bash nudge-batch.sh" finds the script through PATH, so $0 has no slash. The working
# directory (a user's project) holds a decoy lib that leaves a marker.
fresh
mkdir -p "$tmp/proj"
printf ': > "%s"\n' "$tmp/proj-marker" > "$tmp/proj/nudge-lib.sh"
OUT=$(cd "$tmp/proj" && printf '%s' "$(turn Read)" \
  | env PATH="$(cd "$here/../scripts" && pwd):$PATH" bash nudge-batch.sh 2>"$tmp/err"); rc=$?
assert_eq "bare script name: clean exit" "rc=0 err=" "rc=$rc err=$(cat "$tmp/err")"
assert_eq "bare script name: decoy lib in the working directory not sourced" "absent" \
  "$([ -e "$tmp/proj-marker" ] && echo present || echo absent)"

echo "large payload"
fresh
big=$(head -c 240000 /dev/zero | base64 | tr -d '\n' | head -c 307200)
assert_eq "300 KB filler built" "307200" "${#big}"
printf '{"session_id":"s1","hook_event_name":"PostToolBatch","tool_calls":[{"tool_name":"Read","tool_input":{"file_path":"/x/big.log"},"tool_use_id":"toolu_01","tool_response":"%s"}]}' \
  "$big" > "$tmp/big.json"
for i in 1 2 3; do run "$(cat "$tmp/big.json")" >/dev/null; done
assert_eq "300 KB turns count" "3" "$(chain)"
run "$(cat "$tmp/big.json")"; assert_eq "300 KB turn: clean run" "rc=0 err=" "$RES"
keep "$OUT"
assert_contains "300 KB turn fires the nudge" "muxer: 4 lookup turns" "$(ctx "$OUT")"

echo "format of every emitted line"
total=$(wc -l < "$ALL_LINES" | tr -d ' ')
assert_eq "collected lines from emitting cases" "yes" "$([ "$total" -ge 8 ] && echo yes || echo "no ($total)")"
long=$(awk 'length($0) >= 200' "$ALL_LINES")
assert_silent "every line under 200 characters" "$long"
bad=$(grep -v '^muxer:' "$ALL_LINES")
assert_silent "every line starts with muxer:" "$bad"

finish
