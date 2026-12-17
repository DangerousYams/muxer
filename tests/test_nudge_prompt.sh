#!/bin/bash
# nudge-prompt.sh: the UserPromptSubmit hook that blocks or warns once when a large
# session is resumed after its cache expired, resets the lookup-turn counter and
# delivers queued notes.
# Every case runs against its own throwaway MUXER_CACHE_DIR and HOME, so the real
# ~/.cache/muxer and ~/.claude are never read or written. All data is synthetic.
#
# Clock: main-big.jsonl's latest main-thread row is at 1796083200 (260,000 tokens,
# claude-fable-5-2) and MUXER_NOW=1796105400, so the idle time is exactly 6h 10m.
# The 1h cache write for fable-5-2 is $16/MTok, so the re-cache costs $4.16.
set -u
here=$(cd "$(dirname "$0")" && pwd)
. "$here/helpers.sh"
S="$here/../scripts/nudge-prompt.sh"
F="$here/fixtures/nudges"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

unset MUXER_NUDGES MUXER_RESUME MUXER_IDLE_MIN MUXER_RESUME_WARN_TOKENS \
  MUXER_RESUME_ENTRYPOINTS MUXER_RESUME_MACHINE_RE CLAUDE_PROJECT_DIR
export MUXER_NOW=1796105400
export CLAUDE_CODE_ENTRYPOINT=cli
EPOCH=1796083200
BIG="$F/main-big.jsonl"

n_case=0
# Starts a case: a fresh cache dir and HOME, both exported.
fresh() {
  n_case=$((n_case + 1))
  export MUXER_CACHE_DIR="$tmp/cache$n_case"
  export HOME="$tmp/home$n_case"
  mkdir -p "$MUXER_CACHE_DIR" "$HOME"
}

# One event's stdin: PROMPT [TRANSCRIPT] [SESSION]. TRANSCRIPT "-" leaves the key out.
ev() {
  local t="${2-$BIG}" s="${3:-s1}"
  if [ "$t" = "-" ]; then
    jq -nc --arg p "$1" --arg s "$s" \
      '{session_id:$s,hook_event_name:"UserPromptSubmit",prompt:$p,cwd:"/tmp/demo",prompt_id:"p1",permission_mode:"default"}'
  else
    jq -nc --arg p "$1" --arg s "$s" --arg t "$t" \
      '{session_id:$s,hook_event_name:"UserPromptSubmit",prompt:$p,cwd:"/tmp/demo",transcript_path:$t,prompt_id:"p1",permission_mode:"default"}'
  fi
}

# Runs the hook with stdin $1 and extra env arguments after it. Sets OUT to stdout and
# RES to "rc=N err=<stderr>". It runs in the current shell (never inside $(...)), so
# OUT is always this run's output. Every non-empty output is collected in ALL.
OUT=""
RES=""
ALL="$tmp/all-outputs"
: > "$ALL"
run() { # STDIN [VAR=VALUE...]
  local in="$1" rc err
  shift
  OUT=$(printf '%s' "$in" | env "$@" bash "$S" 2>"$tmp/err"); rc=$?
  err=$(cat "$tmp/err")
  [ -n "$OUT" ] && printf '%s\n' "$OUT" >> "$ALL"
  RES="rc=$rc err=$err"
}

decision() { printf '%s' "$OUT" | jq -r '.decision // "none"' 2>/dev/null; }
reason() { printf '%s' "$OUT" | jq -r '.reason // ""' 2>/dev/null; }
sysmsg() { printf '%s' "$OUT" | jq -r '.systemMessage // ""' 2>/dev/null; }
ctx() { printf '%s' "$OUT" | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null; }
resume() { cat "$MUXER_CACHE_DIR/s1.resume" 2>/dev/null || printf 'absent'; }
chain() { cat "$MUXER_CACHE_DIR/s1.chain" 2>/dev/null || printf 'absent'; }
notes() { cat "$MUXER_CACHE_DIR/s1.notes" 2>/dev/null || printf 'absent'; }
note() { printf '%s\n' "$1" >> "$MUXER_CACHE_DIR/s1.notes"; }
# A block needs SID.crons holding 0 (no loop or scheduled task known to be active).
crons0() { printf '0\n' > "$MUXER_CACHE_DIR/s1.crons"; }

