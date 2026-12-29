#!/bin/bash
# muxer taste log. Keeps the owner's accept and reject decisions on visual work inside
# the project, so a few recent ones can be pasted into later judge briefs as calibration.
#
# Usage:
#   log-taste.sh add --verdict accept|reject --image PATH --reason TEXT
#                    [--ref REF] [--kind TEXT] [--judge TEXT] [--root DIR]
#   log-taste.sh recent [--n N] [--kind TEXT] [--root DIR]
#
# Storage, under root (--root DIR, otherwise the current directory):
#   .muxer/taste.jsonl   one JSON object per decision, oldest first:
#                        {"ts","verdict","image","ref","reason","kind","judge"}
#   .muxer/taste/        copies of judged images, and of refs that are files, named
#                        <UTC timestamp>-<basename>; a counter is added on a name clash
# image, and ref when it was copied, are stored relative to root. A ref that is not an
# existing file (a URL, a library id) is stored as given. reason has its runs of
# whitespace and control characters collapsed to one space, is trimmed and is cut to
# 300 characters. kind and judge are
# trimmed the same way. An empty ref, kind or judge is stored as null.
#
# `recent` prints up to N decisions (default 4), newest first, one per line:
#   <verdict>  <absolute image path>  ref: <ref or ->  reason: <reason>
# It takes up to ceil(N/2) of the newest accepts and floor(N/2) of the newest rejects,
# and fills from the other side when one side is short. A copied ref is printed as an
# absolute path too. Decisions whose image copy is gone, and malformed lines, are skipped.
#
# Usage errors go to stderr with exit 2. Without jq it says so on stderr and exits 0.
set -u

# jq.exe on Windows ends lines with CRLF, which breaks string comparisons; -b keeps LF.
case "${OSTYPE:-}" in
  msys*|cygwin*) command -v jq >/dev/null 2>&1 && jq() { command jq -b "$@"; } ;;
esac

REASON_MAX=300
N_DEFAULT=4

usage() {
  [ -n "${1:-}" ] && printf 'log-taste: %s\n' "$1" >&2
  printf 'usage: log-taste.sh add --verdict accept|reject --image PATH --reason TEXT\n' >&2
  printf '                        [--ref REF] [--kind TEXT] [--judge TEXT] [--root DIR]\n' >&2
  printf '       log-taste.sh recent [--n N] [--kind TEXT] [--root DIR]\n' >&2
  exit 2
}

fail() {
  printf 'log-taste: %s\n' "$1" >&2
  exit 1
}

# --- parse arguments ---
[ $# -gt 0 ] || usage "missing command"
cmd="$1"; shift
case "$cmd" in add|recent) ;; *) usage "unknown command: $cmd" ;; esac

verdict=""; image=""; reason=""; ref=""; kind=""; judge=""; n=""
root_arg="."
seen=" "
while [ $# -gt 0 ]; do
  opt="$1"
  case "$cmd:$opt" in
    add:--verdict|add:--image|add:--reason|add:--ref|add:--kind|add:--judge|add:--root) ;;
    recent:--n|recent:--kind|recent:--root) ;;
    *:-*) usage "unknown option for $cmd: $opt" ;;
    *) usage "unexpected argument: $opt" ;;
  esac
  [ $# -ge 2 ] || usage "$opt needs a value"
  case "$seen" in *" $opt "*) usage "$opt given twice" ;; esac
  seen="$seen$opt "
  case "$opt" in
    --verdict) verdict="$2" ;;
    --image)   image="$2" ;;
    --reason)  reason="$2" ;;
    --ref)     ref="$2" ;;
    --kind)    kind="$2" ;;
    --judge)   judge="$2" ;;
    --n)       n="$2" ;;
    --root)    root_arg="$2" ;;
  esac
  shift 2
done

[ -n "$root_arg" ] || usage "--root needs a directory"
[ -d "$root_arg" ] || usage "root is not a directory: $root_arg"
root=$(cd -- "$root_arg" 2>/dev/null && pwd) || usage "cannot enter root: $root_arg"
log_file="${root}/.muxer/taste.jsonl"
taste_dir="${root}/.muxer/taste"

if [ "$cmd" = "add" ]; then
  case "$verdict" in
    accept|reject) ;;
    "") usage "add needs --verdict accept|reject" ;;
    *) usage "unknown verdict: $verdict (use accept or reject)" ;;
  esac
  [ -n "$image" ] || usage "add needs --image PATH"
  [ -f "$image" ] || usage "image not found: $image"
  case "$reason" in
    *[![:space:]]*) ;;
    *) usage "add needs a non-empty --reason" ;;
  esac
