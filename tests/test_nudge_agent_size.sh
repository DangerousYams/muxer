#!/bin/bash
# nudge-agent-size.sh: the SubagentStop hook that queues a note when a finished
# subagent's context peaked over target. Every case runs against a fresh
# MUXER_CACHE_DIR under a throwaway HOME, with absolute fixture paths, and checks
# that the hook printed nothing.
#
# Fixtures (tests/fixtures/nudges, synthetic rows):
#   agent-small.jsonl peak 90,000, meta {"agentType":"muxer:builder","description":"Build the widget"}
#   agent-big.jsonl   peak 364,000, meta {"agentType":"muxer:builder","description":"Port the importer"}
#   malformed.jsonl   no valid assistant row (peak 0)
set -u
here=$(cd "$(dirname "$0")" && pwd)
. "$here/helpers.sh"
S="$here/../scripts/nudge-agent-size.sh"
F="$here/fixtures/nudges"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

unset MUXER_NUDGES MUXER_AGENT_SIZE MUXER_AGENT_WARN_TOKENS MUXER_AGENT_HARD_TOKENS
export HOME="$tmp/home"; mkdir -p "$HOME"

FIRM="Split work like this into 2 or more tasks before you delegate again."
NORMAL="Keep the next task to one outcome. If this one held several, split them into separate tasks."

# A fresh, empty cache dir for one case.
fresh() { MUXER_CACHE_DIR=$(mktemp -d "$tmp/cache.XXXXXX"); export MUXER_CACHE_DIR; }

# Hook stdin. Args: session_id agent_id agent_type transcript_path; "-" leaves a key out.
stdin_for() {
  jq -nc --arg s "$1" --arg a "$2" --arg t "$3" --arg p "$4" '
    {hook_event_name: "SubagentStop", stop_hook_active: false}
    + (if $s == "-" then {} else {session_id: $s} end)
    + (if $a == "-" then {} else {agent_id: $a} end)
    + (if $t == "-" then {} else {agent_type: $t} end)
    + (if $p == "-" then {} else {agent_transcript_path: $p} end)'
}

# Runs the hook with STDIN; sets rc, out and err.
run() { # STDIN
  out=$(printf '%s' "$1" | "$S" 2>"$tmp/err"); rc=$?
  err=$(cat "$tmp/err")
}

# Asserts rc 0 and empty stdout and stderr for the last run.
quiet() { # desc
  assert_eq "$1: exit 0" "0" "$rc"
  assert_silent "$1: stdout empty" "$out"
  assert_silent "$1: stderr empty" "$err"
}

notes() { cat "$MUXER_CACHE_DIR/s1.notes" 2>/dev/null; }
count() { notes | wc -l | tr -d ' '; }
no_notes() { # desc
  if [ -e "$MUXER_CACHE_DIR/s1.notes" ]; then
    _bad "$1: no notes file" "(no s1.notes)" "$(notes)"
  else
    _ok "$1: no notes file"
  fi
}

# A transcript of one assistant row with context TOKENS, plus an optional meta file.
transcript() { # NAME TOKENS [META_JSON]
  mkdir -p "$tmp/t"
  jq -nc --argjson n "$2" '{type: "assistant", isSidechain: true,
    message: {role: "assistant", model: "claude-opus-5-5",
      usage: {input_tokens: 1000, cache_read_input_tokens: ($n - 1000),
              cache_creation_input_tokens: 0, output_tokens: 10}}}' > "$tmp/t/$1.jsonl"
  [ -n "${3:-}" ] && printf '%s\n' "$3" > "$tmp/t/$1.meta.json"
  printf '%s\n' "$tmp/t/$1.jsonl"
}

echo "below the warn threshold"
fresh
run "$(stdin_for s1 a1 muxer:builder "$F/agent-small.jsonl")"
quiet "agent-small"
no_notes "agent-small"

echo "at or over the hard threshold"
fresh
run "$(stdin_for s1 a1 muxer:builder "$F/agent-big.jsonl")"
quiet "agent-big"
assert_eq "agent-big: one note" "1" "$(count)"
assert_eq "agent-big: firm wording" \
  "muxer: muxer:builder 'Port the importer' peaked at 364k tokens, far over the 200k target. $FIRM" \
  "$(notes)"
