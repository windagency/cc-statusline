#!/usr/bin/env bash
# Install (or remove) the statusline globally for every Claude Code session.
#   ./install.sh               symlink ~/.claude/statusline.sh -> this repo, wire settings.json
#   ./install.sh --uninstall   undo both, leaving anything that isn't ours alone
#   ./install.sh --help        show this help
# On Windows (Git Bash) there is no link: settings.json runs this repo's
# script directly with `bash`. Force a mode with CC_STATUSLINE_INSTALL_MODE.
# This script is deprecated: the cc-statusline program replaces it (see README).
set -euo pipefail

usage() { sed -n '2,8s/^# \{0,1\}//p' "$0"; }
DEPRECATED="Note: install.sh is deprecated. The cc-statusline program replaces it:
install the program, then run \`cc-statusline install\` (see the README).
This script keeps working until it is retired."

action=install
case ${1:-} in
  '')          ;;
  --uninstall) action=uninstall ;;
  -h|--help)   usage; exit 0 ;;
  *)           echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
esac
if (( $# > 1 )); then echo "Too many arguments" >&2; usage >&2; exit 2; fi

REPO_DIR=$(cd "$(dirname "$0")" && pwd)
SOURCE=$REPO_DIR/statusline.sh
CLAUDE_DIR=${CLAUDE_CONFIG_DIR:-$HOME/.claude}
SETTINGS=$CLAUDE_DIR/settings.json
TARGET=$CLAUDE_DIR/statusline.sh
STAMP=$(date +%Y%m%d%H%M%S)

# link: ~/.claude/statusline.sh -> repo (Linux, macOS, WSL).
# direct: settings.json runs `bash '<repo>/statusline.sh'` (Windows, where
# Git Bash's ln -s silently copies unless Developer Mode is on).
case ${CC_STATUSLINE_INSTALL_MODE:-} in
  link|direct) MODE=$CC_STATUSLINE_INSTALL_MODE ;;
  '') case ${OSTYPE:-} in msys*|cygwin*|win*) MODE='direct' ;; *) MODE='link' ;; esac ;;
  *) echo "CC_STATUSLINE_INSTALL_MODE must be link or direct" >&2; exit 2 ;;
esac
# Claude Code wants forward-slash Windows paths (C:/Users/...). Single-quote
# the path so spaces, $ or quotes in it reach bash unchanged.
win_source=$SOURCE
command -v cygpath >/dev/null && win_source=$(cygpath -m "$SOURCE")
q="'\\''"
DIRECT_COMMAND="bash '${win_source//\'/$q}'"
if [[ $MODE == direct ]]; then COMMAND=$DIRECT_COMMAND; else COMMAND=$TARGET; fi

# The installer edits settings.json with jq. The statusline itself has a
# basic view without jq, but the installer still needs it.
JQ=${STATUSLINE_JQ:-jq}
if ! command -v "$JQ" >/dev/null; then
  case ${OSTYPE:-} in
    darwin*)            hint='brew install jq' ;;
    msys*|cygwin*|win*) hint='winget install jqlang.jq, then reopen Git Bash' ;;
    *)                  hint='sudo apt install jq, or your package manager' ;;
  esac
  echo "jq is required. Install it with: $hint" >&2
  exit 1
fi
# Uninstall never creates anything; install starts a missing or empty
# settings.json as {}.
if [[ $action == install ]]; then
  mkdir -p "$CLAUDE_DIR"
  [[ -s $SETTINGS ]] || echo '{}' > "$SETTINGS"
fi
# Exactly one JSON object: `jq empty` alone accepts an empty file (every
# filter would then print nothing, and nothing would be installed) and
# several documents (each would be rewritten in turn).
if [[ -s $SETTINGS ]] \
   && ! "$JQ" -se 'length == 1 and (.[0] | type) == "object"' "$SETTINGS" >/dev/null 2>&1; then
  echo "$SETTINGS must hold a single JSON object, aborting" >&2
  exit 1
fi

# backup_name <path>: sets BACKUP to <path>.bak-<stamp>, or -2, -3... when
# taken: two changes in the same second must not overwrite a backup.
backup_name() {
  local n=1
  BACKUP=$1.bak-$STAMP
  while [[ -e $BACKUP || -L $BACKUP ]]; do n=$((n + 1)); BACKUP=$1.bak-$STAMP-$n; done
}

tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT

# update_settings <jq filter> [jq args...]: back up and rewrite settings.json,
# only if the filter changes it. Writes through the file (cat >, not mv) so a
# symlinked settings.json (dotfiles) stays a symlink and keeps its permissions.
update_settings() {
  "$JQ" "$@" "$SETTINGS" > "$tmp"
  cmp -s "$tmp" "$SETTINGS" && return 0
  backup_name "$SETTINGS"
  cp "$SETTINGS" "$BACKUP"
  cat "$tmp" > "$SETTINGS"
  echo "Settings:  $SETTINGS (backup: $BACKUP)"
}

is_our_link() { [[ -L $TARGET && $(readlink "$TARGET") == "$SOURCE" ]]; }

current=''
[[ -s $SETTINGS ]] && current=$("$JQ" -r '.statusLine.command // empty' "$SETTINGS")
current=${current%$'\r'}   # jq for Windows may print CRLF
# Either mode's command counts as ours, so uninstall works whichever mode
# installed; so does the Go program (cc-statusline) at any path, quoted or not.
is_ours_cmd() {
  local name=${1//\'/}
  name=${name##*/}
  [[ $1 == "$TARGET" || $1 == "$DIRECT_COMMAND" || $name == cc-statusline || $name == cc-statusline.exe ]]
}

if [[ $action == uninstall ]]; then
  if [[ -n $current ]] && is_ours_cmd "$current"; then
    update_settings 'del(.statusLine)'
  elif [[ -n $current ]]; then
    echo "Kept statusLine: it runs '$current', not this statusline"
  fi
  if is_our_link; then
    rm "$TARGET"
    echo "Removed:   $TARGET"
  elif [[ -e $TARGET || -L $TARGET ]]; then
    echo "Kept $TARGET: it is not a link to this repo"
  fi
  exit 0
fi

if [[ -n $current ]] && ! is_ours_cmd "$current"; then
  echo "Replacing statusLine command '$current' (kept in the settings backup)"
fi

if [[ $MODE == link ]]; then
  # Never overwrite a real script the user keeps at the target path.
  if [[ -e $TARGET && ! -L $TARGET ]]; then
    backup_name "$TARGET"
    mv "$TARGET" "$BACKUP"
    echo "Moved your existing $TARGET to $BACKUP"
  elif [[ -L $TARGET ]] && ! is_our_link; then
    echo "Replacing link $TARGET -> $(readlink "$TARGET")"
  fi
  chmod +x "$SOURCE"
  ln -sfn "$SOURCE" "$TARGET"
  echo "Installed: $TARGET -> $SOURCE"
else
  echo "Installed: settings.json runs $COMMAND"
fi
update_settings --arg cmd "$COMMAND" '.statusLine = {type: "command", command: $cmd, padding: 0}'
echo "Active in all sessions on their next render; no restart needed."
echo
echo "$DEPRECATED"
