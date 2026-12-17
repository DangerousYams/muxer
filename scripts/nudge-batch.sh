#!/bin/bash
# muxer PostToolBatch hook: counts lookup-only turns in the main loop and nudges the
# model to hand the rest to muxer:scout or muxer:runner; also delivers queued notes.
#
# A turn is one PostToolBatch event (every tool call of one model turn). Each call's
# tool_name is matched against two anchored alternations:
#   lookup   MUXER_CHAIN_TOOLS,   default Bash|Read|Grep|Glob
#   neutral  MUXER_CHAIN_NEUTRAL, default TodoWrite|TaskCreate|TaskUpdate|TaskGet|TaskList|ToolSearch
# A turn with any call that is neither resets the counter to 0; otherwise a turn with
# at least one lookup call adds 1, and a neutral-only turn leaves it alone. The counter
# is a bare integer in <cache_dir>/SESSION.chain, written only when it changes. The
# nudge fires on a turn that raised the counter to a multiple of MUXER_CHAIN_WARN
# (default 4), so a neutral or empty turn after it does not repeat it.
# MUXER_CHAIN=off skips the counter and the nudge.
#
# Queued notes (<cache_dir>/SESSION.notes, see nudge_note_add) are drained on every
# main-thread turn and printed before the nudge, in one additionalContext.
#
# Subagent turns (stdin has a non-empty agent_id) do nothing. MUXER_NUDGES=off or
# <cache_dir>/nudges.off turns the whole hook off. Fails open: on missing jq, a missing
# lib, bad stdin or an invalid pattern it prints nothing and exits 0.
#
# This runs on every model turn, so the common path (no notes, no nudge) starts one
# external process, jq. Reading and writing the counter use shell builtins only.

exec 2>/dev/null

# The lib sits next to this script. BASH_SOURCE holds the path bash opened; with no
# slash in it the directory would be the working directory (a user's project), so stop.
case "${BASH_SOURCE[0]}" in */*) here="${BASH_SOURCE[0]%/*}" ;; *) exit 0 ;; esac
. "$here/nudge-lib.sh" || exit 0
command -v jq >/dev/null || exit 0
nudge_off && exit 0

lookup="${MUXER_CHAIN_TOOLS:-Bash|Read|Grep|Glob}"
neutral="${MUXER_CHAIN_NEUTRAL:-TodoWrite|TaskCreate|TaskUpdate|TaskGet|TaskList|ToolSearch}"

# One line: SUB<TAB>LOOKUPS<TAB>OTHERS<TAB>SESSION. The session id goes last so an empty
# one cannot shift the other fields. Both patterns are compiled once up front, so an
# invalid one fails even on a turn with no tool calls.
line=$(jq -n -r --arg lk "^(?:${lookup})$" --arg nt "^(?:${neutral})$" '
  [("" | test($lk)), ("" | test($nt))] as $_
  | input
  | if (.tool_calls | type) != "array" then error("no tool_calls") else . end
  | [ .tool_calls[]
      | (if type == "object" then .tool_name else null end) as $n
      | (if ($n | type) == "string" then $n else "" end)
      | if test($lk) then "l" elif test($nt) then "n" else "o" end ] as $k
  | [ (if (.agent_id | type) == "string" and .agent_id != "" then 1 else 0 end),
      ($k | map(select(. == "l")) | length),
      ($k | map(select(. == "o")) | length),
      (if (.session_id | type) == "string" then .session_id else "" end) ]
  | @tsv') || exit 0
[ -n "$line" ] || exit 0
IFS=$'\t' read -r sub nl no sid <<< "$line"

[ "$sub" = "0" ] || exit 0
nudge_sid "$sid" >/dev/null || exit 0
case "$nl$no" in ''|*[!0-9]*) exit 0 ;; esac
d=$(nudge_dir) || exit 0

nudge=""
if ! nudge_off MUXER_CHAIN; then
  f="$d/$sid.chain"
  cur=0
  if [ -f "$f" ]; then
    read -r cur < "$f"
    case "$cur" in ''|*[!0-9]*) cur=0 ;; esac
    [ "${#cur}" -le 9 ] || cur=0
    cur=$((10#$cur))
  fi
  new=$cur
  if [ "$no" -gt 0 ]; then
    new=0
  elif [ "$nl" -gt 0 ]; then
    new=$((cur + 1))
  fi
  if [ "$new" -ne "$cur" ]; then
    [ -d "$d" ] || mkdir -p "$d" || exit 0
    printf '%s\n' "$new" > "$f"
  fi

  warn="${MUXER_CHAIN_WARN:-4}"
  case "$warn" in ''|*[!0-9]*) warn=4 ;; esac
  [ "${#warn}" -le 9 ] || warn=4
  warn=$((10#$warn))
  [ "$warn" -ge 1 ] || warn=4
  if [ "$new" -gt "$cur" ] && [ $((new % warn)) -eq 0 ]; then
    nudge="muxer: $new lookup turns in a row in the main loop. Put the remaining ones in one muxer:scout or muxer:runner brief, or batch independent calls in one message."
  fi
fi

notes=""
if [ -s "$d/$sid.notes" ]; then
  notes=$(nudge_note_drain "$sid")
fi

text="$notes"
if [ -n "$nudge" ]; then
  if [ -n "$text" ]; then text="$text"$'\n'"$nudge"; else text="$nudge"; fi
fi
[ -n "$text" ] || exit 0
nudge_emit PostToolBatch "$text"
exit 0
