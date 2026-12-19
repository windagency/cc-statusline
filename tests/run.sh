#!/usr/bin/env bash
# Tests for statusline.sh and install.sh. Usage: tests/run.sh
# STATUSLINE_BIN=<path> tests/run.sh runs the rendering tests against the Go
# program instead, skipping the bash-only ones (jq, the basic view, install.sh).
# Bash 3.2 compatible, like the scripts under test. Touches nothing outside a
# temporary directory: git cache and installer config are redirected there.
# The tests read the status of [[ ]] conditions on purpose (verdict "$(( $? == 0 ))").
# shellcheck disable=SC2319

set -u
cd "$(dirname "$0")/.." || exit 1
ROOT=$PWD
SCRIPT=$ROOT/statusline.sh
BASH_VERSION_UNDER_TEST=1
if [[ -n ${STATUSLINE_BIN:-} ]]; then SCRIPT=$STATUSLINE_BIN BASH_VERSION_UNDER_TEST=0; fi
INSTALL=$ROOT/install.sh
pass=0 fail=0

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
export XDG_RUNTIME_DIR=$WORK/runtime
mkdir -p "$XDG_RUNTIME_DIR"

ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() {
  fail=$((fail+1)); printf 'FAIL %s\n' "$1"
  if [[ -n ${2:-} ]]; then printf -- '---\n%s\n---\n' "$2"; fi
}
# verdict <name> <0|1 passed> [output to show on failure]
verdict() { if (( $2 )); then ok "$1"; else bad "$1" "${3:-}"; fi; }
skipped=0
skip() { skipped=$((skipped+1)); printf 'skip %s (%s)\n' "$1" "$2"; }
# bash_only <section>: true when testing the script, else reports the skip.
bash_only() {
  (( BASH_VERSION_UNDER_TEST )) && return 0
  skip "$1" "bash version only"; return 1
}
NOJQ='no-such-jq-command'

# Platform quirks. Git Bash on Windows emulates POSIX permissions, and its
# ln -s copies instead of linking unless Developer Mode is on.
case ${OSTYPE:-} in msys*|cygwin*|win*) WINDOWS=1 ;; *) WINDOWS=0 ;; esac
# Intel Macs, such as CI's macos-26-intel runner, run everything 3-5x slower
# than Apple Silicon, so the speed checks give them more room.
INTEL_MAC=0
[[ $(uname -s) == Darwin && $(uname -m) == x86_64 ]] && INTEL_MAC=1
touch "$WORK/.link-target"
if ln -s "$WORK/.link-target" "$WORK/.link-probe" 2>/dev/null && [[ -L $WORK/.link-probe ]]; then
  SYMLINKS=1; else SYMLINKS=0; fi

