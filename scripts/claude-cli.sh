#!/bin/bash
# Runs the Claude Code that already ships inside the Claude app (nothing extra to install).
# Picks the newest version in the app's folder.
base="$HOME/Library/Application Support/Claude/claude-code"
bin=$(ls -d "$base"/*/*/claude.app/Contents/MacOS/claude 2>/dev/null | sort -V | tail -1)
[ -x "$bin" ] || bin="$HOME/Library/Application Support/Claude/claude-code-fixed/a/claude.app/Contents/MacOS/claude"
[ -x "$bin" ] || { echo "Claude Code was not found inside the Claude app. Open the Claude app once and try again." >&2; exit 1; }
exec "$bin" "$@"
