#!/bin/bash
# muxer SessionStart hook: inject the routing policy, tailored to the session model and eval mode.
# Fail-open: on any problem, emit nothing and let the session start normally.
#
# Usage:
#   session-policy.sh                                 hook: reads the hook input JSON on stdin
#   session-policy.sh --eval-text [--session ID]      print only the EVAL block, as plain text
set -u

# jq.exe on Windows ends lines with CRLF, which breaks string comparisons; -b keeps LF.
case "${OSTYPE:-}" in
  msys*|cygwin*) command -v jq >/dev/null 2>&1 && jq() { command jq -b "$@"; } ;;
esac

plugin_root=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)
[ -n "$plugin_root" ] || exit 0

# --- eval layer ---
# The effective mode comes from eval-mode.sh show. Mode off swaps the review bullets of the
# DELEGATION CONTRACT for a lighter set; every mode adds an EVAL block before COST PREVIEW.
# The texts below have no quote, backtick, dollar sign or backslash. Placeholders in double
# braces are filled by fill_eval_text.

# Session ids are letters, digits, _ and - only, the same rule as eval-mode.sh. Anything else is dropped.
valid_session() {
  case "$1" in
    ""|*[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-]*) return 1 ;;
  esac
  return 0
}

# A path with a space goes into the text in double quotes so it can be run as written.
quote_path() {
  case "$1" in
    *' '*) printf '"%s"' "$1" ;;
    *) printf '%s' "$1" ;;
  esac
}

# Replace every literal occurrence of $2 in $1 with $3. Pure bash, so & and \ in $3 stay literal.
replace_all() {
  local text="$1" pat="$2" rep="$3" out=""
  while :; do
    case "$text" in
      *"$pat"*) out="${out}${text%%"$pat"*}${rep}"; text="${text#*"$pat"}" ;;
      *) break ;;
    esac
  done
  printf '%s' "${out}${text}"
}

eval_mode_script="$plugin_root/scripts/eval-mode.sh"
log_failure_script="$plugin_root/scripts/log-failure.sh"
log_taste_script="$plugin_root/scripts/log-taste.sh"
policy_script="$plugin_root/scripts/session-policy.sh"

# muxer:neon is listed when its agent is registered (agents/neon.md exists) and the agy CLI is on
# PATH. Set here because the WHO CHECKS line in the EVAL block, which --eval-text also prints, and
# the delegate bullets below both depend on it.
neon_listed=""
if [ -f "$plugin_root/agents/neon.md" ] && command -v agy >/dev/null 2>&1; then
  neon_listed=1
fi

# Sets eval_mode and eval_source from eval-mode.sh show. Anything unexpected means on/default.
resolve_eval_mode() {
  local sid="$1" line re rc
  eval_mode="on"
  eval_source="default"
  if [ -n "$sid" ]; then
    line=$(bash "$eval_mode_script" show --session "$sid" </dev/null 2>/dev/null); rc=$?
  else
    line=$(bash "$eval_mode_script" show </dev/null 2>/dev/null); rc=$?
  fi
  [ "$rc" -eq 0 ] || return 0
  case "$line" in *$'\n'*) return 0 ;; esac
  re='^eval: (off|on|full) \(source: (env|session|saved|default)[;)]'
  if [[ $line =~ $re ]]; then
    eval_mode="${BASH_REMATCH[1]}"
    eval_source="${BASH_REMATCH[2]}"
  fi
  return 0
}

# Count of failure-log entries nobody has reviewed. A missing script, an error or a non-number is 0.
unreviewed_count() {
  local n
  [ -f "$log_failure_script" ] || { printf '0'; return 0; }
  n=$(bash "$log_failure_script" unreviewed </dev/null 2>/dev/null) || n=""
  n="${n#"${n%%[![:space:]]*}"}"
  n="${n%"${n##*[![:space:]]}"}"
  case "$n" in ""|*[!0-9]*) n=0 ;; esac
  printf '%s' "$n"
}

