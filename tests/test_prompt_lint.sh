#!/bin/bash
# prompt-lint.sh: brief mode lints a subagent prompt and reminds (default), denies
# (block) or stays silent (off). Session mode lints the project's instruction files
# and prints one systemMessage line. Bad input, a missing jq and a missing
# check-prompts.sh all pass silently.
# Every run gets a temp HOME, and MUXER_PROMPT_LINT, MUXER_PROMPT_LINT_RULES and
# CLAUDE_PROJECT_DIR are stripped, so the developer's real shell never leaks in.
# Project fixtures live in the temp dir.
set -u
here=$(cd "$(dirname "$0")" && pwd)
. "$here/helpers.sh"
S="$here/../scripts/prompt-lint.sh"
LINT="$(cd "$here/../scripts" && pwd)/check-prompts.sh"

tmp=$(mktemp -d "${TMPDIR:-/tmp}/muxer-prompt-lint-test.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/home"
tmp=$(cd "$tmp" && pwd)

run() { # mode raw-input (extra NAME=value settings via `envs`)
  printf '%s' "$2" | env -u MUXER_PROMPT_LINT -u MUXER_PROMPT_LINT_RULES -u CLAUDE_PROJECT_DIR \
    HOME="$tmp/home" ${envs:-} /bin/bash "$S" "$1"
}
reset() { envs=""; }
reset

call() { # prompt [subagent_type]
  jq -cn --arg p "$1" --arg t "${2:-muxer:builder}" \
    '{session_id: "s", hook_event_name: "PreToolUse", tool_name: "Agent",
      tool_input: {subagent_type: $t, description: "task", prompt: $p}}'
}
start() { # cwd
  jq -cn --arg d "$1" '{session_id: "s", hook_event_name: "SessionStart", source: "startup", cwd: $d}'
}

FLAGGED=$(printf 'Fix the parser.\nYou MUST double-check your work.\n')
HEAD='muxer prompt lint: this brief has wording that Anthropic'"'"'s harness guidance lists as an antipattern. Findings: line 2 booster "MUST"; line 2 verification-ritual "double-check".'
REMIND='The call was not blocked. Leave the wording if it is quoted material, otherwise keep it out of later briefs. MUXER_PROMPT_LINT=off disables this check.'
BLOCK='The call was blocked. Reword the brief and send it again, or set MUXER_PROMPT_LINT=remind.'
first='split("\n")[0]'
last='split("\n")[-1]'

# --- brief: clean and flagged ---
assert_silent "clean brief is silent" "$(run brief "$(call 'Fix the parser in src/parse.sh and run its tests.')")"
assert_silent "empty prompt is silent" "$(run brief "$(call '')")"
assert_silent "missing prompt is silent" "$(run brief '{"tool_input":{"subagent_type":"muxer:builder"}}')"

out=$(run brief "$(call "$FLAGGED")")
assert_valid_json "remind emits valid JSON" "$out"
assert_jq "remind names the event" '.hookSpecificOutput.hookEventName' "PreToolUse" "$out"
assert_jq "remind makes no permission decision" '.hookSpecificOutput | has("permissionDecision")' "false" "$out"
assert_jq "remind gives no permission reason" '.hookSpecificOutput | has("permissionDecisionReason")' "false" "$out"
assert_jq "remind lists the findings" ".hookSpecificOutput.additionalContext | $first" "$HEAD" "$out"
assert_jq "remind ends with the remind text" ".hookSpecificOutput.additionalContext | $last" "$REMIND" "$out"
ctx=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.additionalContext')
assert_contains "remind carries the booster hint" $'\nbooster: ' "$ctx"
assert_contains "remind carries the verification-ritual hint" $'\nverification-ritual: ' "$ctx"
assert_not_contains "no hint for a rule that did not fire" "reasoning-scaffold:" "$ctx"
assert_not_contains "the lint summary line is left out" "check-prompts:" "$ctx"
assert_jq "message has 4 lines" '.hookSpecificOutput.additionalContext | split("\n") | length' "4" "$out"

envs="MUXER_PROMPT_LINT=block"
out=$(run brief "$(call "$FLAGGED")")
assert_valid_json "block emits valid JSON" "$out"
assert_jq "block names the event" '.hookSpecificOutput.hookEventName' "PreToolUse" "$out"
assert_jq "block denies" '.hookSpecificOutput.permissionDecision' "deny" "$out"
assert_jq "block reason lists the findings" ".hookSpecificOutput.permissionDecisionReason | $first" "$HEAD" "$out"
assert_jq "block reason ends with the block text" ".hookSpecificOutput.permissionDecisionReason | $last" "$BLOCK" "$out"
assert_jq "block adds no context" '.hookSpecificOutput | has("additionalContext")' "false" "$out"
assert_silent "block stays silent on a clean brief" "$(run brief "$(call 'Fix the parser.')")"
reset

envs="MUXER_PROMPT_LINT=off"
out=$(run brief "$(call "$FLAGGED")"; echo "rc=$?")
assert_eq "off: no output, exit 0" "rc=0" "$out"
reset

