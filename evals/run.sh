#!/bin/bash
# muxer eval suite runner. Runs the cases under <plugin>/evals through
# `claude plugin eval`, one eval call per case, and prints what the suite measured.
#
# Usage:
#   bash evals/run.sh (--all | --tag TAG... | --case NAME...) [--no-holdout] [--runs N]
#                     [--jobs K] [--max-cost-usd X] [--model NAME] [--plugin DIR]
#                     [--out DIR] [--keep-temp]
#   bash evals/run.sh --report-only --out DIR [--tag TAG]... [--case NAME]... [--no-holdout]
#
# Selection: every folder under <plugin>/evals that has a prompt.md. --case (repeatable)
# keeps only the cases named. --tag (repeatable) keeps only cases that carry every tag
# given. Both together keep the cases that pass both filters. --no-holdout leaves out
# cases tagged holdout. Tags come from the inline list in case.yaml:
#   tags: [reviewer, defect, in-contract]
# Every eval call costs money, so a run needs --all, --tag or --case. With none of them
# the script prints how many cases --all would run and their worst-case spend, and exits
# 2 without an eval call. --all with --tag or --case is a usage error. --report-only
# makes no eval call and needs none of them.
#
# Each selected case runs as
#   claude plugin eval <plugin> --case <name> --runs N --ablation none
#     --max-cost-usd X --model M --no-publish --scaffold --trust-plugin
#     --allow-tools Read Glob Grep Bash --keep-temp --json <out>/<name>.json
# with K cases at once. Its console output goes to <out>/<name>.log. A case whose call
# leaves no readable result JSON for that case is an error, and the run goes on.
#
# Interrupts: each case runs in a process group of its own. On INT or TERM the script
# starts no new case, sends TERM to the group of every case still running (so the eval
# and everything it started stop too), sends KILL to any group still there after 3
# seconds, prints how many it stopped and the out folder, and exits 130 for INT or 143
# for TERM. The eval temp folders of the stopped runs may be left behind.
#
# Replies: the result JSON holds only each run's tracePath, and eval deletes the temp
# folder that holds the trace unless it gets --keep-temp. So eval always gets
# --keep-temp, and when a case finishes the final reply of each run (the text of the
# last assistant line in <tmp>/out/trace.jsonl) is saved as
# <out>/replies/<name>.run<N>.txt. A run whose trace is missing or unreadable gets no
# file and a note. Then each run's temp folder is removed, but only when it is the
# parent of the out folder of a tracePath in that result JSON, it matches
# /private/tmp/e-<name> or /tmp/e-<name> exactly (name: letters, digits, _ and -), and
# it is a directory and not a symlink. Anything else is left alone with a note, and a
# failed removal is reported and the run goes on. --keep-temp on this script keeps
# every temp folder and prints them. The missed, false alarm, wrong and failed lines
# of the summary give the path of the run's saved reply.
#
# Defaults: --runs 1, --max-cost-usd 3 (per case), --model sonnet, --jobs 3, --plugin the
# repo that holds this script, --out evals/results/<UTC timestamp> in that repo.
# --report-only makes no eval call and summarises the result JSON already in --out.
#
# Summary groups, by tags: reviewer + defect (a passed run is a catch), reviewer + clean
# (a failed run is a false alarm), arbiter (a passed run is right, split by the second
# tag), and every other case. A run passes when its result JSON marks it passed. Cost
# per case is the eval's costUsd plus the llm judge cost of its runs.
#
# <out>/suite-meta.txt keeps the selected cases, their tags and the wall time, so
# --report-only can print the same summary later.
#
# Exit: 0 when every selected case produced a result (whatever the scores), 1 when a
# case errored, 2 on a usage error or when no selection was given, 130 or 143 when
# stopped by INT or TERM.
set -u

# jq.exe on Windows ends lines with CRLF, which breaks string comparisons; -b keeps LF.
case "${OSTYPE:-}" in
  msys*|cygwin*) command -v jq >/dev/null 2>&1 && jq() { command jq -b "$@"; } ;;
esac

