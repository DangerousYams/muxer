#!/bin/bash
# muxer logger for muxer:reviewer: when the review verdict is FAIL, append one entry
# to the failure log through log-failure.sh. It never blocks and never prints
# anything.
#
# The report arrives in one of two places, and hook_event_name says which:
#   PreToolUse on SubagentHandback   the report is tool_input.message. Most reviewers
#                                    deliver their report through this tool call.
#   SubagentStop                     the report is last_assistant_message. When the
#                                    reviewer's transcript (agent_transcript_path)
#                                    holds a SubagentHandback call, or the PreToolUse
#                                    path already saw one, this path logs nothing:
#                                    last_assistant_message is then only closing
#                                    text, and the report was handled already.
# The PreToolUse path creates the marker
# <cache_dir>/<session_id>.<agent_id>.reviewer-handback (cache_dir is
# ${MUXER_CACHE_DIR:-~/.cache/muxer}, as in eval-mode.sh) and does nothing when the
# marker is already there, so one reviewer logs at most once. Writing the marker also
# removes *.builder-handback and *.reviewer-handback files in cache_dir itself that
# are more than 2 days old (check-report.sh does the same); a failed removal is
# ignored.
#
# Leading markup (LEAD below) is any run of blanks, #, *, -, >, | and backticks, and
# list numbers such as "5." or "2)". All matching is case-insensitive.
#
# The verdict is found in the first 5 non-empty lines of the report. Each line has
# its leading markup removed, then an optional "Verdict" label (with * or backticks
# around it) followed by ":", "-", an en or em dash, or nothing more on the line.
# The first line that then starts with the word PASS, FAIL or ESCALATE decides, so
# "## Verdict" on one line and "FAIL - broken" on the next is a FAIL, and so is a
# preamble sentence followed by "FAIL". Only FAIL is logged; PASS, PASS WITH NITS
# and ESCALATE are not.
#
# The entry:
#   --source reviewer-fail --tier opus
#   --kind     the report's "Kind:" value when it is mechanical, logic, visual,
#              copy, policy or other; otherwise other. The label may have leading
#              markup and * or backticks around it, and the value loses leading
#              and trailing blanks, * and backticks.
#   --line     the report's "Failed line:" value, read the same way, or none
#   --what     the deciding line from the verdict word on, with the * and backticks
#              that touch the verdict word removed and trailing blanks, * and
#              backticks trimmed ("FAIL - cart total is wrong"), cut to 300 characters
#   --project  basename of cwd from the hook input
#
# The hook is silent when eval-mode.sh reports mode off for the session.
# Fail-open: on any problem, including a missing log-failure.sh, log nothing.
set -u

# jq.exe on Windows ends lines with CRLF, which breaks string comparisons; -b keeps LF.
case "${OSTYPE:-}" in
  msys*|cygwin*) command -v jq >/dev/null 2>&1 && jq() { command jq -b "$@"; } ;;
esac

WHAT_MAX=300

command -v jq >/dev/null 2>&1 || exit 0

input=$(cat 2>/dev/null || true)
[ -n "$input" ] || exit 0

event=$(printf '%s' "$input" | jq -r '.hook_event_name // ""' 2>/dev/null) || exit 0
case "$event" in PreToolUse|SubagentStop) ;; *) exit 0 ;; esac

agent_type=$(printf '%s' "$input" | jq -r '.agent_type // ""' 2>/dev/null) || exit 0
[ "$agent_type" = "muxer:reviewer" ] || exit 0

if [ "$event" = "PreToolUse" ]; then
  tool=$(printf '%s' "$input" | jq -r '.tool_name // ""' 2>/dev/null) || exit 0
  [ "$tool" = "SubagentHandback" ] || exit 0
fi

here=$(cd "$(dirname "$0")" 2>/dev/null && pwd) || exit 0
[ -n "$here" ] && [ -f "$here/log-failure.sh" ] || exit 0

# Eval mode for this session. Empty output or a failed lookup counts as on.
session=$(printf '%s' "$input" | jq -r '.session_id // ""' 2>/dev/null) || exit 0
eval_mode=""
if [ -f "$here/eval-mode.sh" ]; then
  if [ -n "$session" ]; then
    eval_mode=$(bash "$here/eval-mode.sh" get --session "$session" 2>/dev/null) || eval_mode=""
  else
    eval_mode=$(bash "$here/eval-mode.sh" get 2>/dev/null) || eval_mode=""
  fi
fi
[ "$eval_mode" = "off" ] && exit 0

# Leading markup before a label, as an ERE anchored at the start of the line. jq's
# regex engine reads it the same way grep -E does.
# guard-contract.sh and check-report.sh carry the same rule; keep the three equal.
LEAD='^([[:blank:]#*>|`-]|[0-9]+[.)])*'

