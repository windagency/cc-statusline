#!/usr/bin/env bash
# Claude Code statusline: model, context, cache, cost and plan limits at a glance.
# Reads the session JSON on stdin, prints up to 3 lines. Must stay fast (<50ms)
# and must never fail: any missing field is simply omitted.
#
# Tunables (env, set them in your shell profile):
#   STATUSLINE_COST_WARN   session cost turning yellow, USD (default 10)
#   STATUSLINE_COST_CRIT   session cost turning red, USD    (default 50)
#   STATUSLINE_GIT_TTL     seconds to cache git status      (default 5)
#   NO_COLOR               disable ANSI colours when set

set -u

COST_WARN=${STATUSLINE_COST_WARN:-10}
COST_CRIT=${STATUSLINE_COST_CRIT:-50}
GIT_TTL=${STATUSLINE_GIT_TTL:-5}

input=$(cat)

if ! command -v jq >/dev/null 2>&1; then
  echo "statusline: jq not installed"
  exit 0
fi

# ── Extract and pre-format everything in a single jq pass ──────────────────
vars=$(jq -r '
  def human:
    if . == null then ""
    elif . >= 1000000 then "\((. / 100000 | floor) / 10)M"
    elif . >= 1000 then "\(. / 1000 | round)k"
    else tostring end;
  def pad2: tostring | if length < 2 then "0" + . else . end;
  def dur:  # seconds -> compact duration
    floor as $s
    | if $s >= 86400 then "\($s / 86400 | floor)d\(($s % 86400) / 3600 | floor)h"
      elif $s >= 3600 then "\($s / 3600 | floor)h\(($s % 3600) / 60 | floor | pad2)m"
      elif $s >= 60 then "\($s / 60 | floor)m"
      else "\($s)s" end;
  def until: if . == null then "" else (. - now) | if . <= 0 then "now" else dur end end;
  def ms: if . == null then "" else (. / 1000 | dur) end;

  (.context_window // {}) as $cw
  | ($cw.current_usage // {}) as $u
  | (.prompt_cache // {}) as $pc
  | (.workspace // {}) as $ws
  | {
      model:        (.model.display_name // .model.id // "?"),
      effort:       (.effort.level // ""),
      thinking:     (.thinking.enabled // false),
      fast:         (.fast_mode // false),
      agent:        (.agent.name // ""),
      vim:          (.vim.mode // ""),
      style:        (.output_style.name // "default"),
      version:      (.version // ""),
      session:      (.session_name // ""),
      cwd:          ($ws.current_dir // .cwd // ""),
      proj:         ($ws.project_dir // $ws.current_dir // .cwd // ""),

      ctx_pct:      ($cw.used_percentage // null),
      ctx_size:     ($cw.context_window_size | human),
      ctx_used:     ((($u.input_tokens // 0) + ($u.cache_creation_input_tokens // 0)
                      + ($u.cache_read_input_tokens // 0)) | human),
      ctx_over200:  (.exceeds_200k_tokens // false),

      cache_known:  (.prompt_cache != null),
      cache_warm:   ($pc.warm // false),
      cache_left:   ($pc.expires_at | until),
      cache_ttl:    ($pc.ttl // ""),
      cache_hit:    (if $pc.hit_ratio == null then "" else ($pc.hit_ratio * 100 | floor | tostring) end),
      cache_cold:   ($pc.recache_tokens_if_cold | human),

      cost:         (if .cost.total_cost_usd == null then "" else (.cost.total_cost_usd * 100 | round / 100) end),
      wall:         (.cost.total_duration_ms | ms),
      api:          (.cost.total_api_duration_ms | ms),
      added:        (.cost.total_lines_added // 0),
      removed:      (.cost.total_lines_removed // 0),

      rl5_pct:      (.rate_limits.five_hour.used_percentage // null),
      rl5_reset:    (.rate_limits.five_hour.resets_at | until),
      rl7_pct:      (.rate_limits.seven_day.used_percentage // null),
      rl7_reset:    (.rate_limits.seven_day.resets_at | until)
    }
  | to_entries[]
  | "\(.key)=\(.value // "" | tostring | @sh)"
' <<<"$input" 2>/dev/null)

if [[ -z $vars ]]; then
  echo "statusline: unreadable input"
  exit 0
fi
eval "$vars"

# ── Styling ────────────────────────────────────────────────────────────────
if [[ -n ${NO_COLOR:-} ]]; then
  R='' B='' D='' RED='' YEL='' GRN='' CYA='' MAG='' BLU=''
else
  R=$'\e[0m' B=$'\e[1m' D=$'\e[2m'
  RED=$'\e[31m' YEL=$'\e[33m' GRN=$'\e[32m' CYA=$'\e[36m' MAG=$'\e[35m' BLU=$'\e[34m'
fi
SEP=" ${D}│${R} "

# colour for a 0-100 usage percentage
level() {
  local p=${1%.*}
  if   (( p >= 80 )); then printf '%s' "$RED"
  elif (( p >= 50 )); then printf '%s' "$YEL"
  else printf '%s' "$GRN"; fi
}

# bar <pct> <width>
bar() {
  local p=${1%.*} w=$2 filled i out=''
  (( p > 100 )) && p=100
  filled=$(( (p * w + 50) / 100 ))
  for (( i = 0; i < w; i++ )); do
    if (( i < filled )); then out+='▰'; else out+='▱'; fi
  done
  printf '%s' "$out"
}

mtime() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null || echo 0; }

# git "branch[*]" for a directory, cached a few seconds so large repos stay snappy
git_info() {
  local dir=$1 cache_dir key file now info
  [[ -d $dir ]] || return 0
  cache_dir="${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}/claude-statusline-$UID"
  mkdir -p "$cache_dir" 2>/dev/null
  key=$(printf '%s' "$dir" | cksum | cut -d' ' -f1)
  file="$cache_dir/git-$key"
  now=$(date +%s)
  if [[ -f $file ]] && (( now - $(mtime "$file") < GIT_TTL )); then
    cat "$file"; return 0
  fi
  info=''
  if git -C "$dir" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    local branch
    branch=$(git -C "$dir" --no-optional-locks branch --show-current 2>/dev/null)
    [[ -z $branch ]] && branch="@$(git -C "$dir" rev-parse --short HEAD 2>/dev/null)"
    if [[ -n $(git -C "$dir" --no-optional-locks status --porcelain 2>/dev/null | head -1) ]]; then
      branch+='*'
    fi
    info=$branch
  fi
  printf '%s' "$info" > "$file" 2>/dev/null
  printf '%s' "$info"
}

# ── Line 1: who and where ──────────────────────────────────────────────────
l1="${B}${MAG}${model}${R}"
[[ -n $effort ]] && l1+=" ${D}·${R} ${effort}"
[[ $thinking == true ]] && l1+=" ${D}·${R} think"
[[ $fast == true ]] && l1+=" ${YEL}⚡fast${R}"
[[ -n $agent ]] && l1+=" ${D}·${R} ${CYA}agent:${agent}${R}"

where="${BLU}${proj##*/}${R}"
if [[ -n $cwd && $cwd != "$proj" && $cwd == "$proj"/* ]]; then
  where+="${D}/${cwd#"$proj"/}${R}"
elif [[ -n $cwd && $cwd != "$proj" ]]; then
  where="${BLU}${cwd##*/}${R}"
fi
branch=$(git_info "${cwd:-$proj}")
[[ -n $branch ]] && where+=" ${D}on${R} ${CYA}${branch}${R}"
l1+="${SEP}${where}"

[[ -n $session ]] && l1+="${SEP}${D}“${session}”${R}"
[[ $style != default ]] && l1+="${SEP}style:${style}"
[[ -n $vim ]] && l1+="${SEP}${vim}"
[[ -n $version ]] && l1+="${SEP}${D}v${version}${R}"

# ── Line 2: context and cache ──────────────────────────────────────────────
l2=''
if [[ -n $ctx_pct ]]; then
  c=$(level "$ctx_pct")
  l2="ctx ${c}$(bar "$ctx_pct" 10) ${ctx_pct%.*}%${R} ${D}${ctx_used}/${ctx_size}${R}"
  [[ $ctx_over200 == true ]] && l2+=" ${YEL}>200k${R}"
else
  l2="ctx ${D}$(bar 0 10) –${R}"
fi

if [[ $cache_known == true ]]; then
  if [[ $cache_warm == true ]]; then
    cache="${GRN}● cache${R} ${cache_left} left"
  else
    cache="${YEL}○ cache cold${R}"
    [[ -n $cache_cold ]] && cache+=" ${D}(re-cache ${cache_cold})${R}"
  fi
  [[ -n $cache_ttl ]] && cache+=" ${D}ttl ${cache_ttl}${R}"
  [[ -n $cache_hit ]] && cache+=" ${D}·${R} hit ${cache_hit}%"
  l2+="${SEP}${cache}"
fi
l2+="${SEP}${GRN}+${added}${R} ${RED}-${removed}${R}"

# ── Line 3: money, time and plan limits ────────────────────────────────────
l3=''
if [[ -n $cost ]]; then
  if   awk -v c="$cost" -v t="$COST_CRIT" 'BEGIN{exit !(c>=t)}'; then cc=$RED
  elif awk -v c="$cost" -v t="$COST_WARN" 'BEGIN{exit !(c>=t)}'; then cc=$YEL
  else cc=$GRN; fi
  l3="${cc}\$$(printf '%.2f' "$cost")${R}"
fi
if [[ -n $wall ]]; then
  t="${wall}"
  [[ -n $api ]] && t+=" ${D}(api ${api})${R}"
  l3+="${l3:+$SEP}⏱ ${t}"
fi
for win in 5h 7d; do
  if [[ $win == 5h ]]; then p=$rl5_pct r=$rl5_reset; else p=$rl7_pct r=$rl7_reset; fi
  [[ -z $p ]] && continue
  c=$(level "$p")
  seg="${win} ${c}$(bar "$p" 5) ${p%.*}%${R}"
  [[ -n $r ]] && seg+=" ${D}↻${r}${R}"
  l3+="${l3:+$SEP}${seg}"
done

printf '%s\n' "$l1" "$l2"
[[ -n $l3 ]] && printf '%s\n' "$l3"
exit 0
