#!/bin/bash
# check-report.sh: a muxer:builder whose brief has a Done contract and whose report
# has no Checks section is sent back once with a fixed reason: a SubagentStop block,
# or a PreToolUse deny of its SubagentHandback call. Everything else (report with
# Checks, no contract, "Done contract: none", other agents, stop_hook_active, a
# second handback, a stop after a handback, MUXER_EVAL_HOOKS off or remind, eval
# mode off, bad input) is silent.
# Every run gets temp cache, state and HOME dirs, and MUXER_EVAL and MUXER_EVAL_HOOKS
# are stripped, so the developer's real state and shell never leak in.
set -u
here=$(cd "$(dirname "$0")" && pwd)
. "$here/helpers.sh"
S="$here/../scripts/check-report.sh"

tmp=$(mktemp -d "${TMPDIR:-/tmp}/muxer-checkreport-test.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
C="$tmp/cache"
T="$tmp/state"
mkdir -p "$tmp/home" "$tmp/empty"

REASON='muxer eval: the brief has a Done contract and this report has no Checks section. Add a section headed Checks with one entry per contract line: the line, then PASS, FAIL or NOT RUN, then the evidence.'

run() { # raw-json-input (extra NAME=value settings via `envs`)
  printf '%s' "$1" | env -u MUXER_EVAL -u MUXER_EVAL_HOOKS HOME="$tmp/home" \
    MUXER_CACHE_DIR="$C" MUXER_STATE_DIR="$T" ${envs:-} /bin/bash "$S"
}
reset() { rm -rf "$C" "$T"; envs=""; }

transcript() { # name brief -> path of a fake subagent transcript whose first user message is the brief
  local f="$tmp/agent-$1.jsonl"
  shift
  {
    jq -cn '{type: "progress", data: {note: "not a message"}}'
    jq -cn --arg b "$1" '{type: "user", isSidechain: true, message: {role: "user", content: $b}}'
    jq -cn '{type: "user", isSidechain: true, message: {role: "user", content: "Done contract\n- run: a later user message never counts"}}'
    jq -cn '{type: "assistant", message: {role: "assistant", content: [{type: "text", text: "working"}]}}'
  } > "$f"
  printf '%s' "$f"
}

call() { # agent_type transcript_path report [stop_hook_active] [session_id]
  jq -cn --arg t "$1" --arg p "$2" --arg r "$3" --argjson a "${4:-false}" --arg s "${5:-sess-1}" \
    '{session_id: $s, cwd: "/work/demo", hook_event_name: "SubagentStop", stop_hook_active: $a,
      agent_id: "a1", agent_type: $t, agent_transcript_path: $p, last_assistant_message: $r}'
}

brief_with() { printf 'Task: fix the parser.\n\n## Files\n- src/parse.sh\n\n%s\n- run: bash tests/test_parse.sh\n' "$1"; }
WITH=$(transcript with "$(brief_with '## Done contract')")
NONE=$(transcript none "$(printf 'Task: rename a var.\n\nDone contract: none (pure rename)\n')")
NONE_BOLD=$(transcript none-bold "$(printf 'Task: rename a var.\n\n**Done contract:** none, pure rename\n')")
MENTION=$(transcript mention "$(printf 'Task: fix it.\n\nSee the done contract rules elsewhere.\n')")
BOLD=$(transcript bold "$(brief_with '**Done contract**')")

NO_CHECKS=$(printf 'Fixed the parser.\n\n## Files\n- src/parse.sh\n\nAll checks pass.\n')
with_checks() { printf 'Fixed the parser.\n\n%s\n- run: bash tests/test_parse.sh -> PASS, 9 passed\n' "$1"; }

# --- contract and no Checks: blocked ---
reset
out=$(run "$(call muxer:builder "$WITH" "$NO_CHECKS")")
assert_valid_json "missing Checks emits valid JSON" "$out"
assert_jq "missing Checks blocks the stop" '.decision' "block" "$out"
assert_jq "block carries the exact reason" '.reason' "$REASON" "$out"
assert_jq "a mid-line mention of checks does not count" '.decision' "block" "$out"

