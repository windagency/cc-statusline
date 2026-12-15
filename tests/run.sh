#!/usr/bin/env bash
# Fixture-based tests for statusline.sh. Usage: tests/run.sh
set -u
cd "$(dirname "$0")/.."

SCRIPT=./statusline.sh
pass=0 fail=0

# Re-anchor epoch fields to "now" so countdown assertions stay stable over time.
fixture() {
  jq --argjson now "$(date +%s)" '
    if .prompt_cache.expires_at? then .prompt_cache.expires_at = $now + 2850 else . end
    | if .rate_limits.five_hour? then .rate_limits.five_hour.resets_at = $now + 8010 else . end
    | if .rate_limits.seven_day? then .rate_limits.seven_day.resets_at = $now + 309630 else . end
  ' "tests/fixtures/$1.json"
}

run() { fixture "$1" | NO_COLOR=1 STATUSLINE_GIT_TTL=0 "$SCRIPT"; }

check() {  # check <name> <fixture> <expected substring>...
  local name=$1 fx=$2; shift 2
  local out; out=$(run "$fx"); local rc=$?
  local ok=1 miss=''
  (( rc == 0 )) || { ok=0; miss+=" [exit $rc]"; }
  for want in "$@"; do
    [[ $out == *"$want"* ]] || { ok=0; miss+=" [missing: $want]"; }
  done
  if (( ok )); then pass=$((pass+1)); printf 'ok   %s\n' "$name"
  else fail=$((fail+1)); printf 'FAIL %s%s\n---\n%s\n---\n' "$name" "$miss" "$out"; fi
}

refute() {  # refute <name> <fixture> <forbidden substring>...
  local name=$1 fx=$2; shift 2
  local out; out=$(run "$fx") ok=1 hit=''
  for bad in "$@"; do [[ $out == *"$bad"* ]] && { ok=0; hit+=" [found: $bad]"; }; done
  if (( ok )); then pass=$((pass+1)); printf 'ok   %s\n' "$name"
  else fail=$((fail+1)); printf 'FAIL %s%s\n' "$name" "$hit"; fi
}

check "full: identity line"      full "Opus 5.5" "medium" "think" "demo-project" "“Demo session”" "v2.1.334"
check "full: context"            full "ctx ▰▰▱▱▱▱▱▱▱▱ 16%" "161k/1M"
check "full: warm cache"         full "● cache 47m left" "ttl 1h" "hit 98%"
check "full: cost and time"      full '$64.64' "⏱ 2d22h" "(api 1h15m)" "+180 -2"
check "full: plan limits"        full "5h ▱▱▱▱▱ 5% ↻2h13m" "7d ▰▰▱▱▱ 35% ↻3d14h"

check "danger: context alarm"    danger "92%" "183k/200k" ">200k" "⚡fast"
check "danger: cold cache"       danger "○ cache cold" "re-cache 161k"
check "danger: cost rounding"    danger '$73.46'
refute "danger: no plan limits"  danger "5h " "7d "
refute "danger: no session name" danger "“"

check "minimal: degrades"        minimal "Sonnet 5.5" "ctx ▱▱▱▱▱▱▱▱▱▱ –" '$0.00' "⏱ 1s"
refute "minimal: no cache/limits" minimal "cache" "5h " "null"

out=$(printf 'not json' | NO_COLOR=1 "$SCRIPT"); rc=$?
if (( rc == 0 )) && [[ $out == "statusline: unreadable input" ]]; then pass=$((pass+1)); echo "ok   garbage input exits 0"
else fail=$((fail+1)); echo "FAIL garbage input (rc=$rc out=$out)"; fi

# Performance: the statusline runs on every update, keep it cheap.
start=$(date +%s%N); for _ in 1 2 3 4 5 6 7 8 9 10; do run full >/dev/null; done; end=$(date +%s%N)
avg=$(( (end - start) / 10000000 ))
if (( avg < 100 )); then pass=$((pass+1)); echo "ok   perf avg ${avg}ms"
else fail=$((fail+1)); echo "FAIL perf avg ${avg}ms (>100ms)"; fi

echo "── $pass passed, $fail failed"
(( fail == 0 ))