assert_eq "agent-big: id recorded" "a1" "$(cat "$MUXER_CACHE_DIR/s1.sized" 2>/dev/null)"

echo "between the thresholds"
fresh
MUXER_AGENT_HARD_TOKENS=400000 run "$(stdin_for s1 a1 muxer:builder "$F/agent-big.jsonl")"
quiet "hard 400000"
assert_eq "agent-big under a 400k hard threshold: normal wording" \
  "muxer: muxer:builder 'Port the importer' peaked at 364k tokens (target 200k). $NORMAL" \
  "$(notes)"
fresh
p=$(transcript mid 225000 '{"agentType":"muxer:writer","description":"Write the docs"}')
run "$(stdin_for s1 a2 muxer:writer "$p")"
quiet "225k transcript"
assert_eq "225k transcript: normal wording" \
  "muxer: muxer:writer 'Write the docs' peaked at 225k tokens (target 200k). $NORMAL" \
  "$(notes)"
fresh
p=$(transcript edge 200000)
run "$(stdin_for s1 a3 muxer:builder "$p")"
assert_contains "exactly 200000 is at the threshold: note" "peaked at 200k tokens (target 200k)" "$(notes)"
fresh
p=$(transcript under 199999)
run "$(stdin_for s1 a3 muxer:builder "$p")"
no_notes "199999 is under the threshold"
fresh
p=$(transcript hard 250000)
run "$(stdin_for s1 a3 muxer:builder "$p")"
assert_contains "exactly 250000 is at the hard threshold: firm" "far over the 200k target" "$(notes)"

echo "meta file"
mkdir -p "$tmp/nometa"
cp "$F/agent-big.jsonl" "$tmp/nometa/agent-x.jsonl"
fresh
run "$(stdin_for s1 a1 muxer:reviewer "$tmp/nometa/agent-x.jsonl")"
quiet "no meta"
assert_eq "no meta: no quoted part, type from stdin" \
  "muxer: muxer:reviewer peaked at 364k tokens, far over the 200k target. $FIRM" "$(notes)"
fresh
run "$(stdin_for s1 a1 - "$F/agent-big.jsonl")"
quiet "agent_type missing"
assert_eq "agent_type missing: type from meta" \
  "muxer: muxer:builder 'Port the importer' peaked at 364k tokens, far over the 200k target. $FIRM" \
  "$(notes)"
fresh
run "$(stdin_for s1 a1 "" "$F/agent-big.jsonl")"
assert_contains "agent_type empty: type from meta" "muxer: muxer:builder 'Port" "$(notes)"
fresh
run "$(stdin_for s1 a1 - "$tmp/nometa/agent-x.jsonl")"
assert_eq "no agent_type and no meta: agent" \
  "muxer: agent peaked at 364k tokens, far over the 200k target. $FIRM" "$(notes)"
fresh
p=$(transcript badmeta 364000 'not json {')
run "$(stdin_for s1 a1 muxer:builder "$p")"
quiet "malformed meta"
assert_eq "malformed meta: note without the quoted part" \
  "muxer: muxer:builder peaked at 364k tokens, far over the 200k target. $FIRM" "$(notes)"
fresh
p=$(transcript blankdesc 364000 '{"agentType":"muxer:builder","description":"   "}')
run "$(stdin_for s1 a1 - "$p")"
assert_eq "blank description: no quoted part" \
  "muxer: muxer:builder peaked at 364k tokens, far over the 200k target. $FIRM" "$(notes)"

