#!/usr/bin/env bash
# Install (or remove) the statusline globally for every Claude Code session.
#   ./install.sh            symlink ~/.claude/statusline.sh -> this repo, wire settings.json
#   ./install.sh --uninstall
set -euo pipefail

REPO_DIR=$(cd "$(dirname "$0")" && pwd)
CLAUDE_DIR=${CLAUDE_CONFIG_DIR:-$HOME/.claude}
SETTINGS=$CLAUDE_DIR/settings.json
TARGET=$CLAUDE_DIR/statusline.sh

command -v jq >/dev/null || { echo "jq is required (brew install jq / apt install jq)"; exit 1; }
mkdir -p "$CLAUDE_DIR"
[[ -f $SETTINGS ]] || echo '{}' > "$SETTINGS"
jq empty "$SETTINGS" || { echo "$SETTINGS is not valid JSON, aborting"; exit 1; }

backup="$SETTINGS.bak-$(date +%Y%m%d%H%M%S)"
cp "$SETTINGS" "$backup"
tmp=$(mktemp)

if [[ ${1:-} == --uninstall ]]; then
  jq 'del(.statusLine)' "$SETTINGS" > "$tmp" && mv "$tmp" "$SETTINGS"
  [[ -L $TARGET ]] && rm "$TARGET"
  echo "Removed statusline (settings backup: $backup)"
  exit 0
fi

chmod +x "$REPO_DIR/statusline.sh"
ln -sfn "$REPO_DIR/statusline.sh" "$TARGET"
jq --arg cmd "$TARGET" '.statusLine = {type: "command", command: $cmd, padding: 0}' \
  "$SETTINGS" > "$tmp" && mv "$tmp" "$SETTINGS"

echo "Installed: $TARGET -> $REPO_DIR/statusline.sh"
echo "Settings:  $SETTINGS (backup: $backup)"
echo "Active in all sessions on their next render; no restart needed."