verify_bullets_on='- Monitor, do not trust: completed work goes through muxer:reviewer (or equivalent evidence) against the acceptance criteria before you accept it. Spot-check the crux yourself.
- The verifier must never be a cheaper tier than the builder it judges - a low-taste model cannot catch a high-taste failure.
- TASTE-CRITICAL WORK (UI, CSS, visual fidelity, theme match, game feel, audio feel): implement at Opus tier or above, never Sonnet/Haiku regardless of cost hints. Verify it at the TOP tier from actual rendered output (screenshots, recordings) - code review and headless probes cannot judge whether it looks right. Ask the capturing agent for one contact sheet per phase and send it to muxer:arbiter, so the verdict and the pixels stay out of the main loop. Open a full-size frame only for what arbiter flags or for a detail check (text rendering, alignment).
- Fix rounds: when a review or a picture check sends work back, resume the agent that made the change (SendMessage, with the defect list as file:line and what is wrong) if its peak context is under {{AGENT_K}} tokens. Start a fresh agent when it is over that, or when the fix is in different files. The reviewer is always a different agent from the builder.
- Escalation ladder: if a task fails review twice at one tier, redo it one tier up (sonnet -> opus -> fable-tier) with a fresh brief. Do not re-prompt the same model a third time. Never accept a below-bar result because escalating costs more.'

verify_bullets_off='- EVAL IS OFF (see EVAL below): accept completed work on the evidence in the delegate report. Do not send it to muxer:reviewer or muxer:arbiter unless the user asks.
- TASTE-CRITICAL WORK (UI, CSS, visual fidelity, theme match, game feel, audio feel): implement at Opus tier or above, never Sonnet/Haiku regardless of cost hints.
- Fix rounds: when the user sends work back, resume the agent that made the change (SendMessage, with the defect list as file:line and what is wrong) if its peak context is under {{AGENT_K}} tokens. Start a fresh agent when it is over that, or when the fix is in different files. If the user asks for a review, the reviewer is a different agent from the builder.
- Escalation ladder: if the user rejects a result twice at one tier, redo it one tier up (sonnet -> opus -> fable-tier) with a fresh brief. Do not re-prompt the same model a third time.'

eval_off_text='EVAL: OFF (source: {{SOURCE}}). The user turned the eval layer off. Briefs need no Done contract, there is no separate evaluator and no Neon review. This overrides any other line of this policy that tells you to verify delegate work. Builders still check their own work. Tell the user once, at your first delegation, that eval is off and that saying eval on restores it. If the user asks for a review or a taste check, run it.

CHANGING EVAL MODE. When the user says eval on, eval full, eval off or no neon (which means on), run: {{EVAL_MODE_CMD}} set MODE --session {{SESSION_ID}} with MODE as off, on or full. Use --always in place of --session {{SESSION_ID}} only when the user wants the change kept across sessions. Then run: {{POLICY_CMD}} --eval-text --session {{SESSION_ID}} and follow the text it prints in place of this section.'

# Modes on and full share everything except the mode word in the first line and the SECOND MODEL paragraph.
eval_head_rest=' Delegated work is judged against a done contract written before the work starts. Match the checking to the task: most tasks need a contract and no separate evaluator.'

eval_body_text='DONE CONTRACT. End every brief that changes files with a section headed Done contract. Each line has a type:
- run: a command and the result that counts as passing. Graded by exit code or output.
- see: something observable in the running app, a screenshot or a file, and where to look. Graded by an evaluator who runs or opens it.
- judge: a yes or no question plus the reference to compare against. Graded by muxer:arbiter, or by the user on a close call.
Name test files the delegate must not edit on a line starting Protected:. Write lines that can fail and cut any that cannot. Lookups, exploration and plain command runs carry no contract. For a file-changing brief that needs none, write Done contract: none (reason). A brief to muxer:builder with no such section is refused by a hook. For a task likely to need more than one builder round, send the contract to the evaluator first and let it object.

WHO CHECKS, by kind of task:
- Mechanical edit: run lines. Accept on the evidence in the delegate report. Check one line yourself, and the diff of any protected file.
- Logic change or bug fix: run and see lines. In the brief, name the states you know the rule must hold in (off or parked, empty input, fallback path, second run, work in flight at close, opt-out). muxer:reviewer grades each line and runs them itself.
- Interface, visuals, motion, game feel: see and judge lines with a reference. muxer:arbiter compares rendered output (TASTE BY COMPARISON below). The user decides close calls.
- Product copy{{DOC_PROSE_CLAUSE}}: the fact list in the copy brief is the contract, and the copy agent'"'"'s own check stands.
- Change to an agent prompt or to this policy: run the offline suite in the plugin repo.
The evaluator grades each line PASS, FAIL or CANNOT TELL and lists anything else it noticed as notes. A note marked SERIOUS (the work would break for a user) fails the review even when every line passes. Other notes do not fail the task: you decide whether a note is a defect or a new contract line. An edit to a protected file fails its line unless the brief allowed it. One evaluator pass per round. No repeat reviews at one tier, no panels of reviewers, no scores out of 10.

