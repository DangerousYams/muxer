#!/bin/bash
# muxer report check for muxer:builder: when the brief carried a Done contract,
# the builder's report must carry a section headed "Checks" with one entry per
# contract line. A report without one sends the builder back to add it, once.
#
# The report arrives in one of two places, and hook_event_name says which:
#   PreToolUse on SubagentHandback   the report is tool_input.message. Most builders
#                                    deliver their report through this tool call.
#                                    A missing Checks section denies the call, and
#                                    Claude Code asks the builder to call it again.
#   SubagentStop                     the report is last_assistant_message. When the
#                                    builder's transcript holds a SubagentHandback
#                                    call, or the PreToolUse path already saw one,
#                                    this path stays silent: last_assistant_message
#                                    is then only closing text, not the report.
#
# The brief is the first user message in the subagent's own transcript. SubagentStop
# gives that path as agent_transcript_path. PreToolUse gives transcript_path and
# agent_id: when transcript_path is not already the agent's own file
# (agent-<agent_id>.jsonl), the file is looked up at
# <transcript_path without .jsonl>/subagents/agent-<agent_id>.jsonl, which is where
# Claude Code keeps subagent transcripts. Its message.content is a string; an array
# of content blocks is read as its text blocks joined by newlines.
#
# Leading markup (LEAD below) is any run of blanks, #, *, -, >, | and backticks, and
# list numbers such as "5." or "2)". All matching is case-insensitive.
#
# A contract is present when some brief line is leading markup followed by "Done
# contract" (the same test as guard-contract.sh), and that line does not say none.
# A label line says none when it goes on with ":" or "-" and then "none" or "n/a"
# ("Done contract: none (lookup)", "- Done contract - n/a"), or when it is a bare
# heading ("## Done contract") and the next non-empty line is leading markup followed
# by "none" or "n/a".
# The report has a Checks section when some line is leading markup, the whole word
# "Checks", optional closing * or backticks and blanks, then the end of the line, ":",
# "|" or "(". So "- Checks:", "### 3. Checks" and "| Checks |" count, and a sentence
# such as "Checks were skipped" does not.
#
# Send-back once per builder:
#   PreToolUse    the first SubagentHandback call that reaches the checks creates the
#                 marker <cache_dir>/<session_id>.<agent_id>.builder-handback
#                 (cache_dir is ${MUXER_CACHE_DIR:-~/.cache/muxer}, as in
#                 eval-mode.sh). A later call for the same builder finds the marker
#                 and is allowed. With no usable session_id or agent_id, or a marker
#                 that cannot be written, the call is allowed. Writing a marker also
#                 removes *.builder-handback and *.reviewer-handback files in
#                 cache_dir itself that are more than 2 days old (log-review-fail.sh
#                 does the same); a failed removal is ignored.
#   SubagentStop  stays silent when stop_hook_active is true.
#
# Config:
#   MUXER_EVAL_HOOKS=off or remind   disable this hook (it only ever blocks)
# The hook also stays silent when eval-mode.sh reports mode off for the session.
#
# Fail-open: on any problem, emit nothing and let the call or the stop go ahead.
set -u

# jq.exe on Windows ends lines with CRLF, which breaks string comparisons; -b keeps LF.
case "${OSTYPE:-}" in
  msys*|cygwin*) command -v jq >/dev/null 2>&1 && jq() { command jq -b "$@"; } ;;
esac

hooks_mode="${MUXER_EVAL_HOOKS:-block}"
case "$hooks_mode" in off|remind) exit 0 ;; esac
command -v jq >/dev/null 2>&1 || exit 0

input=$(cat 2>/dev/null || true)
[ -n "$input" ] || exit 0

event=$(printf '%s' "$input" | jq -r '.hook_event_name // ""' 2>/dev/null) || exit 0
case "$event" in PreToolUse|SubagentStop) ;; *) exit 0 ;; esac

agent_type=$(printf '%s' "$input" | jq -r '.agent_type // ""' 2>/dev/null) || exit 0
[ "$agent_type" = "muxer:builder" ] || exit 0

if [ "$event" = "PreToolUse" ]; then
  tool=$(printf '%s' "$input" | jq -r '.tool_name // ""' 2>/dev/null) || exit 0
  [ "$tool" = "SubagentHandback" ] || exit 0
else
  active=$(printf '%s' "$input" | jq -r '.stop_hook_active // false | tostring' 2>/dev/null) || exit 0
  [ "$active" = "true" ] && exit 0
fi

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

# Letters, digits, underscore and hyphen only, so an id can never escape a directory.
valid_id() {
  case "$1" in
    ""|*[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-]*) return 1 ;;
  esac
  return 0
}

# Leading markup before a label, as an ERE anchored at the start of the line.
# guard-contract.sh and log-review-fail.sh carry the same rule; keep the three equal.
LEAD='^([[:blank:]#*>|`-]|[0-9]+[.)])*'

# Removes handback markers older than 2 days from the cache dir, never below it.
# log-review-fail.sh carries the same function. Any failure is ignored.
prune_markers() {
  case "$cache_dir" in ""|-*) return 0 ;; esac
  [ -d "$cache_dir" ] || return 0
  find "$cache_dir" -maxdepth 1 -type f \( -name '*.builder-handback' -o -name '*.reviewer-handback' \) \
    -mtime +1 -exec rm -f -- {} + >/dev/null 2>&1 || true
}

