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

# Every hook command must resolve to an executable file in the repo.
while IFS= read -r cmd; do
  rel=$(printf '%s' "$cmd" | sed -e 's/^"//' -e 's/".*$//' -e 's|\${CLAUDE_PLUGIN_ROOT}/||')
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
