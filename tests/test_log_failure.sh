#!/bin/bash
# log-failure.sh: the failure log. Checks that add writes one safe JSON line with
# defaults, trimming and the 500 character cut, that usage errors exit 2 and write
# nothing, that a missing jq exits 0 without logging, the summary counts and order
# (malformed lines skipped, --since), and unreviewed / mark-reviewed.
# Every run gets temp state and HOME dirs, so the developer's real log is never touched.
set -u
here=$(cd "$(dirname "$0")" && pwd)
. "$here/helpers.sh"
S="$here/../scripts/log-failure.sh"

tmp=$(mktemp -d "${TMPDIR:-/tmp}/muxer-failure-test.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
T="$tmp/state/nested"
L="$T/failures.jsonl"
mkdir -p "$tmp/home" "$tmp/demo-proj" "$tmp/empty"

run() { # args... runs from $tmp/demo-proj with temp HOME and state dir
  (cd "$tmp/demo-proj" && HOME="$tmp/home" MUXER_STATE_DIR="$T" /bin/bash "$S" "$@")
}
reset() { rm -rf "$tmp/state"; }
exists() { [ -e "$1" ] && echo yes || echo no; }
nlines() { if [ -f "$1" ]; then wc -l < "$1" | tr -d ' '; else echo 0; fi; }

# --- add: basic write ---
reset
out=$(run add --source redo --kind logic --what 'he said "no"' 2>&1)
assert_eq "add prints the logged line" "logged: redo logic" "$out"
assert_eq "add creates the missing state dir and log" "yes" "$(exists "$L")"
assert_eq "add writes exactly one line" "1" "$(nlines "$L")"
entry=$(cat "$L")
assert_valid_json "the line is valid JSON" "$entry"
assert_jq "keys are in the spec order" '[keys_unsorted[]] | join(",")' \
  "ts,project,source,kind,what,line,tier" "$entry"
assert_jq "quotes in what round-trip" '.what' 'he said "no"' "$entry"
assert_jq "source is stored" '.source' "redo" "$entry"
assert_jq "kind is stored" '.kind' "logic" "$entry"
assert_jq "line defaults to none" '.line' "none" "$entry"
assert_jq "tier defaults to an empty string" '.tier' "" "$entry"
assert_jq "project defaults to the basename of the current directory" '.project' "demo-proj" "$entry"
assert_jq "ts is UTC ISO-8601 to the second" \
  '.ts | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$")' "true" "$entry"

# --- add: options and awkward text ---
run add --source reviewer-fail --kind copy --what 'x' --line 'L4: no em dashes' \
  --project other-proj --tier opus >/dev/null
entry=$(sed -n 2p "$L")
assert_eq "a second add appends" "2" "$(nlines "$L")"
assert_jq "--line is stored" '.line' "L4: no em dashes" "$entry"
assert_jq "--project overrides the default" '.project' "other-proj" "$entry"
assert_jq "--tier is stored" '.tier' "opus" "$entry"

reset
run add --source redo --kind other --what '  spaced out
	' >/dev/null
assert_jq "what is trimmed of spaces, tabs and newlines" '.what' "spaced out" "$(cat "$L")"

reset
run add --source redo --kind other --what 'first line
second line' >/dev/null
assert_jq "an inner newline survives as one JSON line" '.what | split("\n") | length' "2" "$(cat "$L")"
assert_eq "an inner newline still writes one line" "1" "$(nlines "$L")"

reset
run add --source redo --kind other --what 'naïve café, 日本語 \n $HOME `x` \ end' >/dev/null
assert_jq "unicode, backslashes and shell text round-trip" '.what' \
  'naïve café, 日本語 \n $HOME `x` \ end' "$(cat "$L")"

reset
long=$(printf 'a%.0s' $(seq 1 600))
run add --source redo --kind other --what "$long" >/dev/null
assert_jq "what is cut to 500 characters" '.what | length' "500" "$(cat "$L")"
reset
long=$(printf 'é%.0s' $(seq 1 600))
run add --source redo --kind other --what "$long" >/dev/null
assert_jq "the cut counts characters, not bytes" '.what | length' "500" "$(cat "$L")"

reset
run add --source user-correction --kind policy --what 'x' --line '   ' >/dev/null
assert_jq "a blank --line falls back to none" '.line' "none" "$(cat "$L")"

reset
out=$(cd "$tmp/demo-proj" && env -u MUXER_STATE_DIR HOME="$tmp/home" /bin/bash "$S" \
  add --source redo --kind visual --what 'x')
assert_eq "without MUXER_STATE_DIR the log goes under HOME" "yes" \
  "$(exists "$tmp/home/.claude/muxer/failures.jsonl")"
rm -rf "$tmp/home/.claude"

# --- every source and kind is accepted ---
reset
for s in reviewer-fail review-note user-correction redo; do
  for k in mechanical logic visual copy policy other; do
    run add --source "$s" --kind "$k" --what "$s $k" >/dev/null 2>&1
  done
done
assert_eq "all 4 sources x 6 kinds are accepted" "24" "$(nlines "$L")"

# --- usage errors ---
reset
usage_case() { # desc args...
  local desc="$1"; shift
  local err out rc
  err=$(run "$@" 2>&1 >/dev/null); rc=$?
  out=$(run "$@" 2>/dev/null)
  assert_eq "$desc exits 2" "2" "$rc"
  assert_contains "$desc explains on stderr" "log-failure:" "$err"
  assert_silent "$desc prints nothing on stdout" "$out"
}
usage_case "no command"
usage_case "unknown command" frobnicate
usage_case "bad source" add --source nope --kind logic --what x
usage_case "bad kind" add --source redo --kind style --what x
usage_case "missing source" add --kind logic --what x
usage_case "missing kind" add --source redo --what x
usage_case "missing what" add --source redo --kind logic
usage_case "blank what" add --source redo --kind logic --what '
  '
usage_case "option with no value" add --source redo --kind logic --what
usage_case "option given twice" add --source redo --source redo --kind logic --what x
usage_case "unknown option" add --source redo --kind logic --what x --verbose
usage_case "stray argument" add --source redo --kind logic --what x extra
usage_case "add with --since" add --source redo --kind logic --what x --since 2026-01-01
usage_case "summary with --source" summary --source redo
usage_case "summary with a bad date" summary --since 7/12/2026
usage_case "unreviewed with an argument" unreviewed now
usage_case "mark-reviewed with an option" mark-reviewed --since 2026-01-01
assert_eq "usage errors write no log" "no" "$(exists "$L")"
assert_eq "usage errors write no review mark" "no" "$(exists "$T/failures.reviewed")"

# --- jq missing ---
reset
err=$(cd "$tmp/demo-proj" && HOME="$tmp/home" MUXER_STATE_DIR="$T" PATH="$tmp/empty" \
  /bin/bash "$S" add --source redo --kind logic --what x 2>&1 >/dev/null); rc=$?
assert_eq "missing jq exits 0" "0" "$rc"
assert_eq "missing jq says so on stderr" "log-failure: jq not found, nothing logged" "$err"
assert_eq "missing jq writes nothing" "no" "$(exists "$L")"

# --- summary ---
reset
assert_eq "summary with no log" "no failures logged" "$(run summary)"
mkdir -p "$T"; : > "$L"
assert_eq "summary with an empty log" "no failures logged" "$(run summary)"

cat > "$L" <<'EOF'
{"ts":"2026-11-01T09:00:00Z","project":"alpha","source":"reviewer-fail","kind":"logic","what":"off by one","line":"none","tier":"sonnet"}
this line is not json
{"ts":"2026-11-20T09:00:00Z","project":"beta","source":"user-correction","kind":"copy","what":"em dash\nin heading","line":"L2","tier":""}

{"ts":"2026-11-05T09:00:00Z","project":"alpha","source":"redo","kind":"logic","what":"wrong file","line":"none","tier":""}
[1,2,3]
{"ts":"2026-11-20T09:00:00Z","project":"gamma","source":"reviewer-fail","kind":"visual","what":"overlap","line":"L7","tier":"opus"}
{"ts":"2026-11-03T09:00:00Z","project":"alpha","source":"reviewer-fail
EOF
out=$(run summary 2>&1); rc=$?
expected='total: 4
by kind: logic 2, copy 1, visual 1
by source: reviewer-fail 2, redo 1, user-correction 1
line none: 2

entries, newest first:
2026-11-20  gamma  reviewer-fail  visual  overlap  [L7]
2026-11-20  beta  user-correction  copy  em dash in heading  [L2]
2026-11-05  alpha  redo  logic  wrong file  [none]
2026-11-01  alpha  reviewer-fail  logic  off by one  [none]'
assert_eq "summary counts, skips malformed lines and lists newest first" "$expected" "$out"
assert_eq "summary with malformed lines exits 0" "0" "$rc"

out=$(run summary --since 2026-11-05)
assert_contains "--since keeps entries on and after the date" "total: 3" "$out"
assert_not_contains "--since drops older entries" "off by one" "$out"
assert_eq "--since past every entry" "no failures logged since 2026-12-01" \
  "$(run summary --since 2026-12-01)"

printf 'not json\n{"broken"\n' > "$L"
assert_eq "a log of only malformed lines" "no failures logged" "$(run summary)"

: > "$L"
for i in $(seq 10 49); do
  printf '{"ts":"2026-10-31T00:%s:00Z","project":"p","source":"redo","kind":"other","what":"item %s","line":"none","tier":""}\n' \
    "$i" "$i" >> "$L"
done
out=$(run summary)
assert_contains "over 30 entries: header says how many are shown" "latest 30 of 40, newest first:" "$out"
assert_eq "over 30 entries: 30 entry lines" "30" "$(printf '%s\n' "$out" | grep -c '^2026-')"
assert_eq "over 30 entries: the newest comes first" "2026-10-31  p  redo  other  item 49  [none]" \
  "$(printf '%s\n' "$out" | grep '^2026-' | head -1)"

# --- unreviewed / mark-reviewed ---
reset
assert_eq "unreviewed with no log" "0" "$(run unreviewed)"
for i in 1 2 3; do run add --source redo --kind logic --what "n$i" >/dev/null; done
assert_eq "unreviewed before any mark counts everything" "3" "$(run unreviewed)"
assert_eq "mark-reviewed reports the count" "marked 3 entries reviewed" "$(run mark-reviewed)"
assert_eq "mark-reviewed stores the line count" "3" "$(cat "$T/failures.reviewed")"
assert_eq "unreviewed right after marking" "0" "$(run unreviewed)"
run add --source redo --kind logic --what n4 >/dev/null
run add --source redo --kind logic --what n5 >/dev/null
out=$(run unreviewed 2>&1)
assert_eq "unreviewed counts entries added since the mark, one integer" "2" "$out"
head -1 "$L" > "$L.new" && mv "$L.new" "$L"
assert_eq "a log shorter than the mark counts every line as new" "1" "$(run unreviewed)"
printf 'junk\n' > "$T/failures.reviewed"
assert_eq "a corrupt mark counts as never marked" "1" "$(run unreviewed)"
reset
assert_eq "mark-reviewed with no log" "marked 0 entries reviewed" "$(run mark-reviewed)"

finish
