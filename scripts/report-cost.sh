#!/bin/bash
# muxer cost hook. Two modes:
#   report-cost.sh            (Stop)         print spend vs un-muxed cost since the last report,
#                                            the main context size, and a hand-off reminder
#   report-cost.sh baseline   (SessionStart) record current totals silently so the first
#                                            report covers this session's new work only,
#                                            never the transcript's whole history
# Report mode also does three things through nudge-lib.sh (skipped when that file is
# missing, in which case the cost line is the only output, as before):
#   - appends " Main context: 212k." to the cost line, read from the main transcript's tail;
#   - writes the number of scheduled tasks and loops (stdin's session_crons) to
#     <dir>/SID.crons, for the other nudges. Claude Code sends session_crons only when
#     its task registry is reachable, so when the key is absent or not an array the
#     file is left as it is;
#   - once per bucket of context size, adds a hand-off reminder to the message and queues
#     a matching note for the model. Buckets: 0 below WARN, then 1 + (tokens - WARN) / STEP.
#     The last bucket is kept in <dir>/SID.ctxb; a smaller one (after a compact or clear)
#     is stored silently, so the reminder comes back once the context grows again.
# Output is one {"systemMessage": ...}: the cost line, a newline, then the reminder, or
# whichever of the two is present. <dir> is ${MUXER_CACHE_DIR:-$HOME/.cache/muxer} and
# also holds the cost state SID.json.
# Environment:
#   MUXER_REPORT=off|always        off: no cost line (the context features still run);
#                                  always: speak even when savings are tiny
#   MUXER_REPORT_MIN_USD           savings needed before the cost line shows (0.25)
#   MUXER_CONTEXT=off              no hand-off reminder
#   MUXER_CONTEXT_WARN_TOKENS      first reminder at this context size (200000)
#   MUXER_CONTEXT_STEP_TOKENS      one more reminder every STEP tokens above it (50000)
#   MUXER_NUDGES=off, <dir>/nudges.off   master switch: no reminder and no SID.crons
# Fail-open: on any problem, exit 0 silently.
set -u

command -v jq >/dev/null 2>&1 || exit 0
dir=$(cd "$(dirname "$0")" 2>/dev/null && pwd) || exit 0
mode="${1:-report}"

# The price table lives in prices.jq next to this script. Without it there is nothing
# to price, so the cost line is off. Baseline mode only records cost totals, so it has
# nothing to do when the cost report is off.
report_on=1
[ "${MUXER_REPORT:-on}" = "off" ] && report_on=0
[ -f "$dir/prices.jq" ] || report_on=0
[ "$mode" = "baseline" ] && [ "$report_on" = "0" ] && exit 0

# The context features need nudge-lib.sh next to this script. Baseline mode uses only
# its nudge_dir, so both modes keep the cost state in the same place.
nudges=0
if [ -f "$dir/nudge-lib.sh" ] && . "$dir/nudge-lib.sh" >/dev/null 2>&1; then
  nudges=1
  for fn in nudge_dir nudge_off nudge_sid nudge_k nudge_ctx nudge_note_add nudge_handoff_show; do
    command -v "$fn" >/dev/null 2>&1 || nudges=0
  done
fi
[ "$report_on" = "1" ] || [ "$nudges" = "1" ] || exit 0

input=$(cat 2>/dev/null || true)
transcript=$(printf '%s' "$input" | jq -r '.transcript_path // ""' 2>/dev/null)
session_id=$(printf '%s' "$input" | jq -r '.session_id // ""' 2>/dev/null)
[ -n "$session_id" ] || exit 0

min_usd="${MUXER_REPORT_MIN_USD:-0.25}"
if [ "$nudges" = "1" ]; then
  state_dir=$(nudge_dir) || exit 0
else
  state_dir="${HOME}/.cache/muxer"
fi
state_file="${state_dir}/${session_id}.json"

# Collect main transcript + per-subagent transcripts.
files=()
if [ -n "$transcript" ] && [ -f "$transcript" ]; then
  files=("$transcript")
  subdir="${transcript%.jsonl}/subagents"
  if [ -d "$subdir" ]; then
    for f in "$subdir"/agent-*.jsonl; do
      [ -f "$f" ] && files+=("$f")
    done
  fi
fi

