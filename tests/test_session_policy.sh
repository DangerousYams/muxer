#!/bin/bash
# session-policy.sh: the injected routing policy adapts to the session model.
# On Fable the orchestrator gets the "never delegate" director's brief; on cheaper
# models it gets the common policy plus the muxer:oracle escalation bullet.
set -u
here=$(cd "$(dirname "$0")" && pwd)
. "$here/helpers.sh"
S="$here/../scripts/session-policy.sh"

# The eval mode and the failure log come from these directories. Point them at an empty temp
# dir so no test reads the real home, and clear the env vars that override them.
evalstate=$(mktemp -d)
export MUXER_CACHE_DIR="$evalstate/cache" MUXER_STATE_DIR="$evalstate/state"
unset MUXER_EVAL MUXER_REFS_CMD MUXER_NUDGES MUXER_CONTEXT MUXER_CONTEXT_WARN_TOKENS MUXER_AGENT_WARN_TOKENS \
  MUXER_CONTEXT_MAX_COMPACTS

# --- fable session: orchestrator brief, no oracle escalation ---
out=$(printf '{"model":"claude-fable-5","session_id":"t"}' | "$S")
assert_valid_json "fable session emits valid JSON" "$out"
assert_jq "fable session targets SessionStart" '.hookSpecificOutput.hookEventName' "SessionStart" "$out"
ctx=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.additionalContext')
assert_contains "fable policy carries the routing header" "MUXER ROUTING POLICY" "$ctx"
assert_contains "fable policy names the never-delegate list" "NEVER DELEGATE" "$ctx"
assert_not_contains "fable policy has no oracle escalation bullet" "muxer:oracle (Fable, 2x Opus per token)" "$ctx"
assert_contains "fable policy calls Fable the most expensive model per token" "most expensive model per token" "$ctx"
assert_not_contains "fable policy does not say Fable bills as credits" "credits" "$ctx"
assert_not_contains "fable policy makes no Max-plan billing claim" "Max" "$ctx"
assert_not_contains "fable policy makes no plan-quota claim" "plan quota" "$ctx"

# --- cheaper session: common policy plus the oracle escalation path ---
out=$(printf '{"model":"claude-opus-4-8","session_id":"t"}' | "$S")
assert_valid_json "opus session emits valid JSON" "$out"
ctx=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.additionalContext')
assert_contains "opus policy carries the routing header" "MUXER ROUTING POLICY" "$ctx"
assert_contains "opus policy adds the oracle escalation bullet" "muxer:oracle (Fable, 2x Opus per token)" "$ctx"
assert_not_contains "opus policy does not say Fable bills as credits" "credits" "$ctx"
assert_not_contains "opus policy makes no Max-plan billing claim" "Max" "$ctx"
assert_not_contains "opus policy omits the never-delegate list" "NEVER DELEGATE" "$ctx"

# --- delegation nudges ---
# Fixed inputs: eval mode on, no agy on PATH, a fixed cwd and no CLAUDE_PROJECT_DIR, so the text
# does not depend on the machine. nudge_ctx MODEL [CWD-JSON-FIELD] prints the additionalContext.
nl=$'\n'
nstub=$(mktemp -d)
ln -s "$(command -v jq)" "$nstub/jq"
nudge_ctx() {
  printf '{"model":"%s","session_id":"t"%s}' "$1" "${2-,\"cwd\":\"/tmp/demo\"}" \
    | env -u CLAUDE_PROJECT_DIR MUXER_EVAL=on PATH="$nstub:/usr/bin:/bin" "$S" \
    | jq -r '.hookSpecificOutput.additionalContext'
}
nudge_scout="when scout can condense them. 3 or more related lookups go in one scout brief, not one by one in the main loop."
nudge_task="- Never hand off big meaty tasks. A delegated task is one outcome with its own Done contract and aims under 200k tokens of agent context. Steps that share the same files and the same running app stay in one task (a code change and the browser walk that proves it); unrelated outcomes become separate tasks. Give explicit acceptance criteria stating how good the result must be. Never delegate ambiguity:"
nudge_batch="- Batch independent delegations, and independent tool calls, in a single message. Status logging (task lists, progress notes) rides in the same message as the next action, never in a turn of its own. Subagent reports are your source of truth - do not redo their reading."
nudge_taste="never Sonnet/Haiku regardless of cost hints. Verify it at the TOP tier from actual rendered output (screenshots, recordings) - code review and headless probes cannot judge whether it looks right. Ask the capturing agent for one contact sheet per phase and send it to muxer:arbiter, so the verdict and the pixels stay out of the main loop. Open a full-size frame only for what arbiter flags or for a detail check (text rendering, alignment).${nl}- Fix rounds:"
nudge_verify="VERIFYING taste-critical output (send one contact sheet per phase to muxer:arbiter - same model, so quality holds and the pixels stay out of your context; open a full-size frame yourself only for what arbiter flags), final integration"
# The last DELEGATION CONTRACT bullet, exactly one blank line, then the EVAL block.
nudge_eval="do not redo their reading.${nl}${nl}EVAL (mode: on"
for model in claude-fable-5-2 claude-opus-4-8; do
  ctx=$(nudge_ctx "$model")
  assert_contains "$model policy batches related lookups into one scout brief" "$nudge_scout" "$ctx"
  assert_contains "$model policy sizes a delegated task as one outcome" "$nudge_task" "$ctx"
  assert_contains "$model policy batches tool calls and status logging" "$nudge_batch" "$ctx"
  assert_contains "$model policy verifies taste from a contact sheet per phase" "$nudge_taste" "$ctx"
  assert_contains "$model policy puts the EVAL block one blank line after the delegation contract" "$nudge_eval" "$ctx"
  assert_not_contains "$model policy drops the old task-scope sentence" "Scope every delegated task to a few files" "$ctx"
  assert_not_contains "$model policy drops the old view-it-yourself advice" "view the rendered result yourself" "$ctx"
  assert_not_contains "$model policy drops the old arbiter eyeball sentence" "affordable way to get that top-tier eyeball" "$ctx"
done
assert_contains "fable policy sends one contact sheet per phase to arbiter" "$nudge_verify" "$(nudge_ctx claude-fable-5-2)"

