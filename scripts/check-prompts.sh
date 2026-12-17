#!/bin/bash
# muxer prompt lint: flag wording in prompt files that matches the harness antipatterns
# Anthropic listed in "Unhobbling agent harnesses" (2026-12-08). It is a lexical check.
# Each finding is a candidate for a person to judge, not a verdict.
#
# usage: check-prompts.sh [--strict] [--quiet] [--rules LIST] [--allow FILE | --no-allow]
#                         [--print-allow] [--project DIR | FILE ... | -]
#
# With no FILE, scans the default set relative to the repo root (this script's parent
# directory): agents/*.md, skills/*/SKILL.md and scripts/*.sh except this script.
# "-" reads stdin, reported as <stdin>. In .sh files a line whose first non-blank
# character is # is a code comment and is skipped. Everything else is scanned,
# markdown frontmatter and code fences included.
#
# --project DIR scans a project's instruction files in place of the default set: those
# of CLAUDE.md, CLAUDE.local.md, .claude/CLAUDE.md, .claude/agents/*.md,
# .claude/commands/*.md and .claude/skills/*/SKILL.md that exist under DIR. Paths in
# findings and allow entries are then relative to DIR, and the default allow file is
# DIR/.claude/prompt-lint.allow. With none of the files present the run scans 0 files
# and exits 0. It cannot be combined with FILE or -.
#
# --rules LIST runs only the rule ids in LIST, comma-separated, such as
# booster,verification-ritual. Findings, hints, per-rule counts and --print-allow then
# cover those rules only. Without it every rule runs.
#
# Output: one line per finding, PATH:LINE: RULE-ID: "MATCHED TEXT". PATH is relative to
# the repo root when the file is under it. A line gives at most one finding per rule.
# Unless --quiet, a hint follows for each rule that fired, then a summary line.
#
# Rules (case-insensitive unless stated). A "word" is not adjacent to a letter, digit,
# _ or -, so TASTE-CRITICAL and MUST_FOO do not match. The patterns are in the scanner
# program below and follow the rule table in the task brief that added this script.
#   booster              capitalised boosters (IMPORTANT, MUST, DO NOT ..., case-sensitive)
#                        and "extra careful" style phrases
#   verification-ritual  "double-check", "check your work", "verify before reporting"
#   reasoning-scaffold   "think step by step", reasoning tags such as <thinking>
#   intermediate-review  review or check after each step, edit or tool call
#   mandatory-delegation "always delegate", "never read ... in the main loop"
#   fixed-process        "follow these steps", "in this order", "Step 1" line starts
#   fixed-budget         numeric caps on words, lines, tokens, tool calls and the like
#   time-limit           a timeout or deadline word on the same line as a duration
#
# Allow file (default scripts/check-prompts.allow, skipped when missing): one entry per
# line, 4 tab-separated fields RULE-ID, PATH, SNIPPET, REASON. Blank lines and lines
# starting with # are ignored. An entry suppresses a finding when rule and path are
# equal and the flagged line contains SNIPPET as a fixed string. Tabs in the flagged
# line are compared as spaces, matching what --print-allow writes. An entry with fewer
# than 4 fields or an empty RULE-ID, PATH, SNIPPET or REASON is malformed. An entry
# whose PATH was scanned in this run and that suppressed nothing is stale. Entries for
# paths not scanned, or for rules switched off by --rules, are ignored.
#
# --print-allow prints each remaining finding as an allow line instead of the report:
# SNIPPET is the matched text plus up to 40 following characters of the line (tabs as
# spaces) and REASON is "untriaged". Duplicate lines are printed once.
#
# Exit: 0 by default, even with findings. --strict exits 1 when a finding or a stale
# allow entry remains. 2 on a usage error (an unknown or empty --rules id, a --project
# DIR that is not a directory, --project with FILE), a missing file or a malformed
# allow file.
# Dependencies: bash 3.2 and BSD awk. Matching runs byte-wise under LC_ALL=C.
set -u

self="$0"
root=$(cd "$(dirname "$self")/.." && pwd -P)
self_name=$(basename "$self")

usage() {
  [ -n "${1:-}" ] && printf 'check-prompts.sh: %s\n' "$1" >&2
  printf 'usage: check-prompts.sh [--strict] [--quiet] [--rules LIST] [--allow FILE | --no-allow] [--print-allow] [--project DIR | FILE ... | -]\n' >&2
  exit 2
}

