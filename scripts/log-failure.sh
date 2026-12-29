#!/bin/bash
# muxer failure log. Records what went wrong after work was handed back (reviewer
# FAILs, review notes, corrections the owner made after accepting work, redone
# tasks) so recurring failures can be counted every few weeks.
#
# Usage:
#   log-failure.sh add --source S --kind K --what TEXT [--line TEXT] [--project NAME] [--tier NAME]
#   log-failure.sh summary [--since YYYY-MM-DD]
#   log-failure.sh unreviewed       print how many entries were added since mark-reviewed
#   log-failure.sh mark-reviewed    remember the current entry count as reviewed
#
#   S: reviewer-fail | review-note | user-correction | redo
#   K: mechanical | logic | visual | copy | policy | other
#   --what    required, trimmed, cut to 500 characters
#   --line    the contract line that caught the problem or should have (default: none)
#   --project default: basename of the current directory
#   --tier    default: empty
#
# Files live in state_dir, ${MUXER_STATE_DIR:-~/.claude/muxer}:
#   failures.jsonl     one JSON object per line:
#                      {"ts","project","source","kind","what","line","tier"}
#   failures.reviewed  line count of failures.jsonl at the last mark-reviewed
#
# Usage errors go to stderr with exit 2. Callers are hooks, so a missing jq is not
# an error: it prints a note on stderr and exits 0. Malformed log lines are skipped.
set -u

# jq.exe on Windows ends lines with CRLF, which breaks string comparisons; -b keeps LF.
case "${OSTYPE:-}" in
  msys*|cygwin*) command -v jq >/dev/null 2>&1 && jq() { command jq -b "$@"; } ;;
esac

WHAT_MAX=500
SUMMARY_LIMIT=30

state_dir="${MUXER_STATE_DIR:-${HOME:-}/.claude/muxer}"
log_file="${state_dir}/failures.jsonl"
mark_file="${state_dir}/failures.reviewed"

usage() {
  [ -n "${1:-}" ] && printf 'log-failure: %s\n' "$1" >&2
  printf 'usage: log-failure.sh add --source S --kind K --what TEXT [--line TEXT] [--project NAME] [--tier NAME]\n' >&2
  printf '       log-failure.sh summary [--since YYYY-MM-DD]\n' >&2
  printf '       log-failure.sh unreviewed | mark-reviewed\n' >&2
  printf '  S: reviewer-fail, review-note, user-correction, redo\n' >&2
  printf '  K: mechanical, logic, visual, copy, policy, other\n' >&2
  exit 2
}

valid_source() {
  case "${1:-}" in reviewer-fail|review-note|user-correction|redo) return 0 ;; esac
  return 1
}

valid_kind() {
  case "${1:-}" in mechanical|logic|visual|copy|policy|other) return 0 ;; esac
  return 1
}

valid_date() {
  case "${1:-}" in [0-9][0-9][0-9][0-9]-[0-1][0-9]-[0-3][0-9]) return 0 ;; esac
  return 1
}

# Sets trimmed to $1 without leading or trailing whitespace (newlines included).
trim() {
  trimmed="$1"
  trimmed="${trimmed#"${trimmed%%[![:space:]]*}"}"
  trimmed="${trimmed%"${trimmed##*[![:space:]]}"}"
}

have_jq() { command -v jq >/dev/null 2>&1; }

# Number of lines in the log, 0 when it is missing or unreadable.
log_lines() {
  local n
  [ -f "$log_file" ] || { printf '0'; return; }
  n=$(wc -l < "$log_file" 2>/dev/null | tr -d ' ')
  case "$n" in ""|*[!0-9]*) n=0 ;; esac
  printf '%s' "$n"
}

# Line count saved by mark-reviewed, 0 when never marked or the file is bad.
marked_lines() {
  local n=""
  [ -f "$mark_file" ] && { read -r n < "$mark_file"; } 2>/dev/null
  n="${n%$'\r'}"
  case "$n" in ""|*[!0-9]*) n=0 ;; esac
  printf '%s' "$n"
}

# --- parse arguments ---
[ $# -gt 0 ] || usage "missing command"
cmd="$1"; shift
case "$cmd" in add|summary|unreviewed|mark-reviewed) ;; *) usage "unknown command: $cmd" ;; esac

source_arg=""; has_source=0
kind_arg="";   has_kind=0
what_arg="";   has_what=0
line_arg="";   has_line=0
project_arg="";has_project=0
tier_arg="";   has_tier=0
since_arg="";  has_since=0

