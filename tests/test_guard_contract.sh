#!/bin/bash
# guard-contract.sh: a brief to muxer:builder with no Done contract is denied (block),
# gets a reminder with no permission decision (remind) or is let through (off). Other subagents, eval mode
# off and bad input all pass silently.
# Every run gets temp cache, state and HOME dirs, and MUXER_EVAL and MUXER_EVAL_HOOKS
# are stripped, so the developer's real state and shell never leak in.
set -u
here=$(cd "$(dirname "$0")" && pwd)
. "$here/helpers.sh"
S="$here/../scripts/guard-contract.sh"

tmp=$(mktemp -d "${TMPDIR:-/tmp}/muxer-contract-test.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
C="$tmp/cache"
T="$tmp/state"
mkdir -p "$tmp/home" "$tmp/empty"

REASON='muxer eval: this brief has no Done contract. End it with a section headed Done contract that lists run, see or judge lines, or write Done contract: none (reason) for work that needs none. MUXER_EVAL_HOOKS=remind or off relaxes this check.'

run() { # raw-json-input (extra NAME=value settings via `envs`)
  printf '%s' "$1" | env -u MUXER_EVAL -u MUXER_EVAL_HOOKS HOME="$tmp/home" \
    MUXER_CACHE_DIR="$C" MUXER_STATE_DIR="$T" ${envs:-} /bin/bash "$S"
}
reset() { rm -rf "$C" "$T"; envs=""; }

call() { # subagent_type prompt [session_id]
  jq -cn --arg t "$1" --arg p "$2" --arg s "${3:-sess-1}" \
    '{session_id: $s, hook_event_name: "PreToolUse", tool_name: "Agent",
      tool_input: {subagent_type: $t, description: "task", prompt: $p}}'
}

NO_CONTRACT=$(printf 'Task: fix the parser.\n\n## Files\n- src/parse.sh\n\nSee the done contract rules elsewhere.\n')
with_contract() { printf 'Task: fix the parser.\n\n%s\n- run: bash tests/test_parse.sh\n' "$1"; }

# --- block (default): a builder brief with no contract is denied ---
reset
out=$(run "$(call muxer:builder "$NO_CONTRACT")")
assert_valid_json "missing contract emits valid JSON" "$out"
assert_jq "missing contract names the event" '.hookSpecificOutput.hookEventName' "PreToolUse" "$out"
assert_jq "missing contract is denied" '.hookSpecificOutput.permissionDecision' "deny" "$out"
assert_jq "deny carries the exact reason" '.hookSpecificOutput.permissionDecisionReason' "$REASON" "$out"
assert_jq "a mid-line mention of done contract does not count" \
  '.hookSpecificOutput.permissionDecision' "deny" "$out"

out=$(run "$(call muxer:builder "")")
assert_jq "empty prompt is denied" '.hookSpecificOutput.permissionDecision' "deny" "$out"

envs="MUXER_EVAL_HOOKS=bogus"
out=$(run "$(call muxer:builder "$NO_CONTRACT")")
assert_jq "unknown MUXER_EVAL_HOOKS value blocks" '.hookSpecificOutput.permissionDecision' "deny" "$out"
reset

# --- contract present: silent ---
assert_silent "markdown heading counts" "$(run "$(call muxer:builder "$(with_contract '## Done contract')")")"
assert_silent "bold label counts" "$(run "$(call muxer:builder "$(with_contract '**Done contract**')")")"
assert_silent "none line counts" \
  "$(run "$(call muxer:builder "$(printf 'Task: rename a var.\n\nDone contract: none (pure rename)\n')")")"
assert_silent "case and leading blanks do not matter" \
  "$(run "$(call muxer:builder "$(with_contract '   ### DONE CONTRACT')")")"
out=$(run "$(call muxer:builder "$(with_contract '## Done contract')")"; echo "rc=$?")
assert_eq "contract present exits 0 with no output" "rc=0" "$out"
assert_silent "numbered label counts" "$(run "$(call muxer:builder "$(with_contract '5. Done contract')")")"
assert_silent "numbered label with ) counts" "$(run "$(call muxer:builder "$(with_contract '5) Done contract')")")"
assert_silent "numbered heading counts" "$(run "$(call muxer:builder "$(with_contract '## 5. Done contract')")")"
assert_silent "bulleted none line counts" \
  "$(run "$(call muxer:builder "$(printf 'Task: look it up.\n\n- Done contract: none (lookup)\n')")")"