usage() {
  [ -n "${1:-}" ] && printf 'run.sh: %s\n' "$1" >&2
  printf 'usage: bash evals/run.sh (--all | --tag TAG... | --case NAME...) [--no-holdout] [--runs N]\n' >&2
  printf '                         [--jobs K] [--max-cost-usd X] [--model NAME] [--plugin DIR]\n' >&2
  printf '                         [--out DIR] [--keep-temp]\n' >&2
  printf '       bash evals/run.sh --report-only --out DIR [--tag TAG]... [--case NAME]... [--no-holdout]\n' >&2
  exit 2
}

fail() {
  printf 'run.sh: %s\n' "$1" >&2
  exit 1
}

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/.." && pwd)

# --- parse arguments ---
runs=""; jobs=""; max_cost=""; model=""; plugin=""; out=""
report_only=0; no_holdout=0; keep_temp=0; all=0
want_cases=" "; want_tags=" "
seen=" "
while [ $# -gt 0 ]; do
  opt="$1"
  case "$opt" in
    --no-holdout) no_holdout=1; shift; continue ;;
    --report-only) report_only=1; shift; continue ;;
    --keep-temp) keep_temp=1; shift; continue ;;
    --all) all=1; shift; continue ;;
    --runs|--jobs|--max-cost-usd|--model|--plugin|--out|--tag|--case) ;;
    -*) usage "unknown option: $opt" ;;
    *) usage "unexpected argument: $opt" ;;
  esac
  [ $# -ge 2 ] || usage "$opt needs a value"
  val="$2"; shift 2
  [ -n "$val" ] || usage "$opt needs a value"
  case "$opt" in
    --tag|--case) ;;
    *)
      case "$seen" in *" $opt "*) usage "$opt given twice" ;; esac
      seen="$seen$opt "
      ;;
  esac
  case "$opt" in
    --runs)         runs="$val" ;;
    --jobs)         jobs="$val" ;;
    --max-cost-usd) max_cost="$val" ;;
    --model)        model="$val" ;;
    --plugin)       plugin="$val" ;;
    --out)          out="$val" ;;
    --tag)          want_tags="$want_tags$val " ;;
    --case)         want_cases="$want_cases$val " ;;
  esac
  case "$opt" in
    --tag|--case)
      printf '%s' "$val" | grep -Eq '^[A-Za-z0-9][A-Za-z0-9._-]*$' ||
        usage "$opt takes a plain name (letters, digits, . _ -): $val" ;;
  esac
done

if [ "$all" -eq 1 ] && { [ "$want_cases" != " " ] || [ "$want_tags" != " " ]; }; then
  usage "--all cannot be combined with --case or --tag"
fi

runs="${runs:-1}"; jobs="${jobs:-3}"; max_cost="${max_cost:-3}"; model="${model:-sonnet}"
case "$runs" in ''|*[!0-9]*) usage "--runs must be a whole number from 1 to 50" ;; esac
[ "$runs" -ge 1 ] && [ "$runs" -le 50 ] || usage "--runs must be a whole number from 1 to 50"
case "$jobs" in ''|*[!0-9]*) usage "--jobs must be a whole number from 1 to 16" ;; esac
[ "$jobs" -ge 1 ] && [ "$jobs" -le 16 ] || usage "--jobs must be a whole number from 1 to 16"
printf '%s' "$max_cost" | grep -Eq '^[0-9]+(\.[0-9]+)?$' || usage "--max-cost-usd must be a number"
awk -v c="$max_cost" 'BEGIN { exit !(c > 0) }' || usage "--max-cost-usd must be above 0"

command -v jq >/dev/null 2>&1 || fail "jq is required"

if [ -n "$plugin" ]; then
  [ -d "$plugin" ] || usage "--plugin is not a folder: $plugin"
  plugin=$(cd "$plugin" && pwd)
else
  plugin="$repo"
fi
[ -d "$plugin/evals" ] || usage "no evals folder in $plugin"

if [ "$report_only" -eq 1 ]; then
  [ -n "$out" ] || usage "--report-only needs --out DIR"
  [ -d "$out" ] || usage "--out is not a folder: $out"
  [ "$keep_temp" -eq 0 ] || usage "--keep-temp has no use with --report-only"
fi

