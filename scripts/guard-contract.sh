#!/bin/bash
# muxer PreToolUse guard for the Agent tool: a brief to muxer:builder must end with
# a Done contract. That is a section headed "Done contract" listing run:, see: or
# judge: lines, or the single line "Done contract: none (reason)". This hook only
# checks that the section is present. It does not judge what the section says.
#
# A contract is present when some line of the prompt matches, case-insensitively,
# optional leading markup followed by "Done contract". Leading markup (LEAD below) is
# any run of blanks, #, *, -, >, | and backticks, and list numbers such as "5." or
# "2)". That covers a markdown heading, a bold label, a numbered or bulleted item, a
# quote, a table cell and the "none (reason)" line.
#
# Config:
#   MUXER_EVAL_HOOKS=block   deny a builder brief with no contract (default; any
#                            unknown value also blocks)
#   MUXER_EVAL_HOOKS=remind  make no permission decision and add the same text to
#                            Claude's context
#   MUXER_EVAL_HOOKS=off     disable this hook
# The hook also stays silent when eval-mode.sh reports mode off for the session.
#
# Fail-open: on any problem, emit nothing and let the call proceed unchanged.
set -u

# jq.exe on Windows ends lines with CRLF, which breaks string comparisons; -b keeps LF.
case "${OSTYPE:-}" in
  msys*|cygwin*) command -v jq >/dev/null 2>&1 && jq() { command jq -b "$@"; } ;;
esac

hooks_mode="${MUXER_EVAL_HOOKS:-block}"
[ "$hooks_mode" = "off" ] && exit 0
command -v jq >/dev/null 2>&1 || exit 0

input=$(cat 2>/dev/null || true)
[ -n "$input" ] || exit 0

subtype=$(printf '%s' "$input" | jq -r '.tool_input.subagent_type // ""' 2>/dev/null) || exit 0
[ "$subtype" = "muxer:builder" ] || exit 0

# Eval mode for this session. Empty output or a failed lookup counts as on.
session=$(printf '%s' "$input" | jq -r '.session_id // ""' 2>/dev/null) || exit 0
here=$(cd "$(dirname "$0")" 2>/dev/null && pwd) || here=""
eval_mode=""
if [ -n "$here" ] && [ -f "$here/eval-mode.sh" ]; then
  if [ -n "$session" ]; then
    eval_mode=$(bash "$here/eval-mode.sh" get --session "$session" 2>/dev/null) || eval_mode=""
  else
    eval_mode=$(bash "$here/eval-mode.sh" get 2>/dev/null) || eval_mode=""
  fi
fi
[ "$eval_mode" = "off" ] && exit 0

# Leading markup before a label, as an ERE anchored at the start of the line.
# check-report.sh and log-review-fail.sh carry the same rule; keep the three equal.
LEAD='^([[:blank:]#*>|`-]|[0-9]+[.)])*'

prompt=$(printf '%s' "$input" | jq -r '.tool_input.prompt // ""' 2>/dev/null) || exit 0
if printf '%s\n' "$prompt" | tr -d '\r' | grep -iqE "${LEAD}done contract"; then
  exit 0
fi

msg='muxer eval: this brief has no Done contract. End it with a section headed Done contract that lists run, see or judge lines, or write Done contract: none (reason) for work that needs none. MUXER_EVAL_HOOKS=remind or off relaxes this check.'

if [ "$hooks_mode" = "remind" ]; then
  # No permissionDecision, so the normal permission flow is untouched. The text
  # reaches Claude through additionalContext.
  jq -cn --arg m "$msg" '{
    hookSpecificOutput: {
      hookEventName: "PreToolUse",
      additionalContext: $m
    }
  }' 2>/dev/null || exit 0
else
  jq -cn --arg m "$msg" '{
    hookSpecificOutput: {
      hookEventName: "PreToolUse",
      permissionDecision: "deny",
      permissionDecisionReason: $m
    }
  }' 2>/dev/null || exit 0
fi
exit 0