# Each option must belong to the command, have a value and appear once. Its value
# goes to <name>_arg; the eval only ever sees the fixed option names above.
while [ $# -gt 0 ]; do
  opt="$1"
  case "$opt" in
    --source|--kind|--what|--line|--project|--tier)
      [ "$cmd" = "add" ] || usage "$cmd does not take $opt" ;;
    --since)
      [ "$cmd" = "summary" ] || usage "$cmd does not take $opt" ;;
    -*)
      usage "unknown option: $opt" ;;
    *)
      usage "unexpected argument: $opt" ;;
  esac
  [ $# -ge 2 ] || usage "$opt needs a value"
  name="${opt#--}"
  eval "seen=\$has_${name}"
  [ "$seen" -eq 0 ] || usage "$opt given twice"
  eval "${name}_arg=\$2; has_${name}=1"
  shift 2
done

if [ "$cmd" = "add" ]; then
  [ "$has_source" -eq 1 ] || usage "add needs --source"
  valid_source "$source_arg" || usage "unknown source: $source_arg"
  [ "$has_kind" -eq 1 ] || usage "add needs --kind"
  valid_kind "$kind_arg" || usage "unknown kind: $kind_arg"
  [ "$has_what" -eq 1 ] || usage "add needs --what"
  trim "$what_arg"; what_arg="$trimmed"
  [ -n "$what_arg" ] || usage "--what is empty"
  trim "$line_arg"; line_arg="$trimmed"
  [ -n "$line_arg" ] || line_arg="none"
  trim "$project_arg"; project_arg="$trimmed"
  if [ -z "$project_arg" ]; then
    cwd=$(pwd 2>/dev/null) || cwd=""
    cwd="${cwd%/}"
    project_arg="${cwd##*/}"
    [ -n "$project_arg" ] || project_arg="/"
  fi
  trim "$tier_arg"; tier_arg="$trimmed"
fi

if [ "$cmd" = "summary" ] && [ "$has_since" -eq 1 ]; then
  valid_date "$since_arg" || usage "--since needs a date as YYYY-MM-DD: $since_arg"
fi

# --- run ---
case "$cmd" in
  add)
    have_jq || { printf 'log-failure: jq not found, nothing logged\n' >&2; exit 0; }
    entry=$(jq -cn \
      --arg project "$project_arg" --arg source "$source_arg" --arg kind "$kind_arg" \
      --arg what "$what_arg" --arg line "$line_arg" --arg tier "$tier_arg" \
      --argjson max "$WHAT_MAX" \
      '{ts: (now | floor | todate), project: $project, source: $source, kind: $kind,
        what: $what[0:$max], line: $line, tier: $tier}' 2>/dev/null)
    [ -n "$entry" ] || { printf 'log-failure: jq failed, nothing logged\n' >&2; exit 1; }
    mkdir -p "$state_dir" 2>/dev/null \
      || { printf 'log-failure: cannot create %s\n' "$state_dir" >&2; exit 1; }
    printf '%s\n' "$entry" 2>/dev/null >> "$log_file" \
      || { printf 'log-failure: cannot write %s\n' "$log_file" >&2; exit 1; }
    printf 'logged: %s %s\n' "$source_arg" "$kind_arg"
    ;;

  summary)
    if [ ! -s "$log_file" ]; then
      printf 'no failures logged\n'
      exit 0
    fi
    have_jq || { printf 'log-failure: jq not found, no summary\n' >&2; exit 0; }
    jq -Rnr --arg since "$since_arg" --argjson limit "$SUMMARY_LIMIT" '
      def str: if . == null then "" elif type == "string" then . else tojson end;
      def show: if . == "" then "-" else gsub("[\r\n\t]+"; " ") end;
      def counts(f): group_by(f) | map({k: (.[0] | f), n: length})
        | sort_by(-.n, .k) | map("\(.k | show) \(.n)") | join(", ");
      [inputs | (try fromjson catch null) | select(type == "object")
        | {ts: (.ts | str), project: (.project | str), source: (.source | str),
           kind: (.kind | str), what: (.what | str), line: (.line | str)}
        | select($since == "" or .ts[0:10] >= $since)] as $all
      | ($all | length) as $n
      | if $n == 0 then
          (if $since == "" then "no failures logged" else "no failures logged since \($since)" end)
        else
          "total: \($n)",
          "by kind: \($all | counts(.kind))",
          "by source: \($all | counts(.source))",
          "line none: \($all | map(select(.line == "none")) | length)",
          "",
          (if $n > $limit then "latest \($limit) of \($n), newest first:" else "entries, newest first:" end),
          ($all | to_entries | sort_by(.value.ts, .key) | reverse | .[0:$limit][] | .value
            | "\(.ts[0:10] | show)  \(.project | show)  \(.source | show)  \(.kind | show)  \(.what | show)  [\(.line | show)]")
        end
    ' < "$log_file" 2>/dev/null \
      || { printf 'log-failure: cannot read %s\n' "$log_file" >&2; exit 1; }
    ;;

  unreviewed)
    total=$(log_lines)
    marked=$(marked_lines)
    # A log shorter than the mark was replaced or cut, so every line in it is new.
    if [ "$marked" -gt "$total" ]; then
      printf '%s\n' "$total"
    else
      printf '%s\n' $((total - marked))
    fi
    ;;

  mark-reviewed)
    total=$(log_lines)
    mkdir -p "$state_dir" 2>/dev/null \
      || { printf 'log-failure: cannot create %s\n' "$state_dir" >&2; exit 1; }
    printf '%s\n' "$total" 2>/dev/null > "$mark_file" \
      || { printf 'log-failure: cannot write %s\n' "$mark_file" >&2; exit 1; }
    printf 'marked %s entries reviewed\n' "$total"
    ;;
esac
exit 0