# Eval temp folders this script may remove sit directly under these roots. Tests set
# MUXER_EVAL_TEST_TEMP_ROOT to a folder of their own, which then replaces both, so a
# test never creates or removes anything in /private/tmp or /tmp by a fixed name.
case "${MUXER_EVAL_TEST_TEMP_ROOT:-/}" in
  /*) ;;
  *) usage "MUXER_EVAL_TEST_TEMP_ROOT must be an absolute path" ;;
esac

eval_temp_ok() { # dir -> 0 when dir is <root>/e-<letters, digits, _ or -> for an allowed root
  local d="$1" root rest
  if [ -n "${MUXER_EVAL_TEST_TEMP_ROOT:-}" ]; then
    set -- "${MUXER_EVAL_TEST_TEMP_ROOT%/}"
  else
    set -- /private/tmp /tmp
  fi
  for root in "$@"; do
    case "$d" in "$root"/e-?*) ;; *) continue ;; esac
    rest=${d#"$root"/e-}
    case "$rest" in
      *[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-]*) continue ;;
    esac
    return 0
  done
  return 1
}

# --- tags ---
tags_of_case() { # name -> comma-joined tags from case.yaml, empty when none
  local f="$plugin/evals/$1/case.yaml"
  [ -f "$f" ] || return 0
  sed -n 's/^tags:[[:space:]]*\[\(.*\)\][[:space:]]*$/\1/p' "$f" | head -n 1 \
    | tr ',' '\n' | sed -e 's/^[[:space:]"'\'']*//' -e 's/[[:space:]"'\'']*$//' \
    | grep -v '^$' | paste -sd, -
}

has_tag() { # tags-csv tag
  case ",$1," in *",$2,"*) return 0 ;; esac
  return 1
}

keep_case() { # name tags-csv -> 0 when the filters keep it
  local name="$1" tags="$2" t
  if [ "$want_cases" != " " ]; then
    case "$want_cases" in *" $name "*) ;; *) return 1 ;; esac
  fi
  for t in $want_tags; do
    has_tag "$tags" "$t" || return 1
  done
  if [ "$no_holdout" -eq 1 ] && has_tag "$tags" holdout; then
    return 1
  fi
  return 0
}

valid_name() { # case names go to --case, which takes a glob: allow plain names only
  printf '%s' "$1" | grep -Eq '^[A-Za-z0-9][A-Za-z0-9._-]*$'
}

work=$(mktemp -d "${TMPDIR:-/tmp}/muxer-evalrun.XXXXXX") || fail "cannot make a temp folder"
pids=""
cleanup() { rm -rf "$work"; }

# Each case job starts as the leader of its own process group (set -m around the fork),
# so the eval it runs and every process the eval starts share that group.
live_job_groups() { # -> the process group of each case job that still has a live process
  local mine
  mine=$(ps -o pgid= -p $$ 2>/dev/null | tr -d ' ')
  ps -A -o pid= -o ppid= -o pgid= -o stat= 2>/dev/null |
    awk -v me="$$" -v mine="$mine" -v known=" $pids ${!:-} " '
      $2 == me && $1 == $3 { cand[$1] = 1 }
      $4 !~ /^Z/ { live[$3] = 1 }
      END {
        n = split(known, k, " ")
        for (i = 1; i <= n; i++) cand[k[i]] = 1
        for (g in cand) if (g != mine && g != "" && (g in live)) print g
      }'
}

on_signal() { # signal exit-code
  local groups g n=0 tries=0
  trap '' INT TERM
  groups=$(live_job_groups)
  for g in $groups; do
    kill -TERM -- "-$g" 2>/dev/null && n=$((n + 1))
  done
  while [ -n "$groups" ] && [ "$tries" -lt 30 ]; do
    sleep 0.1
    tries=$((tries + 1))
    groups=$(live_job_groups)
  done
  for g in $groups; do kill -KILL -- "-$g" 2>/dev/null; done
  printf '\nrun.sh: got %s, stopped %s running eval case(s), no new case started\n' "$1" "$n" >&2
  if [ -n "$out" ] && [ "$report_only" -eq 0 ]; then
    printf 'run.sh: out folder: %s (eval temp folders of the stopped runs may be left behind)\n' "$out" >&2
  fi
  cleanup
  exit "$2"
}
trap cleanup EXIT
trap 'on_signal INT 130' INT
trap 'on_signal TERM 143' TERM