# The task-size aim follows the nudge-agent-size.sh threshold, MUXER_AGENT_WARN_TOKENS. A value
# that is not a whole number above 0 falls back to the hook default.
ctx=$(MUXER_AGENT_WARN_TOKENS=100000 nudge_ctx claude-fable-5-2)
assert_contains "task-size aim names MUXER_AGENT_WARN_TOKENS=100000 as 100k" "and aims under 100k tokens of agent context." "$ctx"
assert_not_contains "task-size aim drops the default size when the threshold is set" "aims under 200k tokens" "$ctx"
assert_contains "fix-round line names MUXER_AGENT_WARN_TOKENS=100000 as 100k" "if its peak context is under 100k tokens." "$ctx"
assert_not_contains "fix-round line drops the default size when the threshold is set" "under 200k tokens" "$ctx"
ctx=$(MUXER_AGENT_WARN_TOKENS=abc nudge_ctx claude-opus-4-8)
assert_contains "task-size aim falls back to 200k for MUXER_AGENT_WARN_TOKENS=abc" "and aims under 200k tokens of agent context." "$ctx"
ctx=$(MUXER_AGENT_WARN_TOKENS=100000 MUXER_NUDGES=off nudge_ctx claude-opus-4-8)
assert_contains "task-size aim stays when nudges are off" "aims under 100k tokens of agent context." "$ctx"

