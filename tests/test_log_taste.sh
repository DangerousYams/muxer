#!/bin/bash
# log-taste.sh: the accept/reject log for visual work. Checks what `add` copies and
# appends (relative paths, ref handling, reason cleanup, name clashes), how `recent`
# picks and orders decisions (accept/reject balance, fill, --kind, missing copies,
# malformed lines), usage errors and the jq-missing path.
# Every case uses a fresh temp dir as root, so no real project is touched.
set -u
here=$(cd "$(dirname "$0")" && pwd)
. "$here/helpers.sh"
S="$here/../scripts/log-taste.sh"

tmp=$(mktemp -d "${TMPDIR:-/tmp}/muxer-taste-test.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
tmp=$(cd "$tmp" && pwd)
mkdir -p "$tmp/in/a" "$tmp/in/b" "$tmp/empty-path"
printf 'shot\n' > "$tmp/in/shot.png"
printf 'other\n' > "$tmp/in/other.png"
printf 'one\n' > "$tmp/in/a/same.png"
printf 'two\n' > "$tmp/in/b/same.png"

n_root=0
new_root() { # sets ROOT to a fresh empty directory
  n_root=$((n_root + 1))
  ROOT="$tmp/root$n_root"
  mkdir -p "$ROOT"
}
run() { /bin/bash "$S" "$@"; }
log_lines() { # number of lines in the log (0 when absent)
  if [ -f "$ROOT/.muxer/taste.jsonl" ]; then
    wc -l < "$ROOT/.muxer/taste.jsonl" | tr -d ' '
  else
    echo 0
  fi
}
last_record() { tail -n 1 "$ROOT/.muxer/taste.jsonl"; }
exists() { [ -e "$1" ] && echo yes || echo no; }
add() { # verdict reason [extra args...]
  local v="$1" r="$2"; shift 2
  run add --root "$ROOT" --verdict "$v" --image "$tmp/in/shot.png" --reason "$r" "$@" >/dev/null
}

# --- add: basic record ---
new_root
out=$(run add --root "$ROOT" --verdict accept --image "$tmp/in/shot.png" --reason "clean grid"; echo "rc=$?")
rel=$(printf '%s\n' "$out" | sed -n 's/^recorded: accept //p')
assert_contains "add prints the recorded line" "recorded: accept .muxer/taste/" "$out"
assert_contains "add exits 0" "rc=0" "$out"
assert_eq "the image copy exists under .muxer/taste/" "yes" "$(exists "$ROOT/$rel")"
assert_eq "the copy has the same bytes as the image" "shot" "$(cat "$ROOT/$rel")"
case "$rel" in
  .muxer/taste/[0-9]*T[0-9]*Z-shot.png) _ok "copy name is <UTC timestamp>-<basename>" ;;
  *) _bad "copy name is <UTC timestamp>-<basename>" ".muxer/taste/<stamp>-shot.png" "$rel" ;;
esac
rec=$(last_record)
assert_valid_json "the appended line is valid JSON" "$rec"
assert_jq "record has exactly the spec keys" 'keys | join(",")' \
  "image,judge,kind,reason,ref,ts,verdict" "$rec"
assert_jq "stored image is the relative copy path" '.image' "$rel" "$rec"
assert_jq "verdict is stored" '.verdict' "accept" "$rec"
assert_jq "ts is a UTC ISO timestamp" \
  '.ts | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$")' "true" "$rec"
assert_jq "absent ref, kind and judge are null" '[.ref, .kind, .judge] | map(. == null) | all' "true" "$rec"
assert_eq "one line in the log" "1" "$(log_lines)"

# --- add: optional fields ---
out=$(run add --root "$ROOT" --verdict reject --image "$tmp/in/shot.png" --reason "too busy" \
  --ref "https://example.test/ref/42" --kind " game-ui " --judge "Is the HUD readable at a glance?")