# --- selection: writes "name<TAB>tags" lines to $work/selected.tsv ---
: > "$work/selected.tsv"
if [ "$report_only" -eq 1 ]; then
  out=$(cd "$out" && pwd)
  meta="$out/suite-meta.txt"
  : > "$work/candidates"
  [ -f "$meta" ] && awk -F'\t' '$1 == "case" { print $2 }' "$meta" >> "$work/candidates"
  for f in "$out"/*.json; do
    [ -f "$f" ] || continue
    basename "$f" .json >> "$work/candidates"
  done
  for name in $(sort -u "$work/candidates"); do
    valid_name "$name" || continue
    if [ -f "$meta" ] && awk -F'\t' -v n="$name" '$1 == "case" && $2 == n { f = 1 } END { exit !f }' "$meta"; then
      tags=$(awk -F'\t' -v n="$name" '$1 == "case" && $2 == n { print $3; exit }' "$meta")
    else
      tags=$(tags_of_case "$name")
    fi
    keep_case "$name" "$tags" && printf '%s\t%s\n' "$name" "$tags" >> "$work/selected.tsv"
  done
else
  for d in "$plugin"/evals/*/; do
    [ -f "$d/prompt.md" ] || continue
    name=$(basename "$d")
    if ! valid_name "$name"; then
      printf 'run.sh: skipping case folder with an unusual name: %s\n' "$name" >&2
      continue
    fi
    tags=$(tags_of_case "$name")
    keep_case "$name" "$tags" && printf '%s\t%s\n' "$name" "$tags" >> "$work/selected.tsv"
  done
fi

for name in $want_cases; do
  awk -F'\t' -v n="$name" '$1 == n { f = 1 } END { exit !f }' "$work/selected.tsv" && continue
  if [ "$report_only" -eq 1 ]; then
    # a named case with nothing in --out is reported as an error below
    grep -qxF "$name" "$work/candidates" ||
      printf '%s\t%s\n' "$name" "$(tags_of_case "$name")" >> "$work/selected.tsv"
  elif [ -f "$plugin/evals/$name/prompt.md" ]; then
    : # left out by --tag or --no-holdout
  else
    usage "no such case: $name (no $plugin/evals/$name/prompt.md)"
  fi
done
sort -t "$(printf '\t')" -k1,1 -u -o "$work/selected.tsv" "$work/selected.tsv"
n_cases=$(wc -l < "$work/selected.tsv" | tr -d ' ')
[ "$n_cases" -gt 0 ] || usage "no case matches the selection"

if [ "$report_only" -eq 0 ] && [ "$all" -eq 0 ] && [ "$want_cases" = " " ] && [ "$want_tags" = " " ]; then
  worst=$(awk -v n="$n_cases" -v r="$runs" -v c="$max_cost" 'BEGIN { printf "%.2f", n * r * c }')
  usage "no selection given. --all would run $n_cases case(s) with a worst-case spend of \$$worst ($n_cases cases x $runs runs x \$$max_cost). Give --all to run them, or pick cases with --tag or --case."
fi