# Fix rounds and the task check follow the eval mode. mode_ctx MODE MODEL prints the
# additionalContext with MUXER_EVAL=MODE and the same fixed inputs as nudge_ctx. count_of NEEDLE
# TEXT prints how many times NEEDLE occurs in TEXT.
mode_ctx() {
  printf '{"model":"%s","session_id":"t","cwd":"/tmp/demo"}' "$2" \
    | env -u CLAUDE_PROJECT_DIR MUXER_EVAL="$1" PATH="$nstub:/usr/bin:/bin" "$S" \
    | jq -r '.hookSpecificOutput.additionalContext'
}
count_of() {
  local rest="${2//"$1"/}"
  printf '%s' $(( (${#2} - ${#rest}) / ${#1} ))
}
fix_on="- Fix rounds: when a review or a picture check sends work back, resume the agent that made the change (SendMessage, with the defect list as file:line and what is wrong) if its peak context is under 200k tokens. Start a fresh agent when it is over that, or when the fix is in different files. The reviewer is always a different agent from the builder."
fix_off="- Fix rounds: when the user sends work back, resume the agent that made the change (SendMessage, with the defect list as file:line and what is wrong) if its peak context is under 200k tokens. Start a fresh agent when it is over that, or when the fix is in different files. If the user asks for a review, the reviewer is a different agent from the builder."
for model in claude-fable-5-2 claude-opus-4-8; do
  ctx=$(mode_ctx on "$model")
  assert_eq "$model eval-on policy has the on fix-round line once" "1" "$(count_of "$fix_on" "$ctx")"
  assert_eq "$model eval-on policy has one fix-round line" "1" "$(count_of "- Fix rounds:" "$ctx")"
  before=${ctx%%"- Escalation ladder:"*}
  assert_contains "$model eval-on fix-round line sits before the escalation ladder" "$fix_on" "$before"
  assert_contains "$model eval-on task is one outcome with its own Done contract" "one outcome with its own Done contract" "$ctx"
  assert_not_contains "$model eval-on policy has no placeholder" "{{" "$ctx"
  ctx=$(mode_ctx off "$model")
  assert_eq "$model eval-off policy has the off fix-round line once" "1" "$(count_of "- Fix rounds: when the user sends work back" "$ctx")"
  assert_contains "$model eval-off fix-round line is the off variant in full" "$fix_off" "$ctx"
  assert_not_contains "$model eval-off policy drops the review fix-round wording" "a review or a picture check sends work back" "$ctx"
  assert_contains "$model eval-off task is one outcome with its own acceptance criteria" "one outcome with its own acceptance criteria" "$ctx"
  assert_not_contains "$model eval-off task names no Done contract" "its own Done contract" "$ctx"
  assert_not_contains "$model eval-off policy has no placeholder" "{{" "$ctx"
done

# Size: the Fable-session policy (no agy, eval on, plugin root written as /plugin) has a byte cap.
# It was 12692: the v0.11.0 text measured 11605 bytes under the same inputs, plus 900 bytes of room,
# plus 187 bytes of /compact wording. Removing the HAND-OFF paragraph took 475 bytes out of the
# measured text, so the cap was 12217. A sentence asking logic briefs to name the states a rule must
# hold in added 152 bytes, so the cap was 12369. The one-outcome task wording and the fix-round
# line added 456 bytes (12268 to 12724 measured), so the cap is now 12825.
ctx=$(nudge_ctx claude-fable-5-2)
root=$(cd "$here/.." && pwd)
ctx=${ctx//$root//plugin}
size=$(printf '%s' "$ctx" | wc -c | tr -d ' ')
if [ "$size" -le 12825 ]; then _ok "fable policy is at most 12825 bytes ($size)"; else _bad "fable policy is at most 12825 bytes" "<= 12825" "$size"; fi

# --- no hand-off or compaction text ---
# The policy has no hand-off paragraph and no COMPACTED line, keeps no compaction count, and reads
# no MUXER_CONTEXT variable. Every hook source gives the same text. src_out CACHE MODEL SOURCE
# prints the raw hook output with that cache dir; ctx_of OUTPUT prints its policy text. Each run
# gets its own cache dir. Byte comparisons append x to each output so $( ) keeps trailing newlines.
src_out() {
  # Source none sends an input with no source key.
  field=",\"source\":\"$3\""
  [ "$3" = none ] && field=""
  printf '{"model":"%s","session_id":"s1","cwd":"/tmp/demo"%s}' "$2" "$field" \
    | env -u CLAUDE_PROJECT_DIR MUXER_EVAL=on MUXER_CACHE_DIR="$1" PATH="$nstub:/usr/bin:/bin" "$S"
}
ctx_of() { printf '%s' "$1" | jq -r '.hookSpecificOutput.additionalContext'; }
# same_bytes DESC A B passes when the two strings are byte for byte equal.
same_bytes() {
  if [ "$2" = "$3" ]; then _ok "$1"; else _bad "$1" "${#2} identical bytes" "${#3} bytes that differ"; fi
}
cbase="$evalstate/sources"
mkdir -p "$cbase"
n=0
next_cache() { n=$((n + 1)); cache="$cbase/c$n"; mkdir -p "$cache"; }

for model in claude-fable-5-2 claude-opus-4-8; do
  for src in startup resume clear compact fork none; do
    next_cache
    ctx=$(ctx_of "$(src_out "$cache" "$model" "$src")")
    for word in HAND-OFF handoff.md COMPACTED /compact "Compactions so far"; do
      assert_not_contains "$model source $src has no '$word'" "$word" "$ctx"
    done
  done

  # Source compact gives the startup output, byte for byte, for the same model and session id.
  next_cache; startup=$(src_out "$cache" "$model" startup; printf x)
  next_cache; compact=$(src_out "$cache" "$model" compact; printf x)
  same_bytes "$model source compact output equals source startup output" "$startup" "$compact"
  assert_eq "$model compact run in a fresh cache dir creates no .compacts file" "" "$(find "$cache" -name '*.compacts*')"

  # Source fork, and an input with no source key, give the startup output too.
  for src in fork none; do
    next_cache; out=$(src_out "$cache" "$model" "$src"; printf x)
    same_bytes "$model source $src output equals source startup output" "$startup" "$out"
  done

  # A counter file left by an older version is neither read nor changed.
  next_cache; printf '5\n' > "$cache/s1.compacts"
  out=$(src_out "$cache" "$model" compact; printf x)
  assert_eq "$model compact run leaves an existing counter at 5" "5" "$(cat "$cache/s1.compacts")"
  assert_eq "$model compact run adds no file next to an existing counter" "s1.compacts" "$(find "$cache" -name '*.compacts*' -exec basename {} \;)"
  same_bytes "$model output with an existing counter of 5 equals the startup output" "$startup" "$out"

  # The old context switches change nothing.
  next_cache; out=$(MUXER_CONTEXT_WARN_TOKENS=300000 src_out "$cache" "$model" startup; printf x)
  same_bytes "$model output with MUXER_CONTEXT_WARN_TOKENS=300000 equals the default" "$startup" "$out"
  next_cache; out=$(MUXER_CONTEXT_MAX_COMPACTS=0 src_out "$cache" "$model" startup; printf x)
  same_bytes "$model output with MUXER_CONTEXT_MAX_COMPACTS=0 equals the default" "$startup" "$out"
  next_cache; out=$(MUXER_CONTEXT=off src_out "$cache" "$model" startup; printf x)
  same_bytes "$model output with MUXER_CONTEXT=off equals the default" "$startup" "$out"

  # The line after the last DELEGATION CONTRACT bullet is blank and the next starts the EVAL block.
  ctx=$(ctx_of "${startup%x}")
  ln_bullet=$(printf '%s\n' "$ctx" | grep -n 'do not redo their reading\.$' | cut -d: -f1)
  assert_eq "$model policy ends the delegation contract once" "1" "$(printf '%s\n' "$ln_bullet" | grep -c .)"
  assert_eq "$model policy has a blank line after the last contract bullet" "" "$(printf '%s\n' "$ctx" | sed -n "$((ln_bullet + 1))p")"
  assert_eq "$model policy starts the EVAL block on the line after that" "EVAL (mode:" "$(printf '%s\n' "$ctx" | sed -n "$((ln_bullet + 2))p" | cut -c1-11)"
done

# A cache dir that cannot be made (a path under a plain file): the hook still exits 0, prints the
# policy as valid JSON and writes nothing to stderr.
next_cache
opening=$(ctx_of "$(src_out "$cache" claude-fable-5-2 startup)" | head -n 1)
assert_contains "fable policy opening read from a usable cache dir" "This session runs on Fable" "$opening"
: > "$cbase/plainfile"
for src in startup compact; do
  out=$(src_out "$cbase/plainfile/cache" claude-fable-5-2 "$src" 2> "$cbase/unusable.err"); rc=$?
  assert_eq "unusable cache dir with source $src exits 0" "0" "$rc"
  assert_valid_json "unusable cache dir with source $src emits valid JSON" "$out"
  assert_eq "unusable cache dir with source $src starts with the policy opening" "$opening" "$(ctx_of "$out" | head -n 1)"
  assert_eq "unusable cache dir with source $src writes nothing to stderr" "" "$(cat "$cbase/unusable.err")"
done

rm -rf "$nstub"

# --- product copy: muxer:neon needs its registered agent file and the agy CLI on PATH;
# --- otherwise muxer:copywriter gets the bullet. At most one of the two is listed.
stub=$(mktemp -d)
mkdir -p "$stub/with" "$stub/without"
ln -s "$(command -v jq)" "$stub/with/jq"
ln -s "$(command -v jq)" "$stub/without/jq"
printf '#!/bin/sh\nexit 0\n' > "$stub/with/agy"
chmod +x "$stub/with/agy"

# Shipped state: neon is enabled. The agent file is registered under agents/, so the policy
# routes product prose to neon on a machine that has agy and to copywriter on one that does not.
# Flip these if neon is parked in disabled/agents/ again.
root=$(cd "$here/.." && pwd)
if [ -f "$root/agents/neon.md" ]; then _ok "neon agent is registered"; else _bad "neon agent is registered" "agents/neon.md" "missing"; fi
if [ ! -e "$root/disabled/agents/neon.md" ]; then _ok "no parked copy of the neon agent"; else _bad "no parked copy of the neon agent" "no disabled/agents/neon.md" "file exists"; fi
out=$(printf '{"model":"claude-fable-5","session_id":"t"}' | PATH="$stub/with:/usr/bin:/bin" "$S")
assert_valid_json "shipped policy with agy emits valid JSON" "$out"
ctx=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.additionalContext')
assert_contains "shipped policy routes product prose to neon when agy exists" "muxer:neon (Gemini Neon through the agy CLI" "$ctx"
assert_contains "shipped neon bullet is inside the delegate list" "DELEGATION CONTRACT" "${ctx#*muxer:neon}"
assert_not_contains "shipped policy lists only neon when agy exists" "muxer:copywriter" "$ctx"
assert_contains "shipped neon bullet covers specs, decks, pitches and submissions" "all specs, decks, pitches and submissions" "$(printf '%s\n' "$ctx" | grep '^- muxer:neon (')"
assert_contains "shipped neon bullet treats those documents as customer-facing copy" "Treat every one of those documents as customer-facing copy" "$(printf '%s\n' "$ctx" | grep '^- muxer:neon (')"
assert_contains "shipped writer bullet excludes specs, decks, pitches, submissions" "specs, decks, pitches, submissions" "$(printf '%s\n' "$ctx" | grep '^- muxer:writer ')"
# On-demand Neon (muxer:neon-consult) has its own agent file and the same agy gate.
if [ -f "$root/agents/neon-consult.md" ]; then _ok "neon-consult agent is registered"; else _bad "neon-consult agent is registered" "agents/neon-consult.md" "missing"; fi
assert_contains "shipped policy lists neon-consult when agy exists" "muxer:neon-consult (Gemini Neon at xhigh through the agy CLI" "$ctx"
assert_contains "shipped neon-consult bullet is on demand only" "ON DEMAND ONLY" "$ctx"
assert_contains "shipped neon-consult bullet follows the neon bullet" "muxer:neon-consult" "${ctx#*muxer:neon (Gemini Neon through the agy CLI}"
assert_contains "shipped neon-consult bullet is inside the delegate list" "DELEGATION CONTRACT" "${ctx#*muxer:neon-consult}"
assert_eq "shipped policy lists neon-consult once" "1" "$(printf '%s\n' "$ctx" | grep -c '^- muxer:neon-consult ')"
out=$(printf '{"model":"claude-fable-5","session_id":"t"}' | PATH="$stub/without:/usr/bin:/bin" "$S")
assert_valid_json "shipped policy without agy emits valid JSON" "$out"
ctx=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.additionalContext')
assert_not_contains "shipped policy omits neon without agy" "muxer:neon" "$ctx"
assert_not_contains "shipped policy omits neon-consult without agy" "muxer:neon-consult" "$ctx"
assert_contains "shipped policy routes product prose to copywriter without agy" "muxer:copywriter (Opus): ALL user-facing product prose" "$ctx"
assert_contains "copywriter bullet is inside the delegate list" "DELEGATION CONTRACT" "${ctx#*muxer:copywriter}"
assert_contains "shipped copywriter bullet covers specs, decks, pitches and submissions" "all specs, decks, pitches and submissions" "$(printf '%s\n' "$ctx" | grep '^- muxer:copywriter (')"
assert_contains "shipped copywriter bullet treats those documents as customer-facing copy" "Treat every one of those documents as customer-facing copy" "$(printf '%s\n' "$ctx" | grep '^- muxer:copywriter (')"
assert_contains "shipped writer bullet without agy excludes specs, decks, pitches, submissions" "specs, decks, pitches, submissions" "$(printf '%s\n' "$ctx" | grep '^- muxer:writer ')"

# Doc prose: with neon listed, new or rewritten README and docs prose goes to neon and writer keeps
# mechanical doc edits, where no sentence is written or reworded. Neon returns blocks and edits no doc
# file; an HTML page gets them through builder. Without neon, the writer and copywriter bullets are the
# v0.12.0 text.
writer_old="- muxer:writer (Sonnet): READMEs, comments, commit messages, boilerplate, config, mechanical low-risk edits only. Never UI, CSS, product copy, specs, decks, pitches, submissions, or anything the user will see and judge aesthetically."
writer_new="- muxer:writer (Sonnet): comments, commit messages, boilerplate, config, mechanical low-risk edits, and mechanical edits to READMEs and docs (a changed number, a renamed flag, a table row, a code sample) where no sentence is written or reworded. New or rewritten README and docs prose goes to muxer:neon. Never UI, CSS, product copy, specs, decks, pitches, submissions, or anything the user will see and judge aesthetically."
copywriter_old="- muxer:copywriter (Opus): ALL user-facing product prose - web page copy, app and game UI strings, microcopy, error and empty states, onboarding, store pages, announcements - and all specs, decks, pitches and submissions (grant, award, store and similar applications). Treat every one of those documents as customer-facing copy, whoever the reader is. It outranks writer for anything a user reads in the shipped product and for every such document; writer keeps READMEs, comments, commit messages and config. Do not write these documents in the main loop either: you decide the structure, the section list and the fact list, and the copy delegate writes the words. For a document, the strings are its sections and slide texts: give each one a key, its job, a length limit and the facts it may state. It writes plain, human English from a rule set built into its prompt and states only the facts you give it. Decide the list of strings yourself first, then brief it with the surface each string appears on, per-string limits, every fact the copy may state, placeholders, and a voice sample or style rules only when the user has supplied them. Do not describe a tone of your own. It returns a keyed copy map: get that map BEFORE builder implements the surface, and hand builder the strings verbatim. A key it marks BLOCKED needs a fact from the user; nobody invents that fact to fill the gap."
checks_old="- Product copy: the fact list in the copy brief is the contract, and the copy agent's own check stands."
for model in claude-fable-5-2 claude-opus-4-8; do
  ctx=$(printf '{"model":"%s","session_id":"t"}' "$model" | MUXER_EVAL=on PATH="$stub/with:/usr/bin:/bin" "$S" | jq -r '.hookSpecificOutput.additionalContext')
  neon_b=$(printf '%s\n' "$ctx" | grep '^- muxer:neon (')
  writer_b=$(printf '%s\n' "$ctx" | grep '^- muxer:writer ')
  consult_b=$(printf '%s\n' "$ctx" | grep '^- muxer:neon-consult ')
  assert_contains "$model neon bullet takes new or rewritten README and docs prose" "new or rewritten prose in READMEs and docs pages" "$neon_b"
  assert_contains "$model neon bullet leaves mechanical doc edits to writer" "writer keeps comments, commit messages, config and mechanical doc edits (a changed number, a renamed flag, a table row, a code sample)" "$neon_b"
  assert_not_contains "$model neon bullet no longer gives READMEs to writer" "writer keeps READMEs" "$neon_b"
  assert_contains "$model neon bullet says how to brief doc prose" "list every literal that must stay exact (commands, paths, names, numbers, code samples)" "$neon_b"
  assert_contains "$model neon bullet defines a mechanical doc edit" "an edit is mechanical only when no sentence is written or reworded" "$neon_b"
  assert_contains "$model neon bullet covers new or rewritten doc prose" "for every such document and for new or rewritten doc prose;" "$neon_b"
  assert_not_contains "$model neon bullet has no bare 'new doc prose'" "for new doc prose;" "$neon_b"
  assert_contains "$model neon bullet says neon edits no doc file" "Neon returns Markdown blocks and edits no doc file." "$neon_b"
  assert_contains "$model neon bullet places Markdown files as returned" "in a Markdown file as returned" "$neon_b"
  assert_contains "$model neon bullet sends HTML pages through builder" "in an HTML page through muxer:builder, which turns the Markdown marks (headings, lists, backticked code, table rows) into the page's own markup and changes no word" "$neon_b"
  assert_not_contains "$model neon bullet drops verbatim placement" "place the returned text verbatim" "$neon_b"
  assert_contains "$model writer bullet with neon defines a mechanical doc edit" "where no sentence is written or reworded" "$writer_b"
  assert_contains "$model neon-consult bullet excludes README and docs prose" "Nor is it for README and docs page prose, which goes to muxer:neon." "$consult_b"
  assert_contains "$model neon-consult bullet offers a written report or analysis" "a written report or analysis" "$consult_b"
  assert_not_contains "$model neon-consult bullet no longer offers a written doc" "a written doc" "$consult_b"
  assert_eq "$model writer bullet with neon is the doc-prose text" "$writer_new" "$writer_b"
  case "$writer_b" in
    "- muxer:writer (Sonnet): READMEs,"*) _bad "$model writer bullet with neon does not start with READMEs" "no leading READMEs" "$writer_b" ;;
    *) _ok "$model writer bullet with neon does not start with READMEs" ;;
  esac
  assert_contains "$model WHO CHECKS with neon covers doc prose" "doc prose" "$(printf '%s\n' "$ctx" | grep '^- Product copy')"
  ctx=$(printf '{"model":"%s","session_id":"t"}' "$model" | MUXER_EVAL=on PATH="$stub/without:/usr/bin:/bin" "$S" | jq -r '.hookSpecificOutput.additionalContext')
  assert_eq "$model writer bullet without neon is unchanged" "$writer_old" "$(printf '%s\n' "$ctx" | grep '^- muxer:writer ')"
  assert_eq "$model copywriter bullet without neon is unchanged" "$copywriter_old" "$(printf '%s\n' "$ctx" | grep '^- muxer:copywriter ')"
  assert_eq "$model WHO CHECKS without neon is unchanged" "$checks_old" "$(printf '%s\n' "$ctx" | grep '^- Product copy')"
done

# Parked neon: a plugin root copy with agents/neon.md moved to disabled/agents/, while neon-consult.md
# and agy stay. muxer:neon is not listed, so writer keeps READMEs and neon-consult names no doc route.
parked=$(mktemp -d)
cp -R "$root/scripts" "$root/agents" "$parked/"
mkdir -p "$parked/disabled/agents"
mv "$parked/agents/neon.md" "$parked/disabled/agents/neon.md"
for model in claude-fable-5-2 claude-opus-4-8; do
  ctx=$(printf '{"model":"%s","session_id":"t"}' "$model" | MUXER_EVAL=on PATH="$stub/with:/usr/bin:/bin" "$parked/scripts/session-policy.sh" | jq -r '.hookSpecificOutput.additionalContext')
  consult_b=$(printf '%s\n' "$ctx" | grep '^- muxer:neon-consult ')
  assert_eq "$model parked: writer bullet is unchanged" "$writer_old" "$(printf '%s\n' "$ctx" | grep '^- muxer:writer ')"
  assert_eq "$model parked: neon-consult is listed once" "1" "$(printf '%s\n' "$ctx" | grep -c '^- muxer:neon-consult ')"
  assert_not_contains "$model parked: neon-consult names no README or docs route" "README and docs page prose" "$consult_b"
  assert_not_contains "$model parked: neon-consult sends nothing to muxer:neon" "goes to muxer:neon" "$consult_b"
  assert_eq "$model parked: no muxer:neon bullet" "0" "$(printf '%s\n' "$ctx" | grep -c '^- muxer:neon (')"
  assert_eq "$model parked: WHO CHECKS is unchanged" "$checks_old" "$(printf '%s\n' "$ctx" | grep '^- Product copy')"
done
rm -rf "$parked"

# Sandbox copies of the plugin cover each combination of registered agents and agy.
sandbox=$(mktemp -d)
mkdir -p "$sandbox/scripts" "$sandbox/agents"
cp "$S" "$sandbox/scripts/session-policy.sh"
SB="$sandbox/scripts/session-policy.sh"
out=$(printf '{"model":"claude-fable-5","session_id":"t"}' | PATH="$stub/with:/usr/bin:/bin" "$SB")
ctx=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.additionalContext')
assert_not_contains "policy omits neon when the agent is not registered" "muxer:neon" "$ctx"
assert_not_contains "policy omits copywriter when the agent is not registered" "muxer:copywriter" "$ctx"
assert_contains "policy with no copy delegate keeps the delegation contract" "DELEGATION CONTRACT" "$ctx"

printf -- '---\nname: copywriter\ndescription: stub\n---\n' > "$sandbox/agents/copywriter.md"
out=$(printf '{"model":"claude-opus-4-8","session_id":"t"}' | PATH="$stub/with:/usr/bin:/bin" "$SB")
assert_valid_json "policy with registered copywriter emits valid JSON" "$out"
ctx=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.additionalContext')
assert_contains "policy routes product prose to copywriter when only it is registered" "muxer:copywriter (Opus)" "$ctx"
assert_not_contains "policy omits neon when only copywriter is registered" "muxer:neon" "$ctx"

printf -- '---\nname: neon\ndescription: stub\n---\n' > "$sandbox/agents/neon.md"
out=$(printf '{"model":"claude-fable-5","session_id":"t"}' | PATH="$stub/with:/usr/bin:/bin" "$SB")
assert_valid_json "policy with registered neon and agy emits valid JSON" "$out"
ctx=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.additionalContext')
assert_contains "policy routes product prose to neon when registered and agy exists" "muxer:neon (Gemini Neon through the agy CLI" "$ctx"
assert_contains "neon bullet is inside the delegate list" "DELEGATION CONTRACT" "${ctx#*muxer:neon}"
assert_not_contains "policy lists only neon when neon is available" "muxer:copywriter" "$ctx"
out=$(printf '{"model":"claude-fable-5","session_id":"t"}' | PATH="$stub/without:/usr/bin:/bin" "$SB")
assert_valid_json "policy without agy emits valid JSON" "$out"
ctx=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.additionalContext')
assert_not_contains "policy omits neon when agy is missing" "muxer:neon" "$ctx"
assert_contains "policy falls back to copywriter when agy is missing" "muxer:copywriter (Opus)" "$ctx"
assert_contains "policy without agy keeps the delegation contract" "DELEGATION CONTRACT" "$ctx"

# neon-consult is gated on its own file and agy, independent of which product-copy delegate is listed.
rm -f "$sandbox/agents/neon.md"
printf -- '---\nname: neon-consult\ndescription: stub\n---\n' > "$sandbox/agents/neon-consult.md"
out=$(printf '{"model":"claude-opus-4-8","session_id":"t"}' | PATH="$stub/with:/usr/bin:/bin" "$SB")
assert_valid_json "policy with neon-consult and copywriter emits valid JSON" "$out"
ctx=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.additionalContext')
assert_contains "policy lists neon-consult without the neon agent" "muxer:neon-consult (Gemini Neon at xhigh through the agy CLI" "$ctx"
assert_contains "policy keeps copywriter next to neon-consult" "muxer:copywriter (Opus)" "$ctx"
assert_contains "neon-consult bullet follows the copywriter bullet" "muxer:neon-consult" "${ctx#*muxer:copywriter (Opus)}"
out=$(printf '{"model":"claude-opus-4-8","session_id":"t"}' | PATH="$stub/without:/usr/bin:/bin" "$SB")
ctx=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.additionalContext')
assert_not_contains "policy omits neon-consult when agy is missing" "muxer:neon-consult" "$ctx"
rm -f "$sandbox/agents/neon-consult.md"
out=$(printf '{"model":"claude-opus-4-8","session_id":"t"}' | PATH="$stub/with:/usr/bin:/bin" "$SB")
ctx=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.additionalContext')
assert_not_contains "policy omits neon-consult when the agent is not registered" "muxer:neon-consult" "$ctx"
rm -rf "$stub" "$sandbox"

# --- eval layer: the EVAL block and the review bullets follow the effective eval mode ---
# A sandbox copy of the plugin with the real eval-mode.sh, a neon-consult agent so mode full can
# run, and a stub log-failure.sh whose output each test sets through STUB_UNREVIEWED.
stub=$(mktemp -d)
mkdir -p "$stub/with" "$stub/without"
ln -s "$(command -v jq)" "$stub/with/jq"
ln -s "$(command -v jq)" "$stub/without/jq"
printf '#!/bin/sh\nexit 0\n' > "$stub/with/agy"
chmod +x "$stub/with/agy"
WITH="$stub/with:/usr/bin:/bin"
WITHOUT="$stub/without:/usr/bin:/bin"

esb=$(mktemp -d)
mkdir -p "$esb/scripts" "$esb/agents"
cp "$S" "$esb/scripts/session-policy.sh"
cp "$here/../scripts/eval-mode.sh" "$esb/scripts/eval-mode.sh"
printf -- '---\nname: neon-consult\ndescription: stub\n---\n' > "$esb/agents/neon-consult.md"
printf '#!/bin/sh\n[ "$1" = unreviewed ] || exit 2\n[ -n "${STUB_UNREVIEWED_FAIL:-}" ] && exit 1\nprintf "%%s\\n" "${STUB_UNREVIEWED:-0}"\n' > "$esb/scripts/log-failure.sh"
ESB="$esb/scripts/session-policy.sh"

# policy_ctx MODE MODEL [SESSION_ID]: the additionalContext from the sandbox with agy on PATH.
policy_out() {
  local input
  if [ -n "${3:-}" ]; then input="{\"model\":\"$2\",\"session_id\":\"$3\"}"; else input="{\"model\":\"$2\"}"; fi
  printf '%s' "$input" | MUXER_EVAL="$1" PATH="$WITH" "$ESB"
}
policy_ctx() { policy_out "$@" | jq -r '.hookSpecificOutput.additionalContext'; }
# The EVAL block inside a policy: between the last DELEGATION CONTRACT bullet and COST PREVIEW.
eval_block() {
  local nl=$'\n' b
  b="${1#*do not redo their reading.${nl}${nl}}"
  printf '%s' "${b%%${nl}${nl}COST PREVIEW*}"
}

for model in claude-fable-5-2 claude-opus-4-8; do
  for mode in off on full; do
    out=$(policy_out "$mode" "$model" abc-123)
    assert_valid_json "eval $mode on $model emits valid JSON" "$out"
    ctx=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.additionalContext')
    assert_not_contains "eval $mode on $model leaves no placeholder" "{{" "$ctx"
    blk=$(eval_block "$ctx")
    case "$mode" in
      off) first="EVAL: OFF (source: env). The user turned the eval layer off." ;;
      on) first="EVAL (mode: on, source: env). Delegated work is judged" ;;
      full) first="EVAL (mode: full, source: env). Delegated work is judged" ;;
    esac
    assert_eq "eval $mode on $model puts its block after the contract and before COST PREVIEW" "$first" "${blk:0:${#first}}"
    assert_contains "eval $mode on $model puts its block one blank line after the contract" "do not redo their reading.${nl}${nl}$first" "$ctx"
  done
