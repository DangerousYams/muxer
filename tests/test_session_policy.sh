#!/bin/bash
# session-policy.sh: the injected routing policy adapts to the session model.
# On Fable the orchestrator gets the "never delegate" director's brief; on cheaper
# models it gets the common policy plus the muxer:oracle escalation bullet.
set -u
here=$(cd "$(dirname "$0")" && pwd)
. "$here/helpers.sh"
S="$here/../scripts/session-policy.sh"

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

# Shipped state: neon is paused. The agent file is parked outside agents/, so the policy
# never mentions it, even on a machine that has agy. Flip these when neon is re-enabled.
root=$(cd "$here/.." && pwd)
if [ ! -e "$root/agents/neon.md" ]; then _ok "neon agent is not registered"; else _bad "neon agent is not registered" "no agents/neon.md" "file exists"; fi
if [ -f "$root/disabled/agents/neon.md" ]; then _ok "neon agent file is kept in disabled/agents"; else _bad "neon agent file is kept in disabled/agents" "disabled/agents/neon.md" "missing"; fi
out=$(printf '{"model":"claude-fable-5","session_id":"t"}' | PATH="$stub/with:/usr/bin:/bin" "$S")
assert_valid_json "shipped policy with agy emits valid JSON" "$out"
ctx=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.additionalContext')
assert_not_contains "shipped policy omits neon while it is paused" "neon" "$ctx"
assert_not_contains "shipped policy does not mention agy while neon is paused" "agy" "$ctx"
assert_contains "shipped policy keeps the delegation contract" "DELEGATION CONTRACT" "$ctx"
assert_contains "shipped policy routes product prose to copywriter" "muxer:copywriter (Opus): ALL user-facing product prose" "$ctx"
assert_contains "copywriter bullet is inside the delegate list" "DELEGATION CONTRACT" "${ctx#*muxer:copywriter}"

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
rm -rf "$stub" "$sandbox"

# --- resilience ---
out=$(echo 'not json at all' | "$S"; echo "rc=$?")
assert_contains "garbage input exits 0" "rc=0" "$out"
out=$(printf '' | "$S"; echo "rc=$?")
assert_contains "empty input exits 0" "rc=0" "$out"

finish