# A leading "~/" is expanded to $HOME.
expand_home() {
  case "$1" in
    "~/"*) printf '%s' "${HOME:-}/${1#\~/}" ;;
    *) printf '%s' "$1" ;;
  esac
}

# True when the transcript holds an assistant tool_use block named SubagentHandback.
# grep picks the candidate lines first, so a broken line elsewhere cannot hide one.
has_handback() {
  local found
  found=$(grep -F '"SubagentHandback"' "$1" 2>/dev/null | jq -Rn '[ inputs | fromjson?
    | select(.type? == "assistant") | .message.content? | arrays | .[]
    | select(.type? == "tool_use" and .name? == "SubagentHandback") ] | length > 0' 2>/dev/null)
  [ "$found" = "true" ]
}

agent_id=$(printf '%s' "$input" | jq -r '.agent_id // ""' 2>/dev/null) || exit 0
cache_dir="${MUXER_CACHE_DIR:-}"
[ -n "$cache_dir" ] || { [ -n "${HOME:-}" ] && cache_dir="${HOME}/.cache/muxer"; }
marker=""
if [ -n "$cache_dir" ] && valid_id "$session" && valid_id "$agent_id"; then
  marker="${cache_dir}/${session}.${agent_id}.builder-handback"
fi

if [ "$event" = "PreToolUse" ]; then
  # No key, a marker already there, or a marker that cannot be written: allow.
  [ -n "$marker" ] || exit 0
  mkdir -p "$cache_dir" 2>/dev/null || exit 0
  ( set -C; : > "$marker" ) 2>/dev/null || exit 0
  prune_markers

  transcript=$(printf '%s' "$input" | jq -r '.agent_transcript_path // ""' 2>/dev/null) || exit 0
  if [ -z "$transcript" ]; then
    main=$(printf '%s' "$input" | jq -r '.transcript_path // ""' 2>/dev/null) || exit 0
    [ -n "$main" ] || exit 0
    main=$(expand_home "$main")
    own="agent-${agent_id#agent-}.jsonl"
    if [ "${main##*/}" = "$own" ]; then
      transcript="$main"
    else
      transcript="${main%.jsonl}/subagents/${own}"
    fi
  fi
  report=$(printf '%s' "$input" | jq -r '.tool_input.message // ""' 2>/dev/null) || exit 0
else
  [ -n "$marker" ] && [ -e "$marker" ] && exit 0
  transcript=$(printf '%s' "$input" | jq -r '.agent_transcript_path // ""' 2>/dev/null) || exit 0
  report=$(printf '%s' "$input" | jq -r '.last_assistant_message // ""' 2>/dev/null) || exit 0
fi

transcript=$(expand_home "$transcript")
[ -n "$transcript" ] && [ -f "$transcript" ] && [ -r "$transcript" ] || exit 0
if [ "$event" = "SubagentStop" ] && has_handback "$transcript"; then
  exit 0
fi

# first() stops reading at the first match, so a long transcript is not read whole.
brief=$(jq -rn 'first(inputs | select(.type? == "user")) | .message.content
  | if type == "string" then .
    elif type == "array" then [ .[] | select(.type? == "text") | .text // "" ] | join("\n")
    else empty end' "$transcript" 2>/dev/null) || exit 0
[ -n "$brief" ] || exit 0

# Exit 0 when some label line is a real contract, 1 when there is none. A bare
# heading waits for the next non-empty line; one at the very end counts as a contract.
has_contract=$(printf '%s\n' "$brief" | awk -v lead="$LEAD" '
  BEGIN {
    label = lead "done contract"
    inline_none = label "[*`[:blank:]]*[:-][*`[:blank:]]*(none|n/a)([^[:alnum:]]|$)"
    bare = label "[*`[:blank:]]*:?[*`[:blank:]]*$"
    none_next = lead "(none|n/a)([^[:alnum:]]|$)"
    pending = 0; found = 0
  }
  { sub(/\r$/, ""); l = tolower($0) }
  pending {
    if (l ~ /^[[:blank:]]*$/) next
    pending = 0
    if (l ~ none_next) next
    found = 1; exit
  }
  l ~ label {
    if (l ~ inline_none) next
    if (l ~ bare) { pending = 1; next }
    found = 1; exit
  }
  END { if (pending) found = 1; print (found ? "yes" : "no") }
' 2>/dev/null) || exit 0
[ "$has_contract" = "yes" ] || exit 0

if printf '%s\n' "$report" | tr -d '\r' \
  | grep -iqE "${LEAD}checks[*\`]*[[:blank:]]*(\$|[:|(])"; then
  exit 0
fi

msg='muxer eval: the brief has a Done contract and this report has no Checks section. Add a section headed Checks with one entry per contract line: the line, then PASS, FAIL or NOT RUN, then the evidence.'

if [ "$event" = "PreToolUse" ]; then
  jq -cn --arg m "$msg" '{hookSpecificOutput: {hookEventName: "PreToolUse",
    permissionDecision: "deny", permissionDecisionReason: $m}}' 2>/dev/null || exit 0
else
  jq -cn --arg m "$msg" '{decision: "block", reason: $m}' 2>/dev/null || exit 0
fi
exit 0
