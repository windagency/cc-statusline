#!/usr/bin/env bash
# Claude Code statusline: model, context, cache, cost and plan limits at a glance.
# Reads the session JSON on stdin, prints up to 3 lines. Must stay fast (budget
# 100ms, enforced by tests/run.sh) and must never fail: any missing or malformed
# field is simply omitted. Keep it bash 3.2 compatible (macOS /bin/bash) and
# runnable under Git Bash on Windows, where every process start is expensive:
# a render starts only jq and, when the cache is stale, git. Helpers set
# variables instead of being called through $(...), which would fork.
#
# Tunables (env, set them in your shell profile):
#   STATUSLINE_COST_WARN   session cost turning yellow, USD (default 10)
#   STATUSLINE_COST_CRIT   session cost turning red, USD    (default 50)
#   STATUSLINE_GIT_TTL     seconds to cache git status      (default 5)
#   NO_COLOR               disable ANSI colours when set

# Most variables below are assigned by eval "$vars" (one jq pass).
# shellcheck disable=SC2154

set -u

COST_WARN=${STATUSLINE_COST_WARN:-10}
COST_CRIT=${STATUSLINE_COST_CRIT:-50}
GIT_TTL=${STATUSLINE_GIT_TTL:-5}
[[ $GIT_TTL =~ ^[0-9]+$ ]] || GIT_TTL=5

IFS= read -r -d '' input || true   # whole stdin, without forking cat

if ! command -v jq >/dev/null 2>&1; then
  echo "statusline: jq not installed"
  exit 0
fi