# Letters, digits, underscore and hyphen only, so an id can never escape a directory.
valid_id() {
  case "$1" in
    ""|*[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-]*) return 1 ;;
  esac
  return 0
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

# Removes handback markers older than 2 days from the cache dir, never below it.
# check-report.sh carries the same function. Any failure is ignored.
prune_markers() {
  case "$cache_dir" in ""|-*) return 0 ;; esac
  [ -d "$cache_dir" ] || return 0
  find "$cache_dir" -maxdepth 1 -type f \( -name '*.builder-handback' -o -name '*.reviewer-handback' \) \
    -mtime +1 -exec rm -f -- {} + >/dev/null 2>&1 || true
}

agent_id=$(printf '%s' "$input" | jq -r '.agent_id // ""' 2>/dev/null) || exit 0
cache_dir="${MUXER_CACHE_DIR:-}"
[ -n "$cache_dir" ] || { [ -n "${HOME:-}" ] && cache_dir="${HOME}/.cache/muxer"; }
marker=""
if [ -n "$cache_dir" ] && valid_id "$session" && valid_id "$agent_id"; then
  marker="${cache_dir}/${session}.${agent_id}.reviewer-handback"
fi

if [ "$event" = "PreToolUse" ]; then
  # Without a usable key the report is still logged; the SubagentStop path then
  # relies on the transcript alone.
  if [ -n "$marker" ]; then
    [ -e "$marker" ] && exit 0
    mkdir -p "$cache_dir" 2>/dev/null && ( : > "$marker" ) 2>/dev/null && prune_markers
  fi
else
  [ -n "$marker" ] && [ -e "$marker" ] && exit 0
  transcript=$(printf '%s' "$input" | jq -r '.agent_transcript_path // ""' 2>/dev/null) || exit 0
  case "$transcript" in "~/"*) transcript="${HOME:-}/${transcript#\~/}" ;; esac
  if [ -n "$transcript" ] && [ -f "$transcript" ] && has_handback "$transcript"; then
    exit 0
  fi
fi

# One jq pass over the report. Each field is printed on its own line; newlines in
# values are flattened to spaces first so the four reads below stay aligned.
# The verdict scan: each line loses its leading markup, then a Verdict label, and
# what is left is tested for a verdict word. The first line with one wins.
parsed=$(printf '%s' "$input" | jq -r --argjson max "$WHAT_MAX" --arg lead "$LEAD" '
  def flat: gsub("[\r\n]+"; " ");
  def clean: sub("^[\\s*`]+"; "") | sub("[\\s*`]+$"; "");
  def unlabel: sub("^verdict[*`\\s]*([:\u2013\u2014-]|$)"; ""; "i") | sub("^[*`\\s]+"; "");
  def field($name): [ .[] | capture($lead + $name + "[*`\\s]*:(?<v>.*)$"; "i") | .v ]
    | first // "" | clean;
  ((if .hook_event_name == "PreToolUse" then .tool_input.message else .last_assistant_message end)
     // "" | tostring | split("\n") | map(sub("\r$"; ""))) as $lines
  | ([ $lines[] | select(test("\\S")) ][0:5]
     | map(sub($lead; "") | unlabel
           | capture("^(?<w>pass|fail|escalate)\\b(?<tok>\\S*)(?<tail>.*)$"; "i"))
     | first // null) as $hit
  | (if $hit == null then ""
     else ($hit.w + ($hit.tok | gsub("[*`]"; "")) + $hit.tail) | sub("[\\s*`]+$"; "") end) as $verdict
  | ($lines | field("kind") | ascii_downcase) as $kind
  | ($lines | field("failed line")) as $line
  | ((.cwd // "") | tostring | sub("/+$"; "") | split("/") | last // "") as $project
  | (if $hit != null and ($hit.w | ascii_downcase) == "fail" then "fail" else "nofail" end),
    (if (["mechanical", "logic", "visual", "copy", "policy", "other"] | any(. == $kind)) then $kind else "other" end),
    (if $line == "" then "none" else $line | flat end),
    ($verdict | .[0:$max] | flat),
    ($project | flat)
' 2>/dev/null) || exit 0

verdict_is=""; kind=""; line=""; what=""; project=""
{
  IFS= read -r verdict_is
  IFS= read -r kind
  IFS= read -r line
  IFS= read -r what
  IFS= read -r project
} <<EOF
$parsed
EOF

[ "$verdict_is" = "fail" ] || exit 0
[ -n "$what" ] || exit 0

if [ -n "$project" ]; then
  bash "$here/log-failure.sh" add --source reviewer-fail --kind "$kind" --what "$what" \
    --line "$line" --project "$project" --tier opus >/dev/null 2>&1 || true
else
  bash "$here/log-failure.sh" add --source reviewer-fail --kind "$kind" --what "$what" \
    --line "$line" --tier opus >/dev/null 2>&1 || true
fi
exit 0
