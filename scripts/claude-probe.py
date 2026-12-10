#!/usr/bin/python3 -I
# Checks Claude limits every 10 minutes (LaunchAgent com.touchbarlayers.claude-probe).
# Runs Claude Code in a pseudoterminal with a tiny question to the lightest model.
# After the reply, Claude Code calls the status line itself (scripts/claude-statusline.mjs),
# which writes the remaining limits to the cache. No tokens are read or written here: Claude Code stores its own login.
import os, pty, select, signal, time, re, sys

HOME = os.path.expanduser('~')
CLI = os.path.join(HOME, '.local/bin/claude')
OUT = os.path.join(HOME, 'Library/Caches/touchbar-layers/claude-statusline.json')
# A separate empty folder. The user confirms trust for it themselves, once (see README);
# we never answer the "do you trust this folder?" question ourselves.
WORK = os.environ.get('TBL_PROBE_DIR', os.path.join(HOME, 'Library/Application Support/touchbar-layers/probe'))
os.makedirs(WORK, exist_ok=True)
DEBUG = '--debug' in sys.argv

def mtime():
    try: return os.stat(OUT).st_mtime
    except OSError: return 0

before = mtime()
pid, fd = pty.fork()
if pid == 0:
    os.chdir(WORK)
    # A clean environment, like a regular Terminal's.
    env = {'HOME': HOME, 'USER': os.environ.get('USER', ''), 'LOGNAME': os.environ.get('USER', ''),
           'PATH': '/usr/bin:/bin:/usr/sbin:/sbin', 'TERM': 'xterm-256color', 'LANG': 'en_US.UTF-8',
           'SHELL': '/bin/bash', 'COLUMNS': '120', 'LINES': '40'}
    os.execve('/bin/bash', ['/bin/bash', CLI, '--model', 'haiku', 'Reply with one letter: o'], env)

buf = b''; start = time.time(); last_key = 0; result = 'no_data'
while time.time() - start < 120:
    if mtime() > before:
        result = 'ok'; break
    r, _, _ = select.select([fd], [], [], 1)
    if not r: continue
    try: chunk = os.read(fd, 65536)
    except OSError: break
    buf = (buf + chunk)[-20000:]
    flat = re.sub(rb'\x1b\[[0-9;?]*[a-zA-Z]', b'', buf[-4000:]).replace(b' ', b'').lower()
    if b'/login' in flat or b'selectloginmethod' in flat:
        result = 'not_logged_in'; break  # we never log in ourselves
    if b'itrustthisfolder' in flat or b'isn\'ttrusted' in flat:
        result = 'folder_not_trusted'; break  # trust is the user's decision
    if time.time() - last_key > 3:
        if b'textstyle' in flat:  # theme screen: take the default
            time.sleep(1.5); os.write(fd, b'\r'); last_key = time.time(); buf = b''
        elif b'esctocancel' in flat or b'esctokeep' in flat:  # other offers: decline
            time.sleep(1.5); os.write(fd, b'\x1b'); last_key = time.time(); buf = b''

if DEBUG:
    print(re.sub(rb'\x1b\[[0-9;?]*[a-zA-Z]', b'', buf).decode('utf8', 'replace')[-1500:])
for sig in (signal.SIGTERM, signal.SIGKILL):
    try: os.kill(pid, sig); time.sleep(1)
    except OSError: break
try: os.waitpid(pid, os.WNOHANG)
except OSError: pass
print(time.strftime('%Y-%m-%dT%H:%M:%S'), result, round(time.time() - start), 's')
sys.exit(0 if result == 'ok' else 1)
