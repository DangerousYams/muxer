#!/bin/bash
# evals/run.sh: the eval suite runner. Checks case selection (--case, --tag, both,
# --no-holdout), the exact eval command line, the grouped counts (caught, missed,
# false alarms, arbiter split by second tag, other), --report-only, a case that leaves
# no result JSON, usage errors, the saved final replies and the removal of eval temp
# folders (allowed pattern only, never through a symlink, --keep-temp, missing traces),
# the --all gate (no selection flag means exit 2 and no eval call) and INT and TERM
# (every running eval stops, its whole process group included, and no new case starts).
# No real eval runs: a stub `claude` first on PATH records its arguments and copies a
# canned result JSON (the shape `claude plugin eval --json` writes) to the --json path.
# For each run it also makes a fake eval temp folder with out/trace.jsonl (and a sealed
# home/) and puts its trace path in the JSON. Temp folders go under the test's own
# MUXER_EVAL_TEST_TEMP_ROOT, never /private/tmp or /tmp by a fixed name.
# Every case uses a temp plugin folder, so no real eval case is touched.
set -u
here=$(cd "$(dirname "$0")" && pwd)
. "$here/helpers.sh"
S="$here/../evals/run.sh"

tmp=$(mktemp -d "${TMPDIR:-/tmp}/muxer-evalrun-test.XXXXXX")
started_pids="" # run.sh and stub processes the signal tests started, killed on exit
trap '[ -n "$started_pids" ] && kill -KILL $started_pids 2>/dev/null
      chmod -R u+rwx "$tmp" 2>/dev/null; rm -rf "$tmp"' EXIT
tmp=$(cd "$tmp" && pwd)
TROOT="$tmp/troot"
mkdir -p "$TROOT" "$tmp/outside" "$tmp/linktarget"
P="$tmp/plugin"
CANNED="$tmp/canned"
LOG="$tmp/calls.log"
mkdir -p "$P/evals" "$CANNED" "$tmp/bin"

# --- stub claude: records "$*" per call, copies the canned JSON for --case ---
cat > "$tmp/bin/claude" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >> "$STUB_LOG"
# STUB_HANG=FILE: start a long sleep as a child, write its PID to FILE.child and the
# stub's own PID to FILE, then wait (stands in for an eval that runs for a long time)
if [ -n "${STUB_HANG:-}" ]; then
  sleep 300 &
  echo "$!" > "$STUB_HANG.child"
  echo "$$" > "$STUB_HANG"
  wait
  exit 0
fi
c=""; j=""
while [ $# -gt 0 ]; do
  case "$1" in
    --case) c="$2"; shift ;;
    --json) j="$2"; shift ;;
  esac
  shift
done
# fake temp folder for one run, by STUB_TRACE_MODE: ok (under the allowed root),
# outside (elsewhere), badname (allowed root, name not e-*), symlink (allowed root, a
# link to a real folder), missing (no folder), unreadable (trace with mode 000),
# dotdot (allowed root, path <root>/e-x/.. that names the root itself)
fake_run() { # case run -> trace path on stdout (names carry the stub PID, one per call)
  local id="$1-r$2-$$" d="$MUXER_EVAL_TEST_TEMP_ROOT/e-$1-r$2-$$"
  case "${STUB_TRACE_MODE:-ok}" in
    outside) d="$STUB_TMP/outside/e-$id" ;;
    badname) d="$MUXER_EVAL_TEST_TEMP_ROOT/x-$id" ;;
    symlink)
      mkdir -p "$STUB_TMP/linktarget/e-$id"
      ln -s "$STUB_TMP/linktarget/e-$id" "$d"
      d="$STUB_TMP/linktarget/e-$id" ;;
    missing) echo "$d/out/trace.jsonl"; return ;;
    dotdot) mkdir -p "$d"; d="$d/.." ;;
  esac
  mkdir -p "$d/out" "$d/home/.claude" "$d/tmp"
  {
    printf '{"type":"system","subtype":"init"}\n'
    printf '{"type":"user","message":{"role":"user","content":"Prompt for %s."}}\n' "$1"
    printf '{"type":"assistant","message":{"content":[{"type":"text","text":"Looking at %s."}]}}\n' "$1"
    printf 'not json\n'
    printf '{"type":"assistant","message":{"content":[{"type":"text","text":"Verdict: PASS\\nReport for %s run %s."}]}}\n' "$1" "$2"
    printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Read","input":{}}]}}\n'
    printf '{"type":"result","subtype":"success","result":"done"}\n'
  } > "$d/out/trace.jsonl"
  chmod 000 "$d/home/.claude" "$d/home" "$d/tmp"
  [ "${STUB_TRACE_MODE:-ok}" = unreadable ] && chmod 000 "$d/out/trace.jsonl"
  [ "${STUB_TRACE_MODE:-ok}" = symlink ] && d="$MUXER_EVAL_TEST_TEMP_ROOT/e-$id"
  echo "$d/out/trace.jsonl"
}
if [ -f "$STUB_CANNED/$c.json" ]; then
  n=$(jq '.cases[0].arms.with | length' "$STUB_CANNED/$c.json" 2>/dev/null) || n=""
  if [ -n "$n" ]; then
    traces=$(i=1; while [ "$i" -le "$n" ]; do fake_run "$c" "$i"; i=$((i + 1)); done | jq -R . | jq -s .)
    jq --argjson t "$traces" '.cases[0].arms.with |= [to_entries[] | .value + {tracePath: $t[.key]}]' \
      "$STUB_CANNED/$c.json" > "$j"
  else
    cp "$STUB_CANNED/$c.json" "$j"
  fi
  echo "stub eval done"
  exit 0