# native <path>: the path as a native Windows program reads it (C:/...),
# when testing the Go program on Windows; unchanged otherwise.
native() {
  if (( WINDOWS && ! BASH_VERSION_UNDER_TEST )) && [[ $1 == /* ]] && command -v cygpath >/dev/null; then
    cygpath -m "$1"
  else
    printf '%s' "$1"
  fi
}
XDG_RUNTIME_DIR=$(native "$XDG_RUNTIME_DIR")
# The month's spend is kept in the config folder: never the real one.
export CLAUDE_CONFIG_DIR
CLAUDE_CONFIG_DIR=$(native "$WORK/claude")

# payload <fixture name | inline JSON>. Fixture epochs are re-anchored to "now"
# so countdown assertions stay stable over time.
payload() {
  if [[ $1 == '{'* ]]; then printf '%s' "$1"; return; fi
  jq --argjson now "$(date +%s)" '
    if .prompt_cache.expires_at? then .prompt_cache.expires_at = $now + 2850 else . end
    | if .rate_limits.five_hour? then .rate_limits.five_hour.resets_at = $now + 8010 else . end
    | if .rate_limits.seven_day? then .rate_limits.seven_day.resets_at = $now + 309630 else . end
  ' "tests/fixtures/$1.json"
}

# stderr is folded in, so any bash error message makes assertions visible.
run()       { payload "$1" | NO_COLOR=1 STATUSLINE_GIT_TTL=${STATUSLINE_GIT_TTL:-0} "$SCRIPT" 2>&1; }
run_color() { payload "$1" | env -u NO_COLOR STATUSLINE_GIT_TTL=0 "$SCRIPT" 2>&1; }

# expect <runner> <name> <fixture|json> <expected substring>...
# The runner (run, nojq) renders the payload; it must exit 0.
expect() {
  local runner=$1 name=$2 fx=$3 out rc ok=1 miss='' want; shift 3
  out=$("$runner" "$fx"); rc=$?
  (( rc == 0 )) || { ok=0; miss+=" [exit $rc]"; }
  for want in "$@"; do
    [[ $out == *"$want"* ]] || { ok=0; miss+=" [missing: $want]"; }
  done
  verdict "$name$miss" "$ok" "$out"
}
# reject <runner> <name> <fixture|json> <forbidden substring>...
reject() {
  local runner=$1 name=$2 fx=$3 out ok=1 hit='' no; shift 3
  out=$("$runner" "$fx")
  for no in "$@"; do [[ $out == *"$no"* ]] && { ok=0; hit+=" [found: $no]"; }; done
  verdict "$name$hit" "$ok" "$out"
}
check()  { expect run "$@"; }
refute() { reject run "$@"; }

# colours_reset <name> <output>: every line has colour, and none is left
# open after its last reset.
colours_reset() {
  local line rest balanced=1
  while IFS= read -r line; do
    [[ $line == *$'\e['* ]] || balanced=0
    rest=${line##*$'\e[0m'}
    [[ $rest == *$'\e['* ]] && balanced=0
  done <<<"$2"
  verdict "$1" "$balanced" "$(printf '%s' "$2" | cat -v)"
}

M='"model":{"display_name":"x"}'

echo "── rendering"
check  "full: identity line"      full "Opus 5.5" "medium" "think" "demo-project" '“Demo session”' "v2.1.334"
check  "full: context"            full "ctx ▰▰▱▱▱▱▱▱▱▱ 16%" "161k/1M"
check  "full: warm cache"         full "● cache 47m left" "ttl 1h" "hit 98%"
check  "full: cost and time"      full '$64.64' "⏱ 2d22h" "(api 1h15m)" "+180 -2"
check  "full: plan limits"        full "5h ▱▱▱▱▱ 5% ↻2h13m" "7d ▰▰▱▱▱ 35% ↻3d14h"
check  "danger: context alarm"    danger "92%" "183k/200k" ">200k" "⚡fast"
check  "danger: cold cache"       danger "○ cache cold" "re-cache 161k"
check  "danger: cost rounding"    danger '$73.46'
refute "danger: no plan limits"   danger "5h " "7d "
refute "danger: no session name"  danger '“'
check  "minimal: degrades"        minimal "Sonnet 5.5" "ctx ▱▱▱▱▱▱▱▱▱▱ –" '$0.00' "⏱ 1s"
refute "minimal: no cache/limits" minimal "cache" "5h " "null"

out=$(printf 'not json' | NO_COLOR=1 "$SCRIPT"); rc=$?
verdict "garbage input exits 0" "$(( rc == 0 ))" "$out"
[[ $out == "statusline: unreadable input" ]]; verdict "garbage input message" "$(( $? == 0 ))" "$out"

echo "── #1 cost in decimal-comma locales"
LC_ALL=de_DE.UTF-8 check "cost ignores de_DE locale" full '$64.64'
LC_ALL=fr_FR.UTF-8 check "cost ignores fr_FR locale" danger '$73.46'
check "cost rounds up to the cent" "{$M,\"cost\":{\"total_cost_usd\":9.999}}" '$10.00'
out=$(run_color "{$M,\"cost\":{\"total_cost_usd\":9.99}}")
[[ $out == *$'\e[32m$9.99'* ]]; verdict "cost below warn is green" "$(( $? == 0 ))" "$out"
out=$(run_color "{$M,\"cost\":{\"total_cost_usd\":9.999}}")
[[ $out == *$'\e[33m$10.00'* ]]; verdict "colour matches the rounded amount shown" "$(( $? == 0 ))" "$out"
out=$(payload "{$M,\"cost\":{\"total_cost_usd\":2}}" | env -u NO_COLOR STATUSLINE_COST_WARN=1 "$SCRIPT")
[[ $out == *$'\e[33m$2.00'* ]]; verdict "custom warn threshold is yellow" "$(( $? == 0 ))" "$out"
out=$(payload "{$M,\"cost\":{\"total_cost_usd\":60}}" | env -u NO_COLOR STATUSLINE_COST_CRIT=bogus "$SCRIPT")
[[ $out == *$'\e[31m$60.00'* ]]; verdict "invalid crit threshold falls back to 50" "$(( $? == 0 ))" "$out"

echo "── #5 malformed numbers"
check  "string percentage is ignored"  "{$M,\"context_window\":{\"used_percentage\":\"abc\"}}" "ctx ▱▱▱▱▱▱▱▱▱▱ –"
refute "string percentage: no errors"  "{$M,\"context_window\":{\"used_percentage\":\"abc\"}}" "abc" "unbound" "error"
check  "exponent percentage"           "{$M,\"rate_limits\":{\"five_hour\":{\"used_percentage\":\"12.5e1\"}}}" "5h ▰▰▰▰▰ 125%"
check  "numeric string percentage"     "{$M,\"context_window\":{\"used_percentage\":\"42\"}}" "42%"
check  "negative percentage clamps"    "{$M,\"context_window\":{\"used_percentage\":-5}}" "ctx ▱▱▱▱▱▱▱▱▱▱ 0%"
check  "string cost"                   "{$M,\"cost\":{\"total_cost_usd\":\"1.5\",\"total_duration_ms\":\"x\"}}" '$1.50'
inj="a[\$(touch $WORK/pwned)]"
run "{$M,\"context_window\":{\"used_percentage\":\"$inj\"}}" >/dev/null
[[ ! -e $WORK/pwned ]]; verdict "percentage cannot run commands" "$(( $? == 0 ))"

echo "── #6 cache countdown"
check  "warm cache without expiry"     "{$M,\"prompt_cache\":{\"warm\":true}}" "● cache"
refute "warm cache without expiry: no 'left'" "{$M,\"prompt_cache\":{\"warm\":true}}" "left"

echo "── #7 token sizes"
check  "999.6k rounds to 1M"   "{$M,\"context_window\":{\"used_percentage\":1,\"context_window_size\":999600}}" "/1M"
refute "999.6k is not 1000k"   "{$M,\"context_window\":{\"used_percentage\":1,\"context_window_size\":999600}}" "1000k"
check  "1.95M floors to 1.9M"  "{$M,\"context_window\":{\"used_percentage\":1,\"context_window_size\":1950000}}" "/1.9M"
check  "999.4k stays 999k"     "{$M,\"context_window\":{\"used_percentage\":1,\"context_window_size\":999400}}" "/999k"

echo "── context: compact and window"
# Since Claude Code 2.1.336, used_percentage is of the auto-compact window.
cw='"context_window":{"used_percentage":36,"context_window_size":1000000,"current_usage":{"input_tokens":144000}}'
check  "both when they differ"      "{$M,$cw}" "ctx ▰▰▰▰▱▱▱▱▱▱ compact 36% · window 14% 144k/1M │"
cw='"context_window":{"used_percentage":80,"context_window_size":200000,"current_usage":{"input_tokens":1,"cache_creation_input_tokens":"2","cache_read_input_tokens":28896}}'
check  "window share rounds"        "{$M,$cw}" "compact 80% · window 14% 29k/200k │"
cw='"context_window":{"used_percentage":80,"context_window_size":200000,"current_usage":{"input_tokens":29000}}'
check  "window share rounds half up" "{$M,$cw}" "compact 80% · window 15% 29k/200k │"
# Before 2.1.336, Claude Code rounded the share of the full window.
cw='"context_window":{"used_percentage":92,"context_window_size":200000,"current_usage":{"input_tokens":183000}}'
check  "older payloads: one figure" "{$M,$cw}" "ctx ▰▰▰▰▰▰▰▰▰▱ 92% 183k/200k │"
cw='"context_window":{"used_percentage":14.6,"context_window_size":1000000,"current_usage":{"input_tokens":144000}}'
check  "one figure when they match" "{$M,$cw}" "ctx ▰▱▱▱▱▱▱▱▱▱ 14% 144k/1M │"
refute "no labels when they match"  "{$M,$cw}" "compact" "window"
cw='"context_window":{"used_percentage":36,"context_window_size":0,"current_usage":{"input_tokens":144000}}'
check  "zero window: one figure"    "{$M,$cw}" "ctx ▰▰▰▰▱▱▱▱▱▱ 36% 144k/0 │"
cw='"context_window":{"used_percentage":36,"context_window_size":"-5","current_usage":{"input_tokens":144000}}'
check  "negative window: one figure" "{$M,$cw}" "ctx ▰▰▰▰▱▱▱▱▱▱ 36% 144k/-5 │"

echo "── monthly spend"
month=$(date -u +%Y-%m)
y=${month%-*} m=$(( 10#${month#*-} - 1 ))
if (( m == 0 )); then prev="$(( y - 1 ))-12"; else prev=$y-$(printf '%02d' "$m"); fi
# spend <config dir> <json>: renders with that config folder.
spend() { payload "$2" | CLAUDE_CONFIG_DIR=$(native "$1") NO_COLOR=1 STATUSLINE_GIT_TTL=0 "$SCRIPT" 2>&1; }
cfg=$WORK/spend-a; led=$cfg/cc-statusline/spend/$month
out=$(spend "$cfg" "{$M,\"session_id\":\"s1\",\"cost\":{\"total_cost_usd\":1.25}}")
[[ $out == *'$1.25 · month $1.25'* && $out != *extra* && $(cat "$led/s1") == $'125\t125\t0' ]]
verdict "spend: first render counts the session" "$(( $? == 0 ))" "$out"
out=$(spend "$cfg" "{$M,\"session_id\":\"s2\",\"cost\":{\"total_cost_usd\":2},\"rate_limits\":{\"five_hour\":{\"used_percentage\":100}}}")
[[ $out == *'$2.00 · month $3.25 · extra ≈$2.00 │ 5h'* ]]
verdict "spend: adds sessions, spend past a limit is extra" "$(( $? == 0 ))" "$out"
out=$(spend "$cfg" "{$M,\"session_id\":\"s1\",\"cost\":{\"total_cost_usd\":1.5},\"rate_limits\":{\"seven_day\":{\"used_percentage\":99.9}}}")
[[ $out == *'month $3.50 · extra ≈$2.00'* && $(cat "$led/s1") == $'150\t150\t0' ]]
verdict "spend: a later render adds the rise only" "$(( $? == 0 ))" "$out"
out=$(spend "$cfg" "{$M,\"session_id\":\"s1\",\"cost\":{\"total_cost_usd\":0.25}}")
[[ $out == *'month $3.75'* ]]
verdict "spend: a cost that goes down starts again" "$(( $? == 0 ))" "$out"
[[ -z $(find "$led" -name '.*' -type f) ]]
verdict "spend: leaves no temporary files" "$(( $? == 0 ))"
if (( WINDOWS )); then
  skip "spend: the ledger folder is private" "Windows emulates permissions"
else
  [[ -n $(find "$led" -maxdepth 0 -perm 700) ]]
  verdict "spend: the ledger folder is private" "$(( $? == 0 ))"
fi

cfg=$WORK/spend-b; led=$cfg/cc-statusline/spend/$month; mkdir -p "$led/dir"
printf '1000\t1200\t300\n' > "$led/other"
printf '007\t7\t0' > "$led/old"
printf '9999\t9999\t9999\n' > "$led/.s1.123"
printf '1\t2\n' > "$led/bad1"; printf '1\t\t2\t3\n' > "$led/bad2"; printf -- '-1\t2\t3\n' > "$led/bad3"
printf '1\t2\t3\t4\n' > "$led/bad4"; printf '1234567890123456\t2\t3\n' > "$led/bad5"; printf '1\t2\t3\r\n' > "$led/bad6"
printf '%s\t1\t1\n' 'x[$(touch '"$WORK"'/pwned3)]' > "$led/bad7"
printf '1+1\t1\t1\n' > "$led/bad8"
out=$(spend "$cfg" "{$M,\"session_id\":\"s1\",\"cost\":{\"total_cost_usd\":0.5},\"rate_limits\":{\"seven_day\":{\"used_percentage\":100}}}")
[[ $out == *'month $10.57 · extra ≈$3.50'* && ! -e $WORK/pwned3 ]]
verdict "spend: reads only well-formed files" "$(( $? == 0 ))" "$out"

cfg=$WORK/spend-c; mkdir -p "$cfg/cc-statusline/spend/$prev"
printf '900\t900\t0\n' > "$cfg/cc-statusline/spend/$prev/s1"
out=$(spend "$cfg" "{$M,\"session_id\":\"s1\",\"cost\":{\"total_cost_usd\":10}}")
[[ $out == *'month $1.00'* ]]
verdict "spend: a session from last month counts only new spend" "$(( $? == 0 ))" "$out"

cfg=$WORK/spend-d
out=$(spend "$cfg" "{$M,\"session_id\":\"../../a b\",\"cost\":{\"total_cost_usd\":1}}")
[[ $out == *'month $1.00'* && -f $cfg/cc-statusline/spend/$month/ab && -z $(find "$cfg" -maxdepth 1 -type f) ]]
verdict "spend: the session id is a plain file name" "$(( $? == 0 ))" "$out"
out=$(spend "$cfg" "{$M,\"session_id\":\"…\",\"cost\":{\"total_cost_usd\":1}}")
[[ $out != *month* ]]; verdict "spend: no usable session id, no totals" "$(( $? == 0 ))" "$out"
refute "spend: none without a session id" "{$M,\"cost\":{\"total_cost_usd\":1}}" "month"
refute "spend: none without a cost" "{$M,\"session_id\":\"s1\"}" "month"
: > "$WORK/spend-file"
out=$(spend "$WORK/spend-file" "{$M,\"session_id\":\"s1\",\"cost\":{\"total_cost_usd\":1}}")
[[ $out == *'$1.00'* && $out != *month* && $out != *rror* && $out != *denied* ]]
verdict "spend: a folder that can't be made gives no totals, no error" "$(( $? == 0 ))" "$out"
out=$(payload "{$M,\"session_id\":\"s1\",\"cost\":{\"total_cost_usd\":1}}" \
      | env -u CLAUDE_CONFIG_DIR HOME="$WORK/home" NO_COLOR=1 STATUSLINE_GIT_TTL=0 "$SCRIPT" 2>&1)
[[ $out == *'month $1.00'* && -f $WORK/home/.claude/cc-statusline/spend/$month/s1 ]]
verdict "spend: defaults to ~/.claude" "$(( $? == 0 ))" "$out"

# limit <value> <config dir> <json> [colour]: renders with STATUSLINE_EXTRA_LIMIT set.
limit() {
  if [[ ${4:-} == colour ]]; then
    payload "$3" | env -u NO_COLOR STATUSLINE_EXTRA_LIMIT="$1" CLAUDE_CONFIG_DIR="$(native "$2")" STATUSLINE_GIT_TTL=0 "$SCRIPT" 2>&1
  else
    payload "$3" | STATUSLINE_EXTRA_LIMIT="$1" CLAUDE_CONFIG_DIR="$(native "$2")" NO_COLOR=1 STATUSLINE_GIT_TTL=0 "$SCRIPT" 2>&1
  fi
}
used="\"rate_limits\":{\"five_hour\":{\"used_percentage\":100}}"
out=$(limit 50 "$WORK/limit-a" "{$M,\"session_id\":\"s1\",\"cost\":{\"total_cost_usd\":1}}")
[[ $out == *'$1.00 · month $1.00 · extra ▱▱▱▱▱ ≈$0.00/$50' ]]
verdict "limit: the extra always shows against it" "$(( $? == 0 ))" "$out"
out=$(limit 50 "$WORK/limit-a" "{$M,\"session_id\":\"s1\",\"cost\":{\"total_cost_usd\":22.4},$used}")
[[ $out == *'month $22.40 · extra ▰▰▱▱▱ ≈$21.40/$50 │ 5h'* ]]
verdict "limit: bar and amount" "$(( $? == 0 ))" "$out"
out=$(limit 12.5 "$WORK/limit-a" "{$M,\"session_id\":\"s1\",\"cost\":{\"total_cost_usd\":22.4}}")
[[ $out == *'extra ▰▰▰▰▰ ≈$21.40/$12.50'* ]]
verdict "limit: cents shown, bar full past the limit" "$(( $? == 0 ))" "$out"
out=$(limit 50 "$WORK/limit-a" "{$M,\"session_id\":\"s1\",\"cost\":{\"total_cost_usd\":22.4}}" colour)
[[ $out == *$' \e[2m·\e[0m extra \e[32m▰▰▱▱▱ ≈$21.40/$50\e[0m'* ]]
verdict "limit: green under half" "$(( $? == 0 ))" "$(printf '%s' "$out" | cat -v)"
out=$(limit 40 "$WORK/limit-a" "{$M,\"session_id\":\"s1\",\"cost\":{\"total_cost_usd\":22.4}}" colour)
[[ $out == *$'extra \e[33m▰▰▰▱▱ ≈$21.40/$40\e[0m'* ]]
verdict "limit: yellow from half" "$(( $? == 0 ))" "$(printf '%s' "$out" | cat -v)"
out=$(limit 25 "$WORK/limit-a" "{$M,\"session_id\":\"s1\",\"cost\":{\"total_cost_usd\":22.4}}" colour)
[[ $out == *$'extra \e[31m▰▰▰▰▱ ≈$21.40/$25\e[0m'* ]]
verdict "limit: red from 80%" "$(( $? == 0 ))" "$(printf '%s' "$out" | cat -v)"
for bad in '' 0 0.004 -5 1e2 5,0 bogus 10000000000000 '1[$(touch pwned4)]'; do
  out=$(limit "$bad" "$WORK/limit-b" "{$M,\"session_id\":\"s1\",\"cost\":{\"total_cost_usd\":1}}")
  [[ $out == *'$1.00 · month $1.00' && ! -e $WORK/pwned4 && ! -e pwned4 ]]
  verdict "limit: '$bad' is no limit" "$(( $? == 0 ))" "$out"
done
out=$(limit 9999999999999 "$WORK/limit-b" "{$M,\"session_id\":\"s1\",\"cost\":{\"total_cost_usd\":1}}")
[[ $out == *'extra ▱▱▱▱▱ ≈$0.00/$9999999999999' ]]
verdict "limit: the largest limit" "$(( $? == 0 ))" "$out"
out=$(payload "{$M,\"session_id\":\"s1\",\"cost\":{\"total_cost_usd\":1e20}}" | NO_COLOR=1 "$SCRIPT" 2>&1)
[[ $out != *month* && $out != *'$'* ]]; verdict "spend: huge cost is dropped" "$(( $? == 0 ))" "$out"

echo "── #8 no workspace"
out=$(run "{$M}")
[[ ${out%%$'\n'*} == x ]]; verdict "no trailing separator without workspace" "$(( $? == 0 ))" "$out"

echo "── control characters"
out=$(run "{$M,\"session_name\":\"a\\u001b[31mb\"}")
[[ $out != *$'\e'* && $out == *'“a[31mb”'* ]]; verdict "escape sequences stripped from session name" "$(( $? == 0 ))" "$out"

echo "── #9/#10 git"
repo=$WORK/repo
mkdir -p "$repo/sub" "$WORK/plain"
git -C "$repo" init -q -b main
git -C "$repo" -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false \
  commit -q --allow-empty -m init
ws() { jq -nc --arg c "$(native "$1")" --arg p "$(native "${2:-$1}")" '{model:{display_name:"x"},workspace:{current_dir:$c,project_dir:$p}}'; }

check  "git: clean branch"        "$(ws "$repo")" "repo on main"
refute "git: clean has no star"   "$(ws "$repo")" "main*"
check  "git: subdirectory"        "$(ws "$repo/sub" "$repo")" "repo/sub on main"
refute "git: not a repo"          "$(ws "$WORK/plain")" " on "
touch "$repo/new-file"
check  "git: dirty"               "$(ws "$repo")" "on main*"
STATUSLINE_GIT_TTL=60 run "$(ws "$repo")" >/dev/null   # prime the cache while dirty
rm "$repo/new-file"
STATUSLINE_GIT_TTL=60 check "git: cache is reused within TTL" "$(ws "$repo")" "on main*"
refute "git: TTL 0 skips the cache" "$(ws "$repo")" "main*"
sha=$(git -C "$repo" rev-parse --short=7 HEAD)
git -C "$repo" checkout -q --detach
check  "git: detached HEAD"       "$(ws "$repo")" "on @$sha"
[[ -z $(find "$XDG_RUNTIME_DIR" -name 'git*.*') ]]
verdict "git: cache writes leave no temp files" "$(( $? == 0 ))"
# Directories whose names differ only in punctuation share a cache file name.
for d in "$WORK/col-a" "$WORK/col_a"; do
  mkdir -p "$d"; git -C "$d" init -q -b "branch-${d##*/}"
done
STATUSLINE_GIT_TTL=60 run "$(ws "$WORK/col-a")" >/dev/null
out=$(STATUSLINE_GIT_TTL=60 run "$(ws "$WORK/col_a")")
[[ $out == *"on branch-col_a"* ]]
verdict "git: cache entries of similar paths don't collide" "$(( $? == 0 ))" "$out"
for f in "$XDG_RUNTIME_DIR/claude-statusline-$UID"/git2-*; do
  printf '%s\t%s\t%s\n' 'x[$(touch '"$WORK"'/pwned2)]' "$repo" fake > "$f"
done
out=$(STATUSLINE_GIT_TTL=60 run "$(ws "$repo")")
[[ $out == *"on @$sha"* && $out != *fake* && ! -e $WORK/pwned2 ]]
verdict "git: a corrupt cache file is ignored" "$(( $? == 0 ))" "$out"
if (( WINDOWS )); then
  skip "git: cache dir is private" "Windows emulates permissions"
else
  [[ -n $(find "$XDG_RUNTIME_DIR/claude-statusline-$UID" -maxdepth 0 -perm 700) ]]
  verdict "git: cache dir is private" "$(( $? == 0 ))"
fi
if (( SYMLINKS )); then
  mkdir -p "$WORK/rt-hijack" "$WORK/elsewhere"
  ln -s "$WORK/elsewhere" "$WORK/rt-hijack/claude-statusline-$UID"
  out=$(payload "$(ws "$repo")" | XDG_RUNTIME_DIR=$WORK/rt-hijack NO_COLOR=1 "$SCRIPT" 2>&1)
  [[ $out == *"on @$sha"* && -z $(find "$WORK/elsewhere" -mindepth 1) ]]
  verdict "git: symlinked cache dir is not used" "$(( $? == 0 ))" "$out"
else
  skip "git: symlinked cache dir is not used" "no symlink support"
fi
if command -v cygpath >/dev/null; then
  winrepo=$(cygpath -w "$repo")
  check "git: Windows path to the repo" "$(ws "$winrepo")" "repo on @$sha"
else
  skip "git: Windows path to the repo" "needs cygpath (Git Bash)"
fi

echo "── Windows paths"
check  "backslash path shows the folder name" "$(ws 'C:\Users\me\proj')" "x │ proj"
check  "backslash subfolder"                  "$(ws 'C:\Users\me\proj\src\lib' 'C:\Users\me\proj')" "proj/src/lib"
check  "trailing backslash"                   "$(ws 'C:\Users\me\proj\')" "x │ proj"
refute "no backslashes in output"             "$(ws 'C:\Users\me\proj\src' 'C:\Users\me\proj')" '\'

real_jq_cmd=$(command -v jq)
if bash_only "CRLF output from jq"; then
echo "── CRLF output from jq (as jq for Windows may print)"
mkdir -p "$WORK/crlf-bin"
real_jq=$real_jq_cmd
# A jq that ends every line with CRLF (printf, not sed: BSD sed has no \r).
printf '#!/usr/bin/env bash\n"%s" "$@" | while IFS= read -r l; do printf "%%s\\r\\n" "$l"; done\n' \
  "$real_jq" > "$WORK/crlf-bin/jq"
chmod +x "$WORK/crlf-bin/jq"
out=$(payload full | PATH="$WORK/crlf-bin:$PATH" NO_COLOR=1 STATUSLINE_GIT_TTL=0 "$SCRIPT" 2>&1)
[[ $out != *$'\r'* && $out == *'$64.64'* && $out == *"Opus 5.5 · medium"* ]]
verdict "CRLF from jq is ignored" "$(( $? == 0 ))" "$(printf '%s' "$out" | cat -v)"
fi

echo "── #13 colours"
colours_reset "colour codes are reset on every line" "$(run_color full)"

case ${OSTYPE:-} in
  darwin*)            jq_hint='brew install jq' ;;
  msys*|cygwin*|win*) jq_hint='winget install jqlang.jq' ;;
  *)                  jq_hint='sudo apt install jq' ;;