echo "long fields"
long_desc=$(printf 'd%.0s' $(seq 1 90))
long_type=$(printf 't%.0s' $(seq 1 60))
fresh
p=$(transcript long 364000 "$(jq -nc --arg d "$long_desc" '{agentType: "muxer:builder", description: $d}')")
run "$(stdin_for s1 a1 "$long_type" "$p")"
quiet "long fields"
n=$(notes)
assert_eq "long fields: note under 200 characters" "yes" "$([ "${#n}" -lt 200 ] && echo yes || echo "no (${#n})")"
assert_contains "long fields: type cut to 30" "muxer: $(printf 't%.0s' $(seq 1 30)) '" "$n"
assert_contains "long fields: description cut to 40" "'$(printf 'd%.0s' $(seq 1 40))'" "$n"
assert_eq "long fields: ends with the full instruction" "yes" \
  "$([[ "$n" == *" $FIRM" ]] && echo yes || echo no)"
fresh
p=$(transcript longmeta 364000 "$(jq -nc --arg t "$long_type" '{agentType: $t}')")
run "$(stdin_for s1 a1 - "$p")"
assert_contains "meta agentType cut to 30" "muxer: $(printf 't%.0s' $(seq 1 30)) peaked" "$(notes)"

echo "quote and newline in the description"
fresh
p=$(transcript quote 364000 "$(jq -nc '{agentType: "muxer:builder", description: "Fix the user'"'"'s\nlogin"}')")
run "$(stdin_for s1 a1 muxer:builder "$p")"
quiet "quote and newline"
assert_eq "quote and newline removed" \
  "muxer: muxer:builder 'Fix the users login' peaked at 364k tokens, far over the 200k target. $FIRM" \
  "$(notes)"
assert_eq "quote and newline: one line" "1" "$(count)"

echo "one note per agent"
fresh
in=$(stdin_for s1 a1 muxer:builder "$F/agent-big.jsonl")
run "$in"
run "$in"
quiet "same stdin twice"
assert_eq "same stdin twice: one note" "1" "$(count)"
run "$(stdin_for s1 a2 muxer:builder "$F/agent-big.jsonl")"
assert_eq "second agent id: second note" "2" "$(count)"
assert_eq "sized file lists both ids" "a1 a2" "$(tr '\n' ' ' < "$MUXER_CACHE_DIR/s1.sized" | sed 's/ $//')"
fresh
in=$(stdin_for s1 "" muxer:builder "$F/agent-big.jsonl")
run "$in"
run "$in"
assert_eq "empty agent_id: a note each time, no dedupe" "2" "$(count)"
assert_eq "empty agent_id: nothing recorded" "no" "$([ -s "$MUXER_CACHE_DIR/s1.sized" ] && echo yes || echo no)"
fresh
in=$(stdin_for s1 a1 muxer:builder "$F/agent-small.jsonl")
run "$in"
assert_eq "below threshold: id not recorded" "no" "$([ -e "$MUXER_CACHE_DIR/s1.sized" ] && echo yes || echo no)"

echo "thresholds from the environment"
fresh
MUXER_AGENT_WARN_TOKENS=80000 run "$(stdin_for s1 a1 muxer:builder "$F/agent-small.jsonl")"
quiet "warn 80000"
assert_eq "warn 80000: agent-small gets a normal note" \
  "muxer: muxer:builder 'Build the widget' peaked at 90k tokens (target 80k). $NORMAL" "$(notes)"
fresh
MUXER_AGENT_WARN_TOKENS=80000 MUXER_AGENT_HARD_TOKENS=85000 \
  run "$(stdin_for s1 a1 muxer:builder "$F/agent-small.jsonl")"
assert_eq "warn 80000 hard 85000: firm" \
  "muxer: muxer:builder 'Build the widget' peaked at 90k tokens, far over the 80k target. $FIRM" \
  "$(notes)"
fresh
MUXER_AGENT_WARN_TOKENS=400000 run "$(stdin_for s1 a1 muxer:builder "$F/agent-big.jsonl")"
no_notes "warn 400000: agent-big under it"
for v in abc 1e5 -5 " 80000" 12.5 1234567890123456; do
  fresh
  MUXER_AGENT_WARN_TOKENS="$v" MUXER_AGENT_HARD_TOKENS="$v" \
    run "$(stdin_for s1 a1 muxer:builder "$F/agent-big.jsonl")"
  quiet "non-numeric '$v'"
  assert_eq "non-numeric '$v': defaults used" \
    "muxer: muxer:builder 'Port the importer' peaked at 364k tokens, far over the 200k target. $FIRM" \
    "$(notes)"
  fresh
  MUXER_AGENT_WARN_TOKENS="$v" run "$(stdin_for s1 a1 muxer:builder "$F/agent-small.jsonl")"
  no_notes "non-numeric warn '$v': agent-small still under 200k"
done

echo "off switches"
fresh
MUXER_AGENT_SIZE=off run "$(stdin_for s1 a1 muxer:builder "$F/agent-big.jsonl")"
quiet "MUXER_AGENT_SIZE=off"
no_notes "MUXER_AGENT_SIZE=off"
fresh
MUXER_NUDGES=off run "$(stdin_for s1 a1 muxer:builder "$F/agent-big.jsonl")"
quiet "MUXER_NUDGES=off"
no_notes "MUXER_NUDGES=off"
fresh
: > "$MUXER_CACHE_DIR/nudges.off"
run "$(stdin_for s1 a1 muxer:builder "$F/agent-big.jsonl")"
quiet "nudges.off file"
no_notes "nudges.off file"
assert_eq "nudges.off file: nothing recorded" "no" \
  "$([ -e "$MUXER_CACHE_DIR/s1.sized" ] && echo yes || echo no)"

echo "bad transcript paths"
fresh
run "$(stdin_for s1 a1 muxer:builder -)"
quiet "transcript path missing"
no_notes "transcript path missing"
fresh
run "$(stdin_for s1 a1 muxer:builder "")"
quiet "transcript path empty"
no_notes "transcript path empty"
fresh
run "$(stdin_for s1 a1 muxer:builder "$tmp/does-not-exist.jsonl")"
quiet "transcript does not exist"
no_notes "transcript does not exist"
fresh
run "$(stdin_for s1 a1 muxer:builder "$tmp")"
quiet "transcript path is a directory"
no_notes "transcript path is a directory"
fresh
run "$(stdin_for s1 a1 muxer:builder "$F/malformed.jsonl")"
quiet "malformed transcript"
no_notes "malformed transcript"
fresh
run '{"session_id":"s1","agent_id":"a1","agent_transcript_path":42}'
quiet "transcript path is a number"
no_notes "transcript path is a number"

echo "bad stdin"
fresh
run "garbage"
quiet "malformed stdin"
no_notes "malformed stdin"
fresh
run ""
quiet "empty stdin"
no_notes "empty stdin"
fresh
run '["s1"]'
quiet "stdin is an array"
no_notes "stdin is an array"
fresh
run "$(stdin_for "s1/../x" a1 muxer:builder "$F/agent-big.jsonl")"
quiet "session_id with a slash"
assert_eq "session_id with a slash: cache dir still empty" "" "$(ls -A "$MUXER_CACHE_DIR")"
fresh
run "$(stdin_for - a1 muxer:builder "$F/agent-big.jsonl")"
quiet "session_id missing"
assert_eq "session_id missing: cache dir still empty" "" "$(ls -A "$MUXER_CACHE_DIR")"

echo "missing dependencies"
fresh
mkdir -p "$tmp/nolib"
cp "$S" "$tmp/nolib/nudge-agent-size.sh"
out=$(stdin_for s1 a1 muxer:builder "$F/agent-big.jsonl" | "$tmp/nolib/nudge-agent-size.sh" 2>"$tmp/err"); rc=$?
err=$(cat "$tmp/err")
quiet "lib missing"
no_notes "lib missing"
fresh
mkdir -p "$tmp/nojq"
for c in cat dirname grep mkdir; do ln -sf "$(command -v "$c")" "$tmp/nojq/$c"; done
in=$(stdin_for s1 a1 muxer:builder "$F/agent-big.jsonl")
out=$(printf '%s' "$in" | PATH="$tmp/nojq" /bin/bash "$S" 2>"$tmp/err"); rc=$?
err=$(cat "$tmp/err")
quiet "jq missing"
no_notes "jq missing"

finish