WARN="muxer: resumed after 6h 10m idle with 260k tokens of context. The cache had expired, so this turn re-caches all of it, about \$4.16 at list price on claude-fable-5-2."
NO_HANDOFF="muxer: this session holds 260k tokens and has been idle 6h 10m, so its cache has expired. Continuing re-caches all of it, about \$4.16 at list price on claude-fable-5-2. There is no hand-off file at ~/.claude/evidence/demo/handoff.md, and /compact still reads the full context once. Resend your prompt to continue anyway."

echo "hot, interactive, plain prompt"
fresh
crons0
run "$(ev "keep going")"
assert_eq "clean run" "rc=0 err=" "$RES"
assert_valid_json "valid JSON" "$OUT"
assert_eq "blocked" "block" "$(decision)"
assert_contains "reason: tokens" "260k" "$(reason)"
assert_contains "reason: idle" "6h 10m" "$(reason)"
assert_contains "reason: cost" "\$4.16" "$(reason)"
assert_contains "reason: model" "claude-fable-5-2" "$(reason)"
assert_contains "reason: no hand-off sentence" \
  "There is no hand-off file at ~/.claude/evidence/demo/handoff.md, and /compact still reads the full context once." "$(reason)"
assert_eq "reason: exact text" "$NO_HANDOFF" "$(reason)"
assert_not_contains "reason: no em dash" "—" "$(reason)"
assert_eq "only decision and reason" '["decision","reason"]' "$(printf '%s' "$OUT" | jq -c 'keys')"
assert_eq "SID.resume holds the row time" "$EPOCH" "$(resume)"
run "$(ev "keep going")"
assert_eq "second run: clean" "rc=0 err=" "$RES"
assert_silent "second run: the prompt passes with no output" "$OUT"
assert_eq "SID.resume unchanged" "$EPOCH" "$(resume)"
run "$(ev "and more")"
assert_eq "third run: still passes" "rc=0 err=" "$RES"
assert_silent "third run: no output" "$OUT"

echo "hand-off file present"
fresh
crons0
mkdir -p "$HOME/.claude/evidence/demo"
: > "$HOME/.claude/evidence/demo/handoff.md"
touch -d 2026-12-01T04:10:00Z "$HOME/.claude/evidence/demo/handoff.md"
run "$(ev "keep going")"
assert_eq "blocked" "block" "$(decision)"
assert_contains "reason: written ... ago form" \
  "A fresh session started from the hand-off file avoids that: ~/.claude/evidence/demo/handoff.md (written 2h 0m ago). /compact still reads the full context once. Resend your prompt to continue anyway." \
  "$(reason)"
assert_not_contains "reason: no 'There is no hand-off file'" "There is no hand-off file" "$(reason)"

echo "CLAUDE_PROJECT_DIR names the project"
fresh
crons0
run "$(ev "keep going")" CLAUDE_PROJECT_DIR=/x/other-proj
assert_contains "hand-off path from CLAUDE_PROJECT_DIR" "~/.claude/evidence/other-proj/handoff.md" "$(reason)"

echo "notes and chain across a block"
fresh
crons0
note "muxer: note one"
printf '3\n' > "$MUXER_CACHE_DIR/s1.chain"
run "$(ev "keep going")"
assert_eq "blocked" "block" "$(decision)"
assert_eq "blocked run: note still queued" "muxer: note one" "$(notes)"
assert_eq "blocked run: chain untouched" "3" "$(chain)"
run "$(ev "keep going")"
assert_eq "second run: clean" "rc=0 err=" "$RES"
assert_valid_json "second run: valid JSON" "$OUT"
assert_eq "second run: no decision" "none" "$(decision)"
assert_eq "second run: note delivered" "muxer: note one" "$(ctx)"
assert_jq "second run: event name" '.hookSpecificOutput.hookEventName' "UserPromptSubmit" "$OUT"
assert_eq "second run: no systemMessage" "" "$(sysmsg)"
assert_eq "second run: chain reset" "0" "$(chain)"
assert_eq "second run: queue empty" "absent" "$(notes)"