envs="MUXER_PROMPT_LINT=bogus"
out=$(run brief "$(call "$FLAGGED")")
assert_jq "unknown value reminds" ".hookSpecificOutput.additionalContext | $last" "$REMIND" "$out"
assert_jq "unknown value makes no permission decision" '.hookSpecificOutput | has("permissionDecision")' "false" "$out"
reset

# --- brief: finding cap ---
MANY=$(for i in 1 2 3 4 5 6 7 8; do printf 'Rule %s: you MUST keep it.\n' "$i"; done)
out=$(run brief "$(call "$MANY")")
ctx=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.additionalContext')
assert_contains "the 6th finding is listed" 'line 6 booster "MUST"; and 2 more.' "$ctx"
assert_not_contains "the 7th finding is not listed" 'line 7 ' "$ctx"
SEVEN=$(printf '%s\n' "$MANY" | head -n 7)
ctx=$(run brief "$(call "$SEVEN")" | jq -r '.hookSpecificOutput.additionalContext')
assert_contains "7 findings: and 1 more" 'line 6 booster "MUST"; and 1 more.' "$ctx"
SIX=$(printf '%s\n' "$MANY" | head -n 6)
ctx=$(run brief "$(call "$SIX")" | jq -r '.hookSpecificOutput.additionalContext')
assert_contains "6 findings are all listed" 'line 6 booster "MUST".' "$ctx"
assert_not_contains "6 findings: no and N more" "more." "$ctx"

# --- brief: skipped agent types ---
for t in muxer:codex muxer:gemini muxer:neon muxer:neon-consult; do
  assert_silent "$t brief is not linted" "$(run brief "$(call "$FLAGGED" "$t")")"
done
out=$(run brief "$(call "$FLAGGED" muxer:neon-x)")
assert_jq "prefix match on a skipped type is not enough" \
  '.hookSpecificOutput.hookEventName' "PreToolUse" "$out"
out=$(run brief "$(jq -cn --arg p "$FLAGGED" '{tool_input: {prompt: $p}}')")
assert_jq "missing subagent_type is linted" '.hookSpecificOutput.hookEventName' "PreToolUse" "$out"

# --- brief: rules ---
BUDGET='Summarise the log. Stay under 300 words.'
assert_silent "default rules leave a word cap alone" "$(run brief "$(call "$BUDGET")")"

envs="MUXER_PROMPT_LINT_RULES=all"
ctx=$(run brief "$(call "$BUDGET")" | jq -r '.hookSpecificOutput.additionalContext')
assert_contains "all: the word cap is flagged" 'line 1 fixed-budget "under 300 words"' "$ctx"
assert_contains "all: the fixed-budget hint is there" $'\nfixed-budget: ' "$ctx"
reset

envs="MUXER_PROMPT_LINT_RULES=fixed-budget"
ctx=$(run brief "$(call "$BUDGET You MUST stop.")" | jq -r '.hookSpecificOutput.additionalContext')
assert_contains "a custom list runs its rule" 'fixed-budget "under 300 words"' "$ctx"
assert_not_contains "a custom list leaves other rules off" 'booster "MUST"' "$ctx"
reset

for v in bogus 'booster,,fixed-budget' 'BOOSTER'; do
  envs="MUXER_PROMPT_LINT_RULES=$v"
  ctx=$(run brief "$(call "$BUDGET You MUST stop.")" | jq -r '.hookSpecificOutput.additionalContext')
  assert_contains "rejected rules '$v' fall back to the default" 'line 1 booster "MUST".' "$ctx"
  assert_not_contains "rejected rules '$v' do not run fixed-budget" 'fixed-budget' "$ctx"
  reset
done

# --- brief: bad input ---
out=$(run brief 'not json'; echo "rc=$?")
assert_eq "bad JSON: no output, exit 0" "rc=0" "$out"
out=$(run brief ''; echo "rc=$?")
assert_eq "empty stdin: no output, exit 0" "rc=0" "$out"
out=$(run '' "$(call "$FLAGGED")"; echo "rc=$?")
assert_eq "no mode: no output, exit 0" "rc=0" "$out"
out=$(run bogus "$(call "$FLAGGED")"; echo "rc=$?")
assert_eq "unknown mode: no output, exit 0" "rc=0" "$out"

# A copy of the hook with no check-prompts.sh next to it.
mkdir -p "$tmp/alone"
cp "$S" "$tmp/alone/prompt-lint.sh"
out=$(printf '%s' "$(call "$FLAGGED")" | env -u MUXER_PROMPT_LINT HOME="$tmp/home" /bin/bash "$tmp/alone/prompt-lint.sh" brief; echo "rc=$?")
assert_eq "missing check-prompts.sh: no output, exit 0" "rc=0" "$out"

# A PATH with the tools the hook uses, minus jq.
mkdir -p "$tmp/bin"
for tool in bash cat dirname awk sed grep tail; do ln -s "$(command -v "$tool")" "$tmp/bin/$tool"; done
out=$(printf '%s' "$(call "$FLAGGED")" | env -u MUXER_PROMPT_LINT PATH="$tmp/bin" HOME="$tmp/home" /bin/bash "$S" brief; echo "rc=$?")
assert_eq "missing jq: no output, exit 0" "rc=0" "$out"