TASTE BY COMPARISON. Do not ask for a verdict on one render when something exists to compare it with. Give muxer:arbiter two images and the judge line. It answers A, B or TOO CLOSE, and the brief must name all three as allowed answers. Reference, in order of preference: one the user gave, one from the reference library{{REFS_CLAUSE}}, the last accepted version, a second candidate build. TOO CLOSE goes to the user with both images side by side. When the user accepts or rejects visual work, record it: {{LOG_TASTE_CMD}} add --verdict accept|reject --image PATH --ref REF --reason TEXT. Before briefing arbiter, run {{LOG_TASTE_CMD}} recent and paste the lines it prints into the brief as calibration. Game feel and audio stay with the user. Balance targets with numbers go in run lines.

FAILURE LOG. A reviewer FAIL is logged by a hook. Log the other cases yourself: {{LOG_FAILURE_CMD}} add --source S --kind K --what TEXT --line TEXT. S is user-correction (the user corrected work you had accepted), redo (a task had to be done again) or review-note (a note outside the contract turned out to be a real defect). K is mechanical, logic, visual, copy, policy or other. --line is the contract line that should have caught it, or none.{{UNREVIEWED_CLAUSE}}'

eval_second_on='SECOND MODEL. Neon second review is off in this mode. The user turns it on by saying eval full.'

eval_second_full='SECOND MODEL. For high-stakes work, run muxer:neon-consult as a second reviewer in the same message as muxer:reviewer: read access, the same task brief and Done contract, and nothing about what the Claude reviewer found. High-stakes means logic that touches money, user data, save files, auth or a release build, a plan or architecture decision that several later tasks depend on, and anything the user flags. Findings its checker tags CONFIRMED go to the builder as defects, the same as reviewer findings. UNCONFIRMED and WRONG findings are listed for the user at the end and not acted on. A Neon run takes 5 to 15 minutes, so never add it to a small task. Sound and motion: Neon hears audio files directly and sees video at about 1 frame per second (checked 2026-12-07). A judge line about sound may go to muxer:neon-consult with the audio files and a reference. For motion, send a frame strip or a contact sheet, never the video file. The user still decides close calls on feel. If neon-consult reports Neon unavailable (no credits, agy missing, a denied permission), tell the user once, run {{EVAL_MODE_CMD}} set on --session {{SESSION_ID}}, and carry on with the Claude evaluators.'

eval_changing_on='CHANGING EVAL MODE. When the user says eval off, eval on, eval full or no neon (which means on), run: {{EVAL_MODE_CMD}} set MODE --session {{SESSION_ID}} with MODE as off, on or full. Use --always in place of --session {{SESSION_ID}} only when the user wants the change kept across sessions. Then run: {{POLICY_CMD}} --eval-text --session {{SESSION_ID}} and follow the text it prints in place of this section. A request to skip eval for one task needs no command: write Done contract: none (user asked to skip) in that brief and accept the work on the delegate report.'

# The EVAL block for one mode with every placeholder filled. Args: mode source session_id.
fill_eval_text() {
  local mode="$1" source="$2" sid="$3" text refs_clause="" unreviewed_clause="" doc_prose_clause="" n
  case "$mode" in
    off)
      text="$eval_off_text" ;;
    full)
      text="EVAL (mode: full, source: {{SOURCE}}).${eval_head_rest}

${eval_body_text}

${eval_second_full}

${eval_changing_on}" ;;
    *)
      text="EVAL (mode: on, source: {{SOURCE}}).${eval_head_rest}

${eval_body_text}

${eval_second_on}

