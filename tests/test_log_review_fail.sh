#!/bin/bash
# log-review-fail.sh: a muxer:reviewer report whose verdict is FAIL adds one entry to
# the failure log, with kind and failed line read from the report. The report comes
# from a SubagentHandback call (PreToolUse) or from last_assistant_message
# (SubagentStop), and a FAIL is logged once whichever fires. Other verdicts, other
# agents, eval mode off and bad input log nothing. The hook never prints.
# Every run gets temp cache, state and HOME dirs, and MUXER_EVAL and MUXER_EVAL_HOOKS
# are stripped, so the developer's real state and shell never leak in.
set -u
here=$(cd "$(dirname "$0")" && pwd)
. "$here/helpers.sh"
S="$here/../scripts/log-review-fail.sh"

tmp=$(mktemp -d "${TMPDIR:-/tmp}/muxer-reviewfail-test.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
C="$tmp/cache"
T="$tmp/state"
LOG="$T/failures.jsonl"
mkdir -p "$tmp/home" "$tmp/empty"

run() { # raw-json-input (extra NAME=value settings via `envs`)
  printf '%s' "$1" | env -u MUXER_EVAL -u MUXER_EVAL_HOOKS HOME="$tmp/home" \
    MUXER_CACHE_DIR="$C" MUXER_STATE_DIR="$T" ${envs:-} /bin/bash "$S"
}
reset() { rm -rf "$C" "$T"; envs=""; }
count() { if [ -f "$LOG" ]; then wc -l < "$LOG" | tr -d ' '; else echo 0; fi; }
last() { tail -n 1 "$LOG" 2>/dev/null; }

call() { # agent_type report [session_id] [cwd]
  jq -cn --arg t "$1" --arg r "$2" --arg s "${3:-sess-1}" --arg c "${4:-/work/shop-app}" \
    '{session_id: $s, cwd: $c, hook_event_name: "SubagentStop", stop_hook_active: false,
      agent_id: "a1", agent_type: $t, agent_transcript_path: "/nowhere.jsonl", last_assistant_message: $r}'
}

FAIL_REPORT=$(printf 'FAIL - cart total is wrong\n\nKind: logic\nFailed line: run: npm test\n\nDetails follow.\n')

# --- FAIL is logged ---
reset
out=$(run "$(call muxer:reviewer "$FAIL_REPORT")"; echo "rc=$?")
assert_eq "FAIL prints nothing and exits 0" "rc=0" "$out"
assert_eq "FAIL adds one entry" "1" "$(count)"
e=$(last)
assert_jq "source is reviewer-fail" '.source' "reviewer-fail" "$e"
assert_jq "kind comes from the Kind line" '.kind' "logic" "$e"
assert_jq "line comes from the Failed line" '.line' "run: npm test" "$e"
assert_jq "what is the verdict line" '.what' "FAIL - cart total is wrong" "$e"
assert_jq "project is the basename of cwd" '.project' "shop-app" "$e"
assert_jq "tier is opus" '.tier' "opus" "$e"

# Markdown dressing, Verdict: prefix, bad kind, no failed line.
reset
run "$(call muxer:reviewer "$(printf '\n\n## **Verdict: fail** (2 issues)\n\n- **Kind:** `visual`\n- **Failed line:** `see: header.png`\n')")"
e=$(last)
assert_jq "Verdict: FAIL heading is stored from the verdict word, marks removed" '.what' "fail (2 issues)" "$e"
assert_jq "bold and backticked kind is read" '.kind' "visual" "$e"
assert_jq "bold and backticked failed line is read" '.line' "see: header.png" "$e"

reset
run "$(call muxer:reviewer "$(printf 'FAIL: tests do not run\nKind: flaky\n')")"
e=$(last)
assert_jq "unknown kind becomes other" '.kind' "other" "$e"
assert_jq "missing Failed line becomes none" '.line' "none" "$e"