echo "machine prompts: warn, never block"
for p in '<agent-message from="x">report' '<task-notification>done</task-notification>' \
         '   <agent-message from="x">report' 'Another Claude session sent a message: hi' \
         '[scheduled] run checks' 'This session is being continued from a previous one.'; do
  fresh
  note "muxer: queued"
  run "$(ev "$p")"
  assert_eq "[$p] clean run" "rc=0 err=" "$RES"
  assert_valid_json "[$p] valid JSON" "$OUT"
  assert_eq "[$p] no decision" "none" "$(decision)"
  assert_eq "[$p] warning" "$WARN" "$(sysmsg)"
  assert_eq "[$p] note in the same object" "muxer: queued" "$(ctx)"
  assert_eq "[$p] SID.resume recorded" "$EPOCH" "$(resume)"
  run "$(ev "$p")"
  assert_silent "[$p] second run: no repeat warning" "$OUT"
done

echo "prompt cut to 200 characters, newlines as spaces"
fresh
crons0
long=$(printf 'x%.0s' $(seq 1 300))
run "$(ev "$long"$'\n'"<later>")"
assert_eq "a machine marker past 200 chars does not count" "block" "$(decision)"
fresh
run "$(ev $'\n<task-notification>')"
assert_eq "a leading newline becomes a space" "none" "$(decision)"
assert_eq "leading newline: warning" "$WARN" "$(sysmsg)"

echo "entrypoints"
fresh
run "$(ev "keep going")" CLAUDE_CODE_ENTRYPOINT=sdk-cli
assert_eq "sdk-cli: no decision" "none" "$(decision)"
assert_eq "sdk-cli: warning" "$WARN" "$(sysmsg)"
fresh
run "$(ev "keep going")" -u CLAUDE_CODE_ENTRYPOINT
assert_eq "unset: no decision" "none" "$(decision)"
assert_eq "unset: warning" "$WARN" "$(sysmsg)"
fresh
crons0
run "$(ev "keep going")" CLAUDE_CODE_ENTRYPOINT=sdk-cli "MUXER_RESUME_ENTRYPOINTS=cli|sdk-cli"
assert_eq "cli|sdk-cli with sdk-cli: block" "block" "$(decision)"
fresh
run "$(ev "keep going")" CLAUDE_CODE_ENTRYPOINT=cli-extra
assert_eq "whole-string match: cli-extra is not cli" "none" "$(decision)"
fresh
run "$(ev "keep going")" "MUXER_RESUME_ENTRYPOINTS=("
assert_eq "invalid entrypoint pattern: no block" "none" "$(decision)"
assert_eq "invalid entrypoint pattern: warning" "$WARN" "$(sysmsg)"

echo "scheduled tasks"
fresh
printf '2\n' > "$MUXER_CACHE_DIR/s1.crons"
run "$(ev "keep going")"
assert_eq "crons=2: no decision" "none" "$(decision)"
assert_eq "crons=2: warning" "$WARN" "$(sysmsg)"
fresh
printf '0\n' > "$MUXER_CACHE_DIR/s1.crons"
run "$(ev "keep going")"
assert_eq "crons=0: block" "block" "$(decision)"
fresh
printf 'junk\n' > "$MUXER_CACHE_DIR/s1.crons"
run "$(ev "keep going")"
assert_eq "crons unreadable as a number: no block" "none" "$(decision)"
# Claude Code sends session_crons only when its task registry is reachable, so a
# missing or empty SID.crons means the state is unknown: warn, never block.
fresh
run "$(ev "keep going")"
assert_eq "crons file missing: clean run" "rc=0 err=" "$RES"
assert_eq "crons file missing: no block" "none" "$(decision)"
assert_eq "crons file missing: warning" "$WARN" "$(sysmsg)"
assert_eq "crons file missing: SID.resume recorded" "$EPOCH" "$(resume)"
fresh
: > "$MUXER_CACHE_DIR/s1.crons"
run "$(ev "keep going")"
assert_eq "crons file empty: no block" "none" "$(decision)"
assert_eq "crons file empty: warning" "$WARN" "$(sysmsg)"
fresh
printf '  0 \n' > "$MUXER_CACHE_DIR/s1.crons"
run "$(ev "keep going")"
assert_eq "crons 0 with surrounding spaces: block" "block" "$(decision)"
fresh
printf '00\n' > "$MUXER_CACHE_DIR/s1.crons"
run "$(ev "keep going")"
assert_eq "crons 00 is not exactly 0: no block" "none" "$(decision)"
fresh
mkdir "$MUXER_CACHE_DIR/s1.crons"
run "$(ev "keep going")"
assert_eq "crons path is a directory: clean run" "rc=0 err=" "$RES"
assert_eq "crons path is a directory: no block" "none" "$(decision)"

