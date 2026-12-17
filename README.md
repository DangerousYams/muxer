# muxer

`muxer` is a Claude Code plugin that lets an expensive model run the session while cheaper models handle most of the actual work.

I built it because I want Fable planning my work and judging the results, yet Fable costs 2x Opus per token. Most of what happens during a coding session, such as searching files or reading logs, does not need the priciest model in the catalog. `muxer` keeps Fable on the main session loop and routes execution to Opus, Sonnet, and Haiku, or to OpenAI Codex and Google Gemini through their CLIs. A third external route sends work through the `agy` CLI to Gemini Neon, which writes user-facing product prose and all specs, decks, pitches and submissions, along with new or rewritten prose in READMEs and docs pages.

## Routing mechanisms

Claude Code picks a model for a subtask at the moment the orchestrator spawns it. `muxer` shapes that decision through 3 mechanisms:

- **Per-agent model pins (`agents/*.md`):** Each agent file in `agents/*.md` carries a `model:` line in its frontmatter. `muxer:scout` always runs on Haiku and `muxer:builder` always runs on Opus, regardless of which model runs the main session. Frontmatter pins are enforced directly by Claude Code as a hard guarantee.
- **SessionStart policy hook (`scripts/session-policy.sh`):** When a session starts, resumes, clears, or compacts, this hook injects a short routing policy telling the orchestrator to delegate work instead of doing everything itself. The script reads the active session model and adapts: a Fable session gets a reminder that the main loop is premium-priced and must stay lean, while sessions on cheaper models get 2 routes up to Fable, preferring `muxer:arbiter` when a quick verdict is all it needs and escalating to `muxer:oracle` for deep work.
- **PreToolUse guard (`scripts/guard-model.sh`):** Claude Code's built-in subagents (`general-purpose`, `Explore`, `Plan`) inherit the main session's model when spawned without an override. On a Fable session, that default causes built-in file exploration to bill at premium rates. The guard intercepts only those built-in subagent types when spawned without an explicit model, never touching `muxer`'s own agents, and pins them to `MUXER_BUILTIN_AGENT_MODEL` (default `opus`). Because the guard does not inspect the session model, it applies that pin in every session, including sessions running on Sonnet or Haiku.

The eval layer adds 3 hook scripts that check briefs and reports and do not route work:

- **PreToolUse on the Agent tool (`scripts/guard-contract.sh`):** done-contract check.
- **PreToolUse on SubagentHandback and SubagentStop (`scripts/check-report.sh`, `scripts/log-review-fail.sh`):** Checks-section check and FAIL logging.

## Session modes

You can run `muxer` in 2 modes depending on how much you want to spend on the main loop.

**Mode A (Fable session):** I tuned the plugin for this setup. Start the session with `/model fable` and let Fable orchestrate. You keep Fable's planning and visual taste, along with its habit of staying with a job until it is actually done, while Fable's per-token rate applies only to the lean main loop.

**Mode B (Opus session):** For maximum savings, run the main loop on Opus with `/model opus`. Consult Fable when a task genuinely needs it, starting with `muxer:arbiter` when a quick verdict is all you need and escalating to `muxer:oracle` for deep work such as creative direction or a hard design call. Main-loop tokens cost half as much at list price.

## Pricing and subagent billing

These are Anthropic's API list prices per 1M tokens:

| Model | List price per 1M tokens (in/out) |
|---|---|
| Fable | $8/$40 |
| Opus | $4/$20 |
| Sonnet | $2/$10 |
| Haiku | $0.10/$0.50 up to 100,000 prompt tokens, $0.50/$2.50 above |

Fable is the most expensive model at 2x Opus per token ($8/$40 against $4/$20), so at list prices moving tokens off Fable brings an Opus token to 50% of Fable's cost and a Sonnet token to 25%. A Haiku token costs 1.25% of Fable's up to 100,000 prompt tokens and 6.25% above that. Work routed to Codex or Gemini leaves the Anthropic bill altogether, and the same applies to the Gemini Neon generation step of `muxer:neon` (its Opus verification pass still bills on Anthropic).

Subagents run in their own context windows and bill at their own model's rate. The orchestrator pays its session rate only for what enters the main loop: its plans and replies to you, plus the reports delegates send back. To keep main-loop spend low, the orchestrator has to both delegate work and avoid reading raw material directly. `muxer:scout` handles that by condensing something like 50k tokens of logs into a 300-word report before anything reaches the Fable loop. `muxer:reviewer` applies the same idea to review, reading diffs on Opus so the main loop does not re-read them at premium rates.

## Quality and delegation rules

The injected policy sets a clear priority: pick the cheapest model that can complete a task to full quality, and step up a tier when in doubt. Cheap output that falls short costs more to redo than the tokens saved on the first attempt.

The injected policy instructs the orchestrator to follow several advisory rules:

- Large tasks are never handed off whole. The orchestrator decomposes them into scoped briefs with acceptance criteria.
- For repetitive work such as a port or migration, one exemplar is built at a strong tier and verified before anything fans out.
- Completed work goes through `muxer:reviewer`. A task that fails review twice at one tier gets redone a tier up with a fresh brief.
- Taste-critical work (UI, CSS, game feel) never goes below Opus, regardless of cost hints.
- The verifier is never a cheaper model than the builder it judges. Both rules exist because a cheap model can produce visually flawed output that an equally cheap reviewer fails to catch.

The delegates enforce quality on their side as well. `muxer:builder` refuses briefs that are under-scoped instead of guessing through them, and `muxer:writer` sends back any task that turns out to need real judgment. When `muxer:reviewer` flags a failure, it labels the cause as either a spec problem or a capability problem so the orchestrator knows whether to fix the brief or change the model.

## Eval layer

Delegated work is judged against a done contract that the orchestrator writes into the brief before the work starts. The amount of checking depends on the kind of task and on the eval mode.

### Done contract

A brief ends with a section headed `Done contract`. Each line is typed. `run:` is a command and the result that counts as passing. `see:` is something observable in the running app, a screenshot or a file, and where to look. `judge:` is a yes or no question plus a reference to compare against. A `Protected:` line names test files the delegate must not edit. Work that needs no contract says `Done contract: none (reason)`.

```
## Done contract
- run: npm test -- cart -> 0 failures
- see: at 390px wide, the cart summary sits below the line items with no overlap
- judge: is the new empty state closer to design/empty-state.png than the current one?
Protected: test/cart.test.js
```

### Who checks

| Kind of task | Contract | Checked by |
|---|---|---|
| Mechanical edit | `run:` lines | The delegate's own evidence, spot-checked by the orchestrator |
| Logic change or bug fix | `run:` and `see:` lines | `muxer:reviewer`, which grades each line and runs them itself |
| Interface and visuals | `see:` and `judge:` lines with a reference | `muxer:arbiter` comparing two renders, and the user on close calls |
| Product copy, or doc prose written by `muxer:neon` | The fact list in the copy brief | The copy agent's own check |
| Lookups and command runs | None | None |

The reviewer lists anything outside the contract as notes. A note marked SERIOUS (the work would break for a user) fails the review even when every contract line passes. Other notes do not change the verdict.

For taste checks, the arbiter is given two images and answers A, B or TOO CLOSE. A close call goes to the user with both images. Accept and reject decisions are stored in the project under `.muxer/` with the image and a reason, and recent ones are passed to later comparisons.

### Modes

| Mode | Behavior |
|---|---|
| `off` | No contract and no separate evaluator. Work is accepted on the delegate's report. |
| `on` | The default. Everything above, with Claude evaluators only. |
| `full` | `on`, plus a second review by Gemini Neon at xhigh through `muxer:neon-consult` on high-stakes work. Falls back to `on` when the `agy` CLI is missing. |

To change the mode, say `eval off`, `eval on` or `eval full` in a session, or run `/mux eval off`. The change lasts for the session. Add `always` to keep it across sessions. A single task can skip eval with no mode change if you ask for that task to skip it.

### Hooks

A brief to `muxer:builder` with no done contract is refused. A builder report that has a contract and no Checks section is sent back once. A reviewer FAIL is written to a failure log at `~/.claude/muxer/failures.jsonl`. `/mux failures` summarises the log.

### State on disk

The saved mode is in `~/.claude/muxer/eval-mode`, the per-session mode is in `~/.cache/muxer/`, the failure log is at the path above, and taste decisions are stored inside each project.

### Offline suite

