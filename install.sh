#!/usr/bin/env bash
# Install (or remove) the statusline globally for every Claude Code session.
#   ./install.sh               symlink ~/.claude/statusline.sh -> this repo, wire settings.json
#   ./install.sh --uninstall   undo both, leaving anything that isn't ours alone
#   ./install.sh --help        show this help
set -euo pipefail

usage() { sed -n '2,5s/^# \{0,1\}//p' "$0"; }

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

command -v jq >/dev/null || { echo "jq is required (brew install jq / apt install jq)" >&2; exit 1; }
mkdir -p "$CLAUDE_DIR"
[[ -f $SETTINGS ]] || echo '{}' > "$SETTINGS"
jq empty "$SETTINGS" || { echo "$SETTINGS is not valid JSON, aborting" >&2; exit 1; }

tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT

# update_settings <jq filter> [jq args...]: back up and rewrite settings.json,
# only if the filter changes it. Writes through the file (cat >, not mv) so a
# symlinked settings.json (dotfiles) stays a symlink and keeps its permissions.
update_settings() {
  jq "$@" "$SETTINGS" > "$tmp"
  cmp -s "$tmp" "$SETTINGS" && return 0
  cp "$SETTINGS" "$SETTINGS.bak-$STAMP"
  cat "$tmp" > "$SETTINGS"
  echo "Settings:  $SETTINGS (backup: $SETTINGS.bak-$STAMP)"
}

is_our_link() { [[ -L $TARGET && $(readlink "$TARGET") == "$SOURCE" ]]; }

current=$(jq -r '.statusLine.command // empty' "$SETTINGS")

if [[ $action == uninstall ]]; then
  if [[ $current == "$TARGET" ]]; then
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

# Never overwrite a real script the user keeps at the target path.
if [[ -e $TARGET && ! -L $TARGET ]]; then
  mv "$TARGET" "$TARGET.bak-$STAMP"
  echo "Moved your existing $TARGET to $TARGET.bak-$STAMP"
elif [[ -L $TARGET ]] && ! is_our_link; then
  echo "Replacing link $TARGET -> $(readlink "$TARGET")"
fi

if [[ -n $current && $current != "$TARGET" ]]; then
  echo "Replacing statusLine command '$current' (kept in the settings backup)"
fi

chmod +x "$SOURCE"
ln -sfn "$SOURCE" "$TARGET"
echo "Installed: $TARGET -> $SOURCE"
update_settings --arg cmd "$TARGET" '.statusLine = {type: "command", command: $cmd, padding: 0}'
echo "Active in all sessions on their next render; no restart needed."