echo "prompt missing or not a typed string: warn, never block"
# Stdin is built from a JSON fragment merged over the usual fields.
evp() {
  jq -nc --arg t "$BIG" --argjson p "$1" \
    '{session_id:"s1",hook_event_name:"UserPromptSubmit",cwd:"/tmp/demo",transcript_path:$t} + $p'
}
for p in '{}' '{"prompt":null}' '{"prompt":["a"]}' '{"prompt":""}' '{"prompt":"   "}' \
         '{"prompt":" \n\t "}' '{"prompt":7}' '{"prompt":{"text":"hi"}}'; do
  fresh
  crons0
  run "$(evp "$p")"
  assert_eq "[$p] clean run" "rc=0 err=" "$RES"
  assert_eq "[$p] no block" "none" "$(decision)"
  assert_eq "[$p] warning" "$WARN" "$(sysmsg)"
  assert_eq "[$p] SID.resume recorded" "$EPOCH" "$(resume)"
done

echo "episode record cannot be written: warn, never block"
# If SID.resume cannot be written, a block could not be passed by resending, so the
# hook must warn instead. Two sends in a row: neither may block.
either_warn_or_quiet() { # DESC
  if [ "$(sysmsg)" = "$WARN" ] || [ -z "$OUT" ]; then
    assert_eq "$1" "ok" "ok"
  else
    assert_eq "$1" "the warning or no output" "$OUT"
  fi
}
fresh
crons0
mkdir "$MUXER_CACHE_DIR/s1.resume"
for i in 1 2; do
  run "$(ev "keep going")"
  assert_eq "SID.resume is a directory, send $i: clean run" "rc=0 err=" "$RES"
  assert_eq "SID.resume is a directory, send $i: no block" "none" "$(decision)"
  either_warn_or_quiet "SID.resume is a directory, send $i: warning or nothing"
done
fresh
crons0
chmod 555 "$MUXER_CACHE_DIR"
for i in 1 2; do
  run "$(ev "keep going")"
  assert_eq "read-only cache dir, send $i: clean run" "rc=0 err=" "$RES"
  assert_eq "read-only cache dir, send $i: no block" "none" "$(decision)"
  either_warn_or_quiet "read-only cache dir, send $i: warning or nothing"
done
chmod 755 "$MUXER_CACHE_DIR"

echo "slash commands"
for p in "/compact" "  /clear"; do
  fresh
  run "$(ev "$p")"
  assert_eq "[$p] clean run" "rc=0 err=" "$RES"
  assert_silent "[$p] no output" "$OUT"
  assert_eq "[$p] SID.resume not written" "absent" "$(resume)"
done

echo "not hot"
check_cool() { # DESC STDIN [VAR=VALUE...]
  local desc="$1" in="$2"
  shift 2
  fresh
  note "muxer: cool note"
  run "$in" "$@"
  assert_eq "$desc: clean run" "rc=0 err=" "$RES"
  assert_valid_json "$desc: valid JSON" "$OUT"
  assert_eq "$desc: no decision" "none" "$(decision)"
  assert_eq "$desc: no warning" "" "$(sysmsg)"
  assert_eq "$desc: note delivered" "muxer: cool note" "$(ctx)"
  assert_eq "$desc: SID.resume not written" "absent" "$(resume)"
}
check_cool "main-small" "$(ev "keep going" "$F/main-small.jsonl")"
check_cool "30 minutes idle" "$(ev "keep going")" MUXER_NOW=$((EPOCH + 1800))
check_cool "MUXER_IDLE_MIN=600" "$(ev "keep going")" MUXER_IDLE_MIN=600
check_cool "MUXER_RESUME_WARN_TOKENS=300000" "$(ev "keep going")" MUXER_RESUME_WARN_TOKENS=300000
check_cool "row time in the future" "$(ev "keep going")" MUXER_NOW=$((EPOCH - 60))

