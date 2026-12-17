#!/bin/bash
# Structural checks: manifests parse, hooks.json points at real executable scripts,
# agents and skills have the frontmatter the harness needs.
set -u
here=$(cd "$(dirname "$0")" && pwd)
. "$here/helpers.sh"
root=$(cd "$here/.." && pwd)

for f in .claude-plugin/plugin.json .claude-plugin/marketplace.json hooks/hooks.json; do
  if jq -e . "$root/$f" >/dev/null 2>&1; then _ok "$f parses"; else _bad "$f parses" "valid JSON" "parse error"; fi
done

assert_eq "plugin name matches marketplace entry" \
  "$(jq -r '.name' "$root/.claude-plugin/plugin.json")" \
  "$(jq -r '.plugins[0].name' "$root/.claude-plugin/marketplace.json")"

# Every hook command must resolve to an executable file under scripts/ in the repo.
while IFS= read -r cmd; do
  rel=$(printf '%s' "$cmd" | sed -e 's/^"//' -e 's/".*$//' -e 's|\${CLAUDE_PLUGIN_ROOT}/||')
  case "$rel" in
    scripts/*) ;;
    *) _bad "hook script lives under scripts/: $rel" "scripts/..." "$rel"; continue ;;
  esac
  if [ -x "$root/$rel" ]; then
    _ok "hook script exists and is executable: $rel"
  else
    _bad "hook script exists and is executable: $rel" "executable file" "missing or not chmod +x"
  fi
done < <(jq -r '.. | .command? // empty' "$root/hooks/hooks.json")

# Most subagents deliver their report through a SubagentHandback call, so both report
# hooks must also run on PreToolUse for that tool.
assert_eq "SubagentHandback PreToolUse runs check-report and log-review-fail" \
  '["check-report.sh","log-review-fail.sh"]' \
  "$(jq -c '[.hooks.PreToolUse[] | select(.matcher == "SubagentHandback") | .hooks[].command
    | sub("^.*/scripts/"; "") | sub("\"$"; "")]' "$root/hooks/hooks.json")"

# The nudges: one command each on PostToolBatch and UserPromptSubmit, and an all-agents
# SubagentStop entry that sits beside the builder and reviewer entries.
hooks_json="$root/hooks/hooks.json"
for pair in PostToolBatch:nudge-batch.sh UserPromptSubmit:nudge-prompt.sh; do
  ev=${pair%%:*} script=${pair#*:}
  assert_eq "$ev has exactly one command" "1" \
    "$(jq '[.hooks.'"$ev"'[]?.hooks[]?.command] | length' "$hooks_json")"
  assert_eq "$ev command ends with scripts/$script\"" "1" \
    "$(jq --arg s "scripts/$script\"" '[.hooks.'"$ev"'[]?.hooks[]?.command | select(endswith($s))] | length' "$hooks_json")"
  assert_eq "$ev timeout is 5 seconds" "5" \
    "$(jq '.hooks.'"$ev"'[0].hooks[0].timeout' "$hooks_json")"
done
assert_eq "SubagentStop has an all-agents entry running nudge-agent-size.sh" "1" \
  "$(jq '[.hooks.SubagentStop[] | select((.matcher // "") == "" or .matcher == "*") | .hooks[]
    | select(.command | endswith("scripts/nudge-agent-size.sh\""))] | length' "$hooks_json")"
assert_eq "nudge-agent-size.sh timeout is 15 seconds" "15" \
  "$(jq '[.hooks.SubagentStop[].hooks[] | select(.command | endswith("scripts/nudge-agent-size.sh\"")) | .timeout][0]' "$hooks_json")"
assert_eq "SubagentStop builder entry unchanged" \
  '["\"${CLAUDE_PLUGIN_ROOT}/scripts/check-report.sh\""]' \
  "$(jq -c '[.hooks.SubagentStop[] | select(.matcher == "^muxer:builder$") | .hooks[].command]' "$hooks_json")"
assert_eq "SubagentStop reviewer entry unchanged" \
  '["\"${CLAUDE_PLUGIN_ROOT}/scripts/log-review-fail.sh\""]' \
  "$(jq -c '[.hooks.SubagentStop[] | select(.matcher == "^muxer:reviewer$") | .hooks[].command]' "$hooks_json")"

# The status line is enabled by the user in their own settings, never by the plugin's hooks.
if [ -x "$root/scripts/statusline.sh" ]; then _ok "statusline.sh exists and is executable"; else _bad "statusline.sh exists and is executable" "executable file" "missing or not chmod +x"; fi
assert_not_contains "hooks.json does not name statusline.sh" "statusline.sh" "$(cat "$hooks_json")"
for f in scripts/nudge-lib.sh scripts/prices.jq; do
  if [ -f "$root/$f" ]; then _ok "$f exists"; else _bad "$f exists" "a file" "missing"; fi
done

# Agents and skills need name + description frontmatter to register.
# Parked agents under disabled/agents/ are checked too, so they still register when moved back.
for f in "$root"/agents/*.md "$root"/disabled/agents/*.md "$root"/skills/*/SKILL.md; do
  [ -e "$f" ] || continue
  rel=${f#"$root"/}
  if head -20 "$f" | grep -q '^name:' && head -20 "$f" | grep -q '^description:'; then
    _ok "$rel has name+description frontmatter"
  else
    _bad "$rel has name+description frontmatter" "name: and description:" "missing"
  fi
done

# Product copy is written at Opus tier, never below.
assert_eq "copywriter is pinned to opus" "opus" "$(sed -n 's/^model: *//p' "$root/agents/copywriter.md" | head -1)"
assert_eq "neon's fact checker is pinned to opus" "opus" "$(sed -n 's/^model: *//p' "$root/agents/neon.md" | head -1)"
assert_eq "neon-consult's claim checker is pinned to opus" "opus" "$(sed -n 's/^model: *//p' "$root/agents/neon-consult.md" | head -1)"
# The neon-consult wrapper never edits project files; only Neon does, through agy.
# A missing tools: line would inherit every tool, Edit included, so it must be present.
if grep -q '^tools:' "$root/agents/neon-consult.md"; then _ok "neon-consult declares its tools"; else _bad "neon-consult declares its tools" "a tools: line" "missing"; fi
assert_not_contains "neon-consult has no Edit tool" "Edit" "$(sed -n 's/^tools: *//p' "$root/agents/neon-consult.md" | head -1)"

# Full harness validation when the claude CLI is around; skipped cleanly otherwise.
if command -v claude >/dev/null 2>&1; then
  if claude plugin validate "$root" >/dev/null 2>&1; then
    _ok "claude plugin validate passes"
  else
    _bad "claude plugin validate passes" "exit 0" "nonzero (run: claude plugin validate $root)"
  fi
else
  echo "  skip  claude CLI not on PATH; skipping harness validation"
fi

finish
