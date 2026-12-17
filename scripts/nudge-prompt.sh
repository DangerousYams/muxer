#!/bin/bash
# muxer UserPromptSubmit hook: warns, or blocks once, when a large session is resumed
# after its prompt cache expired; resets the lookup-turn counter and delivers queued
# notes.
#
# Resume check (MUXER_RESUME=off skips it). nudge_ctx gives the context size, time and
# model of the latest main-thread assistant row. The check is hot when the session has
# been idle at least MUXER_IDLE_MIN minutes (default 60) and holds at least
# MUXER_RESUME_WARN_TOKENS tokens (default 150000). It acts once per idle episode:
# <cache_dir>/SESSION.resume holds the row time it last acted on, which is what lets a
# resent prompt through. A hot prompt is blocked only when all of these hold:
#   - CLAUDE_CODE_ENTRYPOINT matches MUXER_RESUME_ENTRYPOINTS as a whole (default cli);
#   - the prompt does not match MUXER_RESUME_MACHINE_RE (subagent reports, task
#     notifications, messages from other sessions; a pattern that fails to compile
#     counts as a match);
#   - the prompt is a string with at least one non-space character;
#   - <cache_dir>/SESSION.crons exists and holds exactly 0 (no loop or schedule is
#     active). The Stop hook writes it only when Claude Code reports session_crons, so a
#     missing, empty or non-numeric file means the state is unknown.
# Any other hot prompt goes through with a warning shown to the user. A prompt starting
# with "/" is a slash command and the resume check ignores it.
#
# When the prompt goes through, a non-zero <cache_dir>/SESSION.chain is set to 0 and
# queued notes (<cache_dir>/SESSION.notes) are delivered as additionalContext.
#
# MUXER_NUDGES=off or <cache_dir>/nudges.off turns the whole hook off. Fails open: on
# missing jq, a missing lib, bad stdin, a missing transcript or any error it prints
# nothing and exits 0. The block above is the only case where it stops a prompt.
#
# The common path (short idle, no notes) starts four external processes: jq on stdin,
# tail and jq in nudge_ctx, and date in nudge_now. The state files use shell builtins.

exec 2>/dev/null

