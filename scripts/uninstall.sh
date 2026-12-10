#!/bin/bash
# Fully removes TouchBar Layers. Restores the original Touch Bar settings and deletes everything install.sh added.
#
#   ./scripts/uninstall.sh --dry-run   only show what would be done
#   ./scripts/uninstall.sh             do it
#
# Leaves alone: Node.js (~/.local/node), your Claude Code login, the location permission in System Settings
# (you can revoke it manually: Privacy & Security → Location Services), and the project folder.
set -uo pipefail

DRY=0; [ "${1:-}" = "--dry-run" ] && DRY=1
SUPPORT="$HOME/Library/Application Support/touchbar-layers"
UIDN="$(id -u)"
do_() { if [ $DRY = 1 ]; then printf '  [dry run] %s\n' "$*"; else eval "$@"; fi; }
say() { printf '• %s\n' "$*"; }

say "stopping background processes"
for a in app claude-probe quota; do
  do_ "launchctl bootout gui/$UIDN/com.touchbarlayers.$a 2>/dev/null || true"
  do_ "rm -f '$HOME/Library/LaunchAgents/com.touchbarlayers.$a.plist'"
done

say "restoring the standard Touch Bar and Fn settings"
BK="$SUPPORT/backup/touchbar.agent.plist"
DRYFLAG=$DRY BK="$BK" /usr/bin/python3 -I - <<'PY'
# Restore exactly what was there before installation: if a key existed, write it back; if not, delete it.
import os, plistlib, subprocess
dry = os.environ['DRYFLAG'] == '1'; bk = os.environ['BK']
if os.path.exists(bk):
    d = plistlib.load(open(bk, 'rb'))
else:  # no backup: use the macOS defaults
    d = {'PresentationModeGlobal': 'app', 'PresentationModeFnModes': {'app': 'fullControlStrip', 'fullControlStrip': 'app'}}
def run(*cmd):
    print(('  [dry run] ' if dry else '  ') + ' '.join(cmd))
    if not dry: subprocess.run(cmd, stderr=subprocess.DEVNULL)
for key in ('PresentationModeGlobal', 'PresentationModeFnModes'):
    if key not in d:
        run('defaults', 'delete', 'com.apple.touchbar.agent', key)
    elif isinstance(d[key], dict):
        run('defaults', 'delete', 'com.apple.touchbar.agent', key)
        run('defaults', 'write', 'com.apple.touchbar.agent', key, '-dict', *[x for kv in d[key].items() for x in kv])
    else:
        run('defaults', 'write', 'com.apple.touchbar.agent', key, str(d[key]))
PY

say "removing Fn menu buttons"
TITLES=()
for wf in "$HOME/Library/Services"/*.workflow; do
  [ -e "$wf" ] || continue
  if grep -q "touchbar-layers/bin/tbl-switch.sh" "$wf/Contents/document.wflow" 2>/dev/null; then
    TITLES+=("$(/usr/bin/plutil -extract NSServices.0.NSMenuItem.default raw "$wf/Contents/Info.plist" 2>/dev/null)")
    do_ "rm -rf '$wf'"
  fi
done
# Button entries in the macOS services list: only the exact names of our buttons (current ones and those in quick-actions.json).
DRYFLAG=$DRY MANIFEST="$SUPPORT/quick-actions.json" /usr/bin/python3 -I - ${TITLES[@]+"${TITLES[@]}"} <<'PY'
import os, plistlib, subprocess, sys
import json
titles = set(t for t in sys.argv[1:] if t)
try: titles |= set(json.load(open(os.environ['MANIFEST'])).get('titles', []))
except Exception: pass
raw = subprocess.run(['defaults', 'export', 'pbs', '-'], capture_output=True).stdout
d = plistlib.loads(raw); st = d.get('NSServicesStatus', {})
mid = lambda k: k[len('(null) - '):-len(' - runWorkflowAsService')]
gone = [k for k in st if k.startswith('(null) - ') and k.endswith(' - runWorkflowAsService') and mid(k) in titles]
if os.environ.get('DRYFLAG') == '1':
    print('  [dry run] entries to remove from the services list:', len(gone))
else:
    for k in gone: del st[k]
    subprocess.run(['defaults', 'import', 'pbs', '-'], input=plistlib.dumps(d), check=True)
    print('  entries removed from the services list:', len(gone))
PY
do_ "/System/Library/CoreServices/pbs -flush"
do_ "killall ControlStrip 2>/dev/null || true"

say "Claude Code status line and the claude command"
do_ "/usr/bin/python3 -I -c \"import json,os;p=os.path.expanduser('~/.claude/settings.json');d=json.load(open(p)) if os.path.exists(p) else {};c=(d.get('statusLine') or {}).get('command','');(d.pop('statusLine',None),json.dump(d,open(p,'w'),indent=2)) if 'touchbar-layers' in c else None\""
CL="$HOME/.local/bin/claude"
grep -q "Claude Code that already ships\|Claude Code, который уже лежит" "$CL" 2>/dev/null && do_ "rm -f '$CL'"

say "removing the app, settings, cache, and logs"
do_ "rm -rf '$SUPPORT' '$HOME/Library/Caches/touchbar-layers'"
do_ "rm -f '$HOME'/Library/Logs/touchbar-layers-*.log"

[ $DRY = 1 ] && say "this was a dry run, nothing was changed" || say "done: TouchBar Layers has been removed, the Touch Bar works as before"
