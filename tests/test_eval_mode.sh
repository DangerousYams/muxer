#!/bin/bash
# eval-mode.sh: the off|on|full switch for the eval layer. Checks source priority
# (env > session > saved > default), that bad values are skipped, set/clear for both
# scopes, the full -> on fallback when Neon is unavailable, and usage errors.
# Every run gets temp cache, state and HOME dirs and a PATH we control, and
# MUXER_EVAL is stripped, so the developer's real state and shell never leak in.
set -u
here=$(cd "$(dirname "$0")" && pwd)
. "$here/helpers.sh"
S="$here/../scripts/eval-mode.sh"

tmp=$(mktemp -d "${TMPDIR:-/tmp}/muxer-eval-test.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
C="$tmp/cache"
T="$tmp/state"
mkdir -p "$tmp/home" "$tmp/stub" "$tmp/nostub"
printf '#!/bin/sh\nexit 0\n' > "$tmp/stub/agy"
chmod +x "$tmp/stub/agy"
WITH_AGY="$tmp/stub:/usr/bin:/bin"
NO_AGY="$tmp/nostub:/usr/bin:/bin"
P="$WITH_AGY"

run() { # args... (env: P, plus any extra NAME=value set by the caller via `envs`)
  env -u MUXER_EVAL HOME="$tmp/home" MUXER_CACHE_DIR="$C" MUXER_STATE_DIR="$T" \
    PATH="$P" ${envs:-} /bin/bash "$S" "$@"
}
reset() { rm -rf "$C" "$T"; envs=""; P="$WITH_AGY"; }

# --- default ---
reset
assert_eq "no sources: get prints the default" "on" "$(run get)"
assert_eq "no sources: show names the default" "eval: on (source: default)" "$(run show)"
out=$(run get --session abc)
assert_eq "session id with no session file still gives the default" "on" "$out"

# --- each source alone ---
reset; envs="MUXER_EVAL=off"
assert_eq "env alone sets the mode" "off" "$(run get)"
assert_eq "env alone: show says env" "eval: off (source: env)" "$(run show)"

reset; mkdir -p "$C"; printf 'off\n' > "$C/s1.eval"
assert_eq "session file alone sets the mode" "eval: off (source: session)" "$(run show --session s1)"
assert_eq "session file is ignored without --session" "eval: on (source: default)" "$(run show)"
assert_eq "session file is ignored for another session" "on" "$(run get --session s2)"

reset; mkdir -p "$T"; printf 'off\n' > "$T/eval-mode"
assert_eq "saved file alone sets the mode" "eval: off (source: saved)" "$(run show)"

# --- priority ---
reset; mkdir -p "$C" "$T"
printf 'off\n' > "$T/eval-mode"; printf 'full\n' > "$C/s1.eval"; envs="MUXER_EVAL=on"
assert_eq "env beats session and saved" "eval: on (source: env)" "$(run show --session s1)"
envs=""
assert_eq "session beats saved" "eval: full (source: session)" "$(run show --session s1)"

# --- invalid content is skipped ---
reset; mkdir -p "$C" "$T"
printf 'off\n' > "$T/eval-mode"; printf 'loud\n' > "$C/s1.eval"; envs="MUXER_EVAL=bogus"
assert_eq "bad env and bad session file fall through to saved" \
  "eval: off (source: saved)" "$(run show --session s1)"
printf '' > "$C/s1.eval"; printf 'OFF\n' > "$T/eval-mode"; envs="MUXER_EVAL="
assert_eq "empty env, empty session file and bad saved file give the default" \
  "eval: on (source: default)" "$(run show --session s1)"
envs=""; printf 'full\r\n' > "$T/eval-mode"
assert_eq "saved file with CRLF line ending is read" "full" "$(run get)"
rm -f "$T/eval-mode"; mkdir -p "$T/eval-mode"
out=$(run get 2>&1; echo "rc=$?")
assert_eq "unreadable saved file (a directory): get prints default, exit 0, no stderr" \
  "on
rc=0" "$out"

# --- set / clear, session scope ---
reset
out=$(run set off --session s1)
assert_eq "set --session prints the new show line" "eval: off (source: session)" "$out"
assert_eq "set --session writes the session file" "off" "$(cat "$C/s1.eval")"
assert_eq "set --session leaves the saved file alone" "no" "$([ -e "$T/eval-mode" ] && echo yes || echo no)"
out=$(run clear --session s1)
assert_eq "clear --session prints the fallback show line" "eval: on (source: default)" "$out"
assert_eq "clear --session removes the file" "no" "$([ -e "$C/s1.eval" ] && echo yes || echo no)"
out=$(run clear --session s1; echo "rc=$?")
assert_eq "clear --session with no file is fine" "eval: on (source: default)
rc=0" "$out"

# --- set / clear, saved scope ---
reset
out=$(run set full --always)
assert_eq "set --always prints the new show line" "eval: full (source: saved)" "$out"
assert_eq "set --always writes the saved file" "full" "$(cat "$T/eval-mode")"
out=$(run clear --always; echo "rc=$?")
assert_eq "clear --always removes the file and shows the default" "eval: on (source: default)
rc=0" "$out"
assert_eq "clear --always removed the saved file" "no" "$([ -e "$T/eval-mode" ] && echo yes || echo no)"
out=$(run clear --always; echo "rc=$?")
assert_eq "clear --always with no file is fine" "eval: on (source: default)
rc=0" "$out"

# --- full degrades to on when Neon is unavailable ---
reset; mkdir -p "$T"; printf 'full\n' > "$T/eval-mode"
assert_eq "full with agy and agent stays full" "eval: full (source: saved)" "$(run show)"
assert_eq "full with agy and agent: get prints full" "full" "$(run get)"
P="$NO_AGY"
assert_eq "full without agy on PATH runs as on" \
  "eval: on (source: saved; full requested, Neon unavailable: agy not on PATH)" "$(run show)"
assert_eq "full without agy: get prints on" "on" "$(run get)"

P="$WITH_AGY"
mkdir -p "$tmp/plugin/scripts"
cp "$S" "$tmp/plugin/scripts/eval-mode.sh"
out=$(env -u MUXER_EVAL HOME="$tmp/home" MUXER_CACHE_DIR="$C" MUXER_STATE_DIR="$T" \
  PATH="$P" /bin/bash "$tmp/plugin/scripts/eval-mode.sh" show)
assert_eq "full without the neon-consult agent runs as on" \
  "eval: on (source: saved; full requested, Neon unavailable: neon-consult agent missing)" "$out"
envs="MUXER_EVAL=off"
assert_eq "off passes through even without agy" "off" "$(P="$NO_AGY" run get)"

# --- get prints one word only ---
reset; envs="MUXER_EVAL=full"
out=$(run get --session s1 2>&1)
assert_eq "get output is exactly one word and one line" "full" "$out"
assert_eq "get output has a single line" "1" "$(run get | wc -l | tr -d ' ')"

# --- usage errors ---
reset
usage_case() { # desc args...
  local desc="$1"; shift
  local err rc
  err=$(run "$@" 2>&1 >/dev/null); rc=$?
  assert_eq "$desc exits 2" "2" "$rc"
  assert_contains "$desc explains on stderr" "eval-mode:" "$err"
}
usage_case "no command"
usage_case "unknown command" frobnicate
usage_case "set with a bad mode" set bogus --always
assert_eq "set with a bad mode writes no file" "no" "$([ -e "$T/eval-mode" ] && echo yes || echo no)"
usage_case "set with no scope" set on
usage_case "set with both scopes" set on --always --session s1
usage_case "set with no mode" set --always
usage_case "clear with no scope" clear
usage_case "clear with a mode" clear on --always
usage_case "get with --always" get --always
usage_case "show with a mode" show on
usage_case "--session with no id" get --session
usage_case "unknown option" get --verbose
out=$(run set bogus --always 2>/dev/null)
assert_silent "usage error prints nothing on stdout" "$out"

# --- bad session ids ---
usage_case "session id with a slash" get --session ../evil
usage_case "session id with a dot" set on --session a.b
usage_case "empty session id" show --session ""
assert_eq "bad session id writes nothing" "no" "$([ -e "$C" ] && echo yes || echo no)"
assert_eq "session id with letters, digits, _ and - is accepted" \
  "eval: off (source: session)" "$(run set off --session Ab_9-x)"

finish