# One jq pass: dedup assistant rows by message id (streaming rewrites rows),
# bucket cost by model family, price actual vs counterfactual-at-main-model.
# The counterfactual walks the rows in time order and prices each delegated turn at
# the main-loop model id in use at that moment, so a session that switches models
# mid-way keeps a stable running total. Rows without a timestamp fall back to input
# order (main transcript first). Main-loop turns always count at their own rate.
# Pricing: cost() from prices.jq, per row at that row's own model id, so version
# differences and the Haiku 5.5 prompt-size tier apply. Cache read, 5m write and
# 1h write rates come from the same table. Rows prices.jq cannot price are skipped.
totals=""
if [ "$report_on" = "1" ] && [ "${#files[@]}" -gt 0 ]; then
  totals=$(jq -n -L "$dir" --arg main "$transcript" '
    include "prices";
    def fam(m): if (m|test("fable|mythos")) then "fable"
      elif (m|test("opus")) then "opus"
      elif (m|test("sonnet")) then "sonnet"
      elif (m|test("haiku")) then "haiku"
      else null end;

    [ inputs
      | select(.type=="assistant" and .message.usage != null)
      | {sc: ((input_filename != $main) or (.isSidechain == true)),
         id: (.message.id // .uuid // "noid"),
         ts: (.timestamp // ""),
         model: (.message.model // ""),
         u: {tin: (.message.usage.input_tokens // 0),
             cr:  (.message.usage.cache_read_input_tokens // 0),
             c5:  (.message.usage.cache_creation.ephemeral_5m_input_tokens
                    // (.message.usage.cache_creation_input_tokens // 0)),
             c1:  (.message.usage.cache_creation.ephemeral_1h_input_tokens // 0),
             out: (.message.usage.output_tokens // 0)}}
      | select(fam(.model) != null and price(.model; 0) != null) ]
    | to_entries | map(.value + {n: .key})
    | group_by(.id) | map(.[-1])
    | sort_by([.ts, .n])
    | . as $rows
    | ([$rows[] | select(.sc|not)] | if length==0 then null else .[0].model end) as $first
    | if $first == null then empty else
      reduce $rows[] as $r (
        {cur: $first, actual: 0, counter: 0, fable: 0, opus: 0, sonnet: 0, haiku: 0, delegations: 0};
        ($r.model|fam(.)) as $f
        | (if $r.sc then .cur else $r.model end) as $cur
        | cost($r.model; $r.u) as $a
        | .cur = $cur
        | .actual += $a
        | .counter += cost($cur; $r.u)
        | .[$f] += $a
        | .delegations += (if $r.sc then 1 else 0 end))
      | {actual, counter, fable, opus, sonnet, haiku, main: (.cur|fam(.)), delegations}
      end
  ' "${files[@]}" 2>/dev/null)
fi

write_state() {
  mkdir -p "$state_dir" 2>/dev/null || return 0
  if [ -n "$totals" ]; then
    printf '%s' "$totals" \
      | jq '{v:2, a:.actual, c:.counter, fable, opus, sonnet, haiku}' > "$state_file" 2>/dev/null
  else
    jq -n '{v:2, a:0, c:0, fable:0, opus:0, sonnet:0, haiku:0}' > "$state_file" 2>/dev/null
  fi
}

if [ "$mode" = "baseline" ]; then
  write_state
  exit 0
fi

# Per-model breakdown, skipping models that spent under half a cent.
parts=""
part() {
  awk -v v="$2" 'BEGIN{exit (v>=0.005)?0:1}' || return 0
  p=$(printf '%s $%.2f%s' "$1" "$2" "$3")
  parts="${parts:+$parts + }$p"
}

# Report mode from here. cost_line sets cost_msg when the cost line should show.
cost_msg=""
cost_line() {
  # No transcript data -> nothing to say.
  [ -n "$totals" ] || return 0

  # No baseline means we cannot tell this session's new work apart from the
  # transcript's history (resumed sessions carry hours of it). Set the baseline
  # silently; the next report will be a true delta.
  if [ ! -f "$state_file" ]; then
    write_state
    return 0
  fi

  # State written before v2 priced every turn at one arbitrary main-loop model, so in a
  # session that switched models its counterfactual is not comparable with this version's.
  # Hook scripts hot-swap into running sessions, so treat an old or unreadable state file
  # like a missing baseline: rewrite it silently and report from the next stretch on.
  if [ "$(jq -r '.v // 1' "$state_file" 2>/dev/null)" != "2" ]; then
    write_state
    return 0
  fi

  main_fam=$(printf '%s' "$totals" | jq -r .main)
  delegations=$(printf '%s' "$totals" | jq -r .delegations)

  # Deltas since last report; decide whether to speak. The state file may have
  # been written by a different plugin version (hook scripts hot-swap into
  # running sessions), so only show the per-model breakdown when its parts
  # actually sum to the total delta.
  read -r report showparts da dc dsave pct d_fable d_opus d_sonnet d_haiku <<EOF
$(jq -rn --argjson t "$totals" --slurpfile prev "$state_file" \
         --arg min "$min_usd" --arg mode "${MUXER_REPORT:-on}" '
  $prev[0] as $p
  | ($t.actual  - ($p.a // 0)) as $da
  | ($t.counter - ($p.c // 0)) as $dc
  | ($dc - $da) as $ds
  | (if $dc > 0 then ($ds / $dc * 100 | round) else 0 end) as $pct
  | (($t.delegations > 0)
     and (($ds >= ($min|tonumber)) or ($mode == "always" and $da > 0.005))) as $go
  | ($t.fable  - ($p.fable  // 0)) as $df
  | ($t.opus   - ($p.opus   // 0)) as $do
  | ($t.sonnet - ($p.sonnet // 0)) as $dn
  | ($t.haiku  - ($p.haiku  // 0)) as $dh
  | (if ((($df+$do+$dn+$dh) - $da) | fabs) <= (0.011 + $da * 0.02)
     then 1 else 0 end) as $consistent
  | [(if $go then 1 else 0 end), $consistent, $da, $dc, $ds, $pct, $df, $do, $dn, $dh]
  | @tsv' | tr '\t' ' ')
EOF
  [ "${report:-0}" = "1" ] || return 0

  if [ "${showparts:-0}" = "1" ]; then
    part fable  "$d_fable"  ""
    part opus   "$d_opus"   ""
    part sonnet "$d_sonnet" ""
    part haiku  "$d_haiku"  ""
  fi

  da=$(printf '%.2f' "$da"); dc=$(printf '%.2f' "$dc"); dsave=$(printf '%.2f' "$dsave")
  msg="muxer: this stretch cost ~\$${da}"
  [ -n "$parts" ] && msg="${msg} (${parts})"
  msg="${msg} vs ~\$${dc} all-${main_fam}. Saved ~\$${dsave} (${pct}%)."

  write_state
  cost_msg="$msg"
}
[ "$report_on" = "1" ] && cost_line

# int_or VALUE DEFAULT MIN: sets int_val to VALUE as a plain integer when it is one of
# at most 15 digits and at least MIN, else to DEFAULT.
int_or() {
  int_val="$2"
  case "${1:-}" in ''|*[!0-9]*) return 0 ;; esac
  [ "${#1}" -le 15 ] || return 0
  [ "$((10#$1))" -ge "$3" ] || return 0
  int_val=$((10#$1))
}

# write_int FILE N: store N unless FILE already holds it. Fails when the write fails.
write_int() {
  local cur=""
  [ -f "$1" ] && read -r cur < "$1" 2>/dev/null
  [ "$cur" = "$2" ] && return 0
  mkdir -p "$state_dir" 2>/dev/null && printf '%s\n' "$2" > "$1" 2>/dev/null
}

ctx_msg=""
tokens=""
if [ "$nudges" = "1" ]; then
  ctx=$(nudge_ctx "$transcript" 2>/dev/null) || ctx=""
  tokens="${ctx%% *}"
  case "$tokens" in ''|*[!0-9]*) tokens="" ;; esac
  [ "${#tokens}" -le 15 ] || tokens=""
fi

if [ -n "$tokens" ]; then
  k=$(nudge_k "$tokens" 2>/dev/null) || k=""
  [ -n "$cost_msg" ] && [ -n "$k" ] && cost_msg="${cost_msg} Main context: ${k}."

  sid=$(nudge_sid "$session_id" 2>/dev/null) || sid=""
  if [ -n "$sid" ] && [ -n "$k" ]; then
    # One jq call for both fields; tabs and newlines in cwd become spaces so the line
    # splits cleanly.
    IFS=$'\t' read -r crons cwd <<EOF
$(printf '%s' "$input" | jq -r '[(.session_crons | if type == "array" then length else "-" end),
    (.cwd // "" | tostring | gsub("[\t\n\r]"; " "))] | @tsv' 2>/dev/null)
EOF
    # crons is "-" when session_crons is absent or not an array (a placeholder, since an
    # empty field would let read shift cwd into crons). The count is then unknown, so
    # int_or gives "" and SID.crons keeps whatever it held.
    int_or "${crons:-}" "" 0; crons="$int_val"

    if [ -n "$crons" ] && ! nudge_off "" 2>/dev/null; then
      write_int "$state_dir/$sid.crons" "$crons"
    fi

    if ! nudge_off MUXER_CONTEXT 2>/dev/null; then
      int_or "${MUXER_CONTEXT_WARN_TOKENS:-}" 200000 0; warn="$int_val"
      int_or "${MUXER_CONTEXT_STEP_TOKENS:-}" 50000 1; step="$int_val"
      tok=$((10#$tokens))
      if [ "$tok" -lt "$warn" ]; then
        bucket=0
      else
        bucket=$((1 + (tok - warn) / step))
      fi
      bfile="$state_dir/$sid.ctxb"
      last=""
      [ -f "$bfile" ] && read -r last < "$bfile" 2>/dev/null
      int_or "$last" 0 0; last="$int_val"
      # Remind only when the new bucket is stored, so a write failure cannot repeat
      # the reminder on every turn.
      if [ "$bucket" -ne "$last" ] && write_int "$bfile" "$bucket" \
         && [ "$bucket" -gt "$last" ]; then
        ho=$(nudge_handoff_show "${cwd:-}" 2>/dev/null) || ho=""
        [ -n "$ho" ] || ho="a hand-off file under ~/.claude/evidence"
        ctx_msg="muxer: main context is ${k}. At the next phase boundary, have the session write ${ho} and restart from it."
        nudge_note_add "$sid" "muxer: main context is ${k}. At the next phase boundary write ${ho} and tell the user to restart the session." 2>/dev/null
      fi
    fi
  fi
fi

out="$cost_msg"
[ -n "$ctx_msg" ] && out="${out:+$out
}$ctx_msg"
[ -n "$out" ] || exit 0
jq -n --arg m "$out" '{systemMessage:$m}'
exit 0
