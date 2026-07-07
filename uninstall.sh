#!/usr/bin/env bash
# Remove claude-top: unload LaunchAgents, delete binaries and plists.
# Leaves the usage cache (~/.claude/claude-top-usage.json) and quota config in place.
set -euo pipefail

BIN_DIR="$HOME/.local/bin"
LA_DIR="$HOME/Library/LaunchAgents"
UID_NUM="$(id -u)"

for name in claude-top-bar claude-usage-scan; do
  label="com.$USER.$name"
  plist="$LA_DIR/$label.plist"
  launchctl bootout "gui/$UID_NUM/$label" 2>/dev/null || true
  rm -f "$plist"
  echo "  ✓ removed $label"
done

rm -f "$BIN_DIR/claude-top" "$BIN_DIR/claude-usage-scan" "$BIN_DIR/claude-top-bar"
echo "  ✓ removed binaries from $BIN_DIR"

echo
echo "Done. Cache at ~/.claude/claude-top-usage.json left in place — delete manually if you want."