# --- Kind and Failed line with markup around the label ---
kind_of() { # report -> kind of the logged entry
  reset; run "$(call muxer:reviewer "$1")"; last | jq -r '.kind'
}
assert_eq "backticked Kind line is read" "logic" "$(kind_of "$(printf 'FAIL - x\n`Kind: logic`\n')")"
assert_eq "bold Kind label is read" "copy" "$(kind_of "$(printf 'FAIL - x\n**Kind:** copy\n')")"
assert_eq "bold Kind label with the colon outside is read" "policy" \
  "$(kind_of "$(printf 'FAIL - x\n**Kind**: policy\n')")"
assert_eq "bulleted Kind line is read" "mechanical" "$(kind_of "$(printf 'FAIL - x\n- Kind: mechanical\n')")"
assert_eq "numbered Kind line is read" "visual" "$(kind_of "$(printf 'FAIL - x\n2. Kind: visual\n')")"
assert_eq "a sentence about the kind is not a Kind line" "other" \
  "$(kind_of "$(printf 'FAIL - x\nThe kind: logic, I think\n')")"
reset
run "$(call muxer:reviewer "$(printf 'FAIL - x\n`Failed line: run: npm test`\n')")"
assert_jq "backticked Failed line is read" '.line' "run: npm test" "$(last)"
reset
run "$(call muxer:reviewer "$(printf 'FAIL - x\n- **Failed line**: see: header.png\n')")"
assert_jq "bulleted bold Failed line is read" '.line' "see: header.png" "$(last)"

# --- verdict in the first 5 non-empty lines ---
what_of() { # report -> what of the logged entry, or "-" when nothing was logged
  reset; run "$(call muxer:reviewer "$1")"
  if [ "$(count)" = "1" ]; then last | jq -r '.what'; else echo "-"; fi
}
assert_eq "Verdict heading then FAIL on the next line is logged" "FAIL - broken" \
  "$(what_of "$(printf '## Verdict\nFAIL - broken\n')")"
assert_eq "Verdict heading, blank line, bold FAIL is logged without *" "FAIL - totals are wrong" \
  "$(what_of "$(printf '## Verdict\n\n**FAIL** - totals are wrong\n')")"
assert_eq "Verdict with an em dash is logged" "FAIL: broken" \
  "$(what_of "$(printf 'Verdict \342\200\224 FAIL: broken\n')")"
assert_eq "Verdict with an en dash is logged" "FAIL" "$(what_of "$(printf 'Verdict \342\200\223 FAIL\n')")"
assert_eq "Verdict with a hyphen is logged" "FAIL, see below" "$(what_of "$(printf 'Verdict - FAIL, see below\n')")"
assert_eq "one preamble sentence then FAIL is logged" "FAIL" \
  "$(what_of "$(printf 'I checked the cart change against the brief.\n\nFAIL\n')")"
assert_eq "bold Verdict label is logged with the markup stripped" "FAIL - cart total is wrong" \
  "$(what_of "$(printf '**Verdict:** FAIL - cart total is wrong\n')")"
assert_eq "bold that closes after the verdict word is stripped" "FAIL. The contract line fails" \
  "$(what_of "$(printf '**Verdict: FAIL.** The contract line fails\n')")"
assert_eq "backticked verdict word is stripped" "FAIL - x" "$(what_of "$(printf '`FAIL` - x\n')")"
assert_eq "the fifth non-empty line still counts" "FAIL" \
  "$(what_of "$(printf 'a\nb\n\nc\nd\nFAIL\n')")"
assert_eq "a verdict on the sixth non-empty line is not read" "-" \
  "$(what_of "$(printf 'a\nb\nc\nd\ne\nFAIL\n')")"
assert_eq "Verdict heading then PASS is not logged" "-" "$(what_of "$(printf '## Verdict\n\nPASS\n')")"
assert_eq "bold Verdict PASS WITH NITS is not logged" "-" \
  "$(what_of "$(printf '**Verdict:** PASS WITH NITS\nFAIL would be too strong.\n')")"
assert_eq "Verdict ESCALATE is not logged" "-" "$(what_of "$(printf 'Verdict: ESCALATE\nFAIL\n')")"
assert_eq "prose that mentions fail is not logged" "-" \
  "$(what_of "$(printf 'Nothing here would fail.\nThe totals fail-safe holds.\n\nPASS\n')")"