${eval_changing_on}" ;;
  esac

  if [ "$mode" != "off" ]; then
    if [ -n "${MUXER_REFS_CMD:-}" ] && [ -f "$MUXER_REFS_CMD" ] && [ -x "$MUXER_REFS_CMD" ]; then
      refs_clause=" (run: $(quote_path "$MUXER_REFS_CMD") find QUERY --kind KIND --limit 3, which prints image paths and the reason each was saved)"
    else
      refs_clause=" when one is configured"
    fi
    n=$(unreviewed_count)
    if [ "$n" -ge 10 ] 2>/dev/null; then
      unreviewed_clause=" The log has $n entries nobody has reviewed. Tell the user once this session and offer /mux failures."
    fi
    [ -n "$neon_listed" ] && doc_prose_clause=" and doc prose (READMEs, docs pages) written by muxer:neon"
  fi

  if [ -n "$sid" ]; then
    text=$(replace_all "$text" "{{SESSION_ID}}" "$sid")
  else
    # Without a session id the commands already use --always, so the sentence about it changes too.
    text=$(replace_all "$text" "Use --always in place of --session {{SESSION_ID}} only when the user wants the change kept across sessions." "With --always the change is kept across sessions.")
    text=$(replace_all "$text" "--session {{SESSION_ID}}" "--always")
  fi
  text=$(replace_all "$text" "{{SOURCE}}" "$source")
  text=$(replace_all "$text" "{{REFS_CLAUSE}}" "$refs_clause")
  text=$(replace_all "$text" "{{UNREVIEWED_CLAUSE}}" "$unreviewed_clause")
  text=$(replace_all "$text" "{{DOC_PROSE_CLAUSE}}" "$doc_prose_clause")
  text=$(replace_all "$text" "{{EVAL_MODE_CMD}}" "$(quote_path "$eval_mode_script")")
  text=$(replace_all "$text" "{{POLICY_CMD}}" "$(quote_path "$policy_script")")
  text=$(replace_all "$text" "{{LOG_FAILURE_CMD}}" "$(quote_path "$log_failure_script")")
  text=$(replace_all "$text" "{{LOG_TASTE_CMD}}" "$(quote_path "$log_taste_script")")
  printf '%s' "$text"
}

# --eval-text: print the EVAL block for the effective mode and stop. Does not read stdin.
# --always is accepted and means no session, so the commands the text prints run as written.
if [ "${1:-}" = "--eval-text" ]; then
  shift
  sid=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --session) sid="${2:-}"; [ $# -ge 2 ] && shift 2 || shift ;;
      *) shift ;;
    esac
  done
  valid_session "$sid" || sid=""
  resolve_eval_mode "$sid"
  printf '%s\n' "$(fill_eval_text "$eval_mode" "$eval_source" "$sid")"
  exit 0
fi

