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
unset MUXER_EVAL MUXER_REFS_CMD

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
  done
done

# Mode off: the off block and the 3 off-mode review bullets, none of the on/full text.
ctx=$(policy_ctx off claude-opus-4-8 abc-123)
assert_contains "eval off swaps in the EVAL IS OFF bullet" "- EVAL IS OFF (see EVAL below): accept completed work on the evidence in the delegate report." "$ctx"
assert_contains "eval off keeps a short taste-critical bullet" "- TASTE-CRITICAL WORK (UI, CSS, visual fidelity, theme match, game feel, audio feel): implement at Opus tier or above, never Sonnet/Haiku regardless of cost hints.
- Escalation ladder: if the user rejects a result twice at one tier" "$ctx"
assert_not_contains "eval off drops the Monitor bullet" "Monitor, do not trust" "$ctx"
assert_not_contains "eval off drops the verifier-tier bullet" "The verifier must never be a cheaper tier" "$ctx"
assert_not_contains "eval off drops the top-tier taste verification" "Verify it at the TOP tier" "$ctx"
assert_not_contains "eval off drops the fails-review escalation" "if a task fails review twice" "$ctx"
assert_not_contains "eval off has no DONE CONTRACT" "DONE CONTRACT" "$ctx"
assert_not_contains "eval off has no SECOND MODEL paragraph" "SECOND MODEL." "$ctx"
assert_contains "eval off says how to turn eval back on" "Tell the user once, at your first delegation, that eval is off" "$ctx"
assert_eq "eval off lists the EVAL block once" "1" "$(printf '%s\n' "$ctx" | grep -c 'EVAL: OFF')"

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