rec=$(last_record)
assert_jq "a ref that is not a file is stored as given" '.ref' "https://example.test/ref/42" "$rec"
assert_jq "kind is stored trimmed" '.kind' "game-ui" "$rec"
assert_jq "judge is stored" '.judge' "Is the HUD readable at a glance?" "$rec"
assert_eq "two lines in the log" "2" "$(log_lines)"

out=$(run add --root "$ROOT" --verdict accept --image "$tmp/in/shot.png" --reason "ok" --ref "$tmp/in/other.png")
rec=$(last_record)
ref_rel=$(printf '%s' "$rec" | jq -r '.ref')
case "$ref_rel" in
  .muxer/taste/*-other.png) _ok "a ref that is a file is stored as a relative copy path" ;;
  *) _bad "a ref that is a file is stored as a relative copy path" ".muxer/taste/<stamp>-other.png" "$ref_rel" ;;
esac
assert_eq "the ref copy exists with the same bytes" "other" "$(cat "$ROOT/$ref_rel" 2>/dev/null)"

# --- add: name clashes never overwrite ---
new_root
run add --root "$ROOT" --verdict accept --image "$tmp/in/a/same.png" --reason "x" --ref "$tmp/in/b/same.png" >/dev/null
rec=$(last_record)
img_rel=$(printf '%s' "$rec" | jq -r '.image')
ref_rel=$(printf '%s' "$rec" | jq -r '.ref')
assert_eq "image and ref with one basename get different copy names" "yes" \
  "$([ "$img_rel" != "$ref_rel" ] && echo yes || echo no)"
assert_eq "both clashing copies keep their own bytes" "one two" \
  "$(cat "$ROOT/$img_rel") $(cat "$ROOT/$ref_rel")"
for i in 1 2 3; do run add --root "$ROOT" --verdict reject --image "$tmp/in/a/same.png" --reason "r$i" >/dev/null; done
assert_eq "repeated adds of one image keep every copy" "5" "$(ls "$ROOT/.muxer/taste" | wc -l | tr -d ' ')"
assert_eq "repeated adds store distinct image paths" "4" \
  "$(jq -r '.image' "$ROOT/.muxer/taste.jsonl" | sort -u | wc -l | tr -d ' ')"

# --- add: reason cleanup ---
new_root
add accept "   spacing
	is    even   "
assert_jq "reason is trimmed and whitespace runs collapse to one space" '.reason' "spacing is even" "$(last_record)"
long=$(printf 'é%.0s' $(seq 1 350))
add accept "$long"
assert_jq "reason is cut to 300 characters" '.reason | length' "300" "$(last_record)"

# --- add: default root is the current directory ---
new_root
out=$(cd "$ROOT" && /bin/bash "$S" add --verdict accept --image "$tmp/in/shot.png" --reason "cwd")
assert_eq "without --root the log goes in the current directory" "1" "$(log_lines)"

# --- add: paths that start with "-" are files, not options ---
new_root
printf 'dash\n' > "$tmp/in/-dash.png"
printf 'dref\n' > "$tmp/in/-ref.png"
out=$(cd "$tmp/in" && /bin/bash "$S" add --root "$ROOT" --verdict reject --image -dash.png \
  --ref -ref.png --reason "dash name"; echo "rc=$?")
assert_contains "an image named -dash.png is recorded" "recorded: reject .muxer/taste/" "$out"
assert_contains "an image named -dash.png exits 0" "rc=0" "$out"
rec=$(last_record)
assert_eq "the -dash.png copy has its bytes" "dash" "$(cat "$ROOT/$(printf '%s' "$rec" | jq -r '.image')")"
assert_eq "the -ref.png copy has its bytes" "dref" "$(cat "$ROOT/$(printf '%s' "$rec" | jq -r '.ref')")"
mkdir -p "$tmp/in/-root"
out=$(cd "$tmp/in" && /bin/bash "$S" add --root -root --verdict accept --image shot.png --reason "dash root"; echo "rc=$?")
assert_contains "a root named -root is entered" "rc=0" "$out"
assert_eq "the log goes in the -root directory" "1" \
  "$(wc -l < "$tmp/in/-root/.muxer/taste.jsonl" 2>/dev/null | tr -d ' ')"

# --- add: a log without a final newline still gets one record per line ---
new_root
mkdir -p "$ROOT/.muxer"
printf '{"verdict":"accept","image":"x"}' > "$ROOT/.muxer/taste.jsonl"
add reject "after"
assert_jq "record after a missing final newline is on its own line" '.reason' "after" "$(last_record)"
assert_eq "the log now has two lines" "2" "$(log_lines)"

# --- recent: 3 accepts then 1 reject ---
new_root
add accept "a1"; add accept "a2"; add accept "a3"; add reject "r1"
out=$(run recent --root "$ROOT" --n 4)
assert_eq "recent --n 4 prints 4 lines" "4" "$(printf '%s\n' "$out" | grep -c .)"
assert_eq "newest first, the reject among them" "r1 a3 a2 a1" \
  "$(printf '%s\n' "$out" | sed 's/.*reason: //' | tr '\n' ' ' | sed 's/ $//')"
first=$(printf '%s\n' "$out" | head -n 1)
case "$first" in
  "reject  $ROOT/.muxer/taste/"*"-shot.png  ref: -  reason: r1") _ok "line format with absolute image path and ref: -" ;;
  *) _bad "line format with absolute image path and ref: -" "reject  $ROOT/.muxer/taste/<copy>  ref: -  reason: r1" "$first" ;;
esac
assert_eq "recent with no --n defaults to 4" "$out" "$(run recent --root "$ROOT")"

# --- recent: balance and fill ---
new_root
for i in 1 2 3 4 5; do add accept "a$i"; add reject "r$i"; done
reasons() { run recent --root "$ROOT" "$@" | sed 's/.*reason: //' | tr '\n' ' ' | sed 's/ $//'; }
assert_eq "n=4 takes the 2 newest accepts and 2 newest rejects" "r5 a5 r4 a4" "$(reasons --n 4)"
assert_eq "n=3 takes 2 accepts (ceil) and 1 reject" "2" \
  "$(run recent --root "$ROOT" --n 3 | grep -c '^accept  ')"
assert_eq "n=3 order is newest first" "r5 a5 a4" "$(reasons --n 3)"
assert_eq "n=1 takes 1 accept" "a5" "$(reasons --n 1)"
assert_eq "n=0 prints nothing" "" "$(reasons --n 0)"

new_root
add reject "r1"; add reject "r2"; add accept "a1"; add reject "r3"; add reject "r4"
assert_eq "one accept: rejects fill the rest" "r4 r3 a1 r2" "$(reasons --n 4)"
new_root
add accept "a1"; add accept "a2"; add accept "a3"
assert_eq "no rejects: accepts fill all" "a3 a2 a1" "$(reasons --n 4)"

# --- recent: --kind, missing copies, malformed lines ---
new_root
add accept "web1" --kind website; add reject "game1" --kind game-ui; add accept "web2" --kind website
assert_eq "--kind keeps only that kind" "web2 web1" "$(reasons --kind website)"
assert_eq "--kind with no matches prints nothing" "" "$(reasons --kind animation)"

new_root
add accept "keep"; add accept "gone"
gone=$(last_record | jq -r '.image')
rm -f "$ROOT/$gone"
assert_eq "a decision whose image copy is gone is skipped" "keep" "$(reasons)"

new_root
add accept "good1"
printf 'not json\n\n[1,2]\n{"verdict":"maybe","image":"x"}\n{"verdict":"accept"}\n{"verdict":"reject","image":' \
  >> "$ROOT/.muxer/taste.jsonl"
printf '\n' >> "$ROOT/.muxer/taste.jsonl"
add reject "good2"
out=$(run recent --root "$ROOT"; echo "rc=$?")
assert_eq "malformed lines are skipped" "good2
good1
rc=0" "$(printf '%s\n' "$out" | sed 's/.*reason: //')"

new_root
out=$(run recent --root "$ROOT" 2>&1; echo "rc=$?")
assert_eq "no log: prints nothing and exits 0" "rc=0" "$out"
mkdir -p "$ROOT/.muxer"; : > "$ROOT/.muxer/taste.jsonl"
out=$(run recent --root "$ROOT" 2>&1; echo "rc=$?")
assert_eq "empty log: prints nothing and exits 0" "rc=0" "$out"

new_root
add accept "with ref" --ref "$tmp/in/other.png"
out=$(run recent --root "$ROOT")
assert_contains "a copied ref is printed as an absolute path" "ref: $ROOT/.muxer/taste/" "$out"

# --- usage errors ---
new_root
usage_case() { # desc args...
  local desc="$1"; shift
  local err rc
  err=$(run "$@" 2>&1 >/dev/null); rc=$?
  assert_eq "$desc exits 2" "2" "$rc"
  assert_contains "$desc explains on stderr" "log-taste:" "$err"
}
I="$tmp/in/shot.png"
usage_case "missing image file" add --root "$ROOT" --verdict accept --image "$tmp/in/nope.png" --reason "x"
assert_eq "missing image file appends nothing" "0" "$(log_lines)"
assert_eq "missing image file creates no .muxer dir" "no" "$(exists "$ROOT/.muxer")"
usage_case "no command"
usage_case "unknown command" frobnicate
usage_case "bad verdict" add --root "$ROOT" --verdict maybe --image "$I" --reason "x"
usage_case "no verdict" add --root "$ROOT" --image "$I" --reason "x"
usage_case "no image" add --root "$ROOT" --verdict accept --reason "x"
usage_case "image is a directory" add --root "$ROOT" --verdict accept --image "$tmp/in" --reason "x"
usage_case "no reason" add --root "$ROOT" --verdict accept --image "$I"
usage_case "blank reason" add --root "$ROOT" --verdict accept --image "$I" --reason "
 "
usage_case "option without a value" add --root "$ROOT" --verdict accept --image "$I" --reason
usage_case "option given twice" add --root "$ROOT" --verdict accept --verdict reject --image "$I" --reason "x"
usage_case "unknown option" add --root "$ROOT" --verdict accept --image "$I" --reason "x" --colour red
usage_case "recent option on add" add --root "$ROOT" --verdict accept --image "$I" --reason "x" --n 2
usage_case "add option on recent" recent --root "$ROOT" --verdict accept
usage_case "stray argument" recent --root "$ROOT" extra
usage_case "--n not a number" recent --root "$ROOT" --n four
usage_case "--n negative" recent --root "$ROOT" --n -1
usage_case "root that does not exist" recent --root "$tmp/no-such-dir"
assert_eq "usage errors appended nothing" "0" "$(log_lines)"
out=$(run add --root "$ROOT" --verdict maybe --image "$I" --reason "x" 2>/dev/null)
assert_silent "usage error prints nothing on stdout" "$out"

# --- jq missing ---
new_root
err=$(PATH="$tmp/empty-path" /bin/bash "$S" add --root "$ROOT" --verdict accept --image "$I" --reason "x" 2>&1 >/dev/null); rc=$?
assert_eq "without jq add exits 0" "0" "$rc"
assert_eq "without jq add says so on stderr" "log-taste: jq not found, nothing recorded" "$err"
assert_eq "without jq nothing is written" "no" "$(exists "$ROOT/.muxer")"
out=$(PATH="$tmp/empty-path" /bin/bash "$S" recent --root "$ROOT" 2>/dev/null; echo "rc=$?")
assert_eq "without jq recent prints nothing and exits 0" "rc=0" "$out"

finish