# ── Extract and pre-format everything in a single jq pass ──────────────────
# Everything that bash later does arithmetic on is coerced to an integer here:
# a string reaching (( )) is evaluated as an expression, which is both fragile
# and, on old bash, a command-injection vector.
vars=$(jq -r --arg cost_warn "$COST_WARN" --arg cost_crit "$COST_CRIT" '
  def num:  if type == "number" then .
            elif type == "string" then (tonumber? // null)
            else null end;
  def int:  num | if . == null then null else floor end;
  def pct:  int | if . == null then null elif . < 0 then 0 else . end;
  # Plain text for the terminal: drop control characters (escape sequences).
  def text: if . == null then "" else tostring | gsub("[[:cntrl:]]"; "") end;
  # Windows sends C:\Users\me\proj: use forward slashes, drop a trailing one.
  def path: text | gsub("\\\\"; "/") | if test("^.+/$") then sub("/+$"; "") else . end;
  def human:
    num
    | if . == null then ""
      elif . >= 999500 then "\(([(. / 100000 | floor), 10] | max) / 10)M"
      elif . >= 1000 then "\(. / 1000 | round)k"
      else floor | tostring end;
  def pad2: tostring | if length < 2 then "0" + . else . end;
  def dur:  # seconds -> compact duration
    floor as $s
    | if $s >= 86400 then "\($s / 86400 | floor)d\(($s % 86400) / 3600 | floor)h"
      elif $s >= 3600 then "\($s / 3600 | floor)h\(($s % 3600) / 60 | floor | pad2)m"
      elif $s >= 60 then "\($s / 60 | floor)m"
      else "\($s)s" end;
  def until: num | if . == null then "" else (. - now) | if . <= 0 then "now" else dur end end;
  def ms:    num | if . == null then "" else (. / 1000 | dur) end;

  (.context_window // {}) as $cw
  | ($cw.current_usage // {}) as $u
  | (.prompt_cache // {}) as $pc
  | (.workspace // {}) as $ws
  # Rounded to the cent first, so the colour always matches the amount shown.
  | (.cost.total_cost_usd | num | if . == null then null else (. * 100 | round) / 100 end) as $usd
  | {
      model:        (.model.display_name // .model.id // "?" | text),
      effort:       (.effort.level | text),
      thinking:     (.thinking.enabled // false),
      fast:         (.fast_mode // false),
      agent:        (.agent.name | text),
      vim:          (.vim.mode | text),
      style:        (.output_style.name // "default" | text),
      version:      (.version | text),
      session:      (.session_name | text),
      cwd:          ($ws.current_dir // .cwd | path),
      proj:         ($ws.project_dir // $ws.current_dir // .cwd | path),

      ctx_pct:      ($cw.used_percentage | pct),
      ctx_size:     ($cw.context_window_size | human),
      ctx_used:     ((($u.input_tokens | num // 0) + ($u.cache_creation_input_tokens | num // 0)
                      + ($u.cache_read_input_tokens | num // 0)) | human),
      ctx_over200:  (.exceeds_200k_tokens // false),

      cache_known:  (.prompt_cache != null),
      cache_warm:   ($pc.warm // false),
      cache_left:   ($pc.expires_at | until),
      cache_ttl:    ($pc.ttl | text),
      cache_hit:    ($pc.hit_ratio | num | if . == null then "" else (. * 100 | floor | tostring) end),
      cache_cold:   ($pc.recache_tokens_if_cold | human),

      # Formatted here, not with printf: bash printf honours LC_NUMERIC and
      # misreads "64.64" in decimal-comma locales (de_DE prints "64,00").
      cost:         (if $usd == null then ""
                     else ($usd * 100 | round) as $c
                          | "\($c / 100 | floor).\($c % 100 | pad2)" end),
      cost_level:   (if $usd == null then ""
                     elif $usd >= ($cost_crit | tonumber? // 50) then "crit"
                     elif $usd >= ($cost_warn | tonumber? // 10) then "warn"
                     else "ok" end),
      wall:         (.cost.total_duration_ms | ms),
      api:          (.cost.total_api_duration_ms | ms),
      added:        (.cost.total_lines_added | int // 0),
      removed:      (.cost.total_lines_removed | int // 0),

      rl5_pct:      (.rate_limits.five_hour.used_percentage | pct),
      rl5_reset:    (.rate_limits.five_hour.resets_at | until),
      rl7_pct:      (.rate_limits.seven_day.used_percentage | pct),
      rl7_reset:    (.rate_limits.seven_day.resets_at | until)
    }
  | to_entries[]
  | "\(.key)=\(.value // "" | tostring | @sh)"
' <<<"$input" 2>/dev/null)

if [[ -z $vars ]]; then
  echo "statusline: unreadable input"
  exit 0
fi
# jq for Windows may end lines with CRLF; values never contain a CR (text
# strips control characters), so dropping every CR is safe.
eval "${vars//$'\r'/}"

# ── Styling ────────────────────────────────────────────────────────────────
if [[ -n ${NO_COLOR:-} ]]; then
  R='' B='' D='' RED='' YEL='' GRN='' CYA='' MAG='' BLU=''
else
  R=$'\e[0m' B=$'\e[1m' D=$'\e[2m'
  RED=$'\e[31m' YEL=$'\e[33m' GRN=$'\e[32m' CYA=$'\e[36m' MAG=$'\e[35m' BLU=$'\e[34m'
fi
SEP=" ${D}│${R} "
LQ='“' RQ='”'   # typographic quotes around the session name

# level <pct>: sets LEVEL to the colour for a 0-100 usage percentage
# (an integer, guaranteed by the jq pass).
level() {
  if   (( $1 >= 80 )); then LEVEL=$RED
  elif (( $1 >= 50 )); then LEVEL=$YEL
  else LEVEL=$GRN; fi
}

# bar <pct> <width>: sets BAR
bar() {
  local p=$1 w=$2 filled i
  BAR=''
  (( p > 100 )) && p=100
  filled=$(( (p * w + 50) / 100 ))
  for (( i = 0; i < w; i++ )); do
    if (( i < filled )); then BAR+='▰'; else BAR+='▱'; fi
  done
}

# git_info <dir>: sets GIT_INFO to "branch[*]" (or "@sha[*]" when detached),
# cached a few seconds so large repos stay snappy. One git call: status v2
# has it all. The cache file holds "<epoch><TAB><dir><TAB><info>", read with
# builtins (no stat, cat or cksum). The file name is the directory with
# punctuation flattened, so different directories can share a name; the
# stored <dir> must match. (dir and info never contain a tab: the jq pass
# strips control characters, and git forbids them in branch names.)
git_info() {
  local dir=$1 cache_dir file='' now ts cdir cached status line head='' oid='' dirty=''
  GIT_INFO=''
  [[ -d $dir ]] || return 0
  now=${EPOCHSECONDS:-$(date +%s)}
  cache_dir="${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}/claude-statusline-$UID"
  # The parent (runtime or temp dir) already exists; without it, just don't cache.
  [[ -d $cache_dir ]] || mkdir -m 700 "$cache_dir" 2>/dev/null
  # In a shared /tmp someone else could pre-create the directory (or a link):
  # only cache in a real directory we own.
  if [[ -d $cache_dir && ! -L $cache_dir && -O $cache_dir ]]; then
    file=${dir//[!A-Za-z0-9]/_}
    (( ${#file} > 180 )) && file=${file: -180}
    file="$cache_dir/git2-$file"
    if [[ -f $file ]] && IFS=$'\t' read -r ts cdir cached < "$file" \
       && [[ $cdir == "$dir" && $ts =~ ^[0-9]+$ ]] && (( now - ts < GIT_TTL )); then
      GIT_INFO=$cached; return 0
    fi
  fi
  if status=$(git -C "$dir" --no-optional-locks status --porcelain=v2 --branch 2>/dev/null); then
    while IFS= read -r line; do
      line=${line%$'\r'}
      case $line in
        '# branch.oid '*)  oid=${line#'# branch.oid '} ;;
        '# branch.head '*) head=${line#'# branch.head '} ;;
        '#'*) ;;
        ?*) dirty='*'; break ;;
      esac
    done <<<"$status"
    if [[ $head == '(detached)' ]]; then GIT_INFO="@${oid:0:7}"; else GIT_INFO=$head; fi
    GIT_INFO+=$dirty
  fi
  # Write then rename, so a parallel session never reads a half-written file.
  if [[ -n $file ]]; then
    printf '%s\t%s\t%s\n' "$now" "$dir" "$GIT_INFO" > "$file.$$" 2>/dev/null \
      && mv -f "$file.$$" "$file" 2>/dev/null
  fi
  return 0
}

# ── Line 1: who and where ──────────────────────────────────────────────────
l1="${B}${MAG}${model}${R}"
[[ -n $effort ]] && l1+=" ${D}·${R} ${effort}"
[[ $thinking == true ]] && l1+=" ${D}·${R} think"
[[ $fast == true ]] && l1+=" ${YEL}⚡fast${R}"
[[ -n $agent ]] && l1+=" ${D}·${R} ${CYA}agent:${agent}${R}"

where=''
if [[ -n $cwd && $cwd != "$proj" && $cwd == "$proj"/* ]]; then
  where="${BLU}${proj##*/}${R}${D}/${cwd#"$proj"/}${R}"
elif [[ -n $cwd && $cwd != "$proj" ]]; then
  where="${BLU}${cwd##*/}${R}"
elif [[ -n $proj ]]; then
  where="${BLU}${proj##*/}${R}"
fi
git_info "${cwd:-$proj}"
[[ -n $GIT_INFO ]] && where+="${where:+ }${D}on${R} ${CYA}${GIT_INFO}${R}"
[[ -n $where ]] && l1+="${SEP}${where}"

[[ -n $session ]] && l1+="${SEP}${D}${LQ}${session}${RQ}${R}"
[[ $style != default ]] && l1+="${SEP}style:${style}"
[[ -n $vim ]] && l1+="${SEP}${vim}"
[[ -n $version ]] && l1+="${SEP}${D}v${version}${R}"

# ── Line 2: context and cache ──────────────────────────────────────────────
l2=''
if [[ -n $ctx_pct ]]; then
  level "$ctx_pct"; bar "$ctx_pct" 10
  l2="ctx ${LEVEL}${BAR} ${ctx_pct}%${R}"
  [[ -n $ctx_size ]] && l2+=" ${D}${ctx_used}/${ctx_size}${R}"
  [[ $ctx_over200 == true ]] && l2+=" ${YEL}>200k${R}"
else
  bar 0 10
  l2="ctx ${D}${BAR} –${R}"
fi

if [[ $cache_known == true ]]; then
  if [[ $cache_warm == true ]]; then
    cache="${GRN}● cache${R}"
    [[ -n $cache_left ]] && cache+=" ${cache_left} left"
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
  case $cost_level in
    crit) cc=$RED ;;
    warn) cc=$YEL ;;
    *)    cc=$GRN ;;
  esac
  l3="${cc}\$${cost}${R}"
fi
if [[ -n $wall ]]; then
  t="${wall}"
  [[ -n $api ]] && t+=" ${D}(api ${api})${R}"
  l3+="${l3:+$SEP}⏱ ${t}"
fi
for win in 5h 7d; do
  if [[ $win == 5h ]]; then p=$rl5_pct r=$rl5_reset; else p=$rl7_pct r=$rl7_reset; fi
  [[ -z $p ]] && continue
  level "$p"; bar "$p" 5
  seg="${win} ${LEVEL}${BAR} ${p}%${R}"
  [[ -n $r ]] && seg+=" ${D}↻${r}${R}"
  l3+="${l3:+$SEP}${seg}"
done

printf '%s\n' "$l1" "$l2"
[[ -n $l3 ]] && printf '%s\n' "$l3"
exit 0