done

# Mode off: the off block and the 3 off-mode review bullets, none of the on/full text.
ctx=$(policy_ctx off claude-opus-4-8 abc-123)
assert_contains "eval off swaps in the EVAL IS OFF bullet" "- EVAL IS OFF (see EVAL below): accept completed work on the evidence in the delegate report." "$ctx"
assert_contains "eval off keeps a short taste-critical bullet" "- TASTE-CRITICAL WORK (UI, CSS, visual fidelity, theme match, game feel, audio feel): implement at Opus tier or above, never Sonnet/Haiku regardless of cost hints.
- Fix rounds: when the user sends work back" "$ctx"
assert_contains "eval off keeps the escalation ladder after the fix-round line" "$fix_off
- Escalation ladder: if the user rejects a result twice at one tier" "$ctx"
assert_not_contains "eval off drops the Monitor bullet" "Monitor, do not trust" "$ctx"
assert_not_contains "eval off drops the verifier-tier bullet" "The verifier must never be a cheaper tier" "$ctx"
assert_not_contains "eval off drops the top-tier taste verification" "Verify it at the TOP tier" "$ctx"
assert_not_contains "eval off drops the fails-review escalation" "if a task fails review twice" "$ctx"
assert_not_contains "eval off has no DONE CONTRACT" "DONE CONTRACT" "$ctx"
assert_not_contains "eval off has no SECOND MODEL paragraph" "SECOND MODEL." "$ctx"
assert_contains "eval off says how to turn eval back on" "Tell the user once, at your first delegation, that eval is off" "$ctx"
assert_eq "eval off lists the EVAL block once" "1" "$(printf '%s\n' "$ctx" | grep -c 'EVAL: OFF')"
assert_not_contains "eval off has no name-the-states sentence" "name the states you know the rule must hold in" "$ctx"