assert_eq "prose with no verdict word is not logged" "-" \
  "$(what_of "$(printf 'Reviewed 3 files; one test could fail later.\n')")"
assert_eq "Verdict FAIL with no separator is not read as a label" "-" \
  "$(what_of "$(printf 'Verdict FAIL\n')")"
assert_eq "Failed as a word does not count as FAIL" "-" "$(what_of "$(printf 'Failed to reproduce.\n')")"

# The report from the done contract: verdict on its own line after the heading.
reset
run "$(call muxer:reviewer "$(printf '## Verdict\n\n**FAIL** - totals are wrong\n`Kind: logic`\n')")"
assert_eq "contract case: one entry" "1" "$(count)"
e=$(last)
assert_jq "contract case: kind is logic" '.kind' "logic" "$e"
assert_jq "contract case: what starts with FAIL and has no *" \
  '(.what | startswith("FAIL")) and (.what | contains("*") | not)' "true" "$e"

reset
long=$(printf 'FAIL %0400d' 0)
run "$(call muxer:reviewer "$long")"
assert_eq "what is cut to 300 characters" "300" "$(last | jq -r '.what | length')"

reset
run "$(call muxer:reviewer "FAIL" sess-1 "/work/proj/")"
assert_jq "trailing slash on cwd still gives the basename" '.project' "proj" "$(last)"

# --- other verdicts and agents: nothing logged ---
reset
run "$(call muxer:reviewer "$(printf 'PASS\n\nKind: logic\n')")"
run "$(call muxer:reviewer "$(printf 'PASS WITH NITS\n- rename a var\n')")"
run "$(call muxer:reviewer "$(printf 'ESCALATE - needs a product call\n')")"
run "$(call muxer:reviewer "$(printf 'Verdict: PASS\nNo FAIL lines found.\n')")"
run "$(call muxer:reviewer "$(printf 'Failures checked: none. PASS\n')")"
run "$(call muxer:reviewer "")"
assert_eq "PASS, nits, ESCALATE and empty reports log nothing" "0" "$(count)"

run "$(call muxer:builder "$FAIL_REPORT")"
run "$(call muxer:reviewer-x "$FAIL_REPORT")"
run "$(call "" "$FAIL_REPORT")"
assert_eq "other agent types log nothing" "0" "$(count)"

# --- eval mode ---
envs="MUXER_EVAL=off"
out=$(run "$(call muxer:reviewer "$FAIL_REPORT")"; echo "rc=$?")
assert_eq "MUXER_EVAL=off: silent" "rc=0" "$out"
assert_eq "MUXER_EVAL=off: nothing logged" "0" "$(count)"
reset

mkdir -p "$C"; printf 'off\n' > "$C/sess-1.eval"
run "$(call muxer:reviewer "$FAIL_REPORT" sess-1)"
assert_eq "session mode off logs nothing" "0" "$(count)"
run "$(call muxer:reviewer "$FAIL_REPORT" sess-2)"
assert_eq "another session is still logged" "1" "$(count)"
reset

envs="MUXER_EVAL_HOOKS=off"
run "$(call muxer:reviewer "$FAIL_REPORT")"
assert_eq "MUXER_EVAL_HOOKS does not affect logging" "1" "$(count)"
reset

# --- PreToolUse on SubagentHandback ---
pre() { # agent_type message [agent_id] [session_id] [tool_name]
  jq -cn --arg t "$1" --arg m "$2" --arg a "${3-r1}" --arg s "${4-sess-1}" --arg n "${5:-SubagentHandback}" \
    '{session_id: $s, transcript_path: "/nowhere/main.jsonl", cwd: "/work/shop-app",
      hook_event_name: "PreToolUse", tool_name: $n, tool_input: {message: $m},
      tool_use_id: "toolu_1", agent_type: $t}
     + (if $a == "" then {} else {agent_id: $a} end)'
}
stop_for() { # agent_id transcript_path report
  jq -cn --arg a "$1" --arg p "$2" --arg r "$3" \
    '{session_id: "sess-1", cwd: "/work/shop-app", hook_event_name: "SubagentStop", stop_hook_active: false,
      agent_id: $a, agent_type: "muxer:reviewer", agent_transcript_path: $p, last_assistant_message: $r}'
}
handback_transcript() { # path message: a reviewer transcript that ends in a SubagentHandback call
  {
    jq -cn '{type: "user", message: {role: "user", content: "Review the cart change."}}'
    jq -cn --arg m "$2" '{type: "assistant", message: {role: "assistant", content: [
      {type: "tool_use", id: "toolu_1", name: "SubagentHandback", input: {message: $m}}]}}'
  } > "$1"
}

