#!/usr/bin/env bash
# Claude Code statusline: model, context, cache, cost and plan limits at a glance.
# Deprecated: the cc-statusline program (cmd/cc-statusline) replaces this
# script, which keeps working, unchanged, until it is retired.
# Reads the session JSON on stdin, prints up to 3 lines. Must stay fast (budget
# 100ms, 250ms on Windows, enforced by tests/run.sh) and must never fail: any missing or malformed
# field is simply omitted. Keep it bash 3.2 compatible (macOS /bin/bash) and
# runnable under Git Bash on Windows, where every process start is expensive:
# a render starts only jq; git when its cache is stale; mv when the session's
# cost has moved; and mkdir once a month. Helpers set
# variables instead of being called through $(...), which would fork.
#
# Tunables (env, set them in your shell profile):
#   STATUSLINE_COST_WARN   session cost turning yellow, USD (default 10)
#   STATUSLINE_COST_CRIT   session cost turning red, USD    (default 50)
#   STATUSLINE_GIT_TTL     seconds to cache git status      (default 5)
#   STATUSLINE_EXTRA_LIMIT your spend limit for usage credits, USD (unset)
#   NO_COLOR               disable ANSI colours when set
#   STATUSLINE_JQ          jq command to use                (default jq)
#   CLAUDE_CONFIG_DIR      where the month's spend is kept  (default ~/.claude)
#
# The month's spend across sessions is kept in one small file per session
# under $CLAUDE_CONFIG_DIR/cc-statusline/spend/<YYYY-MM>, shared with the Go
# program: see spend_seg, and internal/ledger for the format.
#
# Without jq, a reduced statusline (model, folder, branch, context, cost) is
# parsed in pure bash, with a hint on how to install jq for the rest.

# Most variables below are assigned by eval "$vars" (one jq pass).
# shellcheck disable=SC2154

set -u

COST_WARN=${STATUSLINE_COST_WARN:-10}
COST_CRIT=${STATUSLINE_COST_CRIT:-50}
GIT_TTL=${STATUSLINE_GIT_TTL:-5}
[[ $GIT_TTL =~ ^[0-9]+$ ]] || GIT_TTL=5
JQ=${STATUSLINE_JQ:-jq}
epoch=''   # set by the jq pass

IFS= read -r -d '' input || true   # whole stdin, without forking cat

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
# (an integer: both the jq pass and the basic view guarantee it).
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