# --- session ---
P="$tmp/proj"
mkdir -p "$P"
printf '# Project\n\nYou MUST think step by step.\n' > "$P/CLAUDE.md"
EMPTY="$tmp/empty"
mkdir -p "$EMPTY"
CLEAN="$tmp/clean"
mkdir -p "$CLEAN"
printf '# Project\n\nRun the tests with make test.\n' > "$CLEAN/CLAUDE.md"
SMSG="muxer prompt lint: 2 candidate antipatterns in this project's instruction files (booster 1, reasoning-scaffold 1). List them: $LINT --project $P. MUXER_PROMPT_LINT=off silences this line."

out=$(run session "$(start "$P")")
assert_valid_json "session emits valid JSON" "$out"
assert_jq "session message is exact" '.systemMessage' "$SMSG" "$out"
assert_jq "session adds nothing to Claude's context" 'has("hookSpecificOutput")' "false" "$out"

assert_silent "session: no instruction files is silent" "$(run session "$(start "$EMPTY")")"
assert_silent "session: clean instruction files are silent" "$(run session "$(start "$CLEAN")")"

ONE="$tmp/one"
mkdir -p "$ONE/.claude/agents"
printf 'Stay under 300 words.\n' > "$ONE/.claude/agents/a.md"
out=$(run session "$(start "$ONE")")
assert_contains "session: a count of 1 is singular" \
  "1 candidate antipattern in this project's instruction files (fixed-budget 1)." \
  "$(printf '%s' "$out" | jq -r '.systemMessage')"

envs="MUXER_PROMPT_LINT_RULES=booster"
out=$(run session "$(start "$P")")
assert_jq "session runs every rule whatever the brief rules" '.systemMessage' "$SMSG" "$out"
reset

ALLOWED="$tmp/allowed"
mkdir -p "$ALLOWED/.claude"
printf 'You MUST think step by step.\n' > "$ALLOWED/CLAUDE.md"
printf 'booster\tCLAUDE.md\tMUST think\tquoted rule\nreasoning-scaffold\tCLAUDE.md\tthink step by step\tquoted rule\n' \
  > "$ALLOWED/.claude/prompt-lint.allow"
assert_silent "session: the project allow file suppresses every finding" "$(run session "$(start "$ALLOWED")")"

envs="CLAUDE_PROJECT_DIR=$P"
out=$(run session "$(start "$EMPTY")")
assert_jq "session: CLAUDE_PROJECT_DIR wins over .cwd" '.systemMessage' "$SMSG" "$out"
out=$(run session '')
assert_jq "session: CLAUDE_PROJECT_DIR works with empty stdin" '.systemMessage' "$SMSG" "$out"
reset

envs="CLAUDE_PROJECT_DIR=$EMPTY"
assert_silent "session: a clean CLAUDE_PROJECT_DIR is used, not .cwd" "$(run session "$(start "$P")")"
reset

envs="CLAUDE_PROJECT_DIR=$tmp/nope"
out=$(run session "$(start "$P")")
assert_jq "session: a CLAUDE_PROJECT_DIR that is not a directory falls back to .cwd" '.systemMessage' "$SMSG" "$out"
reset

envs="MUXER_PROMPT_LINT=block"
out=$(run session "$(start "$P")")
assert_jq "session: block behaves like remind" '.systemMessage' "$SMSG" "$out"
reset

envs="MUXER_PROMPT_LINT=off"
out=$(run session "$(start "$P")"; echo "rc=$?")
assert_eq "session: off gives no output, exit 0" "rc=0" "$out"
reset

SP="$tmp/with space"
mkdir -p "$SP"
printf 'IMPORTANT: keep it.\n' > "$SP/CLAUDE.md"
out=$(run session "$(start "$SP")")
assert_contains "session: a path with a space is quoted" "--project '$SP'." "$(printf '%s' "$out" | jq -r '.systemMessage')"

for bad in 'not json' '' '{"cwd":""}' '{"cwd":"'"$tmp"'/nope"}' '{"hook_event_name":"SessionStart"}'; do
  out=$(run session "$bad"; echo "rc=$?")
  assert_eq "session: unusable input '$bad' gives no output, exit 0" "rc=0" "$out"
done

out=$(printf '%s' "$(start "$P")" | env -u MUXER_PROMPT_LINT -u CLAUDE_PROJECT_DIR HOME="$tmp/home" /bin/bash "$tmp/alone/prompt-lint.sh" session; echo "rc=$?")
assert_eq "session: missing check-prompts.sh gives no output, exit 0" "rc=0" "$out"

BROKEN="$tmp/broken"
mkdir -p "$BROKEN/.claude"
printf 'You MUST think step by step.\n' > "$BROKEN/CLAUDE.md"
printf 'booster\tCLAUDE.md\n' > "$BROKEN/.claude/prompt-lint.allow"
out=$(run session "$(start "$BROKEN")"; echo "rc=$?")
assert_eq "session: a failing lint (malformed allow file) gives no output, exit 0" "rc=0" "$out"

finish