reset
out=$(run "$(pre muxer:reviewer "$FAIL_REPORT")"; echo "rc=$?")
assert_eq "handback FAIL prints nothing and exits 0" "rc=0" "$out"
assert_eq "handback FAIL adds one entry" "1" "$(count)"
e=$(last)
assert_jq "handback entry: source" '.source' "reviewer-fail" "$e"
assert_jq "handback entry: kind from tool_input.message" '.kind' "logic" "$e"
assert_jq "handback entry: failed line from tool_input.message" '.line' "run: npm test" "$e"
assert_jq "handback entry: what is the verdict line" '.what' "FAIL - cart total is wrong" "$e"
assert_jq "handback entry: project" '.project' "shop-app" "$e"
assert_eq "handback leaves a marker for this session and agent" "yes" \
  "$([ -f "$C/sess-1.r1.reviewer-handback" ] && echo yes || echo no)"
run "$(pre muxer:reviewer "$FAIL_REPORT")"
assert_eq "a second handback from the same reviewer logs nothing more" "1" "$(count)"
run "$(pre muxer:reviewer "$FAIL_REPORT" r2)"
assert_eq "another reviewer in the session is logged" "2" "$(count)"

# Writing a marker removes old markers of both kinds in the cache dir, and nothing else.
reset
mkdir -p "$C/sub"
for f in old.a.builder-handback old.b.reviewer-handback old.c.eval old.d.reviewer-handback.bak \
  sub/old.e.reviewer-handback; do
  : > "$C/$f"; touch -t 202001010000 "$C/$f"
done
: > "$C/fresh.f.reviewer-handback"
run "$(pre muxer:reviewer "$FAIL_REPORT" r5)"
gone() { [ -e "$C/$1" ] && echo kept || echo gone; }
assert_eq "an old builder marker is removed" "gone" "$(gone old.a.builder-handback)"
assert_eq "an old reviewer marker is removed" "gone" "$(gone old.b.reviewer-handback)"
assert_eq "an old file with another suffix is kept" "kept" "$(gone old.c.eval)"
assert_eq "an old file with a longer suffix is kept" "kept" "$(gone old.d.reviewer-handback.bak)"
assert_eq "an old marker below the cache dir is kept" "kept" "$(gone sub/old.e.reviewer-handback)"
assert_eq "a fresh marker is kept" "kept" "$(gone fresh.f.reviewer-handback)"
assert_eq "pruning still logs the FAIL" "1" "$(count)"

# Handback first, then the stop for the same agent: exactly one entry.
reset
HB="$tmp/agent-r1.jsonl"
handback_transcript "$HB" "$FAIL_REPORT"
run "$(pre muxer:reviewer "$FAIL_REPORT")"
run "$(stop_for r1 "$HB" "$FAIL_REPORT")"
assert_eq "handback then stop logs the FAIL once" "1" "$(count)"

# Stop only, transcript has the handback: the stop path logs nothing.
reset
run "$(stop_for r1 "$HB" "$FAIL_REPORT")"
assert_eq "stop after a handback call logs nothing" "0" "$(count)"
# Marker present but transcript not caught up: still nothing.
reset
run "$(pre muxer:reviewer "$FAIL_REPORT")"
run "$(stop_for r1 "/nowhere.jsonl" "$FAIL_REPORT")"
assert_eq "marker covers a transcript that has not caught up" "1" "$(count)"
# Stop with a transcript that has no handback call: logged as before.
reset
NOHB="$tmp/agent-r3.jsonl"
jq -cn '{type: "assistant", message: {role: "assistant", content: [{type: "text", text: "FAIL, see SubagentHandback notes"}]}}' > "$NOHB"
run "$(stop_for r3 "$NOHB" "$FAIL_REPORT")"
assert_eq "stop with no handback call in the transcript is logged" "1" "$(count)"

