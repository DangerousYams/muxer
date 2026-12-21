---
name: mux
description: Show the muxer routing table, cost model, and current session economics. Use when the user asks how work is being routed across models, what something costs, or how to tune the multiplexer.
user-invocable: true
argument-hint: "[question about routing or cost | eval [off|on|full] [always] | failures]"
---

# muxer — model multiplexer status and doctrine

When invoked, do the following:

1. State which model this session's main loop runs on (you know your own model) and what that implies: Fable main loop = the most expensive tokens (2x Opus at list price), so delegation matters most; Opus or below = a cheaper main loop, where delegation still saves but the stakes are lower. muxer only knows API list prices: make no claim about how a subscription plan counts any model's usage, and point the user at `/usage` for that.
2. Print the routing table and cost table below, then answer the user's question (the skill argument) if one was given.
3. Keep it brief and factual. No advice they didn't ask for.

If the argument starts with `eval` or is `failures`, skip steps 1 and 2 and follow "Eval commands" below instead.

## Prime rule

Quality is the constraint, cost is optimized within it. Route each task to the cheapest model that can do it to full quality; when unsure, route up a tier. Substandard delegate output defeats the purpose — rework costs more than the tokens saved. Big meaty tasks are never delegated whole: decompose, brief with acceptance criteria, build one exemplar at a strong tier, fan out the pattern, and verify everything through the reviewer.

## Routing table

| Delegate | Model | Use for |
|---|---|---|
| muxer:scout | Haiku | Exploration, file-finding, reading and summarizing logs/docs/code. Read-only. |
| muxer:runner | Haiku | Fire builds, tests, dev servers; condensed pass/fail with the error lines that matter. Never edits code. |
| muxer:writer | Sonnet | Comments, commit messages, boilerplate, config, mechanical low-risk edits. READMEs and docs when muxer:neon is not listed; when it is, only mechanical doc edits (a changed number, a renamed flag, a table row, a code sample) where no sentence is written or reworded. |
| muxer:pilot | Sonnet | Drive browser/app flows, capture screenshots and GIFs to files. Facts and artifact paths only; taste verdicts go to arbiter. Needs a browser MCP (Claude in Chrome) in the session. |
| muxer:researcher | Sonnet | Web research with named sources. Prefer over general-purpose for research: a cheaper tier (the guard caps general-purpose at Opus) with a tighter sourcing contract. |
| muxer:builder | Opus | Implementing and debugging code. The default for code changes. |
| muxer:reviewer | Opus | Verifying completed work against the original intent. Read-only. |
| muxer:copywriter | Opus | User-facing product prose (page copy, UI strings, error and empty states, store pages) and all specs, decks, pitches and submissions, treated as customer-facing copy. Writes plain, human English from 7 rules built into its prompt and states only facts given in the brief. Returns a keyed copy map; builder uses the strings verbatim. Listed in the policy only when muxer:neon is not (no agy on PATH). |
| muxer:arbiter | Fable (low effort) | Quick top-tier verdicts: taste checks on rendered output, design calls, plan sanity checks. Condensed question in, decision out. Billed at the Fable rate, but a fraction of oracle's thinking cost. |
| muxer:oracle | Fable | Escalation: visual/creative direction, hardest design decisions. Billed at the Fable rate, so one shot with full context. |
| muxer:codex | external | OpenAI Codex CLI. Work bills to the user's OpenAI account, zero Anthropic tokens. |
| muxer:gemini | external | Google Gemini CLI. Work bills to the user's Google account, zero Anthropic tokens. Huge-context summarization. |
| muxer:neon | Opus + external | User-facing product prose, and all specs, decks, pitches and submissions, treated as customer-facing copy. Also new or rewritten prose in READMEs and docs pages (any doc edit that writes or rewords a sentence), returned as Markdown blocks with commands, paths, names, numbers and code samples kept exact; it edits no doc file. Gemini Neon writes it through the agy CLI; an Opus checker verifies facts, limits, and placeholders against the brief and sends those defects back to Neon. It has no say on style and never rewrites the wording. Returns a keyed copy map. Listed in the policy only when agy is on PATH. |
| muxer:neon-consult | Opus + external | On demand only: work other than product copy when the user names Neon (UI or code review, tuning pass, second opinion, report or analysis, fix). Gemini Neon runs at xhigh through the agy CLI with read or edit access; an Opus checker tags each finding CONFIRMED, UNCONFIRMED or WRONG and drops none. Never auto-routed and never a stand-in for reviewer or arbiter. Listed in the policy only when agy is on PATH. |

## Model versions

Agent files name a model family alias (`haiku`, `sonnet`, `opus`, `fable`), so each delegate runs the version Claude Code maps that alias to. From Claude Code v2.1.354 on the Anthropic API, `opus` is Opus 5.6 and `sonnet` is Sonnet 5.6. Older Claude Code versions, and organizations that have not allowed 5.6, get an earlier version of the same family. A delegate in the same family as the main loop runs on the main loop's version: with the session on Opus 5.5, the Opus delegates run on Opus 5.5 too. To change what an alias maps to, set `ANTHROPIC_DEFAULT_OPUS_MODEL` or `ANTHROPIC_DEFAULT_SONNET_MODEL` to a full model id such as `claude-opus-5-6`.