echo "non-numeric thresholds fall back to the defaults"
fresh
crons0
run "$(ev "keep going")" MUXER_IDLE_MIN=abc MUXER_RESUME_WARN_TOKENS=1e5
assert_eq "defaults apply: block" "block" "$(decision)"
fresh
crons0
run "$(ev "keep going")" MUXER_IDLE_MIN=-5
assert_eq "negative idle minutes fall back: block" "block" "$(decision)"
fresh
crons0
run "$(ev "keep going")" MUXER_RESUME_WARN_TOKENS=99999999999999999999
assert_eq "huge token threshold falls back: block" "block" "$(decision)"

echo "switches"
fresh
note "muxer: resume off note"
printf '5\n' > "$MUXER_CACHE_DIR/s1.chain"
run "$(ev "keep going")" MUXER_RESUME=off
assert_eq "MUXER_RESUME=off: no decision" "none" "$(decision)"
assert_eq "MUXER_RESUME=off: no warning" "" "$(sysmsg)"
assert_eq "MUXER_RESUME=off: note delivered" "muxer: resume off note" "$(ctx)"
assert_eq "MUXER_RESUME=off: chain reset" "0" "$(chain)"
assert_eq "MUXER_RESUME=off: SID.resume not written" "absent" "$(resume)"
fresh
note "muxer: kept"
printf '5\n' > "$MUXER_CACHE_DIR/s1.chain"
run "$(ev "keep going")" MUXER_NUDGES=off
assert_eq "MUXER_NUDGES=off: clean run" "rc=0 err=" "$RES"
assert_silent "MUXER_NUDGES=off: no output" "$OUT"
assert_eq "MUXER_NUDGES=off: note stays queued" "muxer: kept" "$(notes)"
assert_eq "MUXER_NUDGES=off: chain untouched" "5" "$(chain)"
fresh
note "muxer: kept"
: > "$MUXER_CACHE_DIR/nudges.off"
run "$(ev "keep going")"
assert_eq "nudges.off: clean run" "rc=0 err=" "$RES"
assert_silent "nudges.off: no output" "$OUT"
assert_eq "nudges.off: note stays queued" "muxer: kept" "$(notes)"

echo "chain counter"
fresh
printf '0\n' > "$MUXER_CACHE_DIR/s1.chain"
run "$(ev "hi" "$F/main-small.jsonl")"
assert_silent "chain at 0, no notes: no output" "$OUT"
assert_eq "chain stays 0" "0" "$(chain)"
fresh
run "$(ev "hi" "$F/main-small.jsonl")"
assert_eq "no chain file: none created" "absent" "$(chain)"
fresh
printf 'junk\n' > "$MUXER_CACHE_DIR/s1.chain"
run "$(ev "hi" "$F/main-small.jsonl")"
assert_eq "junk chain: reset to 0" "0" "$(chain)"

echo "invalid machine pattern"
fresh
run "$(ev "keep going")" "MUXER_RESUME_MACHINE_RE=("
assert_eq "pattern ( : no block" "none" "$(decision)"
assert_eq "pattern ( : warning" "$WARN" "$(sysmsg)"
fresh
crons0
run "$(ev "keep going")" "MUXER_RESUME_MACHINE_RE=^nomatch$"
assert_eq "custom pattern that misses: block" "block" "$(decision)"

echo "model with no known price"
fresh
crons0
sed 's/claude-fable-5-2/acme-model-1/g' "$BIG" > "$tmp/unknown.jsonl"
run "$(ev "keep going" "$tmp/unknown.jsonl")"
assert_eq "blocked" "block" "$(decision)"
assert_not_contains "reason: no dollar sign" "\$" "$(reason)"
assert_contains "reason: cost clause dropped, full stop kept" \
  "so its cache has expired. Continuing re-caches all of it. There is no hand-off file at" "$(reason)"
