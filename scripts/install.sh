#!/bin/bash
# Installs TouchBar Layers. Safe to run again: it updates files and keeps your checkboxes in Settings,
# as long as the Fn button names haven't changed.
#
#   ./scripts/install.sh                    install or update (leaves your profiles.json layout alone)
#   ./scripts/install.sh --reset-profiles   also restore the default layout from config/
#
# What gets installed (all within the user's home folder):
#   ~/Library/Application Support/touchbar-layers/   app, working copy of the collector, settings, backup of Fn settings
#   ~/Library/LaunchAgents/com.touchbarlayers.*.plist   launch at login: app, collector, Claude check
#   ~/Library/Services/<Fn buttons>.workflow            Quick Actions for the Fn menu
#   ~/.local/bin/claude                                 command for the Claude Code inside the Claude app
#   ~/.claude/settings.json → statusLine                Claude Code status line (remaining limits)
# To undo: ./scripts/uninstall.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SUPPORT="$HOME/Library/Application Support/touchbar-layers"
RUNTIME="$SUPPORT/runtime"
APP="$SUPPORT/TouchBarLayers.app"
AGENTS="$HOME/Library/LaunchAgents"
# Node.js: TBL_NODE, then the usual install locations, then PATH.
NODE="${TBL_NODE:-}"
if [ -z "$NODE" ]; then
  for c in "$HOME/.local/node/bin/node" /opt/homebrew/bin/node /usr/local/bin/node; do [ -x "$c" ] && { NODE="$c"; break; }; done
fi
[ -n "$NODE" ] || NODE="$(command -v node || true)"
# Install the prebuilt app from a release (prebuilt/) without building; otherwise build from source.
PREBUILT="$ROOT/prebuilt/TouchBarLayers.app"
UIDN="$(id -u)"
say() { printf '• %s\n' "$*"; }

[ -n "$NODE" ] && [ -x "$NODE" ] || { echo "Node.js 18+ not found. Install Node (for example, from nodejs.org) or set its path in TBL_NODE." >&2; exit 1; }
[ -x /usr/bin/python3 ] || { echo "/usr/bin/python3 not found (it comes with the Xcode Command Line Tools)." >&2; exit 1; }
[ -d "$PREBUILT" ] || command -v swiftc >/dev/null || { echo "swiftc not found (Xcode or the Command Line Tools are required)." >&2; exit 1; }

mkdir -p "$SUPPORT/bin" "$SUPPORT/backup" "$SUPPORT/probe" "$AGENTS" "$HOME/Library/Logs"

# 1. Back up the standard Fn settings, once, before any changes.
BK="$SUPPORT/backup/touchbar.agent.plist"
if [ ! -f "$BK" ]; then
  defaults export com.apple.touchbar.agent "$BK" 2>/dev/null || /usr/bin/python3 -I -c "import plistlib;plistlib.dump({},open('$BK','wb'))"
  say "saved the original Touch Bar settings"
fi

# 2. App.
if [ -d "$PREBUILT" ]; then
  say "app: using the prebuilt release"
  rm -rf "$APP.new" && cp -R "$PREBUILT" "$APP.new"
else
  say "building the app"
  "$ROOT/scripts/build-app.sh" >/dev/null
  rm -rf "$APP.new" && cp -R "$ROOT/build/TouchBarLayers.app" "$APP.new"
fi

# 3. Working copy of the collector and scripts (the project folder can be moved after installation).
say "copying files"
rm -rf "$RUNTIME.new" && mkdir -p "$RUNTIME.new/scripts" "$RUNTIME.new/config"
cp -R "$ROOT/ai-quota.mjs" "$ROOT/lib" "$RUNTIME.new/"
cp "$ROOT/config/settings.json" "$ROOT/config/profiles.json" "$RUNTIME.new/config/"
cp "$ROOT"/scripts/{claude-probe.py,claude-statusline.mjs,claude-cli.sh,tbl-switch.sh,make-quick-actions.mjs} "$RUNTIME.new/scripts/"
cp "$ROOT/scripts/claude-statusline.mjs" "$SUPPORT/bin/"
[ -f "$SUPPORT/settings.json" ] || cp "$ROOT/config/settings.json" "$SUPPORT/settings.json"