assert_silent "quoted label counts" "$(run "$(call muxer:builder "$(with_contract '> **Done contract**')")")"
assert_silent "table cell label counts" "$(run "$(call muxer:builder "$(with_contract '| Done contract |')")")"
assert_silent "backticked label counts" "$(run "$(call muxer:builder "$(with_contract '`Done contract`')")")"
out=$(run "$(call muxer:builder "$(with_contract 'Step 5 has the done contract')")")
assert_jq "a sentence that mentions the contract does not count" \
  '.hookSpecificOutput.permissionDecision' "deny" "$out"
out=$(run "$(call muxer:builder "$(with_contract '2024 Done contract')")")
assert_jq "a number without . or ) is not list markup" \
  '.hookSpecificOutput.permissionDecision' "deny" "$out"

# --- other calls: silent ---
assert_silent "muxer:scout without contract is left alone" "$(run "$(call muxer:scout "$NO_CONTRACT")")"
assert_silent "general-purpose without contract is left alone" \
  "$(run "$(call general-purpose "$NO_CONTRACT")")"
assert_silent "prefix match on the type is not enough" \
  "$(run "$(call muxer:builder-x "$NO_CONTRACT")")"
assert_silent "missing subagent_type is left alone" \
  "$(run '{"session_id":"sess-1","tool_input":{"prompt":"no contract"}}')"

# --- MUXER_EVAL_HOOKS ---
envs="MUXER_EVAL_HOOKS=off"
assert_silent "MUXER_EVAL_HOOKS=off disables the hook" "$(run "$(call muxer:builder "$NO_CONTRACT")")"
reset

envs="MUXER_EVAL_HOOKS=remind"
out=$(run "$(call muxer:builder "$NO_CONTRACT")")
assert_valid_json "remind emits valid JSON" "$out"
assert_jq "remind makes no permission decision" '.hookSpecificOutput | has("permissionDecision")' "false" "$out"
assert_jq "remind gives no permission reason" '.hookSpecificOutput | has("permissionDecisionReason")' "false" "$out"
assert_jq "remind names the event" '.hookSpecificOutput.hookEventName' "PreToolUse" "$out"
assert_jq "remind passes the text to Claude" '.hookSpecificOutput.additionalContext' "$REASON" "$out"
assert_silent "remind stays silent when the contract is there" \
  "$(run "$(call muxer:builder "$(with_contract '## Done contract')")")"
reset

# --- eval mode ---
envs="MUXER_EVAL=off"
out=$(run "$(call muxer:builder "$NO_CONTRACT")"; echo "rc=$?")
assert_eq "MUXER_EVAL=off: no output, exit 0" "rc=0" "$out"
reset

envs="MUXER_EVAL=full"
out=$(run "$(call muxer:builder "$NO_CONTRACT")")
assert_jq "eval mode full still checks" '.hookSpecificOutput.permissionDecision' "deny" "$out"
reset

mkdir -p "$C"; printf 'off\n' > "$C/sess-1.eval"
assert_silent "session mode off disables the check" "$(run "$(call muxer:builder "$NO_CONTRACT" sess-1)")"
out=$(run "$(call muxer:builder "$NO_CONTRACT" sess-2)")
assert_jq "another session is still checked" '.hookSpecificOutput.permissionDecision' "deny" "$out"
reset

mkdir -p "$T"; printf 'off\n' > "$T/eval-mode"
assert_silent "saved mode off disables the check" "$(run "$(call muxer:builder "$NO_CONTRACT")")"
reset

out=$(run "$(call muxer:builder "$NO_CONTRACT" 'bad/../id')")
assert_jq "failed eval-mode lookup counts as on" '.hookSpecificOutput.permissionDecision' "deny" "$out"

envs="MUXER_EVAL=off"
assert_silent "no session_id still reads the mode" \
  "$(run '{"tool_input":{"subagent_type":"muxer:builder","prompt":"no contract"}}')"
reset

# --- fail-open ---
out=$(run 'garbage' 2>&1; echo "rc=$?")
assert_eq "garbage input: no output, exit 0" "rc=0" "$out"
out=$(run '' 2>&1; echo "rc=$?")
assert_eq "empty stdin: no output, exit 0" "rc=0" "$out"
out=$(call muxer:builder "$NO_CONTRACT" | env -u MUXER_EVAL -u MUXER_EVAL_HOOKS PATH="$tmp/empty" \
  /bin/bash "$S" 2>&1; echo "rc=$?")
assert_eq "missing jq: no output, exit 0" "rc=0" "$out"

finish