command -v jq >/dev/null 2>&1 || exit 0
input=$(cat 2>/dev/null || true)
# One jq pass, one field per line: the model and the session id. Newlines inside a field become
# spaces so the lines stay aligned; invalid input leaves both empty.
fields=$(printf '%s' "$input" | jq -r '
  (.model // "" | tostring),
  (.session_id // "" | tostring)
  | gsub("\n"; " ")' 2>/dev/null || true)
{ IFS= read -r model; IFS= read -r session_id; } <<EOF
$fields
EOF
valid_session "$session_id" || session_id=""

# The agent size named in the policy comes from the threshold the agent size nudge reads, written
# the way nudge_k in nudge-lib.sh writes it (200000 gives 200k). A value that is not a whole number
# above 0, or has more than 15 digits, falls back to the hook default.
size_k() { # VALUE DEFAULT
  local n="$2"
  case "${1:-}" in
    ''|*[!0-9]*) ;;
    *) [ "${#1}" -le 15 ] && [ "$((10#$1))" -gt 0 ] && n=$((10#$1)) ;;
  esac
  printf '%sk' $(( (n + 500) / 1000 ))
}
agent_k=$(size_k "${MUXER_AGENT_WARN_TOKENS:-}" 200000)

resolve_eval_mode "$session_id"
eval_text=$(fill_eval_text "$eval_mode" "$eval_source" "$session_id")
case "$eval_text" in *"{{"*|"") exit 0 ;; esac
if [ "$eval_mode" = "off" ]; then
  verify_bullets="$verify_bullets_off"
  task_check="acceptance criteria"
else
  verify_bullets="$verify_bullets_on"
  task_check="Done contract"
fi
verify_bullets=$(replace_all "$verify_bullets" "{{AGENT_K}}" "$agent_k")

# Product copy has two possible delegates and at most one is listed. muxer:neon gets the bullet when
# neon_listed is set (above). Otherwise muxer:copywriter (Opus with built-in plain-English rules) gets
# it when agents/copywriter.md exists. Moving neon.md out of agents/ (to disabled/agents/, as v0.7.4
# through v0.8.1 did) parks the neon route without a code change.
# New or rewritten README and docs prose follows neon: with neon listed it goes to neon and writer keeps
# mechanical doc edits; without neon, writer keeps READMEs and copywriter does not take doc prose.
copywriter_line=""
neon_line=""
writer_line='- muxer:writer (Sonnet): READMEs, comments, commit messages, boilerplate, config, mechanical low-risk edits only. Never UI, CSS, product copy, specs, decks, pitches, submissions, or anything the user will see and judge aesthetically.'
if [ -n "$neon_listed" ]; then
  writer_line='- muxer:writer (Sonnet): comments, commit messages, boilerplate, config, mechanical low-risk edits, and mechanical edits to READMEs and docs (a changed number, a renamed flag, a table row, a code sample) where no sentence is written or reworded. New or rewritten README and docs prose goes to muxer:neon. Never UI, CSS, product copy, specs, decks, pitches, submissions, or anything the user will see and judge aesthetically.'
  neon_line="
- muxer:neon (Gemini Neon through the agy CLI, fact-checked by Opus): ALL user-facing product prose - web page copy, app and game UI strings, microcopy, error and empty states, onboarding, store pages, announcements - and all specs, decks, pitches and submissions (grant, award, store and similar applications). Treat every one of those documents as customer-facing copy, whoever the reader is. It also writes new or rewritten prose in READMEs and docs pages: a new section, a rewritten paragraph, a new docs page. It outranks writer for anything a user reads in the shipped product, for every such document and for new or rewritten doc prose; writer keeps comments, commit messages, config and mechanical doc edits (a changed number, a renamed flag, a table row, a code sample), and an edit is mechanical only when no sentence is written or reworded. Do not write these documents in the main loop either: you decide the structure, the section list and the fact list, and the copy delegate writes the words. For a document, the strings are its sections and slide texts: give each one a key, its job, a length limit and the facts it may state. For doc prose, the strings are sections and paragraphs, each with a key, the file and place it goes and the facts it may state; list every literal that must stay exact (commands, paths, names, numbers, code samples), and send a corrected fact back to neon when one turns out wrong. Neon returns Markdown blocks and edits no doc file. Place each block with every word unchanged: in a Markdown file as returned, by you or through muxer:writer as a mechanical edit; in an HTML page through muxer:builder, which turns the Markdown marks (headings, lists, backticked code, table rows) into the page's own markup and changes no word. Decide the list of strings yourself first, then brief neon with the surface each string sits on, per-string limits, every fact the copy may state, placeholders, and a voice sample only when the user has supplied one. Do not describe a tone of your own. It returns a keyed copy map: get that map BEFORE builder implements the surface, and hand builder the strings verbatim. The voice is Neon's by the user's choice, so no Claude model judges or edits the wording: not the checker, not builder, not reviewer or arbiter, not you. The taste-critical verification rule below does not apply to Neon copy. The Opus checker only verifies facts, limits, and placeholders against your brief, which is why the brief must list the facts in full. A string that states something false or breaks a limit goes back through neon with the reason; only the user rejects or rewrites copy on taste. A batch that includes hero copy (headlines, taglines, store-page leads) runs on Neon xhigh and can take 5 to 10 minutes, so send hero strings and UI strings as separate neon tasks in one message. Neon tokens bill to the Google account; the Opus checker bills as an Opus subagent. If neon reports agy or the Neon model unavailable, tell the user; do not fall back to Claude-written copy on your own."
elif [ -n "$plugin_root" ] && [ -f "$plugin_root/agents/copywriter.md" ]; then
  copywriter_line="
- muxer:copywriter (Opus): ALL user-facing product prose - web page copy, app and game UI strings, microcopy, error and empty states, onboarding, store pages, announcements - and all specs, decks, pitches and submissions (grant, award, store and similar applications). Treat every one of those documents as customer-facing copy, whoever the reader is. It outranks writer for anything a user reads in the shipped product and for every such document; writer keeps READMEs, comments, commit messages and config. Do not write these documents in the main loop either: you decide the structure, the section list and the fact list, and the copy delegate writes the words. For a document, the strings are its sections and slide texts: give each one a key, its job, a length limit and the facts it may state. It writes plain, human English from a rule set built into its prompt and states only the facts you give it. Decide the list of strings yourself first, then brief it with the surface each string appears on, per-string limits, every fact the copy may state, placeholders, and a voice sample or style rules only when the user has supplied them. Do not describe a tone of your own. It returns a keyed copy map: get that map BEFORE builder implements the surface, and hand builder the strings verbatim. A key it marks BLOCKED needs a fact from the user; nobody invents that fact to fill the gap."
fi

# On-demand Neon work other than product copy. Gated on its own agent file and agy, independent of the
# product-copy choice above; listed right after that bullet. The text has no backtick, backslash or
# double quote and no $ other than consult_doc_clause, so a double-quoted string carries its single
# quotes and double hyphens as written. With neon listed, README and docs prose has its own route too,
# and consult_doc_clause says so.
neon_consult_line=""
consult_doc_clause=""
[ -n "$neon_listed" ] && consult_doc_clause=" Nor is it for README and docs page prose, which goes to muxer:neon."
if [ -n "$plugin_root" ] && [ -f "$plugin_root/agents/neon-consult.md" ] && command -v agy >/dev/null 2>&1; then
  neon_consult_line="
- muxer:neon-consult (Gemini Neon at xhigh through the agy CLI, claims checked by Opus): ON DEMAND ONLY. Use it when the user names Neon for work other than product copy - 'have Neon review my UI', 'have Neon do a tuning pass on the economy', a second opinion on a plan, a written report or analysis, a fix. Never route to it on your own and never use it in place of reviewer or arbiter. The one exception is the SECOND MODEL rule under EVAL, which applies only in eval mode full. It is not for product copy, which keeps its own route above.${consult_doc_clause} Before you call it, set Neon up to succeed, because a failed xhigh run costs 5 to 15 minutes. Decide the access level: read for reviews and second opinions, edit only when the user asked for a change or a written file, and then name the paths it may change. Give the project root and the paths in scope. Make the inputs real: start the app (muxer:runner) and pass the URL, or capture screenshots (muxer:pilot) and pass the file paths, and pass the commands for tests, builds and screenshots that you have confirmed work on this machine. Neon can run commands and open image files, so visual work is judged from pixels, never from code alone. Write a context section with every project fact and goal Neon needs: what the project is, how it is laid out, how to run it, the design intent, target numbers for a tuning pass, constraints, what the user cares about most. Pass the user's request in their words and say what done looks like. Do NOT pass your own diagnosis, suspected causes or preferred answer: a second model is only useful if it has not seen yours. Add 'permissions: skip' to the brief only when the user has approved --dangerously-skip-permissions for Neon, in this session or in their own standing instructions; never on your own. It returns Neon's findings in Neon's words, each tagged CONFIRMED, UNCONFIRMED or WRONG by the Opus checker, with none dropped. The report also lists the files that changed and any process Neon may have left running; pass those on to the user. Show the user every finding with its tag. Do not filter, re-rank or reword them, and do not act on them until the user says which to take up. After an edit pass Neon's changes sit uncommitted in the working tree: have muxer:reviewer check that diff before you call the job done. Neon tokens bill to the Google account; the Opus wrapper bills as an Opus subagent. If it reports agy or the Neon model unavailable, or a permission that agy denied, tell the user; do not redo the job with a Claude model on your own."
fi

common_policy='MUXER ROUTING POLICY (plugin: muxer). PRIME RULE: quality is the constraint, cost is optimized within it. Route each task to the cheapest model that can do it TO FULL QUALITY - and when unsure which tier suffices, route UP a tier. Substandard delegate output defeats the purpose: rework costs more than the tokens saved. Savings come from routing genuinely simple work down, never from stretching cheap models past their reliability.

Delegates:
- muxer:scout (Haiku): ALL exploration, file-finding, reading and summarizing logs/docs/code. Never read large files or logs in the main loop when scout can condense them. 3 or more related lookups go in one scout brief, not one by one in the main loop.
- muxer:runner (Haiku): fire builds, test suites, dev servers, and other commands; returns a condensed verdict plus the error lines that matter. Never run builds or read raw command output in the main loop when runner can condense them; failures needing diagnosis go to builder afterwards.
- muxer:builder (Opus): default for implementing and debugging code.
'"${writer_line}"'
- muxer:pilot (Sonnet): drive the browser or app through an interaction script and capture screenshots/GIFs to files. Keeps page dumps and pixels out of the main loop; reports artifact paths and facts, never taste verdicts - judge its captures via muxer:arbiter. Needs browser tools in the session (Claude in Chrome extension or another browser MCP); without them it stops and reports.
- muxer:researcher (Sonnet): web research - search, fetch, synthesize with named sources. Prefer over general-purpose for research: a cheaper tier (the model guard caps general-purpose at Opus) with a tighter sourcing contract.
- muxer:reviewer (Opus): verify completed subagent work instead of re-reading diffs in the main loop.
- muxer:arbiter (Fable at LOW reasoning effort): quick top-tier verdicts - taste checks on screenshots/rendered output, design and naming calls, plan sanity checks, resolving a reviewer ESCALATE. Fable judgment without deep-reasoning token burn; on judgment-shaped questions it beats Opus at comparable cost. Every token still costs the Fable rate and its input rate is 2x Opus, so hand it a condensed question, never bulk files.
- muxer:codex / muxer:gemini: external CLIs (OpenAI Codex, Google Gemini) - delegated work costs zero Anthropic tokens. Bulk parallel work or second opinions.'"${neon_line}${copywriter_line}${neon_consult_line}"'

DELEGATION CONTRACT (violating this is how delegation fails):
- Never hand off big meaty tasks. A delegated task is one outcome with its own '"${task_check}"' and aims under '"${agent_k}"' tokens of agent context. Steps that share the same files and the same running app stay in one task (a code change and the browser walk that proves it); unrelated outcomes become separate tasks. Give explicit acceptance criteria stating how good the result must be. Never delegate ambiguity: resolve design decisions yourself first, or the delegate will resolve them wrong.
- Briefs must be self-contained: conventions to follow, decisions already made, an exemplar to imitate when one exists. Orchestrator tokens spent on decomposition, briefs, and judging reports are the high-leverage spend. Savings come from not typing and not reading, never from not thinking.
- For repetitive multi-part work (ports, migrations, wide refactors): build ONE exemplar first at the strongest suitable tier, get it verified and accepted, then fan out delegates to replicate the pattern. Pattern-replication is where cheaper models are reliable; pattern-invention is where they fail.
'"${verify_bullets}"'
- Batch independent delegations, and independent tool calls, in a single message. Status logging (task lists, progress notes) rides in the same message as the next action, never in a turn of its own. Subagent reports are your source of truth - do not redo their reading.

'"${eval_text}"'

COST PREVIEW: before kicking off any sizable multiplexed task (roughly 3+ delegations, or one delegation you expect to chew through a large volume of files/tokens), give the user ONE line estimating the cost: which tiers will do what, a rough $ range at list prices, and how much of it is Fable. These are list prices: make no claim about how a subscription plan counts any model. Label it an estimate - token counts are guesses until the work runs. Skip the preview for small tasks. After the work, muxer prints an actual-cost line automatically (Stop hook) whenever accumulated savings cross a threshold; never hand-compute your own after-report, and treat the automatic line as the source of truth.'

case "$model" in
  *fable*)
    policy="This session runs on Fable, the most expensive model per token (2x Opus at list price). You are the orchestrator: plan, delegate, integrate, review. Keep the main loop lean, but never at the price of output quality.
${common_policy}
NEVER DELEGATE below this loop: task decomposition, cross-cutting architecture, creative and visual direction (game feel, animation timing, visual polish), exemplars that delegates will replicate, judging delegate reports, VERIFYING taste-critical output (send one contact sheet per phase to muxer:arbiter - same model, so quality holds and the pixels stay out of your context; open a full-size frame yourself only for what arbiter flags), final integration, and anything the user explicitly wants at Fable quality. Doing these yourself IS the cost-optimal move; delegating them produces rework that costs more than the tokens saved."
    ;;
  *)
    policy="${common_policy}
- muxer:oracle (Fable, 2x Opus per token): escalation tier. Use for visual/creative direction (game feel, animation timing, visual polish), cross-cutting architecture, exemplars that cheaper tiers will replicate, or when an Opus attempt failed review twice. Hand it complete context in one shot; do not use it for iteration. Preferring oracle over a below-bar result is the correct trade. For a quick Fable-grade verdict rather than deep work, prefer muxer:arbiter first - same model, a fraction of the thinking cost."
    ;;
esac

jq -n --arg ctx "$policy" '{hookSpecificOutput:{hookEventName:"SessionStart",additionalContext:$ctx}}'
exit 0