out=$(run "$(call muxer:builder "$BOLD" "")")
assert_jq "bold contract label and empty report block" '.decision' "block" "$out"

out=$(run "$(call muxer:builder "$WITH" "$(with_checks '## Checksums')")")
assert_jq "a Checksums heading is not a Checks section" '.decision' "block" "$out"

ARRAY_T="$tmp/agent-array.jsonl"
jq -cn --arg b "$(brief_with '### DONE CONTRACT')" \
  '{type: "user", message: {role: "user", content: [{type: "text", text: "intro"}, {type: "text", text: $b}]}}' > "$ARRAY_T"
out=$(run "$(call muxer:builder "$ARRAY_T" "$NO_CHECKS")")
assert_jq "brief stored as content blocks is read" '.decision' "block" "$out"

mkdir -p "$tmp/home/t"; cp "$WITH" "$tmp/home/t/agent.jsonl"
out=$(run "$(call muxer:builder "~/t/agent.jsonl" "$NO_CHECKS")")
assert_jq "a path starting with ~/ is expanded" '.decision' "block" "$out"

# --- Checks present: silent ---
assert_silent "markdown Checks heading counts" "$(run "$(call muxer:builder "$WITH" "$(with_checks '## Checks')")")"
assert_silent "bold Checks label counts" "$(run "$(call muxer:builder "$WITH" "$(with_checks '**Checks**')")")"
assert_silent "case and leading blanks do not matter" \
  "$(run "$(call muxer:builder "$WITH" "$(with_checks '  ### CHECKS (3 lines)')")")"
out=$(run "$(call muxer:builder "$WITH" "$(with_checks 'Checks:')")"; echo "rc=$?")
assert_eq "Checks present exits 0 with no output" "rc=0" "$out"
assert_silent "bulleted Checks: label counts" "$(run "$(call muxer:builder "$WITH" "$(with_checks '- Checks:')")")"
assert_silent "numbered Checks item counts" "$(run "$(call muxer:builder "$WITH" "$(with_checks '1. Checks')")")"
assert_silent "numbered Checks item with ) counts" "$(run "$(call muxer:builder "$WITH" "$(with_checks '2) Checks')")")"
assert_silent "numbered Checks heading counts" "$(run "$(call muxer:builder "$WITH" "$(with_checks '### 3. Checks')")")"
assert_silent "Checks table cell counts" "$(run "$(call muxer:builder "$WITH" "$(with_checks '| Checks | Result |')")")"
assert_silent "backticked Checks label counts" "$(run "$(call muxer:builder "$WITH" "$(with_checks '`Checks`')")")"
assert_silent "quoted bold Checks: label counts" "$(run "$(call muxer:builder "$WITH" "$(with_checks '> **Checks:**')")")"

# --- prose that starts with Checks is not a section ---
out=$(run "$(call muxer:builder "$WITH" "$(printf 'Fixed it.\n\nChecks were skipped, sorry\n')")")
assert_jq "Checks were skipped is not a Checks section" '.decision' "block" "$out"
out=$(run "$(call muxer:builder "$WITH" "$(printf 'Fixed it.\n\n- Checks ran fine\n')")")
assert_jq "a bulleted sentence starting with Checks is not a section" '.decision' "block" "$out"
out=$(run "$(call muxer:builder "$WITH" "$(printf 'Fixed it.\n\n2024 Checks\n')")")
assert_jq "a number without . or ) is not list markup" '.decision' "block" "$out"

# --- no contract: silent ---
assert_silent "Done contract: none is not a contract" "$(run "$(call muxer:builder "$NONE" "$NO_CHECKS")")"
assert_silent "bold Done contract: none is not a contract" \
  "$(run "$(call muxer:builder "$NONE_BOLD" "$NO_CHECKS")")"
assert_silent "a mid-line mention of done contract is not a contract" \
  "$(run "$(call muxer:builder "$MENTION" "$NO_CHECKS")")"
