#!/bin/bash
# muxer SessionStart hook: inject the routing policy, tailored to the session model.
# Fail-open: on any problem, emit nothing and let the session start normally.
set -u

command -v jq >/dev/null 2>&1 || exit 0
input=$(cat 2>/dev/null || true)
model=$(printf '%s' "$input" | jq -r '.model // ""' 2>/dev/null || true)

# Product copy has two possible delegates and at most one is listed. muxer:neon gets the bullet when its
# agent is registered (agents/neon.md exists) and the agy CLI is on PATH. Otherwise muxer:copywriter
# (Opus with built-in plain-English rules) gets it when agents/copywriter.md exists. Moving neon.md out
# of agents/ (to disabled/agents/, as v0.7.4 through v0.8.1 did) parks the neon route without a code change.
plugin_root=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)
copywriter_line=""
neon_line=""
if [ -n "$plugin_root" ] && [ -f "$plugin_root/agents/neon.md" ] && command -v agy >/dev/null 2>&1; then
  neon_line="
- muxer:neon (Gemini Neon through the agy CLI, fact-checked by Opus): ALL user-facing product prose - web page copy, app and game UI strings, microcopy, error and empty states, onboarding, store pages, announcements. It outranks writer for anything a user reads in the shipped product; writer keeps docs, READMEs, comments, commit messages. Decide the list of strings yourself first, then brief neon with the surface each string sits on, per-string limits, every fact the copy may state, placeholders, and a voice sample only when the user has supplied one. Do not describe a tone of your own. It returns a keyed copy map: get that map BEFORE builder implements the surface, and hand builder the strings verbatim. The voice is Neon's by the user's choice, so no Claude model judges or edits the wording: not the checker, not builder, not reviewer or arbiter, not you. The taste-critical verification rule below does not apply to Neon copy. The Opus checker only verifies facts, limits, and placeholders against your brief, which is why the brief must list the facts in full. A string that states something false or breaks a limit goes back through neon with the reason; only the user rejects or rewrites copy on taste. A batch that includes hero copy (headlines, taglines, store-page leads) runs on Neon xhigh and can take 5 to 10 minutes, so send hero strings and UI strings as separate neon tasks in one message. Neon tokens bill to the Google account; the Opus checker bills as an Opus subagent. If neon reports agy or the Neon model unavailable, tell the user; do not fall back to Claude-written copy on your own."
elif [ -n "$plugin_root" ] && [ -f "$plugin_root/agents/copywriter.md" ]; then
  copywriter_line="
- muxer:copywriter (Opus): ALL user-facing product prose - web page copy, app and game UI strings, microcopy, error and empty states, onboarding, store pages, announcements. It outranks writer for anything a user reads in the shipped product; writer keeps docs, READMEs, comments, commit messages. It writes plain, human English from a rule set built into its prompt and states only the facts you give it. Decide the list of strings yourself first, then brief it with the surface each string appears on, per-string limits, every fact the copy may state, placeholders, and a voice sample or style rules only when the user has supplied them. Do not describe a tone of your own. It returns a keyed copy map: get that map BEFORE builder implements the surface, and hand builder the strings verbatim. A key it marks BLOCKED needs a fact from the user; nobody invents that fact to fill the gap."
fi

# On-demand Neon work other than product copy. Gated on its own agent file and agy, independent of the
# product-copy choice above; listed right after that bullet. The text has no $, backtick, backslash or
# double quote, so a double-quoted string carries its single quotes and double hyphens as written.
neon_consult_line=""
if [ -n "$plugin_root" ] && [ -f "$plugin_root/agents/neon-consult.md" ] && command -v agy >/dev/null 2>&1; then
  neon_consult_line="