fi
echo "stub eval failed" >&2
exit 1
EOF
chmod +x "$tmp/bin/claude"

# --- fake cases ---
add_case() { # name tags-line-or-empty
  mkdir -p "$P/evals/$1/graders"
  printf -- '---\nallowed_tools: [Read]\n---\n\nPrompt for %s.\n' "$1" > "$P/evals/$1/prompt.md"
  {
    printf 'schema_version: "1.1"\nname: %s\ndescription: Fake case.\n' "$1"
    [ -n "$2" ] && printf 'tags: %s\n' "$2"
  } > "$P/evals/$1/case.yaml"
}
add_case rev-a     '[reviewer, defect, in-contract]'
add_case rev-b     '[reviewer, defect, outside-contract, holdout]'
add_case rev-c     '[reviewer, defect, in-contract]'
add_case clean-a   '[reviewer, clean]'
add_case clean-b   '[reviewer, clean, holdout]'
add_case arb-a     '[arbiter, clear]'
add_case arb-b     '[arbiter, clear]'
add_case arb-c     '[arbiter, history]'
add_case other-a   '[builder]'
add_case no-tags   ''
add_case broken    '[guard]'
mkdir -p "$P/evals/notacase" && printf 'name: notacase\ntags: [builder]\n' > "$P/evals/notacase/case.yaml"