# Every rule id, in report order. The two awk programs below hold the same list.
rule_ids="booster verification-ritual reasoning-scaffold intermediate-review mandatory-delegation fixed-process fixed-budget time-limit"

strict=0
quiet=0
print_allow=0
allow_mode=default
allow_file="$root/scripts/check-prompts.allow"
nfiles=0
rules_given=0
rules_arg=""
project=""

while [ $# -gt 0 ]; do
  case "$1" in
    --strict) strict=1 ;;
    --quiet) quiet=1 ;;
    --print-allow) print_allow=1 ;;
    --rules)
      [ $# -ge 2 ] || usage "--rules needs a comma-separated list of rule ids"
      rules_given=1; rules_arg="$2"; shift ;;
    --project)
      [ $# -ge 2 ] || usage "--project needs a directory"
      project="$2"; shift ;;
    --allow)
      [ "$allow_mode" = "none" ] && usage "--allow and --no-allow cannot be combined"
      [ $# -ge 2 ] || usage "--allow needs a file"
      allow_mode=given; allow_file="$2"; shift ;;
    --no-allow)
      [ "$allow_mode" = "given" ] && usage "--allow and --no-allow cannot be combined"
      allow_mode=none ;;
    --) shift; break ;;
    -) break ;;
    -*) usage "unknown option: $1" ;;
    *) break ;;
  esac
  shift
done

# Selected rules, comma-separated for the awk programs. Empty means every rule.
rules=""
if [ "$rules_given" = 1 ]; then
  [ -n "$rules_arg" ] || usage "--rules needs at least one rule id"
  case ",$rules_arg," in *,,*) usage "empty rule id in --rules: $rules_arg" ;; esac
  old_ifs=$IFS
  IFS=,
  set -f
  for id in $rules_arg; do
    case "$id" in
      *[!a-z-]*) usage "unknown rule id in --rules: $id" ;;
    esac
    case " $rule_ids " in
      *" $id "*) ;;
      *) usage "unknown rule id in --rules: $id" ;;
    esac
  done
  set +f
  IFS=$old_ifs
  rules="$rules_arg"
fi