- muxer:neon-consult (Gemini Neon at xhigh through the agy CLI, claims checked by Opus): ON DEMAND ONLY. Use it when the user names Neon for work other than product copy - 'have Neon review my UI', 'have Neon do a tuning pass on the economy', a second opinion on a plan, a written doc, a fix. Never route to it on your own and never use it in place of reviewer or arbiter. It is not for product copy, which keeps its own route above. Before you call it, set Neon up to succeed, because a failed xhigh run costs 5 to 15 minutes. Decide the access level: read for reviews and second opinions, edit only when the user asked for a change or a written file, and then name the paths it may change. Give the project root and the paths in scope. Make the inputs real: start the app (muxer:runner) and pass the URL, or capture screenshots (muxer:pilot) and pass the file paths, and pass the commands for tests, builds and screenshots that you have confirmed work on this machine. Neon can run commands and open image files, so visual work is judged from pixels, never from code alone. Write a context section with every project fact and goal Neon needs: what the project is, how it is laid out, how to run it, the design intent, target numbers for a tuning pass, constraints, what the user cares about most. Pass the user's request in their words and say what done looks like. Do NOT pass your own diagnosis, suspected causes or preferred answer: a second model is only useful if it has not seen yours. Add 'permissions: skip' to the brief only when the user has approved --dangerously-skip-permissions for Neon, in this session or in their own standing instructions; never on your own. It returns Neon's findings in Neon's words, each tagged CONFIRMED, UNCONFIRMED or WRONG by the Opus checker, with none dropped. The report also lists the files that changed and any process Neon may have left running; pass those on to the user. Show the user every finding with its tag. Do not filter, re-rank or reword them, and do not act on them until the user says which to take up. After an edit pass Neon's changes sit uncommitted in the working tree: have muxer:reviewer check that diff before you call the job done. Neon tokens bill to the Google account; the Opus wrapper bills as an Opus subagent. If it reports agy or the Neon model unavailable, or a permission that agy denied, tell the user; do not redo the job with a Claude model on your own."
fi

common_policy='MUXER ROUTING POLICY (plugin: muxer). PRIME RULE: quality is the constraint, cost is optimized within it. Route each task to the cheapest model that can do it TO FULL QUALITY - and when unsure which tier suffices, route UP a tier. Substandard delegate output defeats the purpose: rework costs more than the tokens saved. Savings come from routing genuinely simple work down, never from stretching cheap models past their reliability.

Delegates:
- muxer:scout (Haiku): ALL exploration, file-finding, reading and summarizing logs/docs/code. Never read large files or logs in the main loop when scout can condense them.
- muxer:runner (Haiku): fire builds, test suites, dev servers, and other commands; returns a condensed verdict plus the error lines that matter. Never run builds or read raw command output in the main loop when runner can condense them; failures needing diagnosis go to builder afterwards.
- muxer:builder (Opus): default for implementing and debugging code.
- muxer:writer (Sonnet): docs, copy, boilerplate, config, mechanical low-risk edits only. NEVER UI, CSS, or anything the user will see and judge aesthetically.
- muxer:pilot (Sonnet): drive the browser or app through an interaction script and capture screenshots/GIFs to files. Keeps page dumps and pixels out of the main loop; reports artifact paths and facts, never taste verdicts - judge its captures via muxer:arbiter. Needs browser tools in the session (Claude in Chrome extension or another browser MCP); without them it stops and reports.
- muxer:researcher (Sonnet): web research - search, fetch, synthesize with named sources. Prefer over general-purpose for research: a cheaper tier (the model guard caps general-purpose at Opus) with a tighter sourcing contract.
- muxer:reviewer (Opus): verify completed subagent work instead of re-reading diffs in the main loop.
- muxer:arbiter (Fable at LOW reasoning effort): quick top-tier verdicts - taste checks on screenshots/rendered output, design and naming calls, plan sanity checks, resolving a reviewer ESCALATE. Fable judgment without deep-reasoning token burn; on judgment-shaped questions it beats Opus at comparable cost. Every token still costs the Fable rate and its input rate is 2x Opus, so hand it a condensed question, never bulk files.
- muxer:codex / muxer:gemini: external CLIs (OpenAI Codex, Google Gemini) - delegated work costs zero Anthropic tokens. Bulk parallel work or second opinions.'"${neon_line}${copywriter_line}${neon_consult_line}"'