none_brief() { transcript "$1" "$(printf 'Task: look something up.\n\n%b\n' "$2")"; }
assert_silent "heading then none on the next line is not a contract" \
  "$(run "$(call muxer:builder "$(none_brief n-next '## Done contract\nnone (lookup only)')" "$NO_CHECKS")")"
assert_silent "heading, blank line, then a bulleted none is not a contract" \
  "$(run "$(call muxer:builder "$(none_brief n-next2 '**Done contract:**\n\n- None, lookup only')" "$NO_CHECKS")")"
assert_silent "Done contract - none is not a contract" \
  "$(run "$(call muxer:builder "$(none_brief n-dash 'Done contract - none')" "$NO_CHECKS")")"
assert_silent "Done contract: n/a is not a contract" \
  "$(run "$(call muxer:builder "$(none_brief n-na 'Done contract: n/a')" "$NO_CHECKS")")"
assert_silent "bulleted Done contract: none is not a contract" \
  "$(run "$(call muxer:builder "$(none_brief n-bullet '- Done contract: none (lookup)')" "$NO_CHECKS")")"
out=$(run "$(call muxer:builder "$(none_brief n-word 'Done contract - nonetheless run the tests')" "$NO_CHECKS")")
assert_jq "none must be a whole word" '.decision' "block" "$out"
out=$(run "$(call muxer:builder "$(none_brief n-end '## Done contract')" "$NO_CHECKS")")
assert_jq "a bare heading at the end of the brief is a contract" '.decision' "block" "$out"
out=$(run "$(call muxer:builder "$(none_brief n-list '5. Done contract\n- run: bash t.sh')" "$NO_CHECKS")")
assert_jq "a numbered Done contract heading is a contract" '.decision' "block" "$out"
out=$(run "$(call muxer:builder "$(none_brief n-two 'Done contract: none\n\n## Done contract\n- run: bash t.sh')" "$NO_CHECKS")")
assert_jq "a real contract wins over a none line" '.decision' "block" "$out"

# --- loop guard and other agents: silent ---
assert_silent "stop_hook_active true: no second block" \
  "$(run "$(call muxer:builder "$WITH" "$NO_CHECKS" true)")"
assert_silent "muxer:reviewer is left alone" "$(run "$(call muxer:reviewer "$WITH" "$NO_CHECKS")")"
assert_silent "prefix match on the type is not enough" \
  "$(run "$(call muxer:builder-x "$WITH" "$NO_CHECKS")")"
assert_silent "empty agent_type is left alone" "$(run "$(call '' "$WITH" "$NO_CHECKS")")"

# --- MUXER_EVAL_HOOKS ---
envs="MUXER_EVAL_HOOKS=off"
assert_silent "MUXER_EVAL_HOOKS=off disables the hook" "$(run "$(call muxer:builder "$WITH" "$NO_CHECKS")")"
envs="MUXER_EVAL_HOOKS=remind"
assert_silent "MUXER_EVAL_HOOKS=remind disables the hook" "$(run "$(call muxer:builder "$WITH" "$NO_CHECKS")")"
envs="MUXER_EVAL_HOOKS=bogus"
out=$(run "$(call muxer:builder "$WITH" "$NO_CHECKS")")
assert_jq "unknown MUXER_EVAL_HOOKS value still checks" '.decision' "block" "$out"
reset

# --- eval mode ---
envs="MUXER_EVAL=off"
assert_silent "MUXER_EVAL=off disables the hook" "$(run "$(call muxer:builder "$WITH" "$NO_CHECKS")")"
reset

mkdir -p "$C"; printf 'off\n' > "$C/sess-1.eval"
assert_silent "session mode off disables the hook" \
  "$(run "$(call muxer:builder "$WITH" "$NO_CHECKS" false sess-1)")"
out=$(run "$(call muxer:builder "$WITH" "$NO_CHECKS" false sess-2)")
assert_jq "another session is still checked" '.decision' "block" "$out"
reset