esac
if bash_only "without jq (basic view)"; then
echo "── without jq (basic view)"
nojq()   { payload "$1" | STATUSLINE_JQ=$NOJQ NO_COLOR=1 STATUSLINE_GIT_TTL=0 "$SCRIPT" 2>&1; }
nocheck()  { expect nojq "$@"; }
norefute() { reject nojq "$@"; }

nocheck  "no jq: full fixture"        full "Opus 5.5 │ demo-project" "ctx ▰▰▱▱▱▱▱▱▱▱ 16%" '$64.64'
nocheck  "no jq: install hint"        full "jq not found" "$jq_hint"
nocheck  "no jq: danger fixture"      danger "▰▰▰▰▰▰▰▰▰▱ 92%" '$73.46'
nocheck  "no jq: minimal fixture"     minimal "Sonnet 5.5 │ tmp" "ctx ▱▱▱▱▱▱▱▱▱▱ –" '$0.00'
norefute "no jq: no errors"           full "unbound" "error" "command not found"
norefute "no jq: no monthly spend"    full "month"
out=$(printf 'not json' | STATUSLINE_JQ=$NOJQ NO_COLOR=1 "$SCRIPT" 2>&1)
[[ $out == "statusline: unreadable input" ]]; verdict "no jq: garbage input" "$(( $? == 0 ))" "$out"