# 4. Stop the old agents, replace the files, start them again.
#    If anything fails later, the agents are still brought back up (trap), so the Touch Bar isn't left without the app.
# Which agents to start. The Claude check is enabled only if the Claude Code status line is ours (see step 6).
AGENT_LIST="quota app"
start_agents() {
  for a in $AGENT_LIST; do
    launchctl bootstrap "gui/$UIDN" "$AGENTS/com.touchbarlayers.$a.plist" 2>/dev/null || true
  done
}
# Verify the agents are really running; if not, report an error and exit with a nonzero code.
verify_agents() {
  local bad=""
  for a in $AGENT_LIST; do launchctl print "gui/$UIDN/com.touchbarlayers.$a" >/dev/null 2>&1 || bad="$bad $a"; done
  if [ -n "$bad" ]; then
    echo "Error: background processes failed to start:$bad. Logs: ~/Library/Logs/touchbar-layers-*.log" >&2
    return 1
  fi
}
trap 'echo "Installation failed, restoring background processes" >&2; start_agents' ERR
AGENT_LIST="quota app claude-probe"  # if anything fails before step 6, bring back what was there
for a in app quota claude-probe; do launchctl bootout "gui/$UIDN/com.touchbarlayers.$a" 2>/dev/null || true; done
rm -rf "$APP" "$RUNTIME"; mv "$APP.new" "$APP"; mv "$RUNTIME.new" "$RUNTIME"

render() { sed -e "s#__NODE__#$NODE#g" -e "s#__DIR__#$RUNTIME#g" -e "s#__APP__#$APP#g" -e "s#__HOME__#$HOME#g" "$1" > "$2"; }
for a in app quota claude-probe; do render "$ROOT/com.touchbarlayers.$a.plist" "$AGENTS/com.touchbarlayers.$a.plist"; done

# 5. Fn menu buttons (identical existing ones are left alone, so their checkboxes are kept).
say "Fn menu buttons"
"$NODE" "$RUNTIME/scripts/make-quick-actions.mjs" "$@"

# 6. The claude command and the Claude Code status line.
CL="$HOME/.local/bin/claude"
if [ ! -e "$CL" ] || grep -q "touchbar-layers\|Claude Code that already ships\|Claude Code, который уже лежит" "$CL" 2>/dev/null; then
  mkdir -p "$HOME/.local/bin"; cp "$ROOT/scripts/claude-cli.sh" "$CL"; chmod +x "$CL"
fi
# Optional step: if the Claude Code settings are corrupted or the status line belongs to something else, we don't
# collect Claude limits or enable the background check (it would only waste your limit).
AGENT_LIST="quota app"
CLAUDE_RC=0
/usr/bin/python3 -I - "$NODE" "$SUPPORT/bin/claude-statusline.mjs" <<'PY' || CLAUDE_RC=$?   # "||" keeps the ERR trap quiet; "set +e" does not
import json, os, sys, shutil
p = os.path.expanduser('~/.claude/settings.json')
d = json.load(open(p)) if os.path.exists(p) else {}
cmd = f'"{sys.argv[1]}" "{sys.argv[2]}"'
cur = (d.get('statusLine') or {}).get('command', '')
if cur and 'touchbar-layers' not in cur:
    print('• the Claude Code status line is already used by another command: leaving it alone, the Claude tile will be empty')
    sys.exit(3)
elif cur != cmd:
    if os.path.exists(p) and not os.path.exists(p + '.tbl-backup'): shutil.copy(p, p + '.tbl-backup')
    os.makedirs(os.path.dirname(p), exist_ok=True)
    d['statusLine'] = {'type': 'command', 'command': cmd}
    json.dump(d, open(p, 'w'), indent=2)
    print('• Claude Code status line connected')
PY
case $CLAUDE_RC in
  0) AGENT_LIST="quota app claude-probe" ;;
  3) rm -f "$AGENTS/com.touchbarlayers.claude-probe.plist" ;;
  *) rm -f "$AGENTS/com.touchbarlayers.claude-probe.plist"
     say "could not connect the Claude Code status line (check ~/.claude/settings.json); the Claude check is off, everything else is installed" ;;
esac

# 7. Launch.
trap - ERR
start_agents
verify_agents || exit 1
say "done. If new Fn buttons were added, turn them on: System Settings → General → Login Items & Extensions → Extensions → Quick Actions → Touch Bar."