if [ -n "$project" ]; then
  [ $# -eq 0 ] || usage "--project cannot be combined with FILE or -"
  [ -d "$project" ] || usage "--project: not a directory: $project"
  project=$(cd "$project" && pwd -P)
  [ "$allow_mode" = "default" ] && allow_file="$project/.claude/prompt-lint.allow"
fi

if [ "$allow_mode" = "given" ] && [ ! -f "$allow_file" ]; then
  usage "allow file not found: $allow_file"
fi
if [ "$allow_mode" = "none" ] || { [ "$allow_mode" = "default" ] && [ ! -f "$allow_file" ]; }; then
  allow_file=""
fi

# Scan list: pairs of display path and awk operand, one per line, tab-separated.
targets=""
add_target() { # display operand
  targets="$targets$1	$2
"
  nfiles=$((nfiles + 1))
}

if [ -n "$project" ]; then
  for f in "$project"/CLAUDE.md "$project"/CLAUDE.local.md "$project"/.claude/CLAUDE.md \
    "$project"/.claude/agents/*.md "$project"/.claude/commands/*.md \
    "$project"/.claude/skills/*/SKILL.md; do
    [ -f "$f" ] || continue
    add_target "${f#"$project"/}" "$f"
  done
elif [ $# -eq 0 ]; then
  for f in "$root"/agents/*.md "$root"/skills/*/SKILL.md "$root"/scripts/*.sh; do
    [ -f "$f" ] || continue
    [ "$f" = "$root/scripts/$self_name" ] && continue
    add_target "${f#"$root"/}" "$f"
  done
else
  for f in "$@"; do
    if [ "$f" = "-" ]; then
      add_target "<stdin>" "-"
      continue
    fi
    [ -f "$f" ] || usage "file not found: $f"
    case "$f" in /*) abs="$f" ;; *) abs="$PWD/$f" ;; esac
    dir=$(cd "$(dirname "$abs")" && pwd -P)
    abs="$dir/$(basename "$abs")"
    case "$abs" in
      "$root"/*) disp="${abs#"$root"/}" ;;
      *) disp="$f" ;;
    esac
    # A leading ./ keeps awk from reading a relative name with = as an assignment.
    case "$f" in /*) op="$f" ;; *) op="./$f" ;; esac
    add_target "$disp" "$op"
  done
fi

# Scanner. Reads each file with disp= and sh= assignments set before it and prints
#   F <tab> path                                     once per file (from the shell)
#   X <tab> path <tab> line <tab> rule <tab> match <tab> snippet <tab> line text
# Text fields have tabs turned into spaces.
read -r -d '' SCAN <<'AWK'
function rep(x, n,    s) { s = ""; while (n-- > 0) s = s x; return s }
# A gap of 1 to n characters that starts and ends on a non-word character.
function gap(n, inner) { return W "(" rep(inner "?", n - 2) W ")?" }
function wordc(c) { return c != "" && c ~ /^[A-Za-z0-9_-]$/ }
# Leftmost match of re in s whose ends sit on word boundaries. A boundary is checked
# only where the match itself starts or ends with a word character. Sets MS and ML.
function find(s, re,    off, st, ln) {
  off = 0
  while (off < length(s)) {
    if (!match(substr(s, off + 1), re)) return 0
    st = off + RSTART; ln = RLENGTH
    if (ln > 0 &&
        !(st > 1 && wordc(substr(s, st, 1)) && wordc(substr(s, st - 1, 1))) &&
        !(wordc(substr(s, st + ln - 1, 1)) && wordc(substr(s, st + ln, 1)))) {
      MS = st; ML = ln; return 1
    }
    off = st
  }
  return 0
}
function emit(rule, st, ln,    m, e, j, n, c, snip) {
  m = substr(line, st, ln)
  e = st + ln
  j = e; n = 0
  while (j <= length(line)) {
    c = substr(line, j, 1)
    if (c !~ /^[\200-\277]$/) { if (n == 40) break; n++ }
    j++
  }
  snip = substr(line, st, j - st)
  printf "X\t%s\t%d\t%s\t%s\t%s\t%s\n", disp, FNR, rule, m, snip, line
}
BEGIN {
  S = "[ \t]+"
  W = "[^a-z0-9_-]"
  NR_ = 0
  rule[++NR_] = "booster"
  rule[++NR_] = "verification-ritual"
  rule[++NR_] = "reasoning-scaffold"
  rule[++NR_] = "intermediate-review"
  rule[++NR_] = "mandatory-delegation"
  rule[++NR_] = "fixed-process"
  rule[++NR_] = "fixed-budget"
  rule[++NR_] = "time-limit"
  # --rules: keep only the selected ids, in the order above.
  if (rules != "") {
    split(rules, want, ",")
    for (i in want) on[want[i]] = 1
    k = 0
    for (r = 1; r <= NR_; r++) if (rule[r] in on) rule[++k] = rule[r]
    NR_ = k
  }

  # booster: capitals are matched on the original line, case-sensitive.
  # "Do NOT" and "do NOT" count too. NOT alone does not: "NOT RUN" is a verdict label.
  boost_caps = "(IMPORTANT|CRITICAL|MUST|NEVER|ALWAYS|ALL|MANDATORY|ABSOLUTELY|EXTREMELY|(DO|Do|do)" S "NOT)"
  pat["booster"] = "(extra" S "careful|very" S "careful(ly)?|extremely" S "(important|careful)|pay" S "(close|special)" S "attention|at" S "all" S "costs|under" S "no" S "circumstances|cannot" S "stress|this" S "is" S "(critical|crucial))"

  pat["verification-ritual"] = "((double|triple)(-|" S ")?check|re-?check" S "(your|the|all|everything)|(check|review|verify|verifies|re-?read|proofread)" S "(your|its)" S "(own" S ")?(work|answer|output|response|changes|code)|verify" S "before" S "(reporting|finishing|responding|returning|you)|check(" S "(it|everything))?" S "(again|twice|once" S "more))"

  sbs = "step(-|" S ")by(-|" S ")step"
  pat["reasoning-scaffold"] = "(think" S "(" sbs "|out" S "loud|aloud|carefully|hard|deeply|it" S "through)|(think|reason|work|go)" gap(20, ".") sbs "|chain(-|" S ")of(-|" S ")thought|</?(thinking|brainstorm|scratchpad|reasoning|reflection)>|(write|lay|spell)" S "out" S "your" S "(reasoning|thinking|thought" S "process)|(explain|show|describe|narrate)" S "your" S "(reasoning|thinking|thought" S "process|work)|think" S "tool)"

  rv = "(review|verify|check|validate|inspect|test|confirm)"
  ae = "after" S "(each|every)" S "(step|tool" S "call|stage|edit|change|file|action|command|phase)"
  pat["intermediate-review"] = "(" rv gap(25, ".") ae "|" ae gap(25, ".") rv "|(review|verify|check|validate|approve)s?" S "(each|every)" S "(step|tool" S "call|stage|edit|action))"

  # The "never ... in the main loop" gap is up to 80 characters and stops at a period.
  np = "[^a-z0-9_.-]([^.]?" rep("[^.]?", 77) "[^a-z0-9_.-])?"
  pat["mandatory-delegation"] = "((always|must)" S "(delegate|hand" S "off|route|dispatch|spawn)|must" S "be" S "(delegated|routed|handed" S "off)|(delegate|route|send|hand" S "off)" S "(all|every|each)|(never|do" S "not)" S "(read|run|write|edit|implement|explore|search|do)" np "(in" S "the" S "main" S "(loop|thread)|yourself))"

  pat["fixed-process"] = "(follow" S "(these|the|the" S "following)" S "steps|in" S "(this|the" S "following|exactly" S "this|the" S "exact)" S "order|(exactly|precisely)" S "as" S "(written|specified|listed)|do" S "not" S "deviate|without" S "exception|no" S "exceptions)"

  pat["fixed-budget"] = "((under|below|at" S "most|no" S "more" S "than|max|maximum(" S "of)?|limit" S "to|limited" S "to|within|up" S "to|fewer" S "than|less" S "than|exceed|cap(ped)?" gap(20, ".") "at)" S "((about|roughly|around|approximately)" S "|~[ \t]*)?[0-9][0-9,.]*k?[ \t]*(tokens?|words?|lines?|characters?|chars?|sentences?|bullets?|tool" S "calls?|turns?|steps?|files?)|max_tokens|budget_tokens|token" S "budget)"

  time_kw = "(timeout|time" S "limit|time" S "budget|deadline|timebox)"
  time_dur = "[0-9]+[ \t]*(s|secs?|seconds?|m|mins?|minutes?|h|hours?)"
}
{
  line = $0
  sub(/\r$/, "", line)
  gsub(/\t/, " ", line)
  if (sh && line ~ /^[ ]*#/) next
  low = tolower(line)
  for (r = 1; r <= NR_; r++) {
    id = rule[r]
    if (id == "booster") {
      a = find(line, boost_caps); as_ = MS; al = ML
      b = find(low, pat[id]); bs = MS; bl = ML
      if (a && (!b || as_ <= bs)) emit(id, as_, al)
      else if (b) emit(id, bs, bl)
    } else if (id == "fixed-process") {
      if (find(low, pat[id])) { emit(id, MS, ML); continue }
      # A line that starts, after blanks and #, with "step" and a number.
      if (match(low, /^[ #]*/)) p = RLENGTH; else p = 0
      rest = substr(low, p + 1)
      if (match(rest, /^step[ ]*[0-9]+/) && !wordc(substr(rest, RLENGTH + 1, 1)))
        emit(id, p + 1, RLENGTH)
    } else if (id == "time-limit") {
      if (!match(low, time_kw)) continue
      ks = RSTART; ke = RSTART + RLENGTH
      if (!find(low, time_dur)) continue
      st = (ks < MS) ? ks : MS
      en = (ke > MS + ML) ? ke : MS + ML
      emit(id, st, en - st)
    } else if (find(low, pat[id])) {
      emit(id, MS, ML)
    }
  }
}
AWK

