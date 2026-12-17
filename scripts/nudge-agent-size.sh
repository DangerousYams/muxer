#!/bin/bash
# muxer nudge for SubagentStop: measure how large the finished subagent's context grew
# and, when it went over target, queue one note for the orchestrator through
# nudge_note_add. Another hook delivers the queue later; this one cannot reach the
# orchestrator itself.
#
# Input (stdin): session_id, agent_id, agent_type, agent_transcript_path. The file next
# to the transcript with .jsonl replaced by .meta.json ({"agentType", "description"})
# is undocumented, so it is optional.
#
# Peak context is nudge_peak over the whole agent transcript. Thresholds:
#   MUXER_AGENT_WARN_TOKENS  default 200000; at or over it, a note asks to keep the next task to one outcome
#   MUXER_AGENT_HARD_TOKENS  default 250000; at or over it, the note asks for a split
# A value that is not a whole number falls back to its default.
#
# The note names TYPE (agent_type, else the meta agentType, else "agent", cut to 30
# characters) and DESC (the meta description with single quotes removed and line
# breaks turned into one space, trimmed, cut to 40 characters, left out when empty).
#
# SubagentStop can fire more than once for one agent, so the ids already noted are kept
# in <cache_dir>/<session_id>.sized, one per line, and a listed id gets no second note.
# An empty agent_id still gets a note, without that check.
#
# Off switches: MUXER_AGENT_SIZE=off, MUXER_NUDGES=off, or <cache_dir>/nudges.off.
# This hook never prints: JSON on stdout could keep the subagent running. Fail-open:
# on missing jq or lib, bad input, a missing transcript or any error it does nothing
# and exits 0.
set -u
exec >/dev/null 2>&1

WARN_DEFAULT=200000
HARD_DEFAULT=250000
SEP=$'\x1f'

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 0
[ -f "$here/nudge-lib.sh" ] || exit 0
. "$here/nudge-lib.sh" || exit 0
nudge_off MUXER_AGENT_SIZE && exit 0
command -v jq >/dev/null 2>&1 || exit 0

input=$(cat) || exit 0
[ -n "$input" ] || exit 0

# Strings only; anything else counts as missing. US (\x1f) joins the fields, so empty
# fields survive the read, and it is removed from the values first.
fields=$(printf '%s' "$input" | jq -r '
  def s: if type == "string" then gsub("[\u001f\n\r]"; "") else "" end;
  if type == "object" then
    [ (.session_id | s), (.agent_id | s), (.agent_type | s | .[0:30]),
      (.agent_transcript_path | s) ] | join("\u001f")
  else empty end' 2>/dev/null) || exit 0
[ -n "$fields" ] || exit 0
IFS="$SEP" read -r sid aid atype tpath <<EOF
$fields
EOF

sid=$(nudge_sid "${sid:-}") || exit 0
[ -n "${tpath:-}" ] && [ -f "$tpath" ] || exit 0
dir=$(nudge_dir) || exit 0
sized="$dir/$sid.sized"
if [ -n "${aid:-}" ] && [ -f "$sized" ] && grep -Fxq -- "$aid" "$sized"; then
  exit 0
fi

# Whole number, at most 15 digits, read as base 10; otherwise the default.
threshold() { # VALUE DEFAULT
  case "${1:-}" in ''|*[!0-9]*) printf '%s\n' "$2"; return ;; esac
  if [ "${#1}" -le 15 ]; then printf '%s\n' "$((10#$1))"; else printf '%s\n' "$2"; fi
}
warn=$(threshold "${MUXER_AGENT_WARN_TOKENS:-}" "$WARN_DEFAULT")
hard=$(threshold "${MUXER_AGENT_HARD_TOKENS:-}" "$HARD_DEFAULT")

peak=$(nudge_peak "$tpath") || exit 0
case "$peak" in ''|*[!0-9]*) exit 0 ;; esac
[ "$peak" -ge "$warn" ] || exit 0

mtype=""
desc=""
case "$tpath" in
  *.jsonl)
    meta="${tpath%.jsonl}.meta.json"
    if [ -f "$meta" ]; then
      mfields=$(jq -r '
        def s: if type == "string" then . else "" end;
        def trim: sub("^[[:space:]]+"; "") | sub("[[:space:]]+$"; "");
        if type == "object" then
          [ (.agentType | s | gsub("[\u001f\n\r]"; "") | .[0:30]),
            (.description | s | gsub("['\'']"; "") | gsub("[\u001f\n\r]+"; " ")
            | trim | .[0:40] | trim) ]
          | join("\u001f")
        else empty end' "$meta" 2>/dev/null) || mfields=""
      if [ -n "$mfields" ]; then
        IFS="$SEP" read -r mtype desc <<EOF
$mfields
EOF
      fi
    fi
    ;;
esac

type="${atype:-}"
[ -n "$type" ] || type="${mtype:-}"
[ -n "$type" ] || type="agent"
label="$type"
[ -n "${desc:-}" ] && label="$type '$desc'"

pk=$(nudge_k "$peak") || exit 0
tk=$(nudge_k "$warn") || exit 0
if [ "$peak" -ge "$hard" ]; then
  note="muxer: $label peaked at $pk tokens, far over the $tk target. Split work like this into 2 or more tasks before you delegate again."
else
  note="muxer: $label peaked at $pk tokens (target $tk). Keep the next task to one outcome. If this one held several, split them into separate tasks."
fi

mkdir -p "$dir" || exit 0
if [ -n "${aid:-}" ]; then
  printf '%s\n' "$aid" >> "$sized" || exit 0
fi
nudge_note_add "$sid" "$note"
exit 0