DELEGATION CONTRACT (violating this is how delegation fails):
- Never hand off big meaty tasks. Scope every delegated task to a few files with explicit acceptance criteria stating how good the result must be. Never delegate ambiguity: resolve design decisions yourself first, or the delegate will resolve them wrong.
- Briefs must be self-contained: conventions to follow, decisions already made, an exemplar to imitate when one exists. Orchestrator tokens spent on decomposition, briefs, and judging reports are the high-leverage spend. Savings come from not typing and not reading, never from not thinking.
- For repetitive multi-part work (ports, migrations, wide refactors): build ONE exemplar first at the strongest suitable tier, get it verified and accepted, then fan out delegates to replicate the pattern. Pattern-replication is where cheaper models are reliable; pattern-invention is where they fail.
- Monitor, do not trust: completed work goes through muxer:reviewer (or equivalent evidence) against the acceptance criteria before you accept it. Spot-check the crux yourself.
- The verifier must never be a cheaper tier than the builder it judges - a low-taste model cannot catch a high-taste failure.
- TASTE-CRITICAL WORK (UI, CSS, visual fidelity, theme match, game feel, audio feel): implement at Opus tier or above, never Sonnet/Haiku regardless of cost hints. Verify it at the TOP tier by looking at actual rendered output (screenshots, recordings) - code review and headless probes cannot judge whether it looks right. muxer:arbiter is the affordable way to get that top-tier eyeball without the verdict passing through the main loop.
- Escalation ladder: if a task fails review twice at one tier, redo it one tier up (sonnet -> opus -> fable-tier) with a fresh brief. Do not re-prompt the same model a third time. Never accept a below-bar result because escalating costs more.
- Batch independent delegations in a single message. Subagent reports are your source of truth - do not redo their reading.

COST PREVIEW: before kicking off any sizable multiplexed task (roughly 3+ delegations, or one delegation you expect to chew through a large volume of files/tokens), give the user ONE line estimating the cost: which tiers will do what, a rough $ range at list prices, and how much of it is Fable. These are list prices: make no claim about how a subscription plan counts any model. Label it an estimate - token counts are guesses until the work runs. Skip the preview for small tasks. After the work, muxer prints an actual-cost line automatically (Stop hook) whenever accumulated savings cross a threshold; never hand-compute your own after-report, and treat the automatic line as the source of truth.'

case "$model" in
  *fable*)
    policy="This session runs on Fable, the most expensive model per token (2x Opus at list price). You are the orchestrator: plan, delegate, integrate, review. Keep the main loop lean, but never at the price of output quality.
${common_policy}
NEVER DELEGATE below this loop: task decomposition, cross-cutting architecture, creative and visual direction (game feel, animation timing, visual polish), exemplars that delegates will replicate, judging delegate reports, VERIFYING taste-critical output (view the rendered result yourself, or hand the screenshot to muxer:arbiter - same model, so quality holds and the pixels stay out of your context), final integration, and anything the user explicitly wants at Fable quality. Doing these yourself IS the cost-optimal move; delegating them produces rework that costs more than the tokens saved."
    ;;
  *)
    policy="${common_policy}
- muxer:oracle (Fable, 2x Opus per token): escalation tier. Use for visual/creative direction (game feel, animation timing, visual polish), cross-cutting architecture, exemplars that cheaper tiers will replicate, or when an Opus attempt failed review twice. Hand it complete context in one shot; do not use it for iteration. Preferring oracle over a below-bar result is the correct trade. For a quick Fable-grade verdict rather than deep work, prefer muxer:arbiter first - same model, a fraction of the thinking cost."
    ;;
esac

jq -n --arg ctx "$policy" '{hookSpecificOutput:{hookEventName:"SessionStart",additionalContext:$ctx}}'
exit 0