# Report. Reads the allow file in BEGIN and the scanner stream on stdin.
read -r -d '' REPORT <<'AWK'
BEGIN {
  FS = "\t"
  n = split("booster verification-ritual reasoning-scaffold intermediate-review mandatory-delegation fixed-process fixed-budget time-limit", order, " ")
  hint["booster"] = "Capitals and \"be extra careful\" wording are an uncalibrated effort signal. State the rule plainly with its reason and set effort with the effort parameter."
  hint["verification-ritual"] = "A generic \"check your work\" instruction adds cost on current models. Keep a check only when it names a completion criterion, such as a command and its passing result."
  hint["reasoning-scaffold"] = "Models with built-in thinking do not need scripted reasoning. Remove think-aloud instructions and reasoning tags."
  hint["intermediate-review"] = "Reviewing every step or tool call raised cost with no accuracy gain in Anthropic's benchmark. Check the finished work once against completion criteria."
  hint["mandatory-delegation"] = "Mandated delegation raised cost in Anthropic's benchmark. Say when delegation is worthwhile and leave the call to the agent."
  hint["fixed-process"] = "Prescribe step order only where order or completeness matters. Otherwise give the goal and the completion criteria, with the reason."
  hint["fixed-budget"] = "A numeric cap sized for one model can be too small for another and can make the agent stop early. Keep it only as a real limit, and say that it is one."
  hint["time-limit"] = "An agent that cannot see elapsed time against a limit misjudges it. Show the limit and the clock to whoever works under it."

  # --rules: entries for rules that are off are not checked for staleness.
  if (rules != "") {
    split(rules, want, ",")
    for (i in want) on[want[i]] = 1
  }

  na = 0
  bad = 0
  if (allow != "") {
    ln = 0
    while ((getline l < allow) > 0) {
      ln++
      sub(/\r$/, "", l)
      if (l ~ /^[ \t]*$/ || l ~ /^#/) continue
      k = split(l, f, "\t")
      if (k < 4 || f[1] == "" || f[2] == "" || f[3] == "" || f[4] == "") {
        printf "check-prompts.sh: malformed allow entry at %s:%d (need RULE-ID, PATH, SNIPPET and REASON, tab-separated)\n", allow, ln > "/dev/stderr"
        bad = 1
        continue
      }
      na++; ar[na] = f[1]; ap[na] = f[2]; as[na] = f[3]; used[na] = 0
    }
    close(allow)
    if (bad) exit 2
  }
  nf = 0; allowed = 0
}
$1 == "F" { scanned[$2] = 1; next }
$1 == "X" {
  hit = 0
  for (i = 1; i <= na; i++)
    if (ar[i] == $4 && ap[i] == $2 && index($7, as[i]) > 0) { used[i] = 1; hit = 1 }
  if (hit) { allowed++; next }
  nf++
  fp[nf] = $2; fl[nf] = $3; fr[nf] = $4; fm[nf] = $5; fs[nf] = $6
  count[$4]++
}
END {
  if (bad) exit 2
  if (print_allow) {
    for (i = 1; i <= nf; i++) {
      out = fr[i] "\t" fp[i] "\t" fs[i] "\tuntriaged"
      if (!(out in seen)) { seen[out] = 1; print out }
    }
    exit 0
  }
  for (i = 1; i <= nf; i++) printf "%s:%s: %s: \"%s\"\n", fp[i], fl[i], fr[i], fm[i]
  stale = 0
  for (i = 1; i <= na; i++) {
    if ((ap[i] in scanned) && !used[i] && (rules == "" || (ar[i] in on))) {
      stale++
      printf "stale allow entry: %s: %s: \"%s\"\n", ap[i], ar[i], as[i]
    }
  }
  if (!quiet) {
    per = ""
    for (r = 1; r <= n; r++) {
      if (count[order[r]] > 0) {
        print order[r] ": " hint[order[r]]
        per = per (per == "" ? "" : ", ") order[r] " " count[order[r]]
      }
    }
    printf "check-prompts: %d finding%s%s, %d file%s scanned, %d allowed, %d stale allow entr%s\n", \
      nf, (nf == 1 ? "" : "s"), (per == "" ? "" : " (" per ")"), nfiles, (nfiles == 1 ? "" : "s"), \
      allowed, stale, (stale == 1 ? "y" : "ies")
  }
  exit (strict && nf + stale > 0) ? 1 : 0
}
AWK

{
  printf '%s' "$targets" | while IFS='	' read -r disp op; do
    printf 'F\t%s\n' "$disp"
  done
  if [ "$nfiles" -gt 0 ]; then
    set --
    while IFS='	' read -r disp op; do
      [ -n "$disp" ] || continue
      case "$disp" in *.sh) sh=1 ;; *) sh=0 ;; esac
      set -- "$@" "disp=$disp" "sh=$sh" "$op"
    done <<EOF
$targets
EOF
    LC_ALL=C awk -v rules="$rules" "$SCAN" "$@"
  fi
} | LC_ALL=C awk -v allow="$allow_file" -v strict="$strict" -v quiet="$quiet" \
      -v print_allow="$print_allow" -v nfiles="$nfiles" -v rules="$rules" "$REPORT"
