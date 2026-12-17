#!/bin/bash
# muxer nudge library. Sourced by the nudge hooks; defines functions only and has no
# top-level side effects (it does not turn on set -u, but every function is safe under
# it). Nudges run on every model turn in every project, so each function is cheap and
# fails open: on a missing file, missing jq or bad input it prints nothing, returns
# non-zero and never writes to stderr.
#   nudge_dir                       cache dir, ${MUXER_CACHE_DIR:-$HOME/.cache/muxer}
#   nudge_off VAR                   0 (off) via MUXER_NUDGES=off, <dir>/nudges.off or VAR=off
#   nudge_now                       epoch seconds, $MUXER_NOW when set
#   nudge_sid ID                    ID when it is a safe file-name part
#   nudge_k N / nudge_dur SECONDS   364k / 6h 10m
#   nudge_ctx FILE                  "TOKENS EPOCH MODEL" of the latest main-thread turn
#   nudge_peak FILE                 largest context size in the whole file
#   nudge_note_add SESSION TEXT     queue one line for the session
#   nudge_note_drain SESSION        print and empty the queue (at most 5 lines)
#   nudge_emit EVENT TEXT           hookSpecificOutput JSON with additionalContext
#   nudge_handoff_path CWD          $HOME/.claude/evidence/PROJECT/handoff.md
#   nudge_handoff_show CWD          the same with $HOME shown as ~
#   nudge_file_age PATH             seconds since PATH was last modified
#   nudge_recache_usd MODEL TOKENS  USD to write TOKENS to the 1h cache again
# Context size = input_tokens + cache_read_input_tokens + cache_creation_input_tokens.

nudge_dir() {
  local d="${MUXER_CACHE_DIR:-}"
  [ -n "$d" ] || { [ -n "${HOME:-}" ] && d="${HOME}/.cache/muxer"; }
  [ -n "$d" ] || return 1
  printf '%s\n' "$d"
}

nudge_off() { # VAR
  [ "${MUXER_NUDGES:-}" = "off" ] && return 0
  local d
  d=$(nudge_dir) && [ -e "$d/nudges.off" ] && return 0
  local v="${1:-}"
  case "$v" in ''|[0-9]*|*[!A-Za-z0-9_]*) return 1 ;; esac
  [ "${!v:-}" = "off" ] && return 0
  return 1
}

nudge_now() {
  if [ -n "${MUXER_NOW:-}" ]; then
    printf '%s\n' "$MUXER_NOW"
  else
    date +%s 2>/dev/null
  fi
}

nudge_sid() { # ID
  local re='^[A-Za-z0-9_-]+$'
  [[ "${1:-}" =~ $re ]] || return 1
  printf '%s\n' "$1"
}

_nudge_uint() { # VALUE: true when VALUE is a non-negative integer
  case "${1:-}" in ''|*[!0-9]*) return 1 ;; esac
  [ "${#1}" -le 15 ]
}