# The lib sits next to this script. BASH_SOURCE holds the path bash opened; with no
# slash in it the directory would be the working directory (a user's project), so stop.
case "${BASH_SOURCE[0]}" in */*) here="${BASH_SOURCE[0]%/*}" ;; *) exit 0 ;; esac
. "$here/nudge-lib.sh" || exit 0
command -v jq >/dev/null || exit 0
nudge_off && exit 0

# One field per line; newlines in the values become spaces so the lines stay aligned.
# typed is 1 when .prompt is a string with at least one non-space character.
in=$(jq -n -r '
  input
  | if type != "object" then error("not an object") else . end
  | def s: if type == "string" then gsub("[\r\n]"; " ") else "" end;
    (.session_id | s), (.transcript_path | s), (.cwd | s),
    (if (.prompt | type) == "string" and (.prompt | test("[^[:space:]]")) then "1" else "0" end),
    (if (.prompt | type) == "string" then .prompt[0:200] else "" end | s)') || exit 0
[ -n "$in" ] || exit 0
{ IFS= read -r sid; IFS= read -r tpath; IFS= read -r cwd; IFS= read -r typed; IFS= read -r prompt; } <<< "$in"
nudge_sid "$sid" >/dev/null || exit 0
d=$(nudge_dir) || exit 0

# Prints $1 when it is a number of at most 9 digits, else the default $2.
num() {
  case "${1:-}" in ''|*[!0-9]*) printf '%s\n' "$2"; return ;; esac
  if [ "${#1}" -le 9 ]; then printf '%s\n' "$((10#$1))"; else printf '%s\n' "$2"; fi
}

# Writes $2 to file $1, creating the cache dir first.
put() {
  [ -d "$d" ] || mkdir -p "$d" || return 1
  printf '%s\n' "$2" > "$1"
}

default_machine_re='^[[:space:]]*(<|\[|Another Claude session sent a message|This session is being continued|Your claude\.ai usage limit)'

warning=""
lead="${prompt%%[![:space:]]*}"
case "${prompt#"$lead"}" in /*) slash=1 ;; *) slash=0 ;; esac

if [ "$slash" = 0 ] && ! nudge_off MUXER_RESUME; then
  ctx=$(nudge_ctx "$tpath") || ctx=""
  read -r tokens epoch model <<< "$ctx"
  now=$(nudge_now)
  for v in "$tokens" "$epoch" "$now"; do
    case "$v" in ''|*[!0-9]*) epoch=0 ;; *) [ "${#v}" -le 15 ] || epoch=0 ;; esac
  done
  if [ -n "$ctx" ] && [ "$epoch" != 0 ]; then
    idle=$(( 10#$now - 10#$epoch ))
    idle_min=$(num "${MUXER_IDLE_MIN:-}" 60)
    warn_tokens=$(num "${MUXER_RESUME_WARN_TOKENS:-}" 150000)
    last=""
    [ -f "$d/$sid.resume" ] && read -r last < "$d/$sid.resume"
    if [ "$idle" -ge $(( idle_min * 60 )) ] && [ "$((10#$tokens))" -ge "$warn_tokens" ] \
       && [ "$last" != "$epoch" ]; then
      blockable=1
      [ "$typed" = 1 ] || blockable=0
      ep_re="^(${MUXER_RESUME_ENTRYPOINTS:-cli})\$"
      [[ "${CLAUDE_CODE_ENTRYPOINT:-}" =~ $ep_re ]] || blockable=0
      if [ "$blockable" = 1 ]; then
        machine_re="${MUXER_RESUME_MACHINE_RE:-$default_machine_re}"
        [[ "$prompt" =~ $machine_re ]]
        [ $? -eq 1 ] || blockable=0
      fi
      if [ "$blockable" = 1 ]; then
        # read trims surrounding spaces and tabs; anything but a bare 0 is not blockable.
        crons=""
        [ -f "$d/$sid.crons" ] && read -r crons < "$d/$sid.crons"
        [ "$crons" = 0 ] || blockable=0
      fi

      k=$(nudge_k "$tokens")
      dur=$(nudge_dur "$idle")
      usd=""
      [ -n "$model" ] && usd=$(nudge_recache_usd "$model" "$tokens")
      if [ -n "$usd" ]; then about=", about \$$usd at list price on $model."; else about="."; fi

      if [ "$blockable" = 1 ]; then
        # Record first: if the record cannot be written, a resent prompt would be
        # blocked again, so only warn.
        if put "$d/$sid.resume" "$epoch"; then
          reason="muxer: this session holds $k tokens and has been idle $dur, so its cache has expired. Continuing re-caches all of it$about"
          hpath=$(nudge_handoff_path "$cwd") || hpath=""
          hshow=$(nudge_handoff_show "$cwd") || hshow=""
          if [ -n "$hpath" ] && [ -f "$hpath" ]; then
            age=$(nudge_file_age "$hpath") && age=$(nudge_dur "$age") || age=""
            if [ -n "$age" ]; then
              reason="$reason A fresh session started from the hand-off file avoids that: $hshow (written $age ago)."
            else
              reason="$reason A fresh session started from the hand-off file avoids that: $hshow."
            fi
            reason="$reason /compact still reads the full context once. Resend your prompt to continue anyway."
          elif [ -n "$hshow" ]; then
            reason="$reason There is no hand-off file at $hshow, and /compact still reads the full context once. Resend your prompt to continue anyway."
          else
            reason="$reason /compact still reads the full context once. Resend your prompt to continue anyway."
          fi
          jq -nc --arg r "$reason" '{decision: "block", reason: $r}'
          exit 0
        fi
      else
        put "$d/$sid.resume" "$epoch"
      fi
      warning="muxer: resumed after $dur idle with $k tokens of context. The cache had expired, so this turn re-caches all of it$about"
    fi
  fi
fi

f="$d/$sid.chain"
if [ -f "$f" ]; then
  cur=""
  read -r cur < "$f"
  [ "$cur" = 0 ] || put "$f" 0
fi

notes=""
[ -s "$d/$sid.notes" ] && notes=$(nudge_note_drain "$sid")

[ -n "$warning$notes" ] || exit 0
jq -nc --arg s "$warning" --arg c "$notes" '
  (if $s != "" then {systemMessage: $s} else {} end)
  + (if $c != "" then {hookSpecificOutput: {hookEventName: "UserPromptSubmit", additionalContext: $c}} else {} end)'
exit 0
