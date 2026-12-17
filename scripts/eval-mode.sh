#!/bin/bash
# muxer eval-mode switch. One place that says how much of the eval layer runs:
#   off   no eval layer
#   on    eval layer with Claude evaluators only
#   full  on, plus a second review by Neon through the agy CLI
#
# Usage:
#   eval-mode.sh get   [--session ID]        print the effective mode, one word
#   eval-mode.sh show  [--session ID]        print the mode and where it came from
#   eval-mode.sh set   <mode> --session ID   save a mode for one session
#   eval-mode.sh set   <mode> --always       save a mode for every session
#   eval-mode.sh clear --session ID | --always
#
# Requested mode, first valid source wins:
#   1. env MUXER_EVAL
#   2. <cache_dir>/<session_id>.eval   (only with --session; cache_dir is
#                                       ${MUXER_CACHE_DIR:-~/.cache/muxer}, the same
#                                       per-session state directory as report-cost.sh)
#   3. <state_dir>/eval-mode           (state_dir is ${MUXER_STATE_DIR:-~/.claude/muxer})
#   4. EVAL_DEFAULT below
# A requested "full" runs as "on" when agy is not on PATH or the neon-consult agent
# is missing from this plugin.
#
# `get` never fails at runtime: on any read problem it falls through to the default.
# Usage errors go to stderr with exit 2.
set -u

EVAL_DEFAULT=on

cache_dir="${MUXER_CACHE_DIR:-${HOME:-}/.cache/muxer}"
state_dir="${MUXER_STATE_DIR:-${HOME:-}/.claude/muxer}"
saved_file="${state_dir}/eval-mode"
here=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
plugin_root="${here%/*}"

usage() {
  [ -n "${1:-}" ] && printf 'eval-mode: %s\n' "$1" >&2
  printf 'usage: eval-mode.sh get|show [--session ID]\n' >&2
  printf '       eval-mode.sh set off|on|full --session ID | --always\n' >&2
  printf '       eval-mode.sh clear --session ID | --always\n' >&2
  exit 2
}

valid_mode() {
  case "${1:-}" in off|on|full) return 0 ;; esac
  return 1
}

# Letters, digits, underscore and hyphen only, so an id can never escape cache_dir.
valid_session() {
  case "$1" in
    ""|*[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-]*) return 1 ;;
  esac
  return 0
}

# First line of a file, surrounding whitespace and a trailing CR removed. Silent on error.
read_mode_file() {
  local line=""
  [ -f "$1" ] || return 1
  { read -r line < "$1"; } 2>/dev/null
  line="${line%$'\r'}"
  printf '%s' "$line"
}

# Sets: requested, src, effective, degraded_reason.
resolve() {
  local sid="$1" v
  requested="$EVAL_DEFAULT"
  src="default"
  if valid_mode "${MUXER_EVAL:-}"; then
    requested="$MUXER_EVAL"; src="env"
  elif [ -n "$sid" ] && v=$(read_mode_file "${cache_dir}/${sid}.eval") && valid_mode "$v"; then
    requested="$v"; src="session"
  elif v=$(read_mode_file "$saved_file") && valid_mode "$v"; then
    requested="$v"; src="saved"
  fi

  effective="$requested"
  degraded_reason=""
  if [ "$requested" = "full" ]; then
    if ! command -v agy >/dev/null 2>&1; then
      effective="on"; degraded_reason="agy not on PATH"
    elif [ -z "$here" ] || [ ! -f "${plugin_root}/agents/neon-consult.md" ]; then
      effective="on"; degraded_reason="neon-consult agent missing"
    fi
  fi
}

show_line() {
  resolve "$1"
  if [ -n "$degraded_reason" ]; then
    printf 'eval: %s (source: %s; full requested, Neon unavailable: %s)\n' \
      "$effective" "$src" "$degraded_reason"
  else
    printf 'eval: %s (source: %s)\n' "$effective" "$src"
  fi
}

# --- parse arguments ---
[ $# -gt 0 ] || usage "missing command"
cmd="$1"; shift
case "$cmd" in get|show|set|clear) ;; *) usage "unknown command: $cmd" ;; esac

session=""
has_session=0
always=0
mode_arg=""
has_mode=0
while [ $# -gt 0 ]; do
  case "$1" in
    --session)
      [ $# -ge 2 ] || usage "--session needs an id"
      [ "$has_session" -eq 0 ] || usage "--session given twice"
      valid_session "$2" || usage "bad session id (letters, digits, _ and - only): $2"
      session="$2"; has_session=1; shift 2 ;;
    --always)
      always=1; shift ;;
    -*)
      usage "unknown option: $1" ;;
    *)
      [ "$has_mode" -eq 0 ] || usage "unexpected argument: $1"
      mode_arg="$1"; has_mode=1; shift ;;
  esac
done

case "$cmd" in
  get|show)
    [ "$has_mode" -eq 0 ] || usage "$cmd takes no mode"
    [ "$always" -eq 0 ] || usage "$cmd does not take --always"
    ;;
  set|clear)
    if [ "$cmd" = "set" ]; then
      [ "$has_mode" -eq 1 ] || usage "set needs a mode (off, on or full)"
      valid_mode "$mode_arg" || usage "unknown mode: $mode_arg (use off, on or full)"
    else
      [ "$has_mode" -eq 0 ] || usage "clear takes no mode"
    fi
    [ $((has_session + always)) -eq 1 ] || usage "$cmd needs exactly one of --session ID or --always"
    ;;
esac

# --- run ---
case "$cmd" in
  get)
    resolve "$session"
    valid_mode "$effective" || effective="$EVAL_DEFAULT"
    printf '%s\n' "$effective"
    ;;
  show)
    show_line "$session"
    ;;
  set|clear)
    if [ "$has_session" -eq 1 ]; then
      dir="$cache_dir"; file="${cache_dir}/${session}.eval"
    else
      dir="$state_dir"; file="$saved_file"
    fi
    if [ "$cmd" = "set" ]; then
      mkdir -p "$dir" 2>/dev/null || { printf 'eval-mode: cannot create %s\n' "$dir" >&2; exit 1; }
      printf '%s\n' "$mode_arg" 2>/dev/null > "$file" \
        || { printf 'eval-mode: cannot write %s\n' "$file" >&2; exit 1; }
    else
      rm -f "$file" 2>/dev/null || { printf 'eval-mode: cannot remove %s\n' "$file" >&2; exit 1; }
    fi
    show_line "$session"
    ;;
esac
exit 0