out=$(run "$(call muxer:builder "$WITH" "$NO_CHECKS" false 'bad/../id')")
assert_jq "failed eval-mode lookup counts as on" '.decision' "block" "$out"

# --- PreToolUse on SubagentHandback ---
# Layout as Claude Code keeps it: <dir>/<session>.jsonl is the main transcript and
# <dir>/<session>/subagents/agent-<agent_id>.jsonl is the subagent's own.
P="$tmp/proj"
mkdir -p "$P/sess-1/subagents"
: > "$P/sess-1.jsonl"
cp "$WITH" "$P/sess-1/subagents/agent-a7.jsonl"
cp "$WITH" "$P/sess-1/subagents/agent-a8.jsonl"
cp "$WITH" "$P/sess-1/subagents/agent-a9.jsonl"
cp "$NONE" "$P/sess-1/subagents/agent-n1.jsonl"

pre() { # agent_type transcript_path message [agent_id] [session_id] [tool_name]
  jq -cn --arg t "$1" --arg p "$2" --arg m "$3" --arg a "${4-a7}" --arg s "${5-sess-1}" \
    --arg n "${6:-SubagentHandback}" \
    '{session_id: $s, transcript_path: $p, cwd: "/work/demo", hook_event_name: "PreToolUse",
      tool_name: $n, tool_input: {message: $m}, tool_use_id: "toolu_1", agent_type: $t}
     + (if $a == "" then {} else {agent_id: $a} end)'
}
MAIN="$P/sess-1.jsonl"

reset
in=$(pre muxer:builder "$MAIN" "$NO_CHECKS")
out=$(run "$in")
assert_valid_json "handback without Checks emits valid JSON" "$out"
assert_jq "handback without Checks is denied" '.hookSpecificOutput.permissionDecision' "deny" "$out"
assert_jq "deny names the PreToolUse event" '.hookSpecificOutput.hookEventName' "PreToolUse" "$out"
assert_jq "deny carries the exact reason" '.hookSpecificOutput.permissionDecisionReason' "$REASON" "$out"
assert_jq "deny output has no top-level decision" '.decision // "none"' "none" "$out"
assert_eq "deny leaves a marker for this session and agent" "yes" \
  "$([ -f "$C/sess-1.a7.builder-handback" ] && echo yes || echo no)"
assert_silent "identical handback a second time is allowed" "$(run "$in")"
out=$(run "$(pre muxer:builder "$MAIN" "$NO_CHECKS" a8)")
assert_jq "another builder in the session is still checked" '.hookSpecificOutput.permissionDecision' "deny" "$out"

reset
assert_silent "handback with a Checks section is allowed" \
  "$(run "$(pre muxer:builder "$MAIN" "$(with_checks '## Checks')")")"
assert_silent "handback for a Done contract: none brief is allowed" \
  "$(run "$(pre muxer:builder "$MAIN" "$NO_CHECKS" n1)")"
out=$(run "$(pre muxer:builder "$P/sess-1/subagents/agent-a9.jsonl" "$NO_CHECKS" a9)")
assert_jq "transcript_path that is the agent's own file is read" '.hookSpecificOutput.permissionDecision' "deny" "$out"

reset
out=$(run "$(pre muxer:builder "$MAIN" "$NO_CHECKS" agent-a7)")
assert_jq "an agent- prefixed id maps to the same file name" '.hookSpecificOutput.permissionDecision' "deny" "$out"

reset
in=$(pre muxer:builder "/nowhere/sess-1.jsonl" "$NO_CHECKS" | jq -c --arg p "$WITH" '. + {agent_transcript_path: $p}')
out=$(run "$in")
assert_jq "agent_transcript_path wins when present" '.hookSpecificOutput.permissionDecision' "deny" "$out"