# Mode on: the original 4 review bullets and the on block, none of the off or full text.
ctx=$(policy_ctx on claude-opus-4-8 abc-123)
assert_contains "eval on keeps the 4 original review bullets" "- Monitor, do not trust: completed work goes through muxer:reviewer (or equivalent evidence) against the acceptance criteria before you accept it. Spot-check the crux yourself.
- The verifier must never be a cheaper tier than the builder it judges - a low-taste model cannot catch a high-taste failure.
- TASTE-CRITICAL WORK (UI, CSS, visual fidelity, theme match, game feel, audio feel): implement at Opus tier or above, never Sonnet/Haiku regardless of cost hints. Verify it at the TOP tier" "$ctx"
assert_contains "eval on keeps the original escalation ladder" "- Escalation ladder: if a task fails review twice at one tier" "$ctx"
assert_not_contains "eval on has no EVAL IS OFF bullet" "EVAL IS OFF" "$ctx"
assert_not_contains "eval on has no off block" "EVAL: OFF" "$ctx"
assert_contains "eval on carries the done contract" "DONE CONTRACT. End every brief that changes files with a section headed Done contract." "$ctx"
assert_contains "eval on keeps Neon second review off" "SECOND MODEL. Neon second review is off in this mode." "$ctx"
assert_not_contains "eval on has no Neon second reviewer" "run muxer:neon-consult as a second reviewer" "$ctx"
assert_eq "eval on lists DONE CONTRACT once" "1" "$(printf '%s\n' "$ctx" | grep -c 'DONE CONTRACT')"
ctx=$(policy_ctx on claude-fable-5-2 abc-123)
assert_eq "eval on in a fable session asks logic briefs to name states once" "1" "$(printf '%s\n' "$ctx" | grep -c -F 'name the states you know the rule must hold in')"

