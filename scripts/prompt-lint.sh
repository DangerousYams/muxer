#!/bin/bash
# muxer prompt lint hook. Runs check-prompts.sh (in this directory) on 2 surfaces of a
# regular session. Each finding is a candidate for a person or the orchestrator to
# judge. A regex cannot tell quoted spec or user text from an instruction, so by
# default the hook only reminds and never stops a call.
#
#   prompt-lint.sh brief    (PreToolUse on Agent|Task) lint .tool_input.prompt of the
#                           hook JSON on stdin. Briefs to muxer:codex, muxer:gemini,
#                           muxer:neon and muxer:neon-consult are skipped: they are
#                           relayed to a non-Claude model, and Neon's carry the user's
#                           words unchanged. With findings, remind adds a message to
#                           Claude's context (additionalContext, no permission
#                           decision) and block denies the call with the same message.
#   prompt-lint.sh session  (SessionStart, matcher startup) lint the instruction files
#                           of the project, with every rule and the project's own allow
#                           file (check-prompts.sh --project DIR). DIR is
#                           $CLAUDE_PROJECT_DIR when it is a directory, else .cwd of the
#                           hook JSON on stdin. With findings, print one systemMessage
#                           line for the user with the count per rule and the command
#                           that lists them. block behaves like remind here.
#
# Config:
#   MUXER_PROMPT_LINT=remind        default; any unknown value also counts as remind, so
#                                   a typo never turns a lexical lint into a blocker
#   MUXER_PROMPT_LINT=block         deny a flagged brief
#   MUXER_PROMPT_LINT=off           disable both modes
#   MUXER_PROMPT_LINT_RULES=LIST    comma-separated rule ids for brief mode, or "all".
#                                   Default booster,verification-ritual,
#                                   reasoning-scaffold,intermediate-review. The other
#                                   rules (budgets, time limits, step order, delegation)
#                                   are normal in a good brief. A list check-prompts.sh
#                                   rejects falls back to the default.
#
# Fail-open: on bad JSON, empty stdin, a missing jq, a missing or failing
# check-prompts.sh or any other problem, print nothing and exit 0.
# Dependencies: bash 3.2, BSD awk and sed, jq.
set -u

# jq.exe on Windows ends lines with CRLF, which breaks string comparisons; -b keeps LF.
case "${OSTYPE:-}" in
  msys*|cygwin*) command -v jq >/dev/null 2>&1 && jq() { command jq -b "$@"; } ;;
esac

lint_mode="${MUXER_PROMPT_LINT:-remind}"
[ "$lint_mode" = "off" ] && exit 0
[ "$lint_mode" = "block" ] || lint_mode=remind
command -v jq >/dev/null 2>&1 || exit 0

here=$(cd "$(dirname "$0")" 2>/dev/null && pwd) || exit 0
lint="$here/check-prompts.sh"
[ -f "$lint" ] || exit 0

default_rules="booster,verification-ritual,reasoning-scaffold,intermediate-review"
max_listed=6

# Single-quote a path for the suggested command when it holds characters a shell
# would split or expand.
shell_word() {
  case "$1" in
    *[!A-Za-z0-9/._+=:@%-]*) printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")" ;;
    *) printf '%s' "$1" ;;
  esac
}