reset
assert_silent "muxer:reviewer handback is left alone" "$(run "$(pre muxer:reviewer "$MAIN" "$NO_CHECKS")")"
assert_silent "another tool name is left alone" "$(run "$(pre muxer:builder "$MAIN" "$NO_CHECKS" a7 sess-1 Bash)")"
assert_silent "no agent_id: allowed, no marker key" "$(run "$(pre muxer:builder "$MAIN" "$NO_CHECKS" "")")"
assert_silent "no session_id: allowed, no marker key" "$(run "$(pre muxer:builder "$MAIN" "$NO_CHECKS" a7 "")")"
assert_silent "an agent_id with a slash: allowed" "$(run "$(pre muxer:builder "$MAIN" "$NO_CHECKS" '../a7')")"
out=$(run "$(pre muxer:builder "$tmp/gone.jsonl" "$NO_CHECKS")" 2>&1; echo "rc=$?")
assert_eq "missing subagent transcript: allowed, exit 0" "rc=0" "$out"
reset
printf 'not a dir' > "$tmp/cachefile"
out=$(printf '%s' "$(pre muxer:builder "$MAIN" "$NO_CHECKS")" | env -u MUXER_EVAL -u MUXER_EVAL_HOOKS \
  HOME="$tmp/home" MUXER_CACHE_DIR="$tmp/cachefile" MUXER_STATE_DIR="$T" /bin/bash "$S" 2>&1; echo "rc=$?")
assert_eq "marker cannot be written: allowed, exit 0" "rc=0" "$out"
envs="MUXER_EVAL_HOOKS=off"
assert_silent "MUXER_EVAL_HOOKS=off: handback allowed" "$(run "$(pre muxer:builder "$MAIN" "$NO_CHECKS")")"
envs="MUXER_EVAL=off"
assert_silent "eval mode off: handback allowed" "$(run "$(pre muxer:builder "$MAIN" "$NO_CHECKS")")"
reset
assert_silent "unknown hook_event_name is ignored" \
  "$(run "$(call muxer:builder "$WITH" "$NO_CHECKS" | jq -c '.hook_event_name = "PostToolUse"')")"

# Done-contract cases through the handback path.
reset
cp "$WITH" "$P/sess-1/subagents/agent-c1.jsonl"
cp "$WITH" "$P/sess-1/subagents/agent-c2.jsonl"
assert_silent "handback whose report has - Checks: is allowed" \
  "$(run "$(pre muxer:builder "$MAIN" "$(with_checks '- Checks:')" c1)")"
out=$(run "$(pre muxer:builder "$MAIN" "$(printf 'Done.\n\nChecks were skipped, sorry\n')" c2)")
assert_jq "handback whose only mention is Checks were skipped is denied" \
  '.hookSpecificOutput.permissionDecision' "deny" "$out"
none_t="$P/sess-1/subagents/agent-c3.jsonl"
jq -cn --arg b "$(printf 'Task: find the config path.\n\n## Done contract\nnone (lookup only)\n')" \
  '{type: "user", message: {role: "user", content: $b}}' > "$none_t"
assert_silent "handback for a heading-then-none brief with no Checks is allowed" \
  "$(run "$(pre muxer:builder "$MAIN" "$NO_CHECKS" c3)")"

# --- old markers are removed when a marker is written ---
reset
mkdir -p "$C/sub"
for f in old.a.builder-handback old.b.reviewer-handback old.c.eval old.d.builder-handback.bak \
  sub/old.e.builder-handback; do
  : > "$C/$f"; touch -t 202001010000 "$C/$f"
done
: > "$C/fresh.f.builder-handback"
day_ago=$(date -v-1d +%Y%m%d%H%M 2>/dev/null || date -d '1 day ago' +%Y%m%d%H%M 2>/dev/null)
: > "$C/day.g.reviewer-handback"; touch -t "$day_ago" "$C/day.g.reviewer-handback"
cp "$WITH" "$P/sess-1/subagents/agent-p1.jsonl"
run "$(pre muxer:builder "$MAIN" "$NO_CHECKS" p1)" >/dev/null
gone() { [ -e "$C/$1" ] && echo kept || echo gone; }
assert_eq "an old builder marker is removed" "gone" "$(gone old.a.builder-handback)"
assert_eq "an old reviewer marker is removed" "gone" "$(gone old.b.reviewer-handback)"
assert_eq "an old file with another suffix is kept" "kept" "$(gone old.c.eval)"
assert_eq "an old file with a longer suffix is kept" "kept" "$(gone old.d.builder-handback.bak)"
assert_eq "an old marker below the cache dir is kept" "kept" "$(gone sub/old.e.builder-handback)"
assert_eq "a fresh marker is kept" "kept" "$(gone fresh.f.builder-handback)"
assert_eq "a marker one day old is kept" "kept" "$(gone day.g.reviewer-handback)"
assert_eq "the new marker is written" "kept" "$(gone sess-1.p1.builder-handback)"
reset