# Mode full: the on block with the full first line and the Neon SECOND MODEL paragraph.
ctx=$(policy_ctx full claude-opus-4-8 abc-123)
assert_contains "eval full keeps the original review bullets" "- Monitor, do not trust:" "$ctx"
assert_contains "eval full carries the done contract" "DONE CONTRACT." "$ctx"
assert_contains "eval full runs Neon as a second reviewer" "SECOND MODEL. For high-stakes work, run muxer:neon-consult as a second reviewer" "$ctx"
assert_not_contains "eval full drops the Neon-off paragraph" "Neon second review is off in this mode" "$ctx"
assert_not_contains "eval full has no off block" "EVAL: OFF" "$ctx"
assert_contains "eval full falls back with the session id" "run $esb/scripts/eval-mode.sh set on --session abc-123, and carry on" "$ctx"

# Mode full degrades to on when agy is missing, as eval-mode.sh decides.
ctx=$(printf '{"model":"claude-opus-4-8","session_id":"abc-123"}' | MUXER_EVAL=full PATH="$WITHOUT" "$ESB" | jq -r '.hookSpecificOutput.additionalContext')
assert_contains "eval full without agy runs as on" "EVAL (mode: on, source: env)." "$ctx"
assert_not_contains "eval full without agy has no Neon second reviewer" "run muxer:neon-consult as a second reviewer" "$ctx"