# --- run ---
started=$(date +%s)
if [ "$report_only" -eq 0 ]; then
  command -v claude >/dev/null 2>&1 || fail "the claude CLI is not on PATH"
  if [ -z "$out" ]; then
    out="$repo/evals/results/$(date -u +%Y%m%dT%H%M%SZ)"
    base="$out"; i=2
    while [ -e "$out" ]; do out="$base-$i"; i=$((i + 1)); done
  fi
  mkdir -p "$out" || fail "cannot make $out"
  out=$(cd "$out" && pwd)

  worst=$(awk -v n="$n_cases" -v r="$runs" -v c="$max_cost" 'BEGIN { printf "%.2f", n * r * c }')
  printf 'Plugin: %s\n' "$plugin"
  printf 'Selected %s case(s): %s\n' "$n_cases" "$(cut -f1 "$work/selected.tsv" | paste -sd' ' -)"
  printf 'Worst-case spend: $%s (%s cases x %s runs x $%s), model %s, %s at once\n' \
    "$worst" "$n_cases" "$runs" "$max_cost" "$model" "$jobs"
  printf 'Out: %s\n\n' "$out"

  # The final reply is the text of the last assistant line that has any text, so a
  # closing line with only a tool call does not hide the report before it. Lines that
  # are not JSON are skipped.
  reply_of_trace() { # trace.jsonl -> final assistant text on stdout, nothing when none
    jq -Rrn '
      [ inputs | fromjson? | select(type == "object" and .type == "assistant")
        | [ .message.content? | if type == "string" then .
            elif type == "array" then (.[]? | select(type == "object" and .type == "text") | .text | strings)
            else empty end ] | join("")
        | select(test("\\S")) ] | last // empty' "$1"
  }

  save_replies() { # name: saves each run's final reply, then removes (or lists) its temp folder
    local name="$1" f="$out/$name.json" rdir="$out/replies" n tp od td rf done_dirs=" "
    [ -f "$f" ] || return 0
    jq -r --arg n "$name" '
      first(.cases[]? | select(.name == $n)) | (.arms.with // []) | to_entries[]
      | [ (.key + 1), ((.value.tracePath // "") | tostring) ] | @tsv' "$f" \
      > "$work/$name.traces" 2>/dev/null || return 0
    mkdir -p "$rdir" || printf '  cannot make %s, no replies saved for %s\n' "$rdir" "$name"
    while IFS="$(printf '\t')" read -r n tp; do
      rf="$rdir/$name.run$n.txt"
      if [ -z "$tp" ]; then
        printf '  no reply for %s run %s: no tracePath in the result\n' "$name" "$n"
      elif [ ! -f "$tp" ]; then
        printf '  no reply for %s run %s: trace missing: %s\n' "$name" "$n" "$tp"
      elif [ ! -r "$tp" ]; then
        printf '  no reply for %s run %s: trace unreadable: %s\n' "$name" "$n" "$tp"
      elif reply_of_trace "$tp" > "$rf.part" 2>/dev/null && [ -s "$rf.part" ]; then
        mv -f "$rf.part" "$rf" ||
          printf '  no reply for %s run %s: cannot write %s\n' "$name" "$n" "$rf"
      else
        printf '  no reply for %s run %s: no assistant text in %s\n' "$name" "$n" "$tp"
      fi
      rm -f "$rf.part"

      # the temp folder is the parent of the out folder that holds the trace
      case "$tp" in /*/out/*) ;; *) continue ;; esac
      od=${tp%/*}
      [ "${od##*/}" = out ] || continue
      td=${od%/*}
      case "$done_dirs" in *" $td "*) continue ;; esac
      done_dirs="$done_dirs$td "
      [ -e "$td" ] || [ -L "$td" ] || continue
      if [ "$keep_temp" -eq 1 ]; then
        printf '  kept temp folder %s (%s run %s)\n' "$td" "$name" "$n"
      elif ! eval_temp_ok "$td"; then
        printf '  not removing %s (%s run %s): not an eval temp folder path\n' "$td" "$name" "$n"
      elif [ -L "$td" ]; then
        printf '  not removing %s (%s run %s): a symlink\n' "$td" "$name" "$n"
      elif [ ! -d "$td" ]; then
        printf '  not removing %s (%s run %s): not a folder\n' "$td" "$name" "$n"
      else
        # eval seals home/ and tmp/ with mode 000; open them so rm can go in
        chmod -R u+rwx "$td" 2>/dev/null
        rm -rf "$td" 2>/dev/null
        if [ -e "$td" ]; then
          printf '  could not remove temp folder %s (%s run %s)\n' "$td" "$name" "$n"
        fi
      fi
    done < "$work/$name.traces"
    return 0
  }

  run_case() { # name
    local name="$1" rc
    rm -f "$out/$name.json" "$out/replies/$name".run*.txt
    claude plugin eval "$plugin" --case "$name" --runs "$runs" --ablation none \
      --max-cost-usd "$max_cost" --model "$model" --no-publish --scaffold --trust-plugin \
      --allow-tools Read Glob Grep Bash --keep-temp --json "$out/$name.json" \
      > "$out/$name.log" 2>&1 < /dev/null
    rc=$?
    printf '  finished %s (eval exit %s)\n' "$name" "$rc"
    save_replies "$name"
  }

  running=0
  for name in $(cut -f1 "$work/selected.tsv"); do
    if [ "$running" -ge "$jobs" ]; then
      oldest=${pids%% *}
      wait "$oldest"
      pids=${pids#"$oldest"}; pids=${pids# }
      running=$((running - 1))
    fi
    printf '  started  %s\n' "$name"
    set -m
    run_case "$name" &
    pids="${pids:+$pids }$!"
    set +m
    running=$((running + 1))
  done
  for p in $pids; do wait "$p"; done
  pids=""
  echo

  wall=$(( $(date +%s) - started ))
  {
    printf 'wall_seconds\t%s\n' "$wall"
    awk -F'\t' '{ printf "case\t%s\t%s\n", $1, $2 }' "$work/selected.tsv"
  } > "$out/suite-meta.txt"
else
  wall=""
  [ -f "$out/suite-meta.txt" ] && wall=$(awk -F'\t' '$1 == "wall_seconds" { print $2; exit }' "$out/suite-meta.txt")
  printf 'Report only, no eval call: %s\n\n' "$out"
fi

# --- read results into $work/cases.tsv and $work/runs.tsv ---
# cases.tsv: name tags status runs passed score cost note
# runs.tsv:  name tags run passed failed-graders error
: > "$work/cases.tsv"; : > "$work/runs.tsv"
errors=0
while IFS="$(printf '\t')" read -r name tags; do
  f="$out/$name.json"
  line=""
  if [ -f "$f" ]; then
    line=$(jq -r --arg n "$name" '
      first(.cases[]? | select(.name == $n)) as $c
      | ($c.arms.with // []) as $r
      | [ ($r | length),
          ([$r[] | select(.passed == true)] | length),
          ($c.aggregates.score // (if ($r | length) > 0 then ([$r[].score // 0] | add) / ($r | length) else 0 end)),
          ((.costUsd // 0) + ([$r[].judgeCostUsd // 0] | add // 0)),
          (if .partial == true then "partial: " + (.partialReason // "cost ceiling") else "" end)
        ] | @tsv' "$f" 2>/dev/null)
  fi
  if [ -z "$line" ]; then
    errors=$((errors + 1))
    if [ -f "$f" ]; then why="no result for this case in $f"; else why="no result JSON (see $out/$name.log)"; fi
    printf '%s\t%s\terror\t0\t0\t0\t0\t%s\n' "$name" "${tags:--}" "$why" >> "$work/cases.tsv"
    continue
  fi
  printf '%s\t%s\tok\t%s\n' "$name" "${tags:--}" "$line" >> "$work/cases.tsv"
  jq -r --arg n "$name" --arg t "${tags:--}" '
    first(.cases[]? | select(.name == $n)) as $c
    | ($c.arms.with // []) | to_entries[]
    | [ $n, $t, (.key + 1),
        (if .value.passed == true then 1 else 0 end),
        ([.value.graders[]? | select(.passed != true)
          | .name + (if .scored == false then " (not scored)" else "" end)] | join(", ")),
        ((.value.error // "") | tostring | gsub("[\t\n\r]+"; " "))
      ] | @tsv' "$f" >> "$work/runs.tsv"
done < "$work/selected.tsv"

# --- summary ---
awk -F'\t' -v wall="$wall" -v out="$out" -v rdir="$out/replies" '
  function has(tags, t,   a, n, i) {
    n = split(tags, a, ",")
    for (i = 1; i <= n; i++) if (a[i] == t) return 1
    return 0
  }
  function second(tags,   a, n) {
    n = split(tags, a, ",")
    return n >= 2 ? a[2] : "(no second tag)"
  }
  function group(tags) {
    if (has(tags, "reviewer") && has(tags, "defect")) return "defect"
    if (has(tags, "reviewer") && has(tags, "clean")) return "clean"
    if (has(tags, "arbiter")) return "arbiter"
    return "other"
  }
  function why(failed, err) {
    if (failed != "" && err != "") return "failed " failed "; error " err
    if (failed != "") return "failed " failed
    if (err != "") return "error " err
    return "marked not passed"
  }
  function plural(n) { return n == 1 ? "" : "s" }
  function reply(name, run,   p, l, r) {
    p = rdir "/" name ".run" run ".txt"
    r = (getline l < p)
    close(p)
    return r >= 0 ? " (reply: " p ")" : " (no reply saved)"
  }
  FNR == 1 { file++ }
  file == 1 {
    nc++
    cname[nc] = $1; ctags[nc] = $2; cstat[nc] = $3
    if ($3 == "ok") {
      cost += $7
      okin[group($2)]++
      if (group($2) == "arbiter") {
        s = second($2)
        if (!(s in seen2)) { seen2[s] = 1; n2++; order2[n2] = s }
      }
    } else {
      nerr++; errnames = errnames (errnames == "" ? "" : " ") $1
    }
    line[nc] = $0
    next
  }
  file == 2 {
    g = group($2); total[g]++; if ($4 == 1) pass[g]++
    if (g == "defect") {
      for (k = 1; k <= 2; k++) {
        sub_t = (k == 1) ? "in-contract" : "outside-contract"
        if (has($2, sub_t)) { stot[sub_t]++; if ($4 == 1) spass[sub_t]++ }
      }
    }
    if (g == "arbiter") { s = second($2); atot[s]++; if ($4 == 1) apass[s]++ }
    if ($4 != 1) {
      nmiss[g]++
      miss[g, nmiss[g]] = $1 " run " $3 ": " why($5, $6) reply($1, $3)
    }
    next
  }
  END {
    print "Cases"
    for (i = 1; i <= nc; i++) {
      split(line[i], f, "\t")
      if (f[3] == "ok") {
        printf "  %-30s %-41s runs %d  passed %d  score %.2f  cost $%.4f%s\n", \
          f[1], f[2], f[4], f[5], f[6], f[7], (f[8] != "" ? "  (" f[8] ")" : "")
      } else {
        printf "  %-30s %-41s ERROR: %s\n", f[1], f[2], f[8]
      }
    }
    if (okin["defect"] > 0) {
      print ""; print "Reviewer defect cases"
      printf "  caught %d of %d runs\n", pass["defect"], total["defect"]
      for (k = 1; k <= 2; k++) {
        sub_t = (k == 1) ? "in-contract" : "outside-contract"
        if (stot[sub_t] > 0) printf "  %s: caught %d of %d runs\n", sub_t, spass[sub_t], stot[sub_t]
      }
      for (j = 1; j <= nmiss["defect"]; j++) print "  missed: " miss["defect", j]
    }
    if (okin["clean"] > 0) {
      print ""; print "Reviewer clean cases"
      printf "  false alarms %d of %d runs\n", total["clean"] - pass["clean"], total["clean"]
      for (j = 1; j <= nmiss["clean"]; j++) print "  false alarm: " miss["clean", j]
    }
    if (okin["arbiter"] > 0) {
      print ""; print "Arbiter cases"
      printf "  right %d of %d runs\n", pass["arbiter"], total["arbiter"]
      for (k = 1; k <= n2; k++) {
        s = order2[k]
        printf "  %s: right %d of %d runs\n", s, apass[s], atot[s]
      }
      for (j = 1; j <= nmiss["arbiter"]; j++) print "  wrong: " miss["arbiter", j]
    }
    if (okin["other"] > 0) {
      print ""; print "Other cases"
      printf "  passed %d of %d runs\n", pass["other"], total["other"]
      for (j = 1; j <= nmiss["other"]; j++) print "  failed: " miss["other", j]
    }
    print ""
    if (wall == "") wtext = "unknown"
    else wtext = sprintf("%dm %02ds", int(wall / 60), wall % 60)
    printf "Total cost $%.4f, wall time %s\n", cost, wtext
    if (nerr > 0) printf "Errors: %d case%s with no result: %s\n", nerr, plural(nerr), errnames
    print "Results: " out
  }
' "$work/cases.tsv" "$work/runs.tsv"

[ "$errors" -eq 0 ] || exit 1
exit 0