# Keys are looked up inside their own object only.
j='{"rate_limits":{"five_hour":{"used_percentage":77}},"model":{"display_name":"x"},"context_window":{"context_window_size":200000}}'
nocheck  "no jq: context % only from context_window" "$j" "ctx ▱▱▱▱▱▱▱▱▱▱ –"
norefute "no jq: rate limit % not used for context"  "$j" "77"
j='{"model":{"display_name":"a}b{\"c","id":"m"},"context_window":{"used_percentage":40}}'
nocheck  "no jq: braces and quotes inside strings" "$j" 'a}b{"c' "40%"
j=$(jq -nc --arg c 'C:\Users\me\proj\src' --arg p 'C:\Users\me\proj' '{model:{display_name:"x"},workspace:{current_dir:$c,project_dir:$p}}')
nocheck  "no jq: Windows path"         "$j" "x │ proj/src"
norefute "no jq: no backslashes"       "$j" '\'
j=$(jq -nc --arg n 'back\slash and tail\' '{model:{display_name:$n}}')
nocheck  "no jq: escaped backslashes"  "$j" 'back\slash and tail\'
nocheck  "no jq: escaped slash"        '{"model":{"display_name":"x\/y"}}' "x/y"
out=$(nojq '{"model":{"display_name":"a\u001b[31mb"},"session_name":"c\u001bd"}')
[[ $out != *$'\e'* ]]; verdict "no jq: no escape sequences reach the terminal" "$(( $? == 0 ))" "$(printf '%s' "$out" | cat -v)"
nocheck  "no jq: model id when no display name" '{"model":{"id":"claude-x"}}' "claude-x"
out=$(nojq '{"cost":{"total_cost_usd":1}}')
[[ ${out%%$'\n'*} == '?' && $out == *'$1.00'* ]]; verdict "no jq: no model shows ?" "$(( $? == 0 ))" "$out"

nocheck  "no jq: cost rounds up"       '{"model":{"id":"x"},"cost":{"total_cost_usd":9.999}}' '$10.00'
nocheck  "no jq: half a cent"          '{"model":{"id":"x"},"cost":{"total_cost_usd":0.005}}' '$0.01'
nocheck  "no jq: whole dollars"        '{"model":{"id":"x"},"cost":{"total_cost_usd":3}}' '$3.00'
norefute "no jq: exponent cost hidden" '{"model":{"id":"x"},"cost":{"total_cost_usd":1e-3}}' '$'
nocheck  "no jq: fractional percent"   '{"model":{"id":"x"},"context_window":{"used_percentage":16.9}}' "16%"
nocheck  "no jq: negative percent"     '{"model":{"id":"x"},"context_window":{"used_percentage":-3}}' "ctx ▱▱▱▱▱▱▱▱▱▱ 0%"
LC_ALL=de_DE.UTF-8 nocheck "no jq: cost ignores de_DE locale" full '$64.64'

nocolor() { payload "$1" | env -u NO_COLOR STATUSLINE_JQ=$NOJQ STATUSLINE_GIT_TTL=0 "${@:2}" "$SCRIPT" 2>&1; }
out=$(nocolor full)
[[ $out == *$'\e[31m$64.64'* ]]; verdict "no jq: cost over the limit is red" "$(( $? == 0 ))" "$out"
out=$(payload '{"model":{"id":"x"},"cost":{"total_cost_usd":2}}' | env -u NO_COLOR STATUSLINE_JQ=$NOJQ STATUSLINE_COST_WARN=1.5 "$SCRIPT")
[[ $out == *$'\e[33m$2.00'* ]]; verdict "no jq: custom warn threshold is yellow" "$(( $? == 0 ))" "$out"
out=$(payload '{"model":{"id":"x"},"cost":{"total_cost_usd":60}}' | env -u NO_COLOR STATUSLINE_JQ=$NOJQ STATUSLINE_COST_CRIT=bogus "$SCRIPT")
[[ $out == *$'\e[31m$60.00'* ]]; verdict "no jq: invalid limit falls back to 50" "$(( $? == 0 ))" "$out"
out=$(payload '{"model":{"id":"x"},"cost":{"total_cost_usd":9.99}}' | env -u NO_COLOR STATUSLINE_JQ=$NOJQ "$SCRIPT")
[[ $out == *$'\e[32m$9.99'* ]]; verdict "no jq: cost below warn is green" "$(( $? == 0 ))" "$out"
colours_reset "no jq: colour codes are reset on every line" "$(nocolor full)"

nocheck  "no jq: git branch"           "$(ws "$repo")" "repo on @$sha"

# Without a workspace, the folder comes from a top-level "cwd" only, as in
# the jq view: never from one nested in another object or an array.
j='{"model":{"id":"x"},"agent":{"name":"a\"}{","cwd":"/nested/wrong"},"list":[{"cwd":"/nested/wrong"}],"cwd":"/top/right"}'
nocheck  "no jq: top-level cwd"            "$j" "x │ right"
norefute "no jq: nested cwd is not used"   "$j" "wrong"
norefute "no jq: only a nested cwd: no folder" '{"model":{"id":"x"},"agent":{"cwd":"/nested/wrong"}}' "wrong" "│"
fi

echo "── both views share the cost code"
# A threshold must be a plain decimal in both views: 1e1 falls back to 50,
# so $20 is yellow (over the default warn of 10), not red.
views='jq nojq'; (( BASH_VERSION_UNDER_TEST )) || views=jq
for v in $views; do
  if [[ $v == jq ]]; then j=$real_jq_cmd; else j=$NOJQ; fi
  out=$(payload '{"model":{"id":"x"},"cost":{"total_cost_usd":20}}' \
        | env -u NO_COLOR STATUSLINE_JQ=$j STATUSLINE_COST_CRIT=1e1 STATUSLINE_GIT_TTL=0 "$SCRIPT")
  [[ $out == *$'\e[33m$20.00'* ]]; verdict "$v: exponent threshold falls back to the default" "$(( $? == 0 ))" "$out"
  out=$(payload '{"model":{"id":"x"},"cost":{"total_cost_usd":-2}}' | STATUSLINE_JQ=$j NO_COLOR=1 "$SCRIPT")
  [[ $out == *'$0.00'* ]]; verdict "$v: negative cost shows \$0.00" "$(( $? == 0 ))" "$out"
done
refute "huge cost is dropped, not overflowed" "{$M,\"cost\":{\"total_cost_usd\":1e20}}" '$' "error"

# With jq, the time comes from jq: bash 3.2 (macOS) has no EPOCHSECONDS,
# and starting date would cost a process on every render.
mkdir -p "$WORK/date-bin"
printf '#!/usr/bin/env bash\ntouch "%s/date-ran"\nexec /bin/date "$@"\n' "$WORK" > "$WORK/date-bin/date"
chmod +x "$WORK/date-bin/date"
payload "$(ws "$repo")" | PATH="$WORK/date-bin:$PATH" NO_COLOR=1 STATUSLINE_GIT_TTL=60 "$SCRIPT" >/dev/null 2>&1
[[ ! -e $WORK/date-ran ]]; verdict "a render with jq starts no date process" "$(( $? == 0 ))"

# A jq that is installed but can't run the program (broken install, no regex
# support, wrong STATUSLINE_JQ) also gets the basic view, not "unreadable input".
if bash_only "broken jq: basic view with a hint"; then
mkdir -p "$WORK/broken-bin"
printf '#!/usr/bin/env bash\nexit 3\n' > "$WORK/broken-bin/jq"; chmod +x "$WORK/broken-bin/jq"
out=$(payload full | STATUSLINE_JQ=$WORK/broken-bin/jq NO_COLOR=1 STATUSLINE_GIT_TTL=0 "$SCRIPT" 2>&1); rc=$?
[[ $rc == 0 && $out == *"Opus 5.5 │ demo-project"* && $out == *'$64.64'* && $out == *"jq failed"*"$jq_hint"* ]]
verdict "broken jq: basic view with a hint" "$(( $? == 0 ))" "$out"
fi
out=$(printf '{"model":' | NO_COLOR=1 "$SCRIPT" 2>&1)
[[ $out == "statusline: unreadable input" ]]; verdict "working jq, truncated input: unreadable input" "$(( $? == 0 ))" "$out"

# Finding the object used to strip the prefix with ${text#*"$m"}, which is
# quadratic: ~8s for a 128 KB payload on Apple Silicon, ~35s on an Intel Mac.
# It must stay roughly linear: ~1s, or ~5s on an Intel Mac.
big=$(payload full | jq -c '.extra = [range(4000) | {a: "xxxxxxxxxxxx", b: .}] | .model as $m | del(.model) | .model = $m')
TIMEFORMAT=%3R
secs=$( { time (printf '%s' "$big" | STATUSLINE_JQ=$NOJQ NO_COLOR=1 STATUSLINE_GIT_TTL=0 "$SCRIPT" >/dev/null); } 2>&1 )
ms=$(( 10#${secs//[.,]/} ))
if (( INTEL_MAC )); then limit=10000; else limit=2000; fi
label='no jq: '; (( BASH_VERSION_UNDER_TEST )) || label=''
verdict "${label}a ${#big}-byte payload renders in ${ms}ms (limit ${limit}ms)" "$(( ms < limit ))"

if bash_only "installer (install.sh)"; then
echo "── #2-#4 installer"
# INST_MODE picks the install mode (link or direct); empty means the platform default.
inst() { CLAUDE_CONFIG_DIR=$1 CC_STATUSLINE_INSTALL_MODE=${INST_MODE-link} "$INSTALL" "${@:2}" 2>&1; }
cmd_of() { jq -r '.statusLine.command // empty' "$1/settings.json" | tr -d '\r'; }
backups() { find "$1" -name '*.bak-*' | wc -l; }

c=$WORK/cfg-typo; mkdir -p "$c"; echo '{"theme":"dark"}' > "$c/settings.json"
out=$(inst "$c" --uninstal); rc=$?
verdict "install: unknown option exits 2" "$(( rc == 2 ))" "$out"
[[ -z $(cmd_of "$c") && ! -e $c/statusline.sh ]]; verdict "install: unknown option changes nothing" "$(( $? == 0 ))" "$out"
out=$(inst "$c" --help); rc=$?
[[ $rc == 0 && $out == *--uninstall* && -z $(cmd_of "$c") ]]; verdict "install: --help only prints usage" "$(( $? == 0 ))" "$out"
out=$(inst "$c" --uninstall extra); verdict "install: extra argument exits 2" "$(( $? == 2 ))" "$out"

# The bash version is deprecated: installing it says so and points to the
# program; the statusline itself shows nothing.
dep=$WORK/cfg-deprecated; mkdir -p "$dep"
out=$(INST_MODE=direct inst "$dep"); rc=$?
[[ $rc == 0 && $out == *"install.sh is deprecated"*"cc-statusline install"* && $(cmd_of "$dep") == "bash '"* ]]
verdict "install: says the bash version is deprecated" "$(( $? == 0 ))" "$out"
out=$(inst "$dep" --help)
[[ $out == *deprecated* ]]; verdict "install: --help says it is deprecated" "$(( $? == 0 ))" "$out"
out=$(run full)
[[ $out != *deprecated* ]]; verdict "the statusline itself shows no deprecation notice" "$(( $? == 0 ))" "$out"
out=$(INST_MODE=copy inst "$c"); rc=$?
[[ $rc == 2 && -z $(cmd_of "$c") ]]; verdict "install: invalid mode exits 2 and changes nothing" "$(( $? == 0 ))" "$out"

c=$WORK/cfg-nojq
out=$(CLAUDE_CONFIG_DIR=$c STATUSLINE_JQ=no-such-jq-command "$INSTALL" 2>&1); rc=$?
[[ $rc == 1 && $out == *"jq is required"*"$jq_hint"* && ! -e $c ]]
verdict "install: without jq, says how to install it and changes nothing" "$(( $? == 0 ))" "$out"

c=$WORK/cfg-empty; mkdir -p "$c"; : > "$c/settings.json"
out=$(INST_MODE=direct inst "$c"); rc=$?
[[ $rc == 0 && -n $(cmd_of "$c") ]]; verdict "install: empty settings.json is treated as {}" "$(( $? == 0 ))" "$out"
c=$WORK/cfg-multi; mkdir -p "$c"; printf '{}{}' > "$c/settings.json"
out=$(inst "$c"); rc=$?
[[ $rc == 1 && $(cat "$c/settings.json") == '{}{}' && ! -e $c/statusline.sh && $out == *"single JSON object"* ]]
verdict "install: two JSON documents abort, nothing changed" "$(( $? == 0 ))" "$out"
c=$WORK/cfg-array; mkdir -p "$c"; echo '[]' > "$c/settings.json"
out=$(inst "$c"); rc=$?
[[ $rc == 1 && $(cat "$c/settings.json") == '[]' ]]; verdict "install: a JSON array aborts, nothing changed" "$(( $? == 0 ))" "$out"
c=$WORK/cfg-never
out=$(inst "$c" --uninstall); rc=$?
[[ $rc == 0 && ! -e $c ]]; verdict "uninstall: creates nothing when never installed" "$(( $? == 0 ))" "$out"
c=$WORK/cfg-empty-un; mkdir -p "$c"; : > "$c/settings.json"
out=$(inst "$c" --uninstall); rc=$?
[[ $rc == 0 && ! -s $c/settings.json ]]; verdict "uninstall: leaves an empty settings.json alone" "$(( $? == 0 ))" "$out"

c=$WORK/cfg-other; mkdir -p "$c"
echo '{"statusLine":{"type":"command","command":"/opt/other.sh"}}' > "$c/settings.json"
echo mine > "$c/statusline.sh"
out=$(inst "$c" --uninstall)
[[ $(cmd_of "$c") == /opt/other.sh && $(cat "$c/statusline.sh") == mine ]]
verdict "uninstall: leaves someone else's statusline alone" "$(( $? == 0 ))" "$out"
out=$(INST_MODE=direct inst "$c")
[[ $out == *"Replacing statusLine command '/opt/other.sh'"* ]]
verdict "install: warns when replacing another statusLine" "$(( $? == 0 ))" "$out"

# Backups are stamped to the second: a second change in the same second
# must not overwrite the first backup (a frozen date makes it the same second).
# Direct mode: it needs no symlinks, so it runs on Windows too.
mkdir -p "$WORK/frozen-date"
printf '#!/usr/bin/env bash\necho 20261216093000\n' > "$WORK/frozen-date/date"
chmod +x "$WORK/frozen-date/date"
c=$WORK/cfg-same-second; mkdir -p "$c"; echo '{"theme":"dark"}' > "$c/settings.json"
PATH="$WORK/frozen-date:$PATH" INST_MODE=direct inst "$c" >/dev/null
out=$(PATH="$WORK/frozen-date:$PATH" INST_MODE=direct inst "$c" --uninstall)
[[ $(backups "$c") -eq 2 && $(cat "$c/settings.json.bak-20261216093000") == '{"theme":"dark"}' ]]
verdict "install: backups in the same second don't overwrite each other" "$(( $? == 0 ))" "$out"

# The Go program, wherever it is, counts as this statusline: switching back
# to the script doesn't warn, and uninstall removes either version.
for prog in /opt/homebrew/bin/cc-statusline "'C:/Program Files/cc-statusline/cc-statusline.exe'"; do
  c=$WORK/cfg-go; rm -rf "$c"; mkdir -p "$c"
  jq -n --arg p "$prog" '{statusLine: {type: "command", command: $p}}' > "$c/settings.json"
  out=$(INST_MODE=direct inst "$c")
  [[ $out != *Replacing* && $(cmd_of "$c") == "bash '"* ]]
  verdict "install: takes over from the Go program quietly ($prog)" "$(( $? == 0 ))" "$out"
  jq -n --arg p "$prog" '{statusLine: {type: "command", command: $p}}' > "$c/settings.json"
  out=$(inst "$c" --uninstall)
  [[ -z $(cmd_of "$c") ]]
  verdict "uninstall: removes the Go program's statusLine ($prog)" "$(( $? == 0 ))" "$out"
done

echo "── installer, direct mode (the Windows default)"
win_script=$SCRIPT
command -v cygpath >/dev/null && win_script=$(cygpath -m "$SCRIPT")
c=$WORK/cfg-direct; mkdir -p "$c"; echo '{"theme":"dark"}' > "$c/settings.json"
out=$(INST_MODE=direct inst "$c")
[[ $(cmd_of "$c") == "bash '$win_script'" && ! -e $c/statusline.sh && ! -L $c/statusline.sh \
   && $(jq -r .theme "$c/settings.json") == dark ]]
verdict "direct: settings.json runs the repo script with bash, no link" "$(( $? == 0 ))" "$out"
out=$(payload full | bash -c "$(cmd_of "$c")" 2>&1)
[[ $out == *'$64.64'* ]]; verdict "direct: the configured command renders" "$(( $? == 0 ))" "$out"
before=$(backups "$c")
INST_MODE=direct inst "$c" >/dev/null
verdict "direct: re-running makes no new backup" "$(( $(backups "$c") == before ))"
out=$(INST_MODE='link' inst "$c" --uninstall)
[[ -z $(cmd_of "$c") ]]; verdict "uninstall in link mode removes a direct install" "$(( $? == 0 ))" "$out"
INST_MODE=direct inst "$c" >/dev/null
# Only the repo path is odd: the config dir is ~/.claude in real use, and jq
# for Windows (a native program) can't open paths Git Bash doesn't convert.
odd="$WORK/it's a \$repo dir"; mkdir -p "$odd"; cp "$SCRIPT" "$INSTALL" "$odd/"
c_odd=$WORK/cfg-odd; mkdir -p "$c_odd"; echo '{}' > "$c_odd/settings.json"
CLAUDE_CONFIG_DIR=$c_odd CC_STATUSLINE_INSTALL_MODE=direct "$odd/install.sh" >/dev/null 2>&1
out=$(payload "{$M}" | NO_COLOR=1 bash -c "$(cmd_of "$c_odd")" 2>&1)
[[ ${out%%$'\n'*} == x ]]
verdict "direct: repo path with spaces, quotes and \$ still runs" "$(( $? == 0 ))" "$(cmd_of "$c_odd"): $out"
out=$(INST_MODE=direct inst "$c" --uninstall)
[[ -z $(cmd_of "$c") && $(jq -r .theme "$c/settings.json") == dark ]]
verdict "direct: uninstall removes statusLine, keeps other keys" "$(( $? == 0 ))" "$out"

c=$WORK/cfg-default; mkdir -p "$c"; echo '{}' > "$c/settings.json"
out=$(INST_MODE='' inst "$c")
if (( WINDOWS )); then
  [[ $(cmd_of "$c") == bash* && ! -L $c/statusline.sh ]]
  verdict "default mode on Windows is direct" "$(( $? == 0 ))" "$out"
else
  [[ $(cmd_of "$c") == "$c/statusline.sh" && -L $c/statusline.sh ]]
  verdict "default mode on Linux/macOS is link" "$(( $? == 0 ))" "$out"
fi

echo "── installer, link mode"
if (( ! SYMLINKS )); then
  skip "installer link-mode tests" "no symlink support"
else
  c=$WORK/cfg-fresh; mkdir -p "$c"; echo '{"theme":"dark"}' > "$c/settings.json"
  out=$(inst "$c")
  [[ $(cmd_of "$c") == "$c/statusline.sh" && $(readlink "$c/statusline.sh") == "$SCRIPT" \
     && $(jq -r .theme "$c/settings.json") == dark ]]
  verdict "install: links script and sets statusLine, keeps other keys" "$(( $? == 0 ))" "$out"
  before=$(backups "$c")
  inst "$c" >/dev/null
  verdict "install: re-running makes no new backup" "$(( $(backups "$c") == before ))"
  out=$(inst "$c" --uninstall)
  [[ -z $(cmd_of "$c") && ! -e $c/statusline.sh && $(jq -r .theme "$c/settings.json") == dark ]]
  verdict "uninstall: removes statusLine and link, keeps other keys" "$(( $? == 0 ))" "$out"

  c=$WORK/cfg-link; mkdir -p "$c" "$WORK/dotfiles"
  echo '{}' > "$WORK/dotfiles/settings.json"; chmod 644 "$WORK/dotfiles/settings.json"
  ln -s "$WORK/dotfiles/settings.json" "$c/settings.json"
  out=$(inst "$c")
  [[ -L $c/settings.json && $(jq -r '.statusLine.command' "$WORK/dotfiles/settings.json") == "$c/statusline.sh" ]]
  verdict "install: symlinked settings.json stays a symlink" "$(( $? == 0 ))" "$out"
  if (( WINDOWS )); then
    skip "install: settings.json keeps its permissions" "Windows emulates permissions"
  else
    [[ -n $(find "$WORK/dotfiles/settings.json" -perm 644) ]]
    verdict "install: settings.json keeps its permissions" "$(( $? == 0 ))"
  fi

  c=$WORK/cfg-own; mkdir -p "$c"; echo '{}' > "$c/settings.json"; echo mine > "$c/statusline.sh"
  out=$(inst "$c")
  bak=$(find "$c" -name 'statusline.sh.bak-*' | head -1)
  [[ -n $bak && $(cat "$bak") == mine && -L $c/statusline.sh ]]
  verdict "install: backs up a user's own script before linking" "$(( $? == 0 ))" "$out"
fi
fi

echo "── #12 performance"
# Time only statusline.sh: the payload is prepared once, outside the loop.
body=$(payload full)
time_ms() {  # time_ms <command...>: average ms over 10 runs fed $body
  local secs
  TIMEFORMAT=%3R
  secs=$( { time (for _ in 1 2 3 4 5 6 7 8 9 10; do "$@" <<<"$body" >/dev/null; done) ; } 2>&1 )
  echo $(( 10#${secs//[.,]/} / 10 ))
}
# Starting bash and jq alone costs ~100ms on Windows, and Intel Macs run 3-5x
# slower, so both get a larger budget; the floor is printed so a regression
# in the script itself shows.
# Run the script as Claude Code does: via its path (link mode), or with
# `bash <path>` on Windows (direct mode).
if (( WINDOWS || INTEL_MAC )); then budget=250; else budget=100; fi
floor=$(time_ms bash -c 'jq -r .model.id >/dev/null')
if (( WINDOWS && BASH_VERSION_UNDER_TEST )); then
  avg=$(NO_COLOR=1 STATUSLINE_GIT_TTL=0 time_ms bash "$SCRIPT")
else
  avg=$(NO_COLOR=1 STATUSLINE_GIT_TTL=0 time_ms "$SCRIPT")
fi
verdict "perf avg ${avg}ms (budget ${budget}ms; starting bash and jq alone: ${floor}ms)" "$(( avg < budget ))"
if bash_only "perf without jq"; then
  if (( WINDOWS )); then
    avg=$(NO_COLOR=1 STATUSLINE_GIT_TTL=0 STATUSLINE_JQ=no-such-jq-command time_ms bash "$SCRIPT")
  else
    avg=$(NO_COLOR=1 STATUSLINE_GIT_TTL=0 STATUSLINE_JQ=no-such-jq-command time_ms "$SCRIPT")
  fi
  verdict "perf without jq avg ${avg}ms (budget ${budget}ms)" "$(( avg < budget ))"
fi

echo "── $pass passed, $fail failed, $skipped skipped"
(( fail == 0 ))