# Source: a per-session file, then the built-in default.
mkdir -p "$MUXER_CACHE_DIR"
printf 'off\n' > "$MUXER_CACHE_DIR/abc-123.eval"
ctx=$(printf '{"model":"claude-opus-4-8","session_id":"abc-123"}' | PATH="$WITH" "$ESB" | jq -r '.hookSpecificOutput.additionalContext')
assert_contains "eval mode saved for the session is used" "EVAL: OFF (source: session)." "$ctx"
ctx=$(printf '{"model":"claude-opus-4-8","session_id":"other-id"}' | PATH="$WITH" "$ESB" | jq -r '.hookSpecificOutput.additionalContext')
assert_contains "eval mode of another session is not used" "EVAL (mode: on, source: default)." "$ctx"
rm -f "$MUXER_CACHE_DIR/abc-123.eval"

# Session id in the commands, and --always in its place when there is none or it is not a valid id.
ctx=$(policy_ctx on claude-opus-4-8 abc-123)
assert_contains "eval commands carry the session id" "run: $esb/scripts/eval-mode.sh set MODE --session abc-123 with MODE as off, on or full." "$ctx"
assert_contains "eval-text command carries the session id" "run: $esb/scripts/session-policy.sh --eval-text --session abc-123 and follow" "$ctx"
ctx=$(policy_ctx on claude-opus-4-8)
assert_contains "eval commands use --always without a session id" "run: $esb/scripts/eval-mode.sh set MODE --always with MODE as off, on or full." "$ctx"
assert_contains "eval-text command uses --always without a session id" "run: $esb/scripts/session-policy.sh --eval-text --always and follow" "$ctx"
assert_not_contains "eval commands have no --session without a session id" "--session" "$ctx"
for mode in off on full; do
  ctx=$(policy_ctx "$mode" claude-opus-4-8)
  assert_contains "eval $mode without a session id says --always keeps the change" "with MODE as off, on or full. With --always the change is kept across sessions. Then run:" "$ctx"
  assert_not_contains "eval $mode without a session id drops the in-place-of sentence" "Use --always in place of" "$ctx"
  ctx=$(policy_ctx "$mode" claude-opus-4-8 abc-123)
  assert_contains "eval $mode with a session id keeps the in-place-of sentence" "Use --always in place of --session abc-123 only when the user wants the change kept across sessions." "$ctx"
done
ctx=$(policy_ctx full claude-opus-4-8 'bad id/..')
assert_not_contains "eval commands drop an invalid session id" "bad id" "$ctx"
assert_contains "eval commands use --always for an invalid session id" "set on --always, and carry on" "$ctx"

# Paths come from the plugin root.
assert_contains "eval commands name the failure log under the plugin root" "yourself: $esb/scripts/log-failure.sh add --source S" "$(policy_ctx on claude-opus-4-8 abc-123)"
assert_contains "eval commands name the taste log under the plugin root" "record it: $esb/scripts/log-taste.sh add --verdict accept|reject" "$(policy_ctx on claude-opus-4-8 abc-123)"

# REFS_CLAUSE: a reference-library command when MUXER_REFS_CMD names an executable file.
ctx=$(policy_ctx on claude-opus-4-8 abc-123)
assert_contains "refs clause without MUXER_REFS_CMD" "one from the reference library when one is configured, the last accepted version" "$ctx"
printf '#!/bin/sh\nexit 0\n' > "$esb/refs"
chmod +x "$esb/refs"
ctx=$(MUXER_REFS_CMD="$esb/refs" policy_ctx on claude-opus-4-8 abc-123)
assert_contains "refs clause names an executable MUXER_REFS_CMD" "one from the reference library (run: $esb/refs find QUERY --kind KIND --limit 3, which prints image paths and the reason each was saved), the last accepted version" "$ctx"
chmod -x "$esb/refs"
ctx=$(MUXER_REFS_CMD="$esb/refs" policy_ctx on claude-opus-4-8 abc-123)
assert_contains "refs clause ignores a MUXER_REFS_CMD that is not executable" "reference library when one is configured," "$ctx"
ctx=$(MUXER_REFS_CMD="$esb/no-such-file" policy_ctx on claude-opus-4-8 abc-123)
assert_contains "refs clause ignores a MUXER_REFS_CMD that does not exist" "reference library when one is configured," "$ctx"

# UNREVIEWED_CLAUSE: added at 10 or more unreviewed failure-log entries; any problem counts as 0.
unrev="The log has 10 entries nobody has reviewed. Tell the user once this session and offer /mux failures."
ctx=$(STUB_UNREVIEWED=9 policy_ctx on claude-opus-4-8 abc-123)
assert_not_contains "unreviewed clause absent below 10" "nobody has reviewed" "$ctx"
assert_contains "failure log paragraph ends at its last sentence below 10" "or none.

SECOND MODEL." "$ctx"
ctx=$(STUB_UNREVIEWED=10 policy_ctx on claude-opus-4-8 abc-123)
assert_contains "unreviewed clause present at 10" "should have caught it, or none. $unrev

