#!/bin/bash
# muxer status line. Claude Code pipes its status line JSON on stdin and shows the
# first line this prints:
#   Fable 5.2 | ctx 212k | $12.35 | 7d 41%
# model.display_name (else model.id, else left out), context_window.total_input_tokens
# rounded to the nearest thousand, cost.total_cost_usd to the cent, and
# rate_limits.seven_day.used_percentage (left out when absent: non-subscribers, and
# before the first API response).
# Only the ctx segment is coloured: amber at or over MUXER_STATUS_AMBER_TOKENS
# (default 200000), red at or over MUXER_STATUS_RED_TOKENS (default 300000).
# A non-empty NO_COLOR turns colour off.
# Claude Code runs this on every update, so it starts a single parser process and
# nothing else. Fail-open: on any problem, print nothing and exit 0.
set -u

# jq.exe on Windows ends lines with CRLF, which breaks string comparisons; -b keeps LF.
case "${OSTYPE:-}" in
  msys*|cygwin*) command -v jq >/dev/null 2>&1 && jq() { command jq -b "$@"; } ;;
esac
exec 2>/dev/null

command -v jq >/dev/null 2>&1 || exit 0

amber="${MUXER_STATUS_AMBER_TOKENS:-}"
red="${MUXER_STATUS_RED_TOKENS:-}"
case "$amber" in ''|*[!0-9]*) amber=200000 ;; esac
case "$red" in ''|*[!0-9]*) red=300000 ;; esac
color=1
[ -n "${NO_COLOR:-}" ] && color=0

# Stdin is read raw and parsed inside the filter, so malformed or empty input (or
# several JSON values) yields no output at all instead of a parse error or a half line.
jq -Rrs --argjson amber "$amber" --argjson red "$red" --argjson color "$color" '
  # A field of the wrong type counts as missing instead of blanking the line.
  def get(f): (try f catch null);
  def num(f): (get(f) | if type == "number" then . else 0 end);
  def str(f): (get(f) | if type == "string" and . != "" then . else null end);
  try (
    fromjson
    | select(type == "object")
    | (str(.model.display_name) // str(.model.id)) as $model
    | num(.context_window.total_input_tokens) as $tok
    | (num(.cost.total_cost_usd) * 100 | round) as $cents
    | get(.rate_limits.seven_day.used_percentage) as $week
    | "ctx \($tok / 1000 | round)k" as $ctx
    | (if $color == 0 then $ctx
       elif $tok >= $red then "\u001b[31m\($ctx)\u001b[0m"
       elif $tok >= $amber then "\u001b[33m\($ctx)\u001b[0m"
       else $ctx end) as $ctx
    | ($cents % 100) as $c
    | ("$\(($cents - $c) / 100)." + (if $c < 10 then "0" else "" end) + "\($c)") as $cost
    | [ $model, $ctx, $cost,
        (if ($week | type) == "number" then "7d \($week | round)%" else null end) ]
    | map(select(. != null))
    | join(" | ")
  ) catch empty
'
exit 0