## Eval layer

Delegated work is judged against a done contract written into the brief before the work starts. The amount of checking depends on the kind of task and on the eval mode.

| Mode | What runs |
|---|---|
| `off` | No done contract, no separate evaluator, no Neon review. Delegate work is accepted on its own report. |
| `on` (default) | Done contract in every brief that changes files. muxer:reviewer grades logic work line by line. muxer:arbiter compares visual work against a reference. Failures are logged. |
| `full` | `on`, plus a second review by Gemini Neon at xhigh (muxer:neon-consult) on high-stakes work. Falls back to `on` when the agy CLI is missing. |

A done contract is a section headed `Done contract` at the end of a brief. Each line is typed: `run:` (a command and the result that passes), `see:` (something observable, and where to look) or `judge:` (a yes or no question with a reference to compare against). A `Protected:` line names test files the delegate must not edit.

## Eval commands

The session policy carries a paragraph headed CHANGING EVAL MODE with the exact commands for this session, including the script paths and the session id. Use those commands as written there.

- `eval` with nothing after it: run the eval-mode script's `show` command and print its line, then the mode table above.
- `eval off`, `eval on` or `eval full`: set the mode for this session as the CHANGING EVAL MODE paragraph says, print the new eval text, and confirm in one line what changed. Add `always` (`eval off always`) to keep the mode across sessions; use `--always` in place of the session flag.
- `failures`: run `log-failure.sh summary` (the script sits beside the eval-mode script). Group the entries by what went wrong and give the count for each group. Propose at most 3 changes, each one a default contract line for a kind of task, a new fixture for the offline suite, or an edit to an agent file. After the user has read the summary, run `log-failure.sh mark-reviewed`.

## Cost table (API list prices per 1M tokens, in/out)

| Model | Input | Output |
|---|---|---|
| Fable 5.2 | $8 | $40 |
| Opus 5.6 | $4 | $20 |
| Sonnet 5.6 | $2 | $10 |
| Haiku 5.5 | $0.10 | $0.50 |

Haiku 5.5 costs $0.50 in and $2.50 out on requests over 100,000 prompt tokens. Cache reads have their own price per model. The full table, with the date it was last checked, is in `scripts/prices.jq`.

Key economics: subagents run in their own context and bill at their own model's rate. The orchestrator pays its own rate only for the tokens that pass through the main loop — its plans, the delegate reports it reads, and its own prose. So the cost lever is keeping the main loop lean, not just picking cheap subagents.

Effort is a second lever: agent frontmatter can pin `effort:` (low/medium/high/xhigh/max), which scales thinking-token volume without changing per-token rates. muxer:arbiter uses this — Fable at low effort — to get top-tier judgment on small questions at a per-call cost comparable to an Opus consult. Effort cuts thinking output only; input tokens are unaffected, which is why arbiter takes condensed questions, not bulk reading.

## Cost reporting

- Before: for sizable multiplexed tasks (3+ delegations or one large one), the orchestrator states a one-line $ estimate up front (tiers, rough range, Fable share). It is an estimate; actuals come from the hook below.
- After: a Stop hook parses the session and subagent transcripts, prices every turn at API list rates (cache-aware), and prints one line comparing actual spend (broken down by model) to the un-muxed cost, where each delegated turn is priced at the main-loop model in use at that moment. It stays silent until accumulated savings since the last report cross the threshold, so small turns don't spam. A SessionStart baseline keeps resumed sessions from billing their whole history to the first report.
- Not counted: muxer:codex / muxer:gemini work and the Neon side of muxer:neon and muxer:neon-consult (external billing, invisible to transcripts) and the token overhead the un-muxed counterfactual would not have had (subagents re-read context). Figures are estimates at list prices, marked with `~`.

## Tuning

- `MUXER_GUARD=off` — disable the PreToolUse hook that assigns a default model to built-in subagents (general-purpose, Explore, Plan) when none was chosen.
- `MUXER_BUILTIN_AGENT_MODEL=<alias>` — change that default (default: opus, erring toward quality).
- `MUXER_REPORT=off` — disable the after-task cost line. `MUXER_REPORT=always` — print it after every turn that spent anything, ignoring the threshold.
- `MUXER_REPORT_MIN_USD=<n>` — savings threshold that triggers a report (default 0.25).
- `MUXER_EVAL=off|on|full` — force the eval mode from the environment. It outranks the per-session and saved settings.
- `MUXER_EVAL_HOOKS=block|remind|off` — how the eval hooks act. `block` (default) refuses a builder brief with no done contract and sends back a builder report with no Checks section. `remind` lets a builder brief with no contract through with a reminder and skips the report check. `off` disables both checks.
- `MUXER_REFS_CMD=<path>` — a reference library command. When set, the policy tells the orchestrator to run `<path> find QUERY --kind KIND --limit 3` to get reference images for visual comparisons.
- Mode A (what this plugin is tuned for): run the session on Fable (`/model fable`), delegate everything. Preserves Fable's orchestration, planning, and persistence; the Fable rate applies to the main loop only.
- Mode B (max savings): run the session on Opus (`/model opus`), escalate selectively to muxer:oracle, or to muxer:arbiter for a quick verdict. The Fable rate applies only to those calls.
