#!/bin/bash
# check-prompts.sh: each rule flags its fixture on the right line, near misses stay
# clean, .sh comments are skipped, and the exit codes, allow file, --print-allow round
# trip and stdin input behave as documented. The last check runs the default set
# against the committed allow file.
set -u
here=$(cd "$(dirname "$0")" && pwd)
. "$here/helpers.sh"
S="$here/../scripts/check-prompts.sh"
root=$(cd "$here/.." && pwd -P)

tmp=$(mktemp -d "${TMPDIR:-/tmp}/muxer-prompts-test.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

lint() { /bin/bash "$S" "$@"; }
TAB=$(printf '\t')

# --- each rule flags its fixture, with the rule id and line number ---
F="$tmp/flagged.md"
cat > "$F" <<'EOF'
IMPORTANT: use tabs
You MUST run it
be extra careful on every ticket
Double-check your work.
verifies its own work before reporting
Think step by step before answering.
<brainstorm>
Review the diff after each edit.
Always delegate file reads to scout.
Never read large files or logs in the main loop when scout can condense them.
Follow these steps in order.
Stay under ~300 words unless asked.
Cap quoted output at roughly 30 lines.
--print-timeout 600s
EOF
out=$(lint --no-allow --quiet "$F")
n=0
for rule in booster booster booster verification-ritual verification-ritual \
  reasoning-scaffold reasoning-scaffold intermediate-review mandatory-delegation \
  mandatory-delegation fixed-process fixed-budget fixed-budget time-limit; do
  n=$((n + 1))
  assert_contains "line $n flags $rule" "$F:$n: $rule: " "$out"
done
assert_eq "one finding per fixture line" "14" "$(printf '%s\n' "$out" | grep -c "^$F:")"
assert_contains "finding quotes the matched text" "$F:1: booster: \"IMPORTANT\"" "$out"
assert_contains "time-limit quotes keyword and duration" "$F:14: time-limit: \"timeout 600s\"" "$out"

# --- near misses are not flagged ---
C="$tmp/clean.md"
cat > "$C" <<'EOF'
TASTE-CRITICAL WORK
this is important and you must never skip it
MUST_FOO=1
Run the tests and report the exit code.
Never route to it on your own.
It returned a TIMEOUT verdict.
EOF
assert_silent "near misses give no findings" "$(lint --no-allow --quiet "$C")"

# --- .sh comments are skipped, the same text elsewhere is not ---
SH="$tmp/hook.sh"
printf '# IMPORTANT: comment\nIMPORTANT: comment\n' > "$SH"
out=$(lint --no-allow --quiet "$SH")
assert_not_contains "comment line in .sh is skipped" "$SH:1:" "$out"
assert_contains "non-comment line in .sh is flagged" "$SH:2: booster: \"IMPORTANT\"" "$out"
MD="$tmp/heading.md"
printf '# IMPORTANT: comment\n' > "$MD"
assert_contains "a # line in markdown is scanned" "$MD:1: booster:" "$(lint --no-allow --quiet "$MD")"

# --- capitalised NOT ---
assert_eq "Do NOT in mixed case is a booster" '<stdin>:1: booster: "Do NOT"' \
  "$(printf 'Do NOT pass your own diagnosis.\n' | lint --no-allow --quiet -)"
assert_not_contains "NOT RUN is a verdict label, not a booster" "booster:" \
  "$(printf 'the line, then PASS, FAIL or NOT RUN\n' | lint --no-allow --quiet -)"

# --- one line, two rules ---
out=$(printf 'IMPORTANT: Double-check your work.\n' | lint --no-allow --quiet -)
assert_eq "a line that trips 2 rules gives 2 findings" \
  "<stdin>:1: booster: \"IMPORTANT\"
<stdin>:1: verification-ritual: \"Double-check\"" "$out"

# --- exit codes and report ---
out=$(lint --no-allow "$F" >/dev/null; echo "rc=$?")
assert_eq "report mode exits 0 with findings" "rc=0" "$out"
out=$(lint --no-allow --strict "$F" >/dev/null; echo "rc=$?")
assert_eq "--strict exits 1 with findings" "rc=1" "$out"
out=$(lint --no-allow --strict "$C"; echo "rc=$?")
assert_eq "--strict exits 0 on a clean file" \
  "check-prompts: 0 findings, 1 file scanned, 0 allowed, 0 stale allow entries
rc=0" "$out"
out=$(printf 'IMPORTANT: x\nDouble-check your work.\n' | lint --no-allow -)
assert_contains "report prints the booster hint" \
  'booster: Capitals and "be extra careful" wording are an uncalibrated effort signal.' "$out"
assert_contains "report prints the summary" \
  "check-prompts: 2 findings (booster 1, verification-ritual 1), 1 file scanned, 0 allowed, 0 stale allow entries" "$out"
assert_not_contains "hints only for rules that fired" "time-limit:" "$out"
out=$(lint --bogus 2>/dev/null; echo "rc=$?")
assert_eq "unknown option exits 2" "rc=2" "$out"
out=$(lint --no-allow "$tmp/missing.md" 2>/dev/null; echo "rc=$?")
assert_eq "missing file exits 2" "rc=2" "$out"

# --- allow file ---
A="$tmp/allow"
printf '# header\n\nbooster\t%s\tIMPORTANT: x\tkept on purpose\n' "<stdin>" > "$A"
out=$(printf 'IMPORTANT: x\n' | lint --allow "$A" --strict -; echo "rc=$?")
assert_eq "allow entry suppresses its finding" \
  "check-prompts: 0 findings, 1 file scanned, 1 allowed, 0 stale allow entries
rc=0" "$out"
out=$(printf 'nothing here\n' | lint --allow "$A" --strict -; echo "rc=$?")
assert_contains "stale entry is reported" 'stale allow entry: <stdin>: booster: "IMPORTANT: x"' "$out"
assert_contains "stale entry fails --strict" "rc=1" "$out"
out=$(lint --allow "$A" --strict "$C" >/dev/null; echo "rc=$?")
assert_eq "entries for paths not scanned are ignored" "rc=0" "$out"
printf 'booster\tagents/scout.md\tzzz-not-in-file\tprobe\n' > "$A"
out=$(lint --allow "$A" --quiet "$root/agents/scout.md")
assert_contains "a file under the repo is reported by its repo path" \
  'stale allow entry: agents/scout.md: booster: "zzz-not-in-file"' "$out"
printf 'booster\t<stdin>\tIMPORTANT\n' > "$A"
out=$(printf 'IMPORTANT\n' | lint --allow "$A" - 2>&1; echo "rc=$?")
assert_contains "allow line with 3 fields exits 2" "rc=2" "$out"
assert_contains "malformed entry names its line" "malformed allow entry at $A:1" "$out"
printf 'booster\t<stdin>\tIMPORTANT\t\n' > "$A"
out=$(printf 'IMPORTANT\n' | lint --allow "$A" - >/dev/null 2>&1; echo "rc=$?")
assert_eq "allow line with an empty reason exits 2" "rc=2" "$out"

# --- --print-allow round trip ---
printf 'x\tIMPORTANT: a\tb\n' >> "$F"
lint --no-allow --print-allow "$F" > "$A"
assert_eq "print-allow writes one line per finding" "15" "$(grep -c . "$A")"
assert_contains "print-allow line shape" \
  "booster$TAB$F${TAB}IMPORTANT: use tabs${TAB}untriaged" "$(cat "$A")"
assert_contains "print-allow turns tabs into spaces" \
  "booster$TAB$F${TAB}IMPORTANT: a b${TAB}untriaged" "$(cat "$A")"
out=$(lint --allow "$A" --strict "$F"; echo "rc=$?")
assert_eq "print-allow output suppresses every finding" \
  "check-prompts: 0 findings, 1 file scanned, 15 allowed, 0 stale allow entries
rc=0" "$out"

# --- --rules ---
two='IMPORTANT: x\nDouble-check your work.\n'
assert_eq "--rules runs only the listed rule" '<stdin>:1: booster: "IMPORTANT"' \
  "$(printf "$two" | lint --rules booster --no-allow --quiet -)"
out=$(printf "$two" | lint --rules booster --no-allow -)
assert_contains "--rules keeps the hint of a selected rule" "booster: Capitals" "$out"
assert_not_contains "--rules drops the hint of an unselected rule" "verification-ritual:" "$out"
assert_contains "--rules limits the per-rule counts" \
  "check-prompts: 1 finding (booster 1), 1 file scanned, 0 allowed, 0 stale allow entries" "$out"
out=$(printf "$two" | lint --rules verification-ritual,booster --no-allow --strict -; echo "rc=$?")
assert_contains "--rules with 2 ids runs both" \
  "check-prompts: 2 findings (booster 1, verification-ritual 1), 1 file scanned" "$out"
assert_contains "--rules with findings fails --strict" "rc=1" "$out"
out=$(lint --rules fixed-budget,time-limit --no-allow --quiet "$F")
assert_eq "--rules on the fixture keeps only those rules" "3" "$(printf '%s\n' "$out" | grep -c "^$F:")"
assert_contains "--rules on the fixture flags time-limit" "$F:14: time-limit: " "$out"
out=$(lint --rules time-limit --no-allow --print-allow "$F")
assert_eq "--rules limits --print-allow" "time-limit$TAB$F${TAB}timeout 600s${TAB}untriaged" "$out"
out=$(printf 'x\n' | lint --rules nope - 2>&1 >/dev/null; echo "rc=$?")
assert_contains "unknown rule id exits 2" "rc=2" "$out"
assert_contains "unknown rule id is named on stderr" "unknown rule id in --rules: nope" "$out"
out=$(printf 'x\n' | lint --rules booster,nope - 2>&1 >/dev/null; echo "rc=$?")
assert_contains "an unknown id after a good one exits 2" "rc=2" "$out"
assert_contains "the unknown id after a good one is named" "--rules: nope" "$out"
out=$(printf 'x\n' | lint --rules '' - 2>&1 >/dev/null; echo "rc=$?")
assert_contains "empty --rules list exits 2" "rc=2" "$out"
out=$(printf 'x\n' | lint --rules 'booster,,time-limit' - >/dev/null 2>&1; echo "rc=$?")
assert_eq "empty id inside --rules exits 2" "rc=2" "$out"
out=$(printf 'x\n' | lint --rules 'booster,' - >/dev/null 2>&1; echo "rc=$?")
assert_eq "trailing comma in --rules exits 2" "rc=2" "$out"
out=$(lint --rules >/dev/null 2>&1; echo "rc=$?")
assert_eq "--rules without a list exits 2" "rc=2" "$out"
printf 'verification-ritual\t<stdin>\tDouble-check\tkept\n' > "$A"
out=$(printf 'IMPORTANT: x\n' | lint --rules booster --allow "$A" --quiet -)
assert_eq "allow entry for a rule that is off is not stale" '<stdin>:1: booster: "IMPORTANT"' "$out"
out=$(printf 'IMPORTANT: x\n' | lint --allow "$A" --quiet -)
assert_contains "the same entry is stale with every rule on" \
  'stale allow entry: <stdin>: verification-ritual: "Double-check"' "$out"

# --- --project ---
P="$tmp/proj"
mkdir -p "$P/.claude/agents" "$P/.claude/commands" "$P/.claude/skills/x" "$P/.claude/skills/y" \
  "$P/docs" "$P/sub"
printf 'You MUST think step by step.\n' > "$P/CLAUDE.md"
printf 'IMPORTANT: local\n' > "$P/CLAUDE.local.md"
printf 'IMPORTANT: dot claude\n' > "$P/.claude/CLAUDE.md"
printf 'IMPORTANT: agent\n' > "$P/.claude/agents/a.md"
printf 'IMPORTANT: command\n' > "$P/.claude/commands/c.md"
printf 'Double-check your work.\n' > "$P/.claude/skills/x/SKILL.md"
printf 'IMPORTANT: not a skill file\n' > "$P/.claude/skills/y/notes.md"
printf 'IMPORTANT: docs\n' > "$P/docs/guide.md"
printf 'IMPORTANT: nested\n' > "$P/sub/CLAUDE.md"
printf 'IMPORTANT: other\n' > "$P/README.md"
out=$(lint --project "$P" --quiet)
assert_eq "--project scans the instruction files by project path" \
  'CLAUDE.md:1: booster: "MUST"
CLAUDE.md:1: reasoning-scaffold: "think step by step"
CLAUDE.local.md:1: booster: "IMPORTANT"
.claude/CLAUDE.md:1: booster: "IMPORTANT"
.claude/agents/a.md:1: booster: "IMPORTANT"
.claude/commands/c.md:1: booster: "IMPORTANT"
.claude/skills/x/SKILL.md:1: verification-ritual: "Double-check"' "$out"
out=$(lint --project "$P")
assert_contains "--project counts its 6 files" "7 findings (booster 5, verification-ritual 1, reasoning-scaffold 1), 6 files scanned" "$out"
assert_not_contains "--project skips the repo's own files" "agents/scout.md" "$out"
out=$(cd "$tmp" && lint --project proj --quiet)
assert_contains "--project takes a relative DIR" ".claude/skills/x/SKILL.md:1: verification-ritual:" "$out"
printf '# project allow\nverification-ritual\t.claude/skills/x/SKILL.md\tDouble-check your work.\treviewed\n' \
  > "$P/.claude/prompt-lint.allow"
out=$(lint --project "$P" --quiet)
assert_not_contains "--project reads DIR/.claude/prompt-lint.allow" "SKILL.md" "$out"
assert_contains "the project allow file leaves other findings" 'CLAUDE.md:1: booster: "MUST"' "$out"
assert_contains "--project summary counts the allowed finding" "6 files scanned, 1 allowed, 0 stale" \
  "$(lint --project "$P")"
assert_contains "--no-allow overrides the project allow file" \
  ".claude/skills/x/SKILL.md:1: verification-ritual:" "$(lint --project "$P" --no-allow --quiet)"
printf 'booster\tCLAUDE.md\tYou MUST\treviewed\n' > "$A"
out=$(lint --project "$P" --allow "$A" --quiet)
assert_not_contains "--allow replaces the project allow file" 'CLAUDE.md:1: booster: "MUST"' "$out"
assert_contains "--allow does not also read the project allow file" ".claude/skills/x/SKILL.md:1:" "$out"
printf 'IMPORTANT: x\n' > "$P/.claude/skills/x/SKILL.md"
out=$(lint --project "$P" --strict >/dev/null; echo "rc=$?")
assert_eq "a stale project allow entry fails --strict" "rc=1" "$out"
assert_contains "a stale project entry is named by project path" \
  'stale allow entry: .claude/skills/x/SKILL.md: verification-ritual: "Double-check your work."' \
  "$(lint --project "$P" --quiet)"
out=$(lint --project "$P" --rules reasoning-scaffold --strict --quiet; echo "rc=$?")
assert_eq "--project with --rules" 'CLAUDE.md:1: reasoning-scaffold: "think step by step"
rc=1' "$out"
E="$tmp/empty"
mkdir "$E"
out=$(lint --project "$E" --strict; echo "rc=$?")
assert_eq "--project with no instruction files scans 0 files and exits 0" \
  "check-prompts: 0 findings, 0 files scanned, 0 allowed, 0 stale allow entries
rc=0" "$out"
out=$(lint --project "$P" "$C" >/dev/null 2>&1; echo "rc=$?")
assert_eq "--project with a FILE exits 2" "rc=2" "$out"
out=$(printf 'x\n' | lint --project "$P" - >/dev/null 2>&1; echo "rc=$?")
assert_eq "--project with - exits 2" "rc=2" "$out"
out=$(lint --project "$C" 2>&1 >/dev/null; echo "rc=$?")
assert_contains "--project on a file exits 2" "rc=2" "$out"
assert_contains "--project on a file names it" "not a directory: $C" "$out"
out=$(lint --project "$tmp/nowhere" >/dev/null 2>&1; echo "rc=$?")
assert_eq "--project on a missing path exits 2" "rc=2" "$out"
out=$(lint --project >/dev/null 2>&1; echo "rc=$?")
assert_eq "--project without a DIR exits 2" "rc=2" "$out"

# --- committed baseline ---
out=$(lint --strict --quiet; echo "rc=$?")
assert_eq "default set passes --strict with the committed allow file" "rc=0" "$out"

finish