# to_cents <decimal> [default cents]: sets CENTS, rounded to the nearest
# cent. Integer arithmetic only: printf %f would follow LC_NUMERIC. Anything
# but a plain decimal gives the default (or 0).
to_cents() {
  local ok='^[0-9]+([.][0-9]+)?$' int frac
  CENTS=${2:-0}
  [[ $1 =~ $ok ]] || return 0
  int=${1%%.*}; frac=''
  [[ $1 == *.* ]] && frac=${1#*.}
  frac="${frac}000"
  CENTS=$(( 10#$int * 100 + 10#${frac:0:2} + (10#${frac:2:1} >= 5) ))
}

# ctx_seg [pct]: sets CTX to "ctx <bar> <pct>%", or an empty dim bar when
# the percentage is unknown.
ctx_seg() {
  if [[ -n $1 ]]; then
    level "$1"; bar "$1" 10
    CTX="ctx ${LEVEL}${BAR} $1%${R}"
  else
    bar 0 10
    CTX="ctx ${D}${BAR} –${R}"
  fi
}

# cost_seg <cents>: sets COST to "$12.34", coloured against the thresholds.
# Both views pass whole cents, so the colour follows the amount shown and
# both read the thresholds the same way.
cost_seg() {
  local cents=$1 warn crit cc
  to_cents "$COST_CRIT" 5000; crit=$CENTS
  to_cents "$COST_WARN" 1000; warn=$CENTS
  if   (( cents >= crit )); then cc=$RED
  elif (( cents >= warn )); then cc=$YEL
  else cc=$GRN; fi
  money "$cents"; COST="${cc}${MONEY}${R}"
}

# money <cents>: sets MONEY to "$12.34".
money() {
  MONEY="\$$(( $1 / 100 )).$(( $1 % 100 / 10 ))$(( $1 % 10 ))"
}

# spend_seg <cents> <exhausted 0|1>: records the session's cost in the
# ledger and sets SPEND to " · month $142.30 · extra ≈$4.20" (with
# STATUSLINE_EXTRA_LIMIT, always "extra ▰▰▱▱▱ ≈$21.40/$50", coloured like the
# plan limits), or to nothing
# without a session id, a month or a usable folder. Each session has its own
# file, <month>/<session>, holding "<spent this month>\t<cost last seen>\t
# <extra>" in whole cents; only the session writes it. The rise in cost since
# the session was last seen is added to the month, and to the extra while a
# plan limit is used up. Uses $session, $month and $prev_month from the jq
# pass (session_file is the sanitised session id). Starts mkdir once a month, and mv only when the session's cost moved.
LEDGER_RE=$'^([0-9]{1,15})\t([0-9]{1,15})\t([0-9]{1,15})$'
MAX_CENTS=999999999999999
spend_seg() {
  local cents=$1 exhausted=$2 limit=0 pct base dir f line tm=0 tx=0 own=0 om=0 ol=0 ox=0 delta nm nx
  SPEND=''
  [[ -n $session_file && -n $month && -n $prev_month ]] || return 0
  if [[ -n ${CLAUDE_CONFIG_DIR:-} ]]; then base=$CLAUDE_CONFIG_DIR
  elif [[ -n ${HOME:-} ]]; then base=$HOME/.claude
  else return 0; fi
  base+=/cc-statusline/spend
  dir=$base/$month
  if [[ ! -d $dir ]]; then   # once a month; private, like the Go program's
    ( umask 077 && mkdir -p "$dir" ) 2>/dev/null
    [[ -d $dir ]] || return 0
  fi
  (( cents > MAX_CENTS )) && cents=$MAX_CENTS
  for f in "$dir"/*; do
    [[ -f $f ]] || continue
    line=''
    IFS= read -r line < "$f"
    [[ $line =~ $LEDGER_RE ]] || continue
    if [[ ${f##*/} == "$session_file" ]]; then
      own=1 om=$(( 10#${BASH_REMATCH[1]} )) ol=$(( 10#${BASH_REMATCH[2]} )) ox=$(( 10#${BASH_REMATCH[3]} ))
    else
      tm=$(( tm + 10#${BASH_REMATCH[1]} )); (( tm > MAX_CENTS )) && tm=$MAX_CENTS
      tx=$(( tx + 10#${BASH_REMATCH[3]} )); (( tx > MAX_CENTS )) && tx=$MAX_CENTS
    fi
  done
  # A session that began last month counts only what it spends now.
  if (( ! own )) && [[ -f $base/$prev_month/$session_file ]]; then
    line=''
    IFS= read -r line < "$base/$prev_month/$session_file"
    [[ $line =~ $LEDGER_RE ]] && ol=$(( 10#${BASH_REMATCH[2]} ))
  fi
  if (( cents < ol )); then delta=$cents; else delta=$(( cents - ol )); fi   # < : it started again
  nm=$(( om + delta )); (( nm > MAX_CENTS )) && nm=$MAX_CENTS
  nx=$ox
  if (( exhausted )); then nx=$(( ox + delta )); (( nx > MAX_CENTS )) && nx=$MAX_CENTS; fi
  # Write then rename, so a parallel render never reads a half-written file.
  if (( ! own || nm != om || cents != ol || nx != ox )); then
    if ! { printf '%s\t%s\t%s\n' "$nm" "$cents" "$nx" > "$dir/.$session_file.$$" \
           && mv -f "$dir/.$session_file.$$" "$dir/$session_file"; } 2>/dev/null; then
      rm -f "$dir/.$session_file.$$" 2>/dev/null
    fi
  fi
  tm=$(( tm + nm )); (( tm > MAX_CENTS )) && tm=$MAX_CENTS
  tx=$(( tx + nx )); (( tx > MAX_CENTS )) && tx=$MAX_CENTS
  money "$tm"; SPEND=" ${D}·${R} ${D}month${R} ${MONEY}"
  # The limit: a plain decimal, at most 13 digits before the point once
  # leading zeros go, so the cents never overflow; above the cap is none.
  if [[ ${STATUSLINE_EXTRA_LIMIT:-} =~ ^0*[0-9]{1,13}([.][0-9]+)?$ ]]; then
    to_cents "$STATUSLINE_EXTRA_LIMIT"; limit=$CENTS
    (( limit > MAX_CENTS )) && limit=0
  fi
  money "$tx"
  if (( limit > 0 )); then
    pct=$(( tx * 100 / limit )); (( pct > 1000 )) && pct=1000
    level "$pct"; bar "$pct" 5
    SPEND+=" ${D}·${R} extra ${LEVEL}${BAR} ≈${MONEY}/"
    if (( limit % 100 == 0 )); then SPEND+="\$$(( limit / 100 ))${R}"
    else money "$limit"; SPEND+="${MONEY}${R}"; fi
  elif (( tx > 0 )); then
    SPEND+=" ${D}·${R} ${YEL}extra ≈${MONEY}${R}"
  fi
  return 0
}

# git_info <dir>: sets GIT_INFO to "branch[*]" (or "@sha[*]" when detached),
# cached a few seconds so large repos stay snappy. One git call: status v2
# has it all. The cache file holds "<epoch><TAB><dir><TAB><info>", read with
# builtins (no stat, cat or cksum). The file name is the directory with
# punctuation flattened, so different directories can share a name; the
# stored <dir> must match. (dir and info never contain a tab: both parsers
# strip control characters, and git forbids them in branch names.)
git_info() {
  local dir=$1 cache_dir file='' now ts cdir cached status line head='' oid='' dirty=''
  GIT_INFO=''
  [[ -d $dir ]] || return 0
  # The jq pass supplies the time; bash 5 has it built in; only the basic
  # view on older bash (macOS) starts date.
  now=${epoch:-${EPOCHSECONDS:-$(date +%s)}}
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

# where_of <cwd> <proj>: sets WHERE to "folder[/subfolder] on branch[*]".
# Paths use forward slashes (both parsers normalise Windows paths).
where_of() {
  local cwd=$1 proj=$2
  WHERE=''
  if [[ -n $cwd && $cwd != "$proj" && $cwd == "$proj"/* ]]; then
    WHERE="${BLU}${proj##*/}${R}${D}/${cwd#"$proj"/}${R}"
  elif [[ -n $cwd && $cwd != "$proj" ]]; then
    WHERE="${BLU}${cwd##*/}${R}"
  elif [[ -n $proj ]]; then
    WHERE="${BLU}${proj##*/}${R}"
  fi
  git_info "${cwd:-$proj}"
  [[ -n $GIT_INFO ]] && WHERE+="${WHERE:+ }${D}on${R} ${CYA}${GIT_INFO}${R}"
  return 0
}

# ── Without jq: a reduced statusline, parsed in pure bash ─────────────────
# Not a JSON parser: it finds a few known keys, which is enough for the
# payload Claude Code sends. \uXXXX escapes are shown as typed.

# json_object <text> <key>: sets OBJ to the body of the first "key": {...},
# matching braces outside strings.
json_object() {
  # The regex captures the rest: ${text#*"$match"} would be quadratic in
  # the payload size. n is taken once: ${#rest} counts characters each time.
  local re="\"$2\"[[:space:]]*:[[:space:]]*[{](.*)" rest n i c depth=1 instr=0 esc=0
  OBJ=''
  [[ $1 =~ $re ]] || return 1
  rest=${BASH_REMATCH[1]} n=${#rest}
  for (( i = 0; i < n; i++ )); do
    c=${rest:i:1}
    if (( esc )); then
      esc=0
    elif (( instr )); then
      if [[ $c == '\' ]]; then esc=1; elif [[ $c == '"' ]]; then instr=0; fi
    else
      case $c in
        '"') instr=1 ;;
        '{') depth=$(( depth + 1 )) ;;
        '}') depth=$(( depth - 1 ))
             if (( depth == 0 )); then OBJ=${rest:0:i}; return 0; fi ;;
      esac
    fi
  done
  return 1
}

# json_string <text> <key>: sets STR to the first "key": "..." value,
# unescaped, with control characters removed.
json_string() {
  local re="\"$2\"[[:space:]]*:[[:space:]]*\"(([^\"\\\\]|\\\\.)*)\"" bs='\' sl='/' ph=$'\001'
  STR=''
  [[ $1 =~ $re ]] || return 1
  STR=${BASH_REMATCH[1]}
  STR=${STR//"$bs$bs"/$ph}            # \\ first, so it can't pair with what follows
  STR=${STR//"$bs\""/\"}
  STR=${STR//"$bs$sl"/$sl}          # via $sl: bash 3.2 misparses a literal / here
  STR=${STR//"${bs}n"/ }; STR=${STR//"${bs}t"/ }; STR=${STR//"${bs}r"/ }
  STR=${STR//"$ph"/$bs}
  STR=${STR//[[:cntrl:]]/}
  return 0
}

# json_number <text> <key>: sets NUM to a plain non-negative decimal
# ("16", "64.64"), 0 for a negative one, or empty for anything else
# (null, strings, exponents).
json_number() {
  local re="\"$2\"[[:space:]]*:[[:space:]]*(-?[0-9][0-9.eE+-]*)" ok='^[0-9]+([.][0-9]+)?$'
  NUM=''
  [[ $1 =~ $re ]] || return 1
  NUM=${BASH_REMATCH[1]}
  [[ $NUM == -* ]] && NUM=0
  [[ $NUM =~ $ok ]] || NUM=''
  return 0
}

# json_top <text>: sets TOP to the top-level object with the contents of
# every nested object and array removed, so a key lookup in TOP can only
# match a top-level key. Scans the whole payload: only used as a fallback.
json_top() {
  local n=${#1} i c depth=0 instr=0 esc=0
  TOP=''
  for (( i = 0; i < n; i++ )); do
    c=${1:i:1}
    if (( esc )); then
      esc=0
    elif (( instr )); then
      if [[ $c == '\' ]]; then esc=1; elif [[ $c == '"' ]]; then instr=0; fi
    else
      case $c in
        '"') instr=1 ;;
        '{'|'[') depth=$(( depth + 1 )); (( depth == 1 )) && TOP+=$c; continue ;;
        '}'|']') (( depth == 1 )) && TOP+=$c; depth=$(( depth - 1 )); continue ;;
      esac
    fi
    (( depth == 1 )) && TOP+=$c
  done
  return 0
}

# norm_path <path>: sets NPATH with forward slashes and no trailing slash,
# as the jq pass does.
norm_path() {
  local bs='\'
  NPATH=${1//"$bs"//}
  while [[ $NPATH == ?*/ ]]; do NPATH=${NPATH%/}; done
  return 0
}

# render_without_jq <notice>: the basic view; <notice> is its third line.
render_without_jq() {
  local notice=$1 model='' cwd='' proj='' pct='' usd='' l1 l2
  if [[ $input != *'{'* ]]; then echo "statusline: unreadable input"; return 0; fi
  if json_object "$input" model; then
    json_string "$OBJ" display_name || json_string "$OBJ" id
    model=$STR
  fi
  if json_object "$input" workspace; then
    json_string "$OBJ" current_dir && cwd=$STR
    json_string "$OBJ" project_dir && proj=$STR
  fi
  if [[ -z $cwd ]]; then   # older payloads: a top-level cwd, never a nested one
    json_top "$input"; json_string "$TOP" cwd && cwd=$STR
  fi
  norm_path "$cwd"; cwd=$NPATH
  norm_path "${proj:-$cwd}"; proj=$NPATH
  json_object "$input" context_window && json_number "$OBJ" used_percentage && pct=${NUM%%.*}
  json_object "$input" cost && json_number "$OBJ" total_cost_usd && usd=$NUM

  l1="${B}${MAG}${model:-?}${R}"
  where_of "$cwd" "$proj"
  [[ -n $WHERE ]] && l1+="${SEP}${WHERE}"

  ctx_seg "$pct"; l2=$CTX
  if [[ -n $usd ]]; then
    to_cents "$usd"; cost_seg "$CENTS"
    l2+="${SEP}${COST}"
  fi

  printf '%s\n' "$l1" "$l2" "$notice"
}

case ${OSTYPE:-} in
  darwin*)            JQ_HINT='brew install jq' ;;
  msys*|cygwin*|win*) JQ_HINT='winget install jqlang.jq' ;;
  *)                  JQ_HINT='sudo apt install jq (or your package manager)' ;;
esac

if ! command -v "$JQ" >/dev/null 2>&1; then
  render_without_jq "${YEL}jq not found${R} ${D}· basic view · for the full statusline: ${JQ_HINT}${R}"
  exit 0
fi

# ── Extract and pre-format everything in a single jq pass ──────────────────
# Everything that bash later does arithmetic on is coerced to an integer here:
# a string reaching (( )) is evaluated as an expression, which is both fragile
# and, on old bash, a command-injection vector.
prog='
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
  | (($u.input_tokens | num // 0) + ($u.cache_creation_input_tokens | num // 0)
     + ($u.cache_read_input_tokens | num // 0)) as $used
  | (.prompt_cache // {}) as $pc
  | (.workspace // {}) as $ws
  | (now | gmtime) as $t | ($t[0] | floor) as $yr | ($t[1] | floor) as $mo
  | {
      model:        (.model.display_name // .model.id // "?" | text),
      effort:       (.effort.level | text),
      thinking:     (.thinking.enabled // false),
      fast:         (.fast_mode // false),
      agent:        (.agent.name | text),
      vim:          (.vim.mode | text),
      style:        (.output_style.name // "default" | text),
      version:      (.version | text),
      # A plain file name for the spend ledger, and the months it uses (UTC).
      session_file: (.session_id | text | gsub("[^A-Za-z0-9_-]"; "") | .[0:64]),
      month:        "\($yr)-\($mo + 1 | pad2)",
      prev_month:   (if $mo == 0 then "\($yr - 1)-12" else "\($yr)-\($mo | pad2)" end),
      session:      (.session_name | text),
      cwd:          ($ws.current_dir // .cwd | path),
      proj:         ($ws.project_dir // $ws.current_dir // .cwd | path),

      ctx_pct:      ($cw.used_percentage | pct),
      ctx_size:     ($cw.context_window_size | human),
      ctx_used:     ($used | human),
      # The share of the full window; used_percentage is of the auto-compact
      # window since Claude Code 2.1.336.
      ctx_window:   ($cw.context_window_size | num
                     | if . == null or . <= 0 then null
                       else $used * 100 / . | round
                         | if . < 0 then 0 elif . > 2147483647 then 2147483647 else . end end),
      ctx_over200:  (.exceeds_200k_tokens // false),

      cache_known:  (.prompt_cache != null),
      cache_warm:   ($pc.warm // false),
      cache_left:   ($pc.expires_at | until),
      cache_ttl:    ($pc.ttl | text),
      cache_hit:    ($pc.hit_ratio | num | if . == null then "" else (. * 100 | floor | tostring) end),
      cache_cold:   ($pc.recache_tokens_if_cold | human),

      # Whole cents: bash formats and colours them (cost_seg), with no
      # floats, so LC_NUMERIC cannot turn 64.64 into 64,00. Negative is 0;
      # absurd amounts are dropped rather than overflow bash arithmetic.
      cost_cents:   (.cost.total_cost_usd | num
                     | if . == null or . >= 1e13 then null elif . < 0 then 0
                       else (. * 100 | round) end),
      wall:         (.cost.total_duration_ms | ms),
      api:          (.cost.total_api_duration_ms | ms),
      added:        (.cost.total_lines_added | int // 0),
      removed:      (.cost.total_lines_removed | int // 0),

      rl5_pct:      (.rate_limits.five_hour.used_percentage | pct),
      rl5_reset:    (.rate_limits.five_hour.resets_at | until),
      rl7_pct:      (.rate_limits.seven_day.used_percentage | pct),
      rl7_reset:    (.rate_limits.seven_day.resets_at | until),
      epoch:        (now | floor)
    }
  | to_entries[]
  | "\(.key)=\(.value // "" | tostring | @sh)"
'
jq_args=(-r "$prog")
vars=$("$JQ" "${jq_args[@]}" <<<"$input" 2>/dev/null)

if [[ -z $vars ]]; then
  # Bad input, or a jq that can't run this program (broken install, a
  # build without regex support, a wrong STATUSLINE_JQ). Only this rare
  # path pays for a second jq run, on input known to be valid, to tell.
  if "$JQ" "${jq_args[@]}" <<<'{}' >/dev/null 2>&1; then
    echo "statusline: unreadable input"
  else
    render_without_jq "${YEL}jq failed${R} ${D}· basic view · check that ${JQ//[[:cntrl:]]/} works, or reinstall it: ${JQ_HINT}${R}"
  fi
  exit 0
fi
# jq for Windows may end lines with CRLF; values never contain a CR (text
# strips control characters), so dropping every CR is safe.
eval "${vars//$'\r'/}"

# ── Line 1: who and where ──────────────────────────────────────────────────
l1="${B}${MAG}${model}${R}"
[[ -n $effort ]] && l1+=" ${D}·${R} ${effort}"
[[ $thinking == true ]] && l1+=" ${D}·${R} think"
[[ $fast == true ]] && l1+=" ${YEL}⚡fast${R}"
[[ -n $agent ]] && l1+=" ${D}·${R} ${CYA}agent:${agent}${R}"

where_of "$cwd" "$proj"
[[ -n $WHERE ]] && l1+="${SEP}${WHERE}"

[[ -n $session ]] && l1+="${SEP}${D}${LQ}${session}${RQ}${R}"
[[ $style != default ]] && l1+="${SEP}style:${style}"
[[ -n $vim ]] && l1+="${SEP}${vim}"
[[ -n $version ]] && l1+="${SEP}${D}v${version}${R}"

# ── Line 2: context and cache ──────────────────────────────────────────────
ctx_seg "$ctx_pct"; l2=$CTX
if [[ -n $ctx_pct ]]; then
  # When the full window's share differs from the auto-compact one, show both.
  if [[ -n $ctx_size && -n $ctx_window && $ctx_window != "$ctx_pct" ]]; then
    level "$ctx_pct"; bar "$ctx_pct" 10
    l2="ctx ${LEVEL}${BAR} compact ${ctx_pct}%${R} ${D}·${R} ${D}window ${ctx_window}% ${ctx_used}/${ctx_size}${R}"
  elif [[ -n $ctx_size ]]; then
    l2+=" ${D}${ctx_used}/${ctx_size}${R}"
  fi
  [[ $ctx_over200 == true ]] && l2+=" ${YEL}>200k${R}"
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
if [[ -n $cost_cents ]]; then
  cost_seg "$cost_cents"; l3=$COST
  exhausted=0
  [[ -n $rl5_pct ]] && (( rl5_pct >= 100 )) && exhausted=1
  [[ -n $rl7_pct ]] && (( rl7_pct >= 100 )) && exhausted=1
  spend_seg "$cost_cents" "$exhausted"; l3+=$SPEND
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
