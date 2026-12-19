#!/usr/bin/env bash
# Side-by-side check: renders the fixtures and a few hundred generated
# payloads with statusline.sh and with the Go program, in colour, and fails
# on any difference. Usage: tests/compare.sh <path to cc-statusline>
# Needs jq. Countdowns sit mid-minute, so the two runs a moment apart agree.
# Times are set relative to the start and moved on by the time elapsed before
# each comparison, so they stay mid-minute however long the run takes.

set -u
cd "$(dirname "$0")/.." || exit 1
BIN=${1:?usage: tests/compare.sh <path to cc-statusline>}
SCRIPT=$PWD/statusline.sh
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
# Both versions share one spend ledger, as they would on a machine that
# switches between them; it is never the real one.
export XDG_RUNTIME_DIR=$WORK STATUSLINE_GIT_TTL=0 CLAUDE_CONFIG_DIR=$WORK/claude
unset NO_COLOR
now=$(date +%s)
repo=$PWD
# A native Windows program reads C:/... paths, as Claude Code sends there.
if command -v cygpath >/dev/null; then
  repo=$(cygpath -m "$PWD") XDG_RUNTIME_DIR=$(cygpath -m "$WORK") CLAUDE_CONFIG_DIR=$(cygpath -m "$WORK/claude")
fi
same=0 diff=0

compare() {  # compare <name> <json>
  local js a b
  js=$(printf '%s' "$2" | jq -c --argjson d "$(( $(date +%s) - now ))" '
    walk(if type == "object" then with_entries(
      if (.key == "expires_at" or .key == "resets_at") and (.value | type) == "number"
      then .value += $d else . end) else . end)')
  a=$(printf '%s' "$js" | "$SCRIPT" 2>&1)
  b=$(printf '%s' "$js" | "$BIN" 2>&1)
  if [[ $a == "$b" ]]; then
    same=$((same+1))
  else
    diff=$((diff+1))
    printf 'DIFF %s\n%s\n--- bash\n%s\n--- go\n%s\n\n' "$1" "$js" "$(printf '%s' "$a" | cat -v)" "$(printf '%s' "$b" | cat -v)"
  fi
}

for f in tests/fixtures/*.json; do
  compare "$f" "$(jq -c --argjson now "$now" '
    if .prompt_cache.expires_at? then .prompt_cache.expires_at = $now + 2850 else . end
    | if .rate_limits.five_hour? then .rate_limits.five_hour.resets_at = $now + 8010 else . end
    | if .rate_limits.seven_day? then .rate_limits.seven_day.resets_at = $now + 309630 else . end' "$f")"
done

# Each payload takes the i-th value of every list, modulo its length, so
# the lists' different lengths mix the combinations.
# STATUSLINE_EXTRA_LIMIT varies too, odd values included.
limits=('' 50 12.5 0.3 0 bogus 1e2 00000000000050 9999999999999 9999999999999.999 10000000000000)
i=0
while IFS= read -r js; do
  STATUSLINE_EXTRA_LIMIT=${limits[i % ${#limits[@]}]}; export STATUSLINE_EXTRA_LIMIT
  compare generated "$js"
  i=$(( i + 1 ))
done < <(jq -nc --argjson now "$now" --arg repo "$repo" '
  def pick($i; $xs): $xs[$i % ($xs | length)];
  range(300) as $i | {
    session_id: pick($i; ["s1", "s2", null, "../x", 42, "a\u001b b", "\u2026", "s3", {}]),
    model: pick($i; [{display_name: "Opus 5.5"}, {id: "claude-x"}, {}, {display_name: "a\u001b[31mb"}]),
    effort: pick($i; [{level: "high"}, {}, {level: null}]),
    thinking: pick($i; [{enabled: true}, {enabled: false}, {}]),
    fast_mode: pick($i; [true, false, null, "true"]),
    agent: pick($i; [{name: "reviewer"}, {}]),
    vim: pick($i; [{mode: "INSERT"}, {}, {}]),
    output_style: pick($i; [{name: "default"}, {name: "Explanatory"}, {}, {}, {}]),
    version: pick($i; ["2.1.334", null, 3]),
    session_name: pick($i; ["Demo", null, "x\u0007y", null]),
    workspace: pick($i; [
      {current_dir: $repo, project_dir: $repo},
      {current_dir: ($repo + "/internal/render"), project_dir: $repo},
      {current_dir: "/nowhere/proj/sub", project_dir: "/nowhere/proj"},
      {current_dir: "C:\\Users\\me\\proj\\", project_dir: "C:\\Users\\me\\proj"},
      {}, {current_dir: "/a/projects", project_dir: "/a/proj"}]),
    cwd: pick($i; ["/top/level", null, null]),
    context_window: pick($i; [
      {used_percentage: 16, context_window_size: 1000000,
       current_usage: {input_tokens: 2, cache_creation_input_tokens: 325, cache_read_input_tokens: 160776}},
      {used_percentage: "91.7", context_window_size: 200000, current_usage: {input_tokens: "182000"}},
      {used_percentage: -4, context_window_size: 999600},
      {used_percentage: null}, {used_percentage: "abc"}, {used_percentage: 55.5, context_window_size: 1950000},
      {used_percentage: 100},
      {used_percentage: 36, context_window_size: 1000000, current_usage: {input_tokens: 144000}},
      {used_percentage: "80", context_window_size: "200000",
       current_usage: {input_tokens: 1, cache_creation_input_tokens: "2", cache_read_input_tokens: 29996}},
      {used_percentage: 12, context_window_size: 0, current_usage: {input_tokens: 5}},
      {used_percentage: 7.9, context_window_size: 3, current_usage: {input_tokens: -1}}]),
    exceeds_200k_tokens: pick($i; [false, true, null]),
    prompt_cache: pick($i; [
      {warm: true, ttl: "1h", expires_at: ($now + 2850), hit_ratio: 0.9855},
      {warm: false, recache_tokens_if_cold: 161103, ttl: "5m"},
      null, {warm: true}, {warm: true, expires_at: ($now - 30)}, {hit_ratio: "0.5"}]),
    cost: pick($i; [
      {total_cost_usd: 64.64034632499997, total_duration_ms: 252356363, total_api_duration_ms: 4546677,
       total_lines_added: 180, total_lines_removed: 2},
      {total_cost_usd: 9.999, total_duration_ms: 1200},
      {total_cost_usd: "1.5", total_duration_ms: "x", total_lines_added: "7.9"},
      {total_cost_usd: -2}, {total_cost_usd: 0.005, total_api_duration_ms: 90000},
      {total_cost_usd: 49.995}, {}, {total_cost_usd: 1e20}]),
    rate_limits: pick($i; [
      {five_hour: {used_percentage: 5, resets_at: ($now + 8010)},
       seven_day: {used_percentage: 35, resets_at: ($now + 309630)}},
      {five_hour: {used_percentage: "12.5e1"}},
      {seven_day: {used_percentage: 80, resets_at: ($now - 5)}}, null,
      {five_hour: {used_percentage: 49.9, resets_at: ($now + 3630)}}])
  } | with_entries(select(.value != null))')

echo "── $same identical, $diff different"
(( diff == 0 ))
