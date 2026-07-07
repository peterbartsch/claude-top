#!/usr/bin/env bash
# Install claude-top: terminal TUI, menu bar app, background scanner, LaunchAgents.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN_DIR="$HOME/.local/bin"
LA_DIR="$HOME/Library/LaunchAgents"
UID_NUM="$(id -u)"

echo "→ installing to $BIN_DIR and $LA_DIR"
mkdir -p "$BIN_DIR" "$LA_DIR"

# Symlink Node scripts so edits in the repo take effect immediately.
ln -sf "$REPO_DIR/bin/claude-top" "$BIN_DIR/claude-top"
ln -sf "$REPO_DIR/bin/claude-usage-scan" "$BIN_DIR/claude-usage-scan"
chmod +x "$REPO_DIR/bin/claude-top" "$REPO_DIR/bin/claude-usage-scan"
echo "  ✓ claude-top       → $BIN_DIR/claude-top"
echo "  ✓ claude-usage-scan → $BIN_DIR/claude-usage-scan"

# Compile the Swift menu bar app.
if ! command -v swiftc >/dev/null 2>&1; then
  echo "  ✗ swiftc not found — install Xcode Command Line Tools: xcode-select --install" >&2
  exit 1
fi
echo "→ compiling menu bar app (this takes ~30s)"
swiftc "$REPO_DIR/src/claude-top-bar.swift" -o "$BIN_DIR/claude-top-bar" -framework Cocoa
echo "  ✓ claude-top-bar   → $BIN_DIR/claude-top-bar"

# Materialize LaunchAgent plists from templates.
for name in claude-top-bar claude-usage-scan; do
  tmpl="$REPO_DIR/launchagents/$name.plist.template"
  dest="$LA_DIR/com.$USER.$name.plist"
  sed -e "s|__USER__|$USER|g" -e "s|__HOME__|$HOME|g" "$tmpl" > "$dest"
  echo "  ✓ $(basename "$dest")"
done

# Load (or reload) the agents. bootout is best-effort.
for name in claude-top-bar claude-usage-scan; do
  label="com.$USER.$name"
  plist="$LA_DIR/$label.plist"
  launchctl bootout "gui/$UID_NUM/$label" 2>/dev/null || true
  launchctl bootstrap "gui/$UID_NUM" "$plist"
  echo "  ✓ launchctl bootstrap $label"
done

echo
echo "Done. Look for the ● N item in your menu bar. Run 'claude-top' in a terminal for the TUI."
echo "Optional: copy examples/claude-top-quota.example.json to ~/.claude/claude-top-quota.json and fill in limits for % used."