reset
run "$(pre muxer:reviewer "$(printf 'PASS\n\nKind: logic\n')")"
assert_eq "handback PASS logs nothing" "0" "$(count)"
run "$(stop_for r1 "/nowhere.jsonl" "$FAIL_REPORT")"
assert_eq "closing text after a PASS handback is not logged" "0" "$(count)"

reset
run "$(pre muxer:builder "$FAIL_REPORT" b1)"
run "$(pre muxer:reviewer "$FAIL_REPORT" r1 sess-1 Bash)"
assert_eq "other agents and tools log nothing" "0" "$(count)"
out=$(run "$(pre muxer:reviewer "$FAIL_REPORT" "")"; echo "rc=$?")
assert_eq "no agent_id: still silent" "rc=0" "$out"
assert_eq "no agent_id: still logged" "1" "$(count)"
reset
envs="MUXER_EVAL=off"
run "$(pre muxer:reviewer "$FAIL_REPORT")"
assert_eq "eval mode off: handback logs nothing" "0" "$(count)"
reset
out=$(run "$(call muxer:reviewer "$FAIL_REPORT" | jq -c '.hook_event_name = "PostToolUse"')"; echo "rc=$?")
assert_eq "unknown hook_event_name: silent" "rc=0" "$out"
assert_eq "unknown hook_event_name: nothing logged" "0" "$(count)"
printf 'not a dir' > "$tmp/cachefile"
out=$(pre muxer:reviewer "$FAIL_REPORT" | env -u MUXER_EVAL HOME="$tmp/home" MUXER_CACHE_DIR="$tmp/cachefile" \
  MUXER_STATE_DIR="$T" /bin/bash "$S" 2>&1; echo "rc=$?")
assert_eq "marker cannot be written: silent" "rc=0" "$out"
assert_eq "marker cannot be written: still logged" "1" "$(count)"
reset

# --- fail-open ---
out=$(run 'garbage' 2>&1; echo "rc=$?")
assert_eq "garbage input: no output, exit 0" "rc=0" "$out"
out=$(run '' 2>&1; echo "rc=$?")
assert_eq "empty stdin: no output, exit 0" "rc=0" "$out"
out=$(call muxer:reviewer "$FAIL_REPORT" | env -u MUXER_EVAL PATH="$tmp/empty" /bin/bash "$S" 2>&1; echo "rc=$?")
assert_eq "missing jq: no output, exit 0" "rc=0" "$out"

# A copy of the script with no log-failure.sh beside it.
mkdir -p "$tmp/lonely"; cp "$S" "$tmp/lonely/log-review-fail.sh"
out=$(call muxer:reviewer "$FAIL_REPORT" | env -u MUXER_EVAL HOME="$tmp/home" MUXER_CACHE_DIR="$C" \
  MUXER_STATE_DIR="$T" /bin/bash "$tmp/lonely/log-review-fail.sh" 2>&1; echo "rc=$?")
assert_eq "missing log-failure.sh: no output, exit 0" "rc=0" "$out"
assert_eq "missing log-failure.sh: nothing logged" "0" "$(count)"

# A state dir that cannot be written: log-failure fails, the hook stays quiet.
printf 'not a dir' > "$tmp/statefile"
out=$(call muxer:reviewer "$FAIL_REPORT" | env -u MUXER_EVAL HOME="$tmp/home" MUXER_CACHE_DIR="$C" \
  MUXER_STATE_DIR="$tmp/statefile" /bin/bash "$S" 2>&1; echo "rc=$?")
assert_eq "unwritable state dir: no output, exit 0" "rc=0" "$out"

finish