SECOND MODEL." "$ctx"
ctx=$(STUB_UNREVIEWED=10 policy_ctx full claude-opus-4-8 abc-123)
assert_contains "unreviewed clause present in mode full" "or none. $unrev" "$ctx"
ctx=$(STUB_UNREVIEWED=10 policy_ctx off claude-opus-4-8 abc-123)
assert_not_contains "unreviewed clause absent in mode off" "nobody has reviewed" "$ctx"
ctx=$(STUB_UNREVIEWED=lots policy_ctx on claude-opus-4-8 abc-123)
assert_not_contains "unreviewed clause treats a non-number as 0" "nobody has reviewed" "$ctx"
ctx=$(STUB_UNREVIEWED=12 STUB_UNREVIEWED_FAIL=1 policy_ctx on claude-opus-4-8 abc-123)
assert_not_contains "unreviewed clause treats an error as 0" "nobody has reviewed" "$ctx"
mv "$esb/scripts/log-failure.sh" "$esb/log-failure.sh.off"
out=$(STUB_UNREVIEWED=12 policy_out on claude-opus-4-8 abc-123)
assert_valid_json "policy without log-failure.sh emits valid JSON" "$out"
assert_not_contains "unreviewed clause treats a missing script as 0" "nobody has reviewed" "$out"
mv "$esb/log-failure.sh.off" "$esb/scripts/log-failure.sh"

# --eval-text prints the same block as plain text, for every mode, and does not read stdin.
for mode in off on full; do
  blk=$(eval_block "$(STUB_UNREVIEWED=11 policy_ctx "$mode" claude-opus-4-8 abc-123)")
  txt=$(STUB_UNREVIEWED=11 MUXER_EVAL="$mode" PATH="$WITH" "$ESB" --eval-text --session abc-123 </dev/null)
  assert_eq "eval-text $mode equals the block in the policy" "$blk" "$txt"
  if printf '%s' "$txt" | jq -e . >/dev/null 2>&1; then _bad "eval-text $mode is plain text" "not JSON" "$txt"; else _ok "eval-text $mode is plain text"; fi
done
blk=$(eval_block "$(policy_ctx on claude-opus-4-8)")
txt=$(MUXER_EVAL=on PATH="$WITH" "$ESB" --eval-text --always </dev/null)
assert_eq "eval-text --always equals the block for a session with no id" "$blk" "$txt"
# With neon listed, the WHO CHECKS line names doc prose in the policy and in --eval-text alike.
printf -- '---\nname: neon\ndescription: stub\n---\n' > "$esb/agents/neon.md"
blk=$(eval_block "$(policy_ctx on claude-opus-4-8 abc-123)")
txt=$(MUXER_EVAL=on PATH="$WITH" "$ESB" --eval-text --session abc-123 </dev/null)
assert_eq "eval-text with neon equals the block in the policy" "$blk" "$txt"
assert_contains "eval-text with neon names doc prose under WHO CHECKS" "doc prose" "$(printf '%s\n' "$txt" | grep '^- Product copy')"
rm -f "$esb/agents/neon.md"
printf 'left on stdin\n' > "$esb/stdin.txt"
out=$({ MUXER_EVAL=on PATH="$WITH" "$ESB" --eval-text --session abc-123 >/dev/null; echo "rc=$?"; cat; } < "$esb/stdin.txt")
assert_eq "eval-text exits 0 and leaves stdin unread" "rc=0
left on stdin" "$out"
out=$(MUXER_EVAL=full PATH="$WITHOUT" "$ESB" --eval-text --session abc-123 </dev/null | head -1)
assert_contains "eval-text follows the effective mode" "EVAL (mode: on, source: env)." "$out"

# A broken eval-mode.sh means mode on from the default source.
mv "$esb/scripts/eval-mode.sh" "$esb/eval-mode.sh.real"
printf '#!/bin/sh\necho "eval: sideways (source: env)"\n' > "$esb/scripts/eval-mode.sh"
ctx=$(policy_ctx off claude-opus-4-8 abc-123)
assert_contains "unexpected eval-mode output means on, default" "EVAL (mode: on, source: default)." "$ctx"
printf '#!/bin/sh\necho "eval: off (source: env)"\nexit 1\n' > "$esb/scripts/eval-mode.sh"
ctx=$(policy_ctx off claude-opus-4-8 abc-123)
assert_contains "failing eval-mode.sh means on, default" "EVAL (mode: on, source: default)." "$ctx"
rm -f "$esb/scripts/eval-mode.sh"
out=$(policy_out off claude-opus-4-8 abc-123)
assert_valid_json "missing eval-mode.sh still emits valid JSON" "$out"
assert_contains "missing eval-mode.sh means on, default" "EVAL (mode: on, source: default)." "$out"
mv "$esb/eval-mode.sh.real" "$esb/scripts/eval-mode.sh"

# A plugin root with a space: every path in the text is wrapped in double quotes.
spaced="$esb/plugin root"
mkdir -p "$spaced/scripts" "$spaced/agents"
cp "$esb/scripts/"*.sh "$spaced/scripts/"
cp "$esb/agents/neon-consult.md" "$spaced/agents/"
ctx=$(printf '{"model":"claude-opus-4-8","session_id":"abc-123"}' | MUXER_EVAL=full PATH="$WITH" "$spaced/scripts/session-policy.sh" | jq -r '.hookSpecificOutput.additionalContext')
assert_contains "eval-mode path with a space is quoted" "run: \"$spaced/scripts/eval-mode.sh\" set MODE --session abc-123" "$ctx"
assert_contains "policy path with a space is quoted" "run: \"$spaced/scripts/session-policy.sh\" --eval-text --session abc-123" "$ctx"
assert_contains "log paths with a space are quoted" "yourself: \"$spaced/scripts/log-failure.sh\" add" "$ctx"
assert_contains "taste log path with a space is quoted" "run \"$spaced/scripts/log-taste.sh\" recent" "$ctx"

# The neon-consult bullet names the SECOND MODEL exception whenever the bullet is listed.
exception="never use it in place of reviewer or arbiter. The one exception is the SECOND MODEL rule under EVAL, which applies only in eval mode full. It is not for product copy"
for mode in off on full; do
  assert_contains "neon-consult bullet names the SECOND MODEL exception in mode $mode" "$exception" "$(policy_ctx "$mode" claude-fable-5-2 abc-123)"
done
ctx=$(printf '{"model":"claude-opus-4-8","session_id":"abc-123"}' | MUXER_EVAL=on PATH="$WITHOUT" "$ESB" | jq -r '.hookSpecificOutput.additionalContext')
assert_not_contains "no SECOND MODEL exception when neon-consult is not listed" "The one exception is the SECOND MODEL rule" "$ctx"

# Product-copy bullets do not depend on the eval mode.
printf -- '---\nname: copywriter\ndescription: stub\n---\n' > "$esb/agents/copywriter.md"
assert_contains "copywriter bullet stays in mode off" "muxer:copywriter (Opus)" "$(policy_ctx off claude-opus-4-8 abc-123)"
rm -rf "$stub" "$esb"

# --- resilience ---
out=$(echo 'not json at all' | "$S"; echo "rc=$?")
assert_contains "garbage input exits 0" "rc=0" "$out"
out=$(printf '' | "$S"; echo "rc=$?")
assert_contains "empty input exits 0" "rc=0" "$out"
rm -rf "$evalstate"

finish