nudge_k() { # N
  _nudge_uint "${1:-}" || return 1
  printf '%sk\n' $(( (10#$1 + 500) / 1000 ))
}

nudge_dur() { # SECONDS
  _nudge_uint "${1:-}" || return 1
  local s=$((10#$1)) h m
  h=$((s / 3600)); m=$((s % 3600 / 60))
  if [ "$h" -gt 0 ]; then printf '%sh %sm\n' "$h" "$m"; else printf '%sm\n' "$m"; fi
}

nudge_ctx() { # FILE
  local f="${1:-}" out n prog
  [ -n "$f" ] && [ -f "$f" ] && [ -r "$f" ] || return 1
  command -v jq >/dev/null 2>&1 || return 1
  # One jq pass over raw lines (jq -R), so a first line cut in half by tail -c and any
  # other malformed line is skipped instead of failing the whole read.
  prog='
    def ctx: try (.message.usage
        | (.input_tokens // 0) + (.cache_read_input_tokens // 0)
          + (.cache_creation_input_tokens // 0)) catch 0;
    def epoch: try (.timestamp | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601 | floor) catch 0;
    [ inputs | fromjson? | objects
      | select(.type == "assistant" and .isSidechain != true)
      | {t: ctx, r: .}
      | select((.t | type) == "number" and .t > 0) ]
    | last // empty
    | "\(.t | floor) \(.r | epoch) \(try (.r.message.model // "" | tostring) catch "")"'
  for n in 262144 2097152; do
    out=$(tail -c "$n" "$f" 2>/dev/null | jq -R -n -r "$prog" 2>/dev/null)
    if [ -n "$out" ]; then
      printf '%s\n' "$out"
      return 0
    fi
  done
  return 1
}

nudge_peak() { # FILE
  local f="${1:-}" out
  [ -n "$f" ] && [ -f "$f" ] && [ -r "$f" ] || return 1
  command -v jq >/dev/null 2>&1 || return 1
  out=$(jq -R -n -r '
    [ inputs | fromjson? | objects | select(.type == "assistant")
      | try (.message.usage
          | (.input_tokens // 0) + (.cache_read_input_tokens // 0)
            + (.cache_creation_input_tokens // 0)) catch 0
      | select(type == "number") ]
    | (max // 0) | if . < 0 then 0 else floor end' "$f" 2>/dev/null)
  [ -n "$out" ] || return 1
  printf '%s\n' "$out"
}

nudge_note_add() { # SESSION TEXT
  local sid d t
  sid=$(nudge_sid "${1:-}") || return 1
  d=$(nudge_dir) || return 1
  mkdir -p "$d" 2>/dev/null || return 1
  t="${2:-}"
  t="${t//$'\n'/ }"
  t="${t//$'\r'/ }"
  t="${t:0:200}"
  printf '%s\n' "$t" >> "$d/$sid.notes" 2>/dev/null
}

# Rename first, then print: a note added during the drain lands in a fresh queue file,
# and an old .out is printed only when this call's rename put new lines in it.
nudge_note_drain() { # SESSION
  local sid d out n
  sid=$(nudge_sid "${1:-}") || return 1
  d=$(nudge_dir) || return 1
  mv -f "$d/$sid.notes" "$d/$sid.notes.out" 2>/dev/null || return 0
  out="$d/$sid.notes.out"
  n=$(wc -l < "$out" 2>/dev/null | tr -d ' ')
  _nudge_uint "$n" || return 0
  if [ "$n" -gt 5 ]; then
    head -n 4 "$out" 2>/dev/null
    printf 'muxer: %s more notes dropped\n' "$((n - 4))"
  else
    cat "$out" 2>/dev/null
  fi
  return 0
}

nudge_emit() { # EVENT TEXT
  [ -n "${2:-}" ] || return 0
  command -v jq >/dev/null 2>&1 || return 1
  jq -nc --arg e "${1:-}" --arg t "$2" \
    '{hookSpecificOutput: {hookEventName: $e, additionalContext: $t}}' 2>/dev/null
}

_nudge_project() { # CWD
  local p="${CLAUDE_PROJECT_DIR:-}"
  [ -n "$p" ] || p="${1:-}"
  while [ "${p%/}" != "$p" ]; do p="${p%/}"; done
  p="${p##*/}"
  case "$p" in ''|.|..) return 1 ;; esac
  printf '%s\n' "$p"
}

nudge_handoff_path() { # CWD
  local p
  [ -n "${HOME:-}" ] || return 1
  p=$(_nudge_project "${1:-}") || return 1
  printf '%s/.claude/evidence/%s/handoff.md\n' "$HOME" "$p"
}

nudge_handoff_show() { # CWD
  local p
  p=$(_nudge_project "${1:-}") || return 1
  printf '~/.claude/evidence/%s/handoff.md\n' "$p"
}

nudge_file_age() { # PATH
  local f="${1:-}" mt now
  [ -n "$f" ] && [ -e "$f" ] || return 1
  # GNU stat first: on Linux "stat -f" means file-system status, not a format.
  mt=$(stat -c %Y "$f" 2>/dev/null) || mt=""
  _nudge_uint "$mt" || mt=$(stat -f %m "$f" 2>/dev/null) || mt=""
  _nudge_uint "$mt" || return 1
  now=$(nudge_now)
  _nudge_uint "$now" || return 1
  if [ "$now" -gt "$mt" ]; then printf '%s\n' "$((now - mt))"; else printf '0\n'; fi
}

nudge_recache_usd() { # MODEL TOKENS
  local m="${1:-}" t="${2:-}" lib usd
  [ -n "$m" ] || return 1
  _nudge_uint "$t" || return 1
  command -v jq >/dev/null 2>&1 || return 1
  lib=$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd) || return 1
  [ -f "$lib/prices.jq" ] || return 1
  usd=$(jq -n -r -L "$lib" --arg m "$m" --argjson t "$((10#$t))" \
    'include "prices"; price($m; $t) | if . == null then empty else $t * .w1 / 1e6 end' \
    2>/dev/null)
  [ -n "$usd" ] || return 1
  LC_ALL=C printf '%.2f\n' "$usd" 2>/dev/null
}