else
  [ -n "$n" ] || n="$N_DEFAULT"
  case "$n" in
    *[!0-9]*) usage "--n needs a whole number: $n" ;;
  esac
  [ ${#n} -le 6 ] || usage "--n is too large: $n"
  n=$((10#$n))
fi

if ! command -v jq >/dev/null 2>&1; then
  if [ "$cmd" = "add" ]; then
    printf 'log-taste: jq not found, nothing recorded\n' >&2
  else
    printf 'log-taste: jq not found, nothing to show\n' >&2
  fi
  exit 0
fi

# --- add ---
# Copies a file into the taste dir under <stamp>-<basename>, adding a counter when that
# name is taken. Prints the copy's path relative to root. Commands that take a path get
# "--" first, so a path that starts with "-" is never read as an option.
copy_in() {
  local src="$1" base name i=2
  base="${src##*/}"
  name="${stamp}-${base}"
  while [ -e "${taste_dir}/${name}" ]; do
    name="${stamp}-${i}-${base}"
    i=$((i + 1))
  done
  cp -- "$src" "${taste_dir}/${name}" 2>/dev/null || return 1
  printf '.muxer/taste/%s' "$name"
}

if [ "$cmd" = "add" ]; then
  ts=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  stamp="${ts//[-:]/}"
  mkdir -p "$taste_dir" 2>/dev/null || fail "cannot create $taste_dir"

  image_rel=$(copy_in "$image") || fail "cannot copy $image into $taste_dir"
  ref_val="$ref"
  if [ -n "$ref" ] && [ -f "$ref" ]; then
    ref_val=$(copy_in "$ref") || { rm -f -- "${root}/${image_rel}"; fail "cannot copy $ref into $taste_dir"; }
  fi
  undo() {
    rm -f -- "${root}/${image_rel}"
    [ "$ref_val" != "$ref" ] && rm -f -- "${root}/${ref_val}"
  }

  line=$(jq -nc --arg ts "$ts" --arg verdict "$verdict" --arg image "$image_rel" \
    --arg ref "$ref_val" --arg reason "$reason" --arg kind "$kind" --arg judge "$judge" \
    --argjson max "$REASON_MAX" '
    def clean: gsub("[[:cntrl:]\\s]+"; " ") | sub("^ "; "") | sub(" $"; "");
    def opt: if . == "" then null else . end;
    {ts: $ts, verdict: $verdict, image: $image, ref: ($ref | opt),
     reason: ($reason | clean | .[0:$max] | sub(" $"; "")),
     kind: ($kind | clean | opt), judge: ($judge | clean | opt)}' 2>/dev/null) \
    || { undo; fail "cannot encode the record"; }

  # Keep one record per line even if the file was hand-edited without a final newline.
  sep=""
  if [ -s "$log_file" ] && [ -n "$(tail -c 1 "$log_file" 2>/dev/null)" ]; then
    sep=$'\n'
  fi
  printf '%s%s\n' "$sep" "$line" 2>/dev/null >> "$log_file" \
    || { undo; fail "cannot write $log_file"; }
  printf 'recorded: %s %s\n' "$verdict" "$image_rel"
  exit 0
fi

# --- recent ---
[ "$n" -gt 0 ] || exit 0
[ -f "$log_file" ] || exit 0

# Valid decisions, newest first, as verdict, image, ref, reason joined by the unit
# separator. Control characters are flattened so each decision stays on one line.
rows=$(jq -nrR --arg kind "$kind" '
  def flat: gsub("[[:cntrl:]\\s]+"; " ") | sub("^ "; "") | sub(" $"; "");
  def str: if type == "string" then flat else "" end;
  ($kind | flat) as $k
  | [inputs | (fromjson? // null) | select(type == "object")
     | select(.verdict == "accept" or .verdict == "reject")
     | select((.image | type) == "string" and (.image | flat) != "")
     | select($k == "" or (.kind | str) == $k)]
  | reverse | .[]
  | [.verdict, (.image | flat),
     ((.ref | str) | if . == "" then "-" else . end),
     ((.reason | str) | if . == "" then "-" else . end)]
  | join("\u001f")' "$log_file" 2>/dev/null) || exit 0
[ -n "$rows" ] || exit 0

# Collect up to n of each verdict whose image copy still exists, newest first.
verdicts=(); paths=(); refs=(); reasons=()
A=0; R=0; count=0
while IFS=$'\x1f' read -r v img rf rs; do
  case "$img" in /*) abs="$img" ;; *) abs="${root}/${img}" ;; esac
  [ -f "$abs" ] || continue
  if [ "$v" = "accept" ]; then
    [ "$A" -lt "$n" ] || continue
    A=$((A + 1))
  else
    [ "$R" -lt "$n" ] || continue
    R=$((R + 1))
  fi
  case "$rf" in
    .muxer/taste/*) [ -f "${root}/${rf}" ] && rf="${root}/${rf}" ;;
  esac
  verdicts[$count]="$v"; paths[$count]="$abs"; refs[$count]="$rf"; reasons[$count]="$rs"
  count=$((count + 1))
  [ "$A" -ge "$n" ] && [ "$R" -ge "$n" ] && break
done <<EOF
$rows
EOF

want_a=$(( (n + 1) / 2 ))
want_r=$(( n / 2 ))
if [ "$A" -lt "$want_a" ]; then want_r=$((want_r + want_a - A)); want_a=$A; fi
if [ "$R" -lt "$want_r" ]; then want_a=$((want_a + want_r - R)); want_r=$R; fi
[ "$A" -lt "$want_a" ] && want_a=$A

i=0; got_a=0; got_r=0
while [ "$i" -lt "$count" ]; do
  v="${verdicts[$i]}"
  if [ "$v" = "accept" ] && [ "$got_a" -lt "$want_a" ]; then
    got_a=$((got_a + 1))
  elif [ "$v" = "reject" ] && [ "$got_r" -lt "$want_r" ]; then
    got_r=$((got_r + 1))
  else
    i=$((i + 1)); continue
  fi
  printf '%s  %s  ref: %s  reason: %s\n' "$v" "${paths[$i]}" "${refs[$i]}" "${reasons[$i]}"
  i=$((i + 1))
done
exit 0