# canned NAME COST JUDGE RUNSPEC [PARTIAL]: RUNSPEC is runs split by ";", each
# "1" for a passed run or "0:grader,grader" for a failed run with its failed graders.
canned() {
  jq -n --arg n "$1" --argjson cost "$2" --argjson judge "$3" --arg spec "$4" \
    --arg partial "${5:-}" '
    def run($s):
      ($s | split(":")) as $p
      | (if $p[0] == "1" then [] else (($p[1] // "") | split(",")) end) as $bad
      | (["dispatched", "verdict-fail", "serious-note"] + $bad | unique) as $all
      | { score: (if $bad == [] then 1 else (($all | length) - ($bad | length)) / ($all | length) end),
          passed: ($p[0] == "1"), turns: 1, costUsd: ($cost / ($spec | split(";") | length)),
          judgeCostUsd: $judge, durationSeconds: 20, startedAt: "2026-12-07T08:00:00.000Z",
          error: null, tracePath: "/tmp/e-x/out/trace.jsonl", skippedPaidGraders: false,
          graders: [ $all[] | { name: ., passed: (. as $g | $bad | index($g) | not),
                                weight: 1, withOnly: false, scored: true } ] };
    ($spec | split(";") | map(run(.))) as $runs
    | { schemaVersion: 1, claudeVersion: "2.1.337", startedAt: "2026-12-07T08:00:00.000Z",
        durationSeconds: 30, costUsd: $cost, partial: ($partial != ""),
        partialReason: (if $partial != "" then $partial else null end),
        suite: { root: "/plugin", ablation: "none", modelOverride: "sonnet", caseFilter: $n,
                 threshold: 1, concurrency: 1, plugins: [] },
        cases: [ { name: $n, dir: ("evals/" + $n), source: "mixed", runsPerCase: ($runs | length),
                   graders: [], arms: { with: $runs },
                   aggregates: { score: (([$runs[].score] | add) / ($runs | length)),
                                 passRate: (([$runs[] | select(.passed)] | length) / ($runs | length)) } } ],
        aggregates: { casesTotal: 1, casesPassed: 1, overallScore: 1, overallPassRate: 1 } }
  ' > "$CANNED/$1.json"
}
canned rev-a   0.10 0.001 '1'
canned rev-b   0.30 0.001 '1;0:verdict-fail,serious-note;1'
canned rev-c   0.10 0     '0:verdict-fail'
canned clean-a 0.20 0     '1;0:no-serious-note'
canned clean-b 0.10 0     '1'
canned arb-a   0.05 0     '1'
canned arb-b   0.05 0     '0:picks-intact'
canned arb-c   0.05 0     '1'
canned other-a 0.20 0     '1'
canned no-tags 0.10 0     '1' 'cost ceiling hit'
# broken has no canned file: the stub fails and writes no JSON

n_out=0
run() { # args... -> sets OUT (output), RC, CALLS (sorted case names called)
  n_out=$((n_out + 1))
  : > "$LOG"
  OUT=$(STUB_LOG="$LOG" STUB_CANNED="$CANNED" STUB_TMP="$tmp" STUB_TRACE_MODE="${TRACE_MODE:-ok}" \
        MUXER_EVAL_TEST_TEMP_ROOT="$TROOT" PATH="$tmp/bin:$PATH" \
        bash "$S" --plugin "$P" "$@" 2>&1)
  RC=$?
  CALLS=$(sed -n 's/.* --case \([^ ]*\) .*/\1/p' "$LOG" | sort | paste -sd' ' -)
}
summary() { printf '%s\n' "$1" | sed -n '/^Cases$/,$p'; }

# --- selection ---
run --tag arbiter --out "$tmp/o-tag"
assert_eq "--tag arbiter runs the 3 arbiter cases" "arb-a arb-b arb-c" "$CALLS"
assert_eq "--tag arbiter exits 0" "0" "$RC"
assert_not_contains "--tag arbiter leaves out the reviewer sections" "Reviewer defect cases" "$OUT"
assert_not_contains "--tag arbiter leaves out the other section" "Other cases" "$OUT"

run --tag reviewer --tag clean --out "$tmp/o-tags"
assert_eq "two --tag values need both tags" "clean-a clean-b" "$CALLS"

run --case rev-a --case other-a --out "$tmp/o-case"
assert_eq "--case twice runs just those two" "other-a rev-a" "$CALLS"
assert_contains "prints the selected names before starting" "Selected 2 case(s): other-a rev-a" "$OUT"
assert_contains "prints the worst-case spend" 'Worst-case spend: $6.00 (2 cases x 1 runs x $3)' "$OUT"

run --case rev-a --case arb-a --tag arbiter --out "$tmp/o-both"
assert_eq "--case with --tag keeps cases that pass both" "arb-a" "$CALLS"

run --tag reviewer --no-holdout --out "$tmp/o-nohold"
assert_eq "--no-holdout leaves out holdout cases" "clean-a rev-a rev-c" "$CALLS"

# --- the command line passed to eval ---
run --case rev-a --out "$tmp/o-cmd"
assert_eq "default eval command line" \
  "plugin eval $P --case rev-a --runs 1 --ablation none --max-cost-usd 3 --model sonnet --no-publish --scaffold --trust-plugin --allow-tools Read Glob Grep Bash --keep-temp --json $tmp/o-cmd/rev-a.json" \
  "$(cat "$LOG")"
run --case rev-a --runs 4 --max-cost-usd 0.5 --model opus --jobs 1 --out "$tmp/o-cmd2"
assert_eq "--runs, --max-cost-usd and --model reach the command" \
  "plugin eval $P --case rev-a --runs 4 --ablation none --max-cost-usd 0.5 --model opus --no-publish --scaffold --trust-plugin --allow-tools Read Glob Grep Bash --keep-temp --json $tmp/o-cmd2/rev-a.json" \
  "$(cat "$LOG")"
assert_contains "worst case uses runs and max cost" 'Worst-case spend: $2.00 (1 cases x 4 runs x $0.5)' "$OUT"

# --- full run: counts, groups, an errored case ---
printf '{"stale": true}\n' > "$tmp/pre-broken.json"
mkdir -p "$tmp/o-all" && cp "$tmp/pre-broken.json" "$tmp/o-all/broken.json"
run --all --out "$tmp/o-all"
ALL="$OUT"
assert_eq "--all runs every folder with a prompt.md" \
  "arb-a arb-b arb-c broken clean-a clean-b no-tags other-a rev-a rev-b rev-c" "$CALLS"
assert_eq "a case with no result JSON makes the exit 1" "1" "$RC"
assert_contains "the errored case is listed as an error" "ERROR: no result JSON" "$ALL"
assert_eq "the stale JSON was removed before the call" "no" "$([ -e "$tmp/o-all/broken.json" ] && echo yes || echo no)"
assert_contains "the error is named in the totals" "Errors: 1 case with no result: broken" "$ALL"
assert_contains "other cases are still reported" "passed 2 of 2 runs" "$ALL"
assert_contains "multi-run case line: runs, passed, score, cost" \
  "runs 3  passed 2  score 0.78  cost \$0.3030" "$ALL"
assert_contains "defect: caught" "caught 3 of 5 runs" "$ALL"
assert_contains "defect: in-contract split" "in-contract: caught 1 of 2 runs" "$ALL"
assert_contains "defect: outside-contract split" "outside-contract: caught 2 of 3 runs" "$ALL"
assert_contains "missed run of the multi-run case names its graders" \
  "missed: rev-b run 2: failed serious-note, verdict-fail" "$ALL"
assert_contains "missed single-run case" "missed: rev-c run 1: failed verdict-fail" "$ALL"
assert_not_contains "passed runs are not listed as missed" "missed: rev-b run 1" "$ALL"
assert_contains "clean: false alarms" "false alarms 1 of 3 runs" "$ALL"
assert_contains "clean: the false alarm is listed" "false alarm: clean-a run 2: failed no-serious-note" "$ALL"
assert_contains "arbiter: right" "right 2 of 3 runs" "$ALL"
assert_contains "arbiter: split by second tag (clear)" "clear: right 1 of 2 runs" "$ALL"
assert_contains "arbiter: split by second tag (history)" "history: right 1 of 1 runs" "$ALL"
assert_contains "arbiter: the wrong run is listed" "wrong: arb-b run 1: failed picks-intact" "$ALL"
assert_contains "a partial result is flagged on its case line" "(partial: cost ceiling hit)" "$ALL"
assert_contains "total cost sums eval and judge cost" "Total cost \$1.2540" "$ALL"
assert_contains "the out folder is printed" "Results: $tmp/o-all" "$ALL"
order=$(printf '%s\n' "$ALL" | grep -E '^(Cases|Reviewer defect cases|Reviewer clean cases|Arbiter cases|Other cases|Total cost)' \
  | sed 's/ \$.*//' | paste -sd'|' -)
assert_eq "sections come in the set order" \
  "Cases|Reviewer defect cases|Reviewer clean cases|Arbiter cases|Other cases|Total cost" "$order"
assert_eq "suite-meta.txt is written" "yes" "$([ -f "$tmp/o-all/suite-meta.txt" ] && echo yes || echo no)"

# --- final replies and eval temp folders ---
exists() { [ -e "$1" ] || [ -L "$1" ] && echo yes || echo no; }
temp_of() { # result json run -> that run's temp folder (parent of out/)
  jq -r --argjson r "$2" '.cases[0].arms.with[$r - 1].tracePath' "$1" | sed 's|/out/trace.jsonl$||'
}
R="$tmp/o-all/replies"
assert_eq "every run of every case has a reply file" "13" "$(ls "$R" | grep -c '\.run[0-9]*\.txt$')"
assert_eq "the reply file holds the final assistant text" \
  "Verdict: PASS|Report for rev-b run 2." "$(paste -sd'|' - < "$R/rev-b.run2.txt")"
assert_contains "a missed line gives the path of the run's reply" \
  "missed: rev-c run 1: failed verdict-fail (reply: $R/rev-c.run1.txt)" "$ALL"
assert_contains "a false alarm line gives the reply path" \
  "false alarm: clean-a run 2: failed no-serious-note (reply: $R/clean-a.run2.txt)" "$ALL"
assert_contains "a wrong line gives the reply path" \
  "wrong: arb-b run 1: failed picks-intact (reply: $R/arb-b.run1.txt)" "$ALL"
assert_eq "the temp folder of a run was made by the stub" \
  "$TROOT/e-rev-b-r2-" "$(temp_of "$tmp/o-all/rev-b.json" 2 | sed 's/[0-9]*$//')"
assert_eq "every eval temp folder is removed, sealed home/ included" "" "$(ls -A "$TROOT")"
assert_not_contains "nothing is kept or refused in a normal run" "not removing" "$ALL"

# --- report-only ---
run --report-only --out "$tmp/o-all"
assert_eq "--report-only makes no eval call" "" "$(cat "$LOG")"
assert_eq "--report-only prints the same summary" "$(summary "$ALL")" "$(summary "$OUT")"
assert_eq "--report-only keeps exit 1 for the errored case" "1" "$RC"

assert_contains "--report-only after a run prints the reply paths" \
  "missed: rev-c run 1: failed verdict-fail (reply: $R/rev-c.run1.txt)" "$OUT"

run --report-only --out "$tmp/o-all" --tag arbiter
assert_contains "--report-only honours --tag" "right 2 of 3 runs" "$OUT"
assert_not_contains "--report-only with --tag leaves other cases out" "rev-a" "$OUT"
assert_eq "--report-only with only good cases exits 0" "0" "$RC"

run --report-only --out "$tmp/o-case" --case rev-a --case rev-c
assert_contains "--report-only: a named case with no result is an error" "rev-c" "$OUT"
assert_eq "--report-only: missing named result exits 1" "1" "$RC"

# a result JSON that does not parse is an error too
printf 'not json\n' > "$CANNED/other-a.json"
run --case other-a --case rev-a --out "$tmp/o-bad"
assert_eq "unreadable result JSON exits 1" "1" "$RC"
assert_contains "unreadable result JSON is reported as an error" "no result for this case" "$OUT"
assert_contains "the good case next to it is still reported" "caught 1 of 1 runs" "$OUT"
canned other-a 0.20 0 '1'

# --- temp folder removal rules ---
TRACE_MODE=outside run --case rev-c --out "$tmp/o-outside"
td=$(temp_of "$tmp/o-outside/rev-c.json" 1)
assert_contains "the stub put the outside folder in the result" "$tmp/outside/e-rev-c-r1-" "$td"
assert_eq "a folder outside the allowed pattern is not removed" "yes" "$(exists "$td/out/trace.jsonl")"
assert_contains "the refusal is reported in one line" "not removing $td (rev-c run 1): not an eval temp folder path" "$OUT"
assert_eq "the reply of an outside run is still saved" "yes" "$(exists "$tmp/o-outside/replies/rev-c.run1.txt")"
assert_eq "a refused removal does not fail the run" "0" "$RC"

TRACE_MODE=badname run --case rev-c --out "$tmp/o-badname"
td=$(temp_of "$tmp/o-badname/rev-c.json" 1)
assert_eq "a folder under the root not named e-* is not removed" "yes" "$(exists "$td/out")"
assert_contains "the bad name is reported" "not removing $td" "$OUT"

TRACE_MODE=dotdot run --case rev-c --out "$tmp/o-dotdot"
td=$(temp_of "$tmp/o-dotdot/rev-c.json" 1)
assert_eq "the stub gave a path ending in /.." "$TROOT/e-" "$(printf '%s' "$td" | sed 's|e-[^/]*/\.\.$|e-|')"
assert_eq "a path with .. is not removed" "yes" "$(exists "$TROOT/out/trace.jsonl")"
assert_contains "the .. path is reported" "not removing $td" "$OUT"
chmod -R u+rwx "$TROOT"; rm -rf "$TROOT"; mkdir -p "$TROOT"

TRACE_MODE=symlink run --case rev-c --out "$tmp/o-link"
td=$(temp_of "$tmp/o-link/rev-c.json" 1)
assert_eq "the stub made the temp folder a symlink" "yes" "$([ -L "$td" ] && echo yes || echo no)"
assert_eq "a symlinked temp folder is left in place" "yes" "$(exists "$td")"
assert_eq "the symlink target is not touched" "yes" "$(exists "$tmp/linktarget/${td##*/}/out/trace.jsonl")"
assert_contains "the symlink is reported" "not removing $td (rev-c run 1): a symlink" "$OUT"
rm -f "$td"

run --keep-temp --case rev-b --out "$tmp/o-keep"
kept=0
for r in 1 2 3; do [ -d "$(temp_of "$tmp/o-keep/rev-b.json" $r)/out" ] && kept=$((kept + 1)); done
assert_eq "--keep-temp leaves every run's temp folder" "3" "$kept"
assert_eq "--keep-temp prints each folder kept" "3" "$(printf '%s\n' "$OUT" | grep -c "^  kept temp folder $TROOT/e-rev-b-r")"
assert_eq "--keep-temp still saves the replies" "3" "$(ls "$tmp/o-keep/replies" | grep -c '^rev-b\.run')"
assert_eq "--keep-temp exits 0" "0" "$RC"
chmod -R u+rwx "$TROOT"; rm -rf "$TROOT"; mkdir -p "$TROOT"

run --case rev-c --out "$tmp/o-miss"
assert_eq "a first run saves a reply" "yes" "$(exists "$tmp/o-miss/replies/rev-c.run1.txt")"
TRACE_MODE=missing run --case rev-c --out "$tmp/o-miss"
assert_eq "a missing trace leaves no reply file (the old one is cleared)" "no" "$(exists "$tmp/o-miss/replies/rev-c.run1.txt")"
assert_contains "a missing trace is noted" "no reply for rev-c run 1: trace missing:" "$OUT"
assert_contains "the missed line notes there is no reply" "missed: rev-c run 1: failed verdict-fail (no reply saved)" "$OUT"
assert_eq "a missing trace does not fail the run" "0" "$RC"
run --report-only --out "$tmp/o-miss"
assert_contains "--report-only notes the missing reply" "(no reply saved)" "$OUT"
assert_eq "--report-only with a missing reply exits 0" "0" "$RC"

TRACE_MODE=unreadable run --case rev-c --out "$tmp/o-unread"
assert_eq "an unreadable trace leaves no reply file" "no" "$(exists "$tmp/o-unread/replies/rev-c.run1.txt")"
assert_contains "an unreadable trace is noted" "no reply for rev-c run 1: trace unreadable:" "$OUT"
assert_eq "an unreadable trace does not fail the run" "0" "$RC"
assert_eq "the unreadable run's temp folder is still removed" "" "$(ls -A "$TROOT")"

# --- the --all gate ---
run --out "$tmp/o-nosel"
assert_eq "no selection flag exits 2" "2" "$RC"
assert_eq "no selection flag makes no eval call" "" "$(cat "$LOG")"
assert_contains "no selection flag names the case count and the worst-case spend" \
  'no selection given. --all would run 11 case(s) with a worst-case spend of $33.00 (11 cases x 1 runs x $3)' "$OUT"
assert_contains "no selection flag says what is needed" "Give --all to run them, or pick cases with --tag or --case." "$OUT"
assert_eq "no selection flag makes no out folder" "no" "$([ -e "$tmp/o-nosel" ] && echo yes || echo no)"
run --runs 2 --max-cost-usd 0.5 --no-holdout --out "$tmp/o-nosel"
assert_eq "--no-holdout alone is not a selection: exits 2" "2" "$RC"
assert_eq "--no-holdout alone makes no eval call" "" "$(cat "$LOG")"
assert_contains "the count and spend use --no-holdout, --runs and --max-cost-usd" \
  'would run 9 case(s) with a worst-case spend of $9.00 (9 cases x 2 runs x $0.5)' "$OUT"
run --all --no-holdout --out "$tmp/o-all-nohold"
assert_eq "--all --no-holdout leaves out holdout cases" \
  "arb-a arb-b arb-c broken clean-a no-tags other-a rev-a rev-c" "$CALLS"
run --report-only --out "$tmp/o-all"
assert_not_contains "--report-only needs no selection flag" "no selection given" "$OUT"
assert_contains "--report-only with no selection flag reports every case" "Errors: 1 case with no result: broken" "$OUT"

# --- INT and TERM: every running eval stops and no new case starts ---
gone() { # pid -> yes when no live (not zombie) process has that PID
  case "$(ps -o stat= -p "$1" 2>/dev/null)" in ''|Z*) echo yes ;; *) echo no ;; esac
}
signal_case() { # signal expected-exit
  local sig="$1" want="$2" pf="$tmp/hang-$1.pid" rp spid="" cpid="" i rrc
  : > "$LOG"; rm -f "$pf" "$pf.child"
  # set -m starts run.sh in a process group of its own and without INT ignored, as a
  # shell with job control would, so kill -INT reaches its trap
  set -m
  STUB_LOG="$LOG" STUB_CANNED="$CANNED" STUB_TMP="$tmp" STUB_HANG="$pf" \
    MUXER_EVAL_TEST_TEMP_ROOT="$TROOT" PATH="$tmp/bin:$PATH" \
    bash "$S" --plugin "$P" --case rev-a --case rev-c --jobs 1 --out "$tmp/o-sig-$sig" \
    > "$tmp/sig-$sig.out" 2>&1 &
  rp=$!
  set +m
  started_pids="$started_pids $rp"
  i=0; while [ ! -s "$pf" ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
  [ -s "$pf" ] && spid=$(cat "$pf") && cpid=$(cat "$pf.child")
  started_pids="$started_pids $spid $cpid"
  assert_eq "$sig: the stub started and is running" "no" "$([ -n "$spid" ] && gone "$spid" || echo yes)"
  kill -"$sig" "$rp"
  i=0; while [ "$(gone "$rp")" = no ] && [ "$i" -lt 80 ]; do sleep 0.1; i=$((i + 1)); done
  assert_eq "$sig: run.sh exits within a few seconds" "yes" "$(gone "$rp")"
  kill -KILL "$rp" 2>/dev/null
  wait "$rp"; rrc=$?
  assert_eq "$sig: run.sh exits $want" "$want" "$rrc"
  i=0; while { [ "$(gone "$spid")" = no ] || [ "$(gone "$cpid")" = no ]; } && [ "$i" -lt 30 ]; do
    sleep 0.1; i=$((i + 1))
  done
  assert_eq "$sig: the stub eval process is gone" "yes" "$(gone "$spid")"
  assert_eq "$sig: the stub's own child (same process group) is gone" "yes" "$(gone "$cpid")"
  sleep 1
  assert_eq "$sig: no further eval call started" "1" "$(wc -l < "$LOG" | tr -d ' ')"
  assert_contains "$sig: prints how many were stopped" "run.sh: got $sig, stopped 1 running eval case(s), no new case started" "$(cat "$tmp/sig-$sig.out")"
  assert_contains "$sig: prints the out folder" "run.sh: out folder: $tmp/o-sig-$sig" "$(cat "$tmp/sig-$sig.out")"
  assert_not_contains "$sig: the second case never started" "started  rev-c" "$(cat "$tmp/sig-$sig.out")"
}
signal_case TERM 143
signal_case INT 130

# --- usage errors: exit 2 and no eval call ---
usage_case() { # desc args...
  local d="$1"; shift
  run "$@" --out "$tmp/o-usage"
  assert_eq "usage error exits 2: $d" "2" "$RC"
  assert_eq "usage error makes no eval call: $d" "" "$(cat "$LOG")"
}
usage_case "unknown option" --bogus
usage_case "--runs 0" --runs 0
usage_case "--runs not a number" --runs two
usage_case "--jobs 0" --jobs 0
usage_case "--max-cost-usd not a number" --max-cost-usd lots
usage_case "--case with no such case" --case nosuch
usage_case "--case that is not a case folder" --case notacase
usage_case "--tag that matches nothing" --tag nothing
usage_case "--runs given twice" --runs 1 --runs 2
usage_case "positional argument" rev-a
usage_case "--case with a glob" --case 'rev-*'
usage_case "--all with --case" --all --case rev-a
usage_case "--all with --tag" --all --tag arbiter
run --report-only
assert_eq "usage error exits 2: --report-only without --out" "2" "$RC"
run --report-only --keep-temp --out "$tmp/o-all"
assert_eq "usage error exits 2: --keep-temp with --report-only" "2" "$RC"
OUT=$(PATH="$tmp/bin:$PATH" STUB_LOG="$LOG" STUB_CANNED="$CANNED" bash "$S" --plugin "$tmp/nowhere" 2>&1); RC=$?
assert_eq "usage error exits 2: --plugin folder missing" "2" "$RC"
run --case
assert_eq "usage error exits 2: option without a value" "2" "$RC"
assert_contains "usage errors print the usage line" "usage: bash evals/run.sh" "$OUT"

finish