`evals/` holds 24 cases for `claude plugin eval`. Each case is a folder with `prompt.md` (what the test session is asked), `case.yaml` (name, description, tags), `fixture.sh` (writes a small project into the run's workspace) and `graders/`.

- 17 reviewer cases: 13 carry a planted defect (5 that a Done contract line covers, 8 that no contract line covers) and 4 are correct work used as controls.
- 5 arbiter cases compare two renders: a broken layout, the same pair with the names swapped, a pair with no visible difference (expected answer TOO CLOSE), a pair judged against a reference image, and a pair judged against the owner's earlier decisions.
- 1 case checks that a builder's report carries a Checks section, and 1 checks that the guard refuses a builder brief with no Done contract.

4 cases are tagged `holdout`. Leave them out while tuning a prompt (`--no-holdout`) and run the full set before shipping the change. Run the suite after any change to an agent prompt or to the session policy:

```bash
bash evals/run.sh (--all | --tag TAG... | --case NAME...) [--no-holdout] [--runs N] [--jobs K] [--max-cost-usd X] [--model NAME] [--plugin DIR] [--out DIR] [--keep-temp]
bash evals/run.sh --report-only --out DIR [--tag TAG]... [--case NAME]... [--no-holdout]
```

A run needs `--all`, `--tag` or `--case`. With none of them the script prints how many cases would run and the worst-case cost, and exits without calling the eval tool. Ctrl-C stops the eval runs in progress.

Defaults are 1 run per case, a cost cap of 3 dollars per case, 3 cases at a time, and results in `evals/results/<UTC timestamp>` (ignored by git). The script prints one line per case, then how many defect runs the reviewer caught (split by in-contract and outside-contract), how many clean runs drew a false alarm, how many arbiter answers were right, and the total cost. Every missed run is listed with the graders that failed and the path of the saved reply. Each run's final reply is saved under `<out>/replies/`, so a miss can be read afterwards.

`--plugin DIR` runs the cases against another copy of the plugin. That is how a changed or deliberately weakened agent prompt is tested before it replaces the real one. `--report-only --out DIR` prints the summary of an earlier run again without calling the eval tool.

Measured on 2026-12-07 with Claude Code 2.1.337:

| Setup | Runs per case | Result |
|---|---|---|
| Reviewer on Opus, shipped prompt | 3 (8 defect cases) | Caught 21 of 24 defect runs |
| Reviewer on Haiku, shipped prompt | 1 | Caught 9 of 13, no false alarm in 4 clean runs (regraded from the saved replies) |
| Reviewer on Opus, credulous prompt (told to trust the builder's report) | 1 | Caught 0 of 13 |
| Arbiter, 5 cases | 3 | 15 of 15 answers right |

A second 3-run pass over the 2 cases that had misses caught 6 of 6, and the 5 harder cases were each caught on their single run. There was no false alarm in 9 clean runs. The baseline of 18 cases at 3 runs cost 6.97 dollars as reported by the eval tool and took 6 minutes 20 seconds, about 0.13 dollars per run.

A second-model review cannot run inside the suite, so it was checked by hand on 3 of the fixtures (2 of the harder defects and the clean refactor). Gemini Neon at xhigh caught both defects and passed the clean one, at 272 to 389 seconds per review. It found nothing the Opus reviewer had missed, so mode `full` stays opt-in.

The 3 baseline misses were all on a grader that asks a model whether the report names the cause, and they did not repeat. Graders of that type vary between runs, so read the saved reply before treating a miss as real. git does not run inside eval sandboxes on macOS, so each fixture writes the project as it was before the task under `baseline/` and the reviewer compares against that.

## Prompt lint

Anthropic's post "Unhobbling agent harnesses" (2026-12-08, https://claude.dev/blog/unhobbling-agent-harnesses/) lists harness antipatterns that add cost on current Claude models. The prompt lint checks the wording of prompts for the ones that can be found by matching text.

The lint is lexical. `scripts/check-prompts.sh` matches wording against 8 rules and prints `PATH:LINE: RULE-ID: "MATCHED TEXT"` per finding, one hint per rule that fired, and a summary line. Each finding is a candidate for a person to judge. It cannot tell a quote from an instruction. It does not cover the structural antipatterns in the post: narrow tools, whether a review step is redundant, and rules with no stated reason. The post names `/doctor prompt-audit`, `/claude-api prompt-audit` and `/claude-api harness-audit` as model-judged audits for those.

### Rules

| Rule id | What it flags |
|---|---|
| `booster` | Capitalised emphasis words (IMPORTANT, MUST, NEVER, DO NOT and similar) and phrases such as "be extra careful" |
| `verification-ritual` | Generic self-check instructions such as "double-check your work" |
| `reasoning-scaffold` | "think step by step" and reasoning tags such as `<thinking>` |
| `intermediate-review` | A review or check after each step, edit or tool call |
| `mandatory-delegation` | "always delegate" and "never read ... in the main loop" style mandates |
| `fixed-process` | "follow these steps", "in this order", lines starting "Step 1" |
| `fixed-budget` | Numeric caps on words, lines, tokens, tool calls and the like |
| `time-limit` | A timeout or deadline word on the same line as a duration |

### Surfaces

- Briefs. A `PreToolUse` hook (`scripts/prompt-lint.sh brief`) lints the prompt of every `Agent` or `Task` call. On a hit the call still runs, and Claude gets the findings and one hint per rule as added context. It runs 4 rules by default: `booster`, `verification-ritual`, `reasoning-scaffold` and `intermediate-review`. The other 4 are off for briefs because length caps, timeouts and a fixed layout order are normal in a good brief. Briefs to `muxer:codex`, `muxer:gemini`, `muxer:neon` and `muxer:neon-consult` are not linted, because that text goes to a non-Claude model.
- Project instruction files. A `SessionStart` hook (`scripts/prompt-lint.sh session`) runs once when a session starts, with all 8 rules, over the project's `CLAUDE.md`, `CLAUDE.local.md`, `.claude/CLAUDE.md`, `.claude/agents/*.md`, `.claude/commands/*.md` and `.claude/skills/*/SKILL.md`. With findings it shows the user one line with the count and the command that lists them (`scripts/check-prompts.sh --project DIR`). With none it prints nothing. The line is shown to the user and is not added to Claude's context.
- The plugin's own prompts. With no arguments `scripts/check-prompts.sh` lints `agents/*.md`, `skills/*/SKILL.md` and `scripts/*.sh`. The offline suite fails on any finding that is not in `scripts/check-prompts.allow`.

Not linted: follow-up messages to a running subagent, Workflow scripts, and the user-level `~/.claude/CLAUDE.md`. Lint that file by hand with `scripts/check-prompts.sh ~/.claude/CLAUDE.md`.

### Allow files

A project silences a judged finding in `.claude/prompt-lint.allow`. Each line is one entry with 4 tab-separated fields: rule id, path relative to the project, a snippet of the flagged line, and a reason. `scripts/check-prompts.sh --project DIR --print-allow` prints entries for the current findings with the reason `untriaged`. An entry that no longer matches anything is reported as stale.

### Command line

- `scripts/check-prompts.sh FILE ...` lints the named files, and `-` reads stdin.
- `--rules LIST` limits the rules.
- `--strict` exits 1 on any finding.
- `--no-allow` ignores the allow file.

## Delegates

| Agent | Model | Role |
|---|---|---|
| `muxer:scout` | Haiku | Read-only recon: search files and summarize findings. |
| `muxer:runner` | Haiku | Run builds, tests, and dev servers; return condensed pass/fail output with the error lines that matter. |
| `muxer:writer` | Sonnet | Comments, commit messages, boilerplate, config, and mechanical low-risk edits. Handles mechanical doc edits when the session policy lists `muxer:neon`, and READMEs and docs when it does not. |
| `muxer:pilot` | Sonnet | Drive browser or app flows and capture screenshots and GIFs to files. Requires a connected browser MCP. |
| `muxer:researcher` | Sonnet | Web research with named sources. |
| `muxer:builder` | Opus | Implementation and debugging. |
| `muxer:reviewer` | Opus | Adversarial verification of completed work. |
| `muxer:copywriter` | Opus | User-facing product prose in plain English, plus all specs, decks, pitches and submissions, limited to the facts in its brief. Returns a keyed copy map. Listed in the session policy when `agy` is not installed. |
| `muxer:arbiter` | Fable, low effort | Quick top-tier verdicts on plans, design calls, and taste checks. |
| `muxer:oracle` | Fable | Escalation tier for visual or creative direction and the hardest decisions. |
| `muxer:codex` | external | Dispatches to OpenAI Codex CLI (`codex exec`), using zero Anthropic tokens. |
| `muxer:gemini` | external | Dispatches to Google Gemini CLI (`gemini -p`), using zero Anthropic tokens. |
| `muxer:neon` | Opus + external | User-facing product prose and all specs, decks, pitches and submissions, plus new or rewritten README and docs prose. Written by Gemini Neon through the `agy` CLI and verified against the brief by an Opus checker that leaves the wording alone. |
| `muxer:neon-consult` | Opus + external | Work other than product copy done by Gemini Neon at xhigh effort through the `agy` CLI, such as reviews, tuning passes, second opinions, written reports or analyses, and fixes, with Neon's claims checked by an Opus wrapper. Runs only when you ask for Neon by name. |

### muxer:arbiter

`muxer:arbiter` runs the same Fable model as `muxer:oracle`, paired with `effort: low` in its frontmatter (a field agent definitions support alongside `model:`). The `effort` setting scales how many thinking tokens the model spends while leaving per-token rates unchanged, so a low-effort Fable call costs a fraction of a full `muxer:oracle` consultation and keeps Fable's judgment. On verdict-shaped questions, such as checking whether a UI matches a theme or whether a plan is sound, low-effort Fable tends to beat Opus, which uses far more thinking tokens to reach a worse call.

Fable input still costs double Opus input ($8 vs $4 per 1M tokens), so `muxer:arbiter` should receive a condensed question instead of a pile of files.

### muxer:copywriter

`muxer:copywriter` writes the text users read in the shipped product (page copy, UI strings, error and empty states, and store pages) and all specs, decks, pitches and submissions, which the session policy treats as customer-facing copy. It runs on Opus and follows 7 plain-English rules built into its prompt, each with before and after examples:

1. Use ordinary verbs in place of editorial metaphors such as "sits," "holds," and "surfaces."
2. Put the subject first and never invert a sentence for style.
3. Name the person doing the action.
4. Use everyday phrasing where the draft is stiff or clever.
5. Split sentences that stack three ideas into one chain of commas.
6. Translate engineering and internal jargon for the reader.
7. Read every paragraph aloud before finishing and rewrite anything that sounds like a caption or a riddle.

The agent states only facts given in its brief. When a fact is missing, it writes the string without that fact if the string still works. Otherwise it leaves a `[[NEEDS: ...]]` marker and reports the key as blocked. It measures length limits with a command and returns a keyed copy map, which the orchestrator hands to `muxer:builder` verbatim.

A voice sample or style rules from the user take priority over the built-in rules. The agent also reads the "Writing rules" section of `~/.claude/CLAUDE.md` when that file has one. The session policy lists `muxer:copywriter` for user-facing product prose and for all specs, decks, pitches and submissions when `agy` is not on `PATH`, and `muxer:writer` keeps READMEs, comments, commit messages, and config. When `agy` is installed, the policy lists `muxer:neon` for that work in its place.

### muxer:neon

`muxer:neon` writes the text users read in a shipped product (page copy, UI strings, error and empty states, and store pages) together with all specs, decks, pitches and submissions, which the session policy treats as customer-facing copy. Gemini Neon drafts the copy in its own voice through the `agy` CLI and returns plain text strings. Since `agy`'s print mode writes files without asking, Neon runs inside an empty temporary folder with the context quoted into its brief. An Opus checker verifies each string against the brief, confirming that every claim traces to a stated fact and that all limits and placeholders hold. Neon does not guess when a fact is missing from the brief: if the string still works without that fact, Neon writes it that way, and otherwise puts a marker where the fact would go. Any string that fails verification goes back to Neon in the same conversation with the defect named, for up to 2 revision rounds. The Opus checker never judges style and never alters the wording, because preserving Neon's voice is the reason to use this delegate.

When listed in the session policy, `muxer:neon` also writes new or rewritten prose in READMEs and docs pages, covering new sections and docs pages as well as rewritten paragraphs. For doc prose, the brief gives each block a key, the file and the place in it where the block goes, the facts it may state, and the literals that must stay unchanged (commands, paths, names, numbers, and code samples). Each code sample goes into the brief as a fenced block. A length limit is optional for a doc block. Neon returns doc prose as Markdown blocks. Alongside the factual check, the Opus checker confirms that every named literal appears unchanged and that every code fence comes back byte for byte. Any changed literal or fence goes back to Neon as a defect, with the same limit of 2 revision rounds. `muxer:neon` returns the accepted doc blocks and edits no doc file. The orchestrator handles placement, keeping every word unchanged. In a Markdown file, the block goes in as returned. In an HTML page, it goes through `muxer:builder`, which turns the Markdown marks (headings, lists, backticked code, table rows) into the page's own markup and changes no word.

The session policy lists `muxer:neon` only when `agy` is on `PATH`. When `muxer:neon` is listed, it receives all user-facing product prose and all specs, decks, pitches and submissions, along with new or rewritten prose in READMEs and docs pages. Mechanical doc edits (a changed number, a renamed flag, a table row, or a code sample) stay with `muxer:writer`, which also keeps comments, commit messages, boilerplate, and config. An edit to a README or docs page is mechanical only when no sentence is written or reworded. README and docs page prose does not go through `muxer:neon-consult`, the on-demand Neon route. When `agy` is absent, the session policy does not list `muxer:neon`: `muxer:copywriter` takes user-facing product prose and all specs, decks, pitches and submissions, while READMEs and docs stay with `muxer:writer`. `muxer:copywriter` does not take doc prose. If `agy` is installed yet `muxer:neon` reports that `agy` or the Neon model is unavailable, the orchestrator lets you know and does not fall back to Claude-written copy on its own.

### Neon on demand

`muxer:neon-consult` hands Gemini Neon work other than product copy: a review of code or UI, a tuning pass on a game economy or config, a second opinion on a plan, a written report or analysis, or a fix. It runs only when you ask for Neon by name, as in "have Neon review my UI" or "have Neon do a tuning pass on the economy". The orchestrator never routes work to it on its own and never uses it in place of `muxer:reviewer` or `muxer:arbiter`. Product copy still goes to `muxer:neon`. When the session policy lists `muxer:neon`, README and docs page prose goes there too and is not `muxer:neon-consult` work.

The orchestrator gives Neon one of 2 access levels. Read access covers reviews and second opinions. Neon is told to change nothing in the project, and the report lists any file that did change. Edit access applies only when you asked for a change or a written file, and the brief names the paths Neon may change. After an edit pass Neon's changes stay uncommitted in the working tree, and `muxer:reviewer` checks that diff before the job counts as done.

You get back Neon's findings in its own words and order. An Opus checker looks at what each finding cites and tags it CONFIRMED, UNCONFIRMED or WRONG, and it drops none of them. The report also lists the files that changed and any process Neon probably left running, and the agent reverts nothing and stops no process. The orchestrator shows you every finding with its tag and acts on none until you say which to take up.

Neon can run commands and open image files, so a visual review works from screenshots or a running app instead of from code alone. The orchestrator starts the app through `muxer:runner` or captures screenshots through `muxer:pilot`, then passes the URL or the file paths in the brief.

`agy` runs without `--dangerously-skip-permissions` unless you approve that flag, in the session or in your standing instructions. When `agy` denies a tool in print mode, the agent reports the denied tool and stops without changing `agy` settings or handing the job to a Claude model. You can then approve the flag and ask again.

An xhigh run takes roughly 5 to 15 minutes. Neon tokens bill to your Google account, and the wrapper bills as an Opus subagent.

## Cost reporting

`muxer` gives you a pre-task estimate from the orchestrator and a measured receipt from a `Stop` hook afterward.

Before starting any sizable multiplexed task, the injected policy instructs the orchestrator to print a single-line estimate with a rough list-price dollar range for the whole task, stating both which tiers will do what and how much of that total is Fable. That estimate is labeled as a guess, since no hook can know a task's size before the work runs.

When work finishes, a `Stop` hook runs `scripts/report-cost.sh` with no argument to calculate the receipt. The script reads the session transcript together with every subagent transcript, deduplicating rows that Claude Code rewrites while streaming. Each turn is priced at API list rates with cache rates applied, using the input, output, and cache-read prices per model in `scripts/prices.jq` (checked against the Anthropic pricing page on 2026-12-17). A 5-minute cache write costs 1.25x the input rate, and a 1-hour cache write costs 2x. Cache reads use an explicit per-model price (for example, $0.20 per 1M tokens on Fable and Opus) instead of a fixed fraction of input. Versions before 0.12.0 kept a single flat table per model family and charged 0.1x the input rate for cache reads, which overstated cost on current models. The hook prints a single line that breaks actual spend down by model and compares it against a counterfactual where every delegated turn ran on the main-loop model active at that moment, so switching models partway through a session keeps a consistent running total. It stays silent until savings accumulated since the last report reach `MUXER_REPORT_MIN_USD` (default `$0.25`), keeping small turns from cluttering the output.

```
muxer: this stretch cost ~$1.25 (opus $0.58 + haiku $0.68) vs ~$3.95 all-opus. Saved ~$2.70 (68%).
```

The same script runs as a `SessionStart` hook with the argument `baseline`, snapshotting the transcript's running totals whenever a session starts, resumes, or clears. Without that baseline, the first report of a resumed session would bill the transcript's entire history to "this stretch", which can add up to hundreds of dollars in a long-lived session. If the baseline is missing, the first `Stop` call sets it silently without printing a report.

The receipt has 2 blind spots. Work run through `muxer:codex` or `muxer:gemini` bills externally and never appears in Claude Code transcripts, so it is absent here; the same applies to the Neon half of `muxer:neon` and of `muxer:neon-consult`, while their Opus checkers are counted. In addition, the un-muxed counterfactual is approximate because a single-model run would not have paid for subagents re-reading context. Every figure is a rough estimate at list prices and does not reflect an invoice.

## Context and hand-off nudges

Version 0.12.0 adds 4 nudges and a status line script. Each nudge is a brief note that a hook injects for the model or displays to you once a threshold is crossed. Every script exits quietly on any error, so a broken hook cannot block a session. These hooks were tested on Claude Code 2.1.351 and require the `PostToolBatch` hook event. The environment variables for the nudges and status line are listed under Configuration.

To turn all 4 nudges off, set `MUXER_NUDGES=off` or create `~/.cache/muxer/nudges.off`. Creating the file also takes effect in sessions that are already running, which an environment variable cannot do.

### Lookup chain nudge

`scripts/nudge-batch.sh` runs on the `PostToolBatch` event in the main session only. A lookup turn is a model turn whose tool calls are `Bash`, `Read`, `Grep`, or `Glob` (neutral task and tool-search tools neither count toward the streak nor reset it), and parallel calls in a single message count as one turn. After 4 lookup turns in a row, and again every 4 after that, the model receives a note telling it to put the remaining lookups into a single `muxer:scout` or `muxer:runner` brief, or to batch independent calls into one message. Calling any other tool resets the count, and a new prompt resets it too.

### Agent size note

When a subagent finishes, `scripts/nudge-agent-size.sh` runs on the `SubagentStop` event and reads the subagent's transcript to find its peak context size, measured as the highest sum of input tokens plus cache-read and cache-write tokens on a single model request. At 150,000 tokens or more, it queues a note for the orchestrator naming the agent type, its task description when available, and the peak size, and asking for smaller tasks. At 250,000 tokens or more, the wording is firmer. Each agent produces at most one note.

### Resume guard

On the `UserPromptSubmit` event, `scripts/nudge-prompt.sh` checks whether the last model response is at least 60 minutes old and the session holds at least 150,000 tokens. Once both thresholds are met, the prompt cache has expired and the next turn must cache the entire context again. The guard blocks the prompt once and shows the idle time, the context size, the estimated list-price cost of caching it again, and whether a hand-off file exists. Sending the prompt again lets the session continue.

Blocking applies only to prompts typed in an interactive terminal session. Slash commands, subagent hand-backs, task notifications, empty prompts, headless (`claude -p`) sessions, and sessions with an active scheduled task or loop are never blocked. Those cases get a one-line warning instead, except slash commands, which the guard ignores. The `Stop` hook records the count of active scheduled tasks at the end of each turn; when that count has not been recorded, the guard warns instead of blocking.

The 60-minute default matches the 1-hour prompt cache, which Claude Code requests only on a Claude subscription within the plan's included usage. When a session runs on an API key, a cloud provider, or usage credits past the plan's limit, the main conversation uses a 5-minute cache unless `promptCacheTtl` is set to `1h`. Set `MUXER_IDLE_MIN=5` for those sessions.

### Context in the Stop report

The cost line printed by `scripts/report-cost.sh` now ends with the main session's context size, for example `Main context: 212k.` When the main context first reaches 200,000 tokens, and at every additional 50,000 tokens after that, you see a reminder to have the session write the hand-off file and restart, and the model receives a matching note. After a compact or clear, the reminder can fire again if context grows back to those thresholds.

### Hand-off file

The hand-off file is `~/.claude/evidence/<project>/handoff.md`, where `<project>` is the folder name of the project directory. The session policy instructs the orchestrator to write the current state, decisions made, next steps, open questions, and files in play to that file, and to ask you to restart from it.

### Status line

`scripts/statusline.sh` prints a single status line, for example:

```
Fable 5.2 | ctx 212k | $12.35 | 7d 41%
```

The segments show the model, the context tokens, the session cost, and the 7-day usage percent. The context segment turns amber at 200,000 tokens and red at 300,000. When Claude Code does not supply the 7-day figure, that segment is omitted. The plugin does not enable the status line on its own. To enable it, add this entry to `~/.claude/settings.json` using the real path to the plugin folder:

```json
{ "statusLine": { "type": "command", "command": "/path/to/muxer/scripts/statusline.sh" } }
```

Adding `"refreshInterval": 30` inside `statusLine` keeps the display current while a session waits on background agents.

### State on disk

The nudges store small per-session files in `~/.cache/muxer` (or `$MUXER_CACHE_DIR`), named by session id with the suffixes `.chain`, `.notes`, `.sized`, `.resume`, `.crons`, and `.ctxb`.

## Installation

Install the plugin from a local clone:

```bash
git clone https://github.com/DangerousYams/muxer.git
claude plugin marketplace add ./muxer
claude plugin install muxer@muxer-local
```

The hook scripts require `bash` and `jq`.

### Updating

To update later, pull the latest commits and run `claude plugin update muxer@muxer-local`. Claude Code installs plugins as cached copies, so edits in the repo do nothing until you run that update command.

Agent definitions and skills load at session start, as does the injected policy, whereas hook commands resolve the plugin path when they fire. Updated hook scripts therefore take effect immediately in already-running sessions even though their `SessionStart` hooks do not re-fire. The cost hook validates its saved state before using it so it handles that mid-session transition safely.

### Prerequisites

The Codex and Gemini delegates need their CLIs installed and signed in:

```bash
npm install -g @openai/codex      # then run `codex` once to sign in (ChatGPT account)
npm install -g @google/gemini-cli # then run `gemini` once to sign in
```

`muxer:neon` and `muxer:neon-consult` require the `agy` CLI installed and signed in, with a Neon model showing in `agy models`.

`muxer:pilot` requires browser tools in the session. Normally that is the Claude in Chrome extension, though any browser MCP such as Playwright also works. When no browser tool is connected, `muxer:pilot` stops and reports the missing prerequisite without driving anything.

## Configuration

- `MUXER_GUARD=off`: turns off the PreToolUse default-model guard.
- `MUXER_BUILTIN_AGENT_MODEL=<alias>`: changes the model alias that the guard injects (default `opus`).
- `MUXER_REPORT=off`: disables the after-task cost line while leaving the context reminder active (see the nudges section).
- `MUXER_REPORT=always`: prints the cost line after every turn that spent anything.
- `MUXER_REPORT_MIN_USD=<n>`: sets the savings threshold for the cost line (default `0.25`).
- `MUXER_EVAL=off|on|full`: forces the eval mode. It outranks the per-session and saved settings.
- `MUXER_EVAL_HOOKS=block|remind|off`: how the eval hooks act. `block` is the default. `remind` lets a builder brief with no contract through with a reminder and skips the report check. `off` disables both checks.
- `MUXER_PROMPT_LINT=remind|block|off`: how the prompt lint acts. `remind` is the default. `block` denies a subagent call whose brief has a finding. `off` turns off the brief hook and the session-start line.
- `MUXER_PROMPT_LINT_RULES=<ids>|all`: the rules the brief hook runs, comma-separated. The default is `booster,verification-ritual,reasoning-scaffold,intermediate-review`.
- `MUXER_NUDGES=off`: disables all 4 nudges. Creating `~/.cache/muxer/nudges.off` does the same and also takes effect in sessions that are already running.
- `MUXER_CHAIN=off`: disables the lookup chain nudge.
- `MUXER_CHAIN_WARN=<n>`: consecutive lookup turns before the nudge fires, and the interval at which it repeats (default `4`).
- `MUXER_CHAIN_TOOLS=<names>`: tool names that count a turn as a lookup turn (default `Bash|Read|Grep|Glob`).
- `MUXER_CHAIN_NEUTRAL=<names>`: tool names that neither increment nor reset the lookup chain (default `TodoWrite|TaskCreate|TaskUpdate|TaskGet|TaskList|ToolSearch`).
- `MUXER_AGENT_SIZE=off`: disables the agent size note.
- `MUXER_AGENT_WARN_TOKENS=<n>`: peak subagent context at which the agent size note fires (default `150000`). The session policy quotes the same figure as the target size to stay under when cutting tasks.
- `MUXER_AGENT_HARD_TOKENS=<n>`: peak subagent context at which the agent size note switches to firmer wording (default `250000`).
- `MUXER_RESUME=off`: disables the resume guard.
- `MUXER_IDLE_MIN=<n>`: minutes since the last model response before the prompt cache counts as expired (default `60`). Claude Code requests the 1-hour cache only on a Claude subscription within the plan's included usage; on an API key, a cloud provider, or usage credits past the plan's limit, the main conversation uses a 5-minute cache unless `promptCacheTtl` is set to `1h`, so set `MUXER_IDLE_MIN=5` there.
- `MUXER_RESUME_WARN_TOKENS=<n>`: session context size at which the resume guard triggers (default `150000`).
- `MUXER_RESUME_ENTRYPOINTS=<values>`: values of `CLAUDE_CODE_ENTRYPOINT` treated as interactive sessions (default `cli`).
- `MUXER_RESUME_MACHINE_RE=<pattern>`: pattern matching prompts not typed by a person; the guard never blocks a match.
- `MUXER_CONTEXT=off`: disables the context reminder in the Stop report.
- `MUXER_CONTEXT_WARN_TOKENS=<n>`: main context size at which the reminder first fires (default `200000`). The hand-off rule in the session policy quotes the same figure.
- `MUXER_CONTEXT_STEP_TOKENS=<n>`: additional context growth between repeat reminders (default `50000`).
- `MUXER_STATUS_AMBER_TOKENS=<n>`: context size at which the status line's context segment turns amber (default `200000`).
- `MUXER_STATUS_RED_TOKENS=<n>`: context size at which the status line's context segment turns red (default `300000`).
- `NO_COLOR=<any value>`: disables colour in the status line.
- `MUXER_REFS_CMD=<path>`: a reference library command. When set, the orchestrator is told to run `<path> find QUERY --kind KIND --limit 3` to get reference images for visual comparisons.

Inside a session, `/mux` shows the routing table along with the cost model and session economics. `/mux eval` shows or sets the eval mode, and `/mux failures` summarises the failure log.

## Limits

- Routing is advisory for the orchestrator, since it chooses which agent to spawn. The hard guarantees are the per-agent `model:` pins and the PreToolUse guard.
- The orchestrator's own context, including prompt-cache re-reads, always bills at the session model's rate. If a session will be mostly reading and chatting instead of directing work, run it on a cheaper model from the start.
- `muxer` prices everything at API list rates and does not know how a subscription plan counts usage. If you are on a plan, watch `/usage` to see the effect on your own plan.
- The eval hooks check only that a contract and a Checks section are present, not that the evidence in them is true.
- The eval tool passes no login for outside CLIs into a run, so the second-model review (mode `full`) cannot be measured through the offline suite.

## Tests

A hermetic test suite covers the plugin manifests and 12 scripts (`scripts/session-policy.sh`, `scripts/guard-model.sh`, `scripts/report-cost.sh`, `scripts/eval-mode.sh`, `scripts/guard-contract.sh`, `scripts/check-report.sh`, `scripts/check-prompts.sh`, `scripts/prompt-lint.sh`, `scripts/log-review-fail.sh`, `scripts/log-failure.sh`, `scripts/log-taste.sh`, `evals/run.sh`). Run it from the repo root:

```bash
tests/run.sh            # every suite
tests/run.sh report     # only suites whose filename matches "report"
```

The optional argument is a name filter, so `tests/run.sh guard` runs only the guard-model checks. A passing run prints `ALL GREEN`.

Dependencies are `bash` and `jq`, the same tools the hooks themselves need. When the `claude` CLI is on your `PATH`, the manifest suite also runs `claude plugin validate`, and skips that single check cleanly when `claude` is absent.

The tests never touch your real setup. Every invocation overrides `HOME` to a throwaway directory and strips `MUXER_*` from the environment, leaving `~/.cache/muxer` and your shell config untouched.