assert_not_contains "reason: no 'about'" "about" "$(reason)"
fresh
run "$(ev "<task-notification>" "$tmp/unknown.jsonl")"
assert_eq "warning without cost" \
  "muxer: resumed after 6h 10m idle with 260k tokens of context. The cache had expired, so this turn re-caches all of it." \
  "$(sysmsg)"

echo "missing or bad transcripts"
for t in - "$tmp/does-not-exist.jsonl" "$F/malformed.jsonl" ""; do
  fresh
  note "muxer: still here"
  run "$(ev "keep going" "$t")"
  assert_eq "[${t:-empty}] clean run" "rc=0 err=" "$RES"
  assert_eq "[${t:-empty}] no decision" "none" "$(decision)"
  assert_eq "[${t:-empty}] no warning" "" "$(sysmsg)"
  assert_eq "[${t:-empty}] note delivered" "muxer: still here" "$(ctx)"
done

echo "bad stdin"
for in in 'garbage' '' '[1,2]' '"text"' '{"session_id":"a/b","prompt":"x"}' \
          '{"session_id":"","prompt":"x"}' '{"prompt":"x"}' '{"session_id":7}'; do
  fresh
  note "muxer: untouched"
  run "$in"
  assert_eq "[$in] clean run" "rc=0 err=" "$RES"
  assert_silent "[$in] no output" "$OUT"
  assert_eq "[$in] note untouched" "muxer: untouched" "$(notes)"
done
fresh
mkdir -p "$MUXER_CACHE_DIR/a"
run "$(ev "keep going" "$BIG" "a/b")"
assert_silent "session id with a slash: no output" "$OUT"
assert_eq "session id with a slash: nothing written" "absent" \
  "$(cat "$MUXER_CACHE_DIR/a/b.resume" 2>/dev/null || printf absent)"

echo "missing lib or jq"
fresh
mkdir -p "$tmp/nolib"
cp "$S" "$tmp/nolib/nudge-prompt.sh"
note "muxer: untouched"
OUT=$(printf '%s' "$(ev "keep going")" | bash "$tmp/nolib/nudge-prompt.sh" 2>"$tmp/err"); rc=$?
assert_eq "missing lib: clean exit" "rc=0 err=" "rc=$rc err=$(cat "$tmp/err")"
assert_silent "missing lib: no output" "$OUT"
mkdir -p "$tmp/nojq"
for b in bash cat; do ln -sf "$(command -v $b)" "$tmp/nojq/$b"; done
OUT=$(printf '%s' "$(ev "keep going")" | env PATH="$tmp/nojq" bash "$S" 2>"$tmp/err"); rc=$?
assert_eq "missing jq: clean exit" "rc=0 err=" "rc=$rc err=$(cat "$tmp/err")"
assert_silent "missing jq: no output" "$OUT"

echo "never sources nudge-lib.sh from the working directory"
# "bash nudge-prompt.sh" finds the script through PATH, so $0 has no slash. The
# working directory (a user's project) holds a decoy lib that leaves a marker.
fresh
mkdir -p "$tmp/proj"
printf ': > "%s"\n' "$tmp/proj-marker" > "$tmp/proj/nudge-lib.sh"
OUT=$(cd "$tmp/proj" && printf '%s' "$(ev "keep going")" \
  | env PATH="$(cd "$here/../scripts" && pwd):$PATH" bash nudge-prompt.sh 2>"$tmp/err"); rc=$?
assert_eq "bare script name: clean exit" "rc=0 err=" "rc=$rc err=$(cat "$tmp/err")"
assert_eq "bare script name: decoy lib in the working directory not sourced" "absent" \
  "$([ -e "$tmp/proj-marker" ] && echo present || echo absent)"

echo "every printed object is valid JSON"
bad=0; total=0
while IFS= read -r line; do
  total=$((total + 1))
  printf '%s' "$line" | jq -e 'type == "object"' >/dev/null 2>&1 || bad=$((bad + 1))
done < "$ALL"
assert_eq "all $total outputs are JSON objects" "0" "$bad"
assert_eq "outputs were collected" "yes" "$([ "$total" -gt 20 ] && echo yes || echo no)"

finish