# --- SubagentStop after a SubagentHandback call ---
handback_transcript() { # name brief -> transcript whose builder delivered through SubagentHandback
  local f
  f=$(transcript "$1" "$2")
  jq -cn '{type: "assistant", message: {role: "assistant", content: [
    {type: "tool_use", id: "toolu_9", name: "SubagentHandback", input: {message: "Done.\n\n## Checks\n- PASS"}}]}}' >> "$f"
  printf '%s' "$f"
}
HB=$(handback_transcript hb "$(brief_with '## Done contract')")
reset
assert_silent "transcript with a SubagentHandback call: stop is silent" \
  "$(run "$(call muxer:builder "$HB" "$NO_CHECKS")")"
MENTION_HB=$(transcript mention-hb "$(brief_with '## Done contract')")
jq -cn '{type: "assistant", message: {role: "assistant", content: [{type: "text", text: "I will call \"SubagentHandback\" next"}]}}' >> "$MENTION_HB"
out=$(run "$(call muxer:builder "$MENTION_HB" "$NO_CHECKS")")
assert_jq "a text mention of SubagentHandback does not count" '.decision' "block" "$out"
BROKEN_HB=$(handback_transcript broken-hb "$(brief_with '## Done contract')")
printf '{"type": "assistant", "SubagentHandback"\n' >> "$BROKEN_HB"
assert_silent "a broken line does not hide the handback call" \
  "$(run "$(call muxer:builder "$BROKEN_HB" "$NO_CHECKS")")"

# The PreToolUse marker covers a transcript that has not caught up yet.
reset
cp "$WITH" "$P/sess-1/subagents/agent-a1.jsonl"
run "$(pre muxer:builder "$MAIN" "$(with_checks '## Checks')" a1)" >/dev/null
assert_silent "marker from the PreToolUse path silences the stop" \
  "$(run "$(call muxer:builder "$WITH" "$NO_CHECKS")")"
out=$(run "$(call muxer:builder "$WITH" "$NO_CHECKS" false sess-2)")
assert_jq "the marker is per session" '.decision' "block" "$out"
reset

# --- fail-open ---
out=$(run "$(call muxer:builder "$tmp/missing.jsonl" "$NO_CHECKS")" 2>&1; echo "rc=$?")
assert_eq "missing transcript: no output, exit 0" "rc=0" "$out"
printf 'not json\n' > "$tmp/bad.jsonl"
out=$(run "$(call muxer:builder "$tmp/bad.jsonl" "$NO_CHECKS")" 2>&1; echo "rc=$?")
assert_eq "unreadable transcript: no output, exit 0" "rc=0" "$out"
out=$(run "$(call muxer:builder "" "$NO_CHECKS")" 2>&1; echo "rc=$?")
assert_eq "no transcript path: no output, exit 0" "rc=0" "$out"
out=$(run 'garbage' 2>&1; echo "rc=$?")
assert_eq "garbage input: no output, exit 0" "rc=0" "$out"
out=$(run '' 2>&1; echo "rc=$?")
assert_eq "empty stdin: no output, exit 0" "rc=0" "$out"
out=$(call muxer:builder "$WITH" "$NO_CHECKS" | env -u MUXER_EVAL -u MUXER_EVAL_HOOKS PATH="$tmp/empty" \
  /bin/bash "$S" 2>&1; echo "rc=$?")
assert_eq "missing jq: no output, exit 0" "rc=0" "$out"

finish