brief() {
  local input subtype prompt rules out rc closing msg
  input=$(cat 2>/dev/null || true)
  [ -n "$input" ] || return 0
  subtype=$(printf '%s' "$input" | jq -r '.tool_input.subagent_type // ""' 2>/dev/null) || return 0
  case "$subtype" in
    muxer:codex|muxer:gemini|muxer:neon|muxer:neon-consult) return 0 ;;
  esac
  prompt=$(printf '%s' "$input" | jq -r '.tool_input.prompt // ""' 2>/dev/null) || return 0
  [ -n "$prompt" ] || return 0

  rules="${MUXER_PROMPT_LINT_RULES:-$default_rules}"
  if [ "$rules" = "all" ]; then
    out=$(printf '%s\n' "$prompt" | bash "$lint" --no-allow - 2>/dev/null)
    rc=$?
  else
    out=$(printf '%s\n' "$prompt" | bash "$lint" --no-allow --rules "$rules" - 2>/dev/null)
    rc=$?
    if [ "$rc" -eq 2 ] && [ "$rules" != "$default_rules" ]; then
      out=$(printf '%s\n' "$prompt" | bash "$lint" --no-allow --rules "$default_rules" - 2>/dev/null)
      rc=$?
    fi
  fi
  [ "$rc" -eq 0 ] || return 0

  if [ "$lint_mode" = "block" ]; then
    closing='The call was blocked. Reword the brief and send it again, or set MUXER_PROMPT_LINT=remind.'
  else
    closing='The call was not blocked. Leave the wording if it is quoted material, otherwise keep it out of later briefs. MUXER_PROMPT_LINT=off disables this check.'
  fi

  # Finding lines read <stdin>:LINE: RULE: "TEXT". A hint line reads RULE: HINT, for
  # each rule that fired. The summary line starts with check-prompts:.
  msg=$(printf '%s\n' "$out" | awk -v max="$max_listed" -v closing="$closing" '
    /^<stdin>:[0-9]+: [a-z-]+: / {
      rest = substr($0, 9)
      i = index(rest, ": "); ln = substr(rest, 1, i - 1); rest = substr(rest, i + 2)
      i = index(rest, ": "); rule = substr(rest, 1, i - 1); text = substr(rest, i + 2)
      n++
      if (n <= max) list = list (list == "" ? "" : "; ") "line " ln " " rule " " text
      next
    }
    /^check-prompts: / { next }
    /^[a-z-]+: / { hints = hints "\n" $0 }
    END {
      if (n == 0) exit
      if (n > max) list = list "; and " (n - max) " more"
      printf "muxer prompt lint: this brief has wording that Anthropic'"'"'s harness guidance lists as an antipattern. Findings: %s.%s\n%s", list, hints, closing
    }') || return 0
  [ -n "$msg" ] || return 0

  if [ "$lint_mode" = "block" ]; then
    jq -cn --arg m "$msg" '{
      hookSpecificOutput: {
        hookEventName: "PreToolUse",
        permissionDecision: "deny",
        permissionDecisionReason: $m
      }
    }' 2>/dev/null || return 0
  else
    # No permissionDecision, so the normal permission flow is untouched.
    jq -cn --arg m "$msg" '{
      hookSpecificOutput: {
        hookEventName: "PreToolUse",
        additionalContext: $m
      }
    }' 2>/dev/null || return 0
  fi
}

session() {
  local dir input out summary count per noun msg
  dir=""
  if [ -n "${CLAUDE_PROJECT_DIR:-}" ] && [ -d "$CLAUDE_PROJECT_DIR" ]; then
    dir="$CLAUDE_PROJECT_DIR"
  else
    input=$(cat 2>/dev/null || true)
    [ -n "$input" ] || return 0
    dir=$(printf '%s' "$input" | jq -r '.cwd // ""' 2>/dev/null) || return 0
  fi
  [ -n "$dir" ] && [ -d "$dir" ] || return 0
  dir=$(cd "$dir" 2>/dev/null && pwd) || return 0

  out=$(bash "$lint" --project "$dir" 2>/dev/null) || return 0
  summary=$(printf '%s\n' "$out" | grep -E '^check-prompts: [0-9]+ findings?' | tail -n 1)
  [ -n "$summary" ] || return 0
  count=$(printf '%s\n' "$summary" | sed -E 's/^check-prompts: ([0-9]+) finding.*$/\1/')
  case "$count" in ''|*[!0-9]*) return 0 ;; esac
  [ "$count" -gt 0 ] || return 0
  per=$(printf '%s\n' "$summary" | sed -n -E 's/^check-prompts: [0-9]+ findings? \(([^)]*)\).*$/\1/p')
  [ -n "$per" ] || return 0

  if [ "$count" -eq 1 ]; then noun="candidate antipattern"; else noun="candidate antipatterns"; fi
  msg="muxer prompt lint: $count $noun in this project's instruction files ($per). List them: $(shell_word "$lint") --project $(shell_word "$dir"). MUXER_PROMPT_LINT=off silences this line."
  jq -cn --arg m "$msg" '{systemMessage: $m}' 2>/dev/null || return 0
}

case "${1:-}" in
  brief) brief ;;
  session) session ;;
esac
exit 0
