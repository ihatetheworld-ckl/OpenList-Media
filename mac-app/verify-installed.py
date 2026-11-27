import os
from pathlib import Path
import plistlib
import runpy
import signal
import sqlite3
import subprocess
import sys
import tempfile
import time
from urllib.parse import urlencode

project = Path(__file__).resolve().parent
source = Path((project / 'signed-bundle-path.txt').read_text().strip())
app = Path('/Applications/OpenList.app')
binary = str(app / 'Contents/MacOS/OpenList')


def processes():
    rows = subprocess.check_output(['/bin/ps', '-ax', '-o', 'pid=,command='], text=True).splitlines()
    for row in rows:
        fields = row.strip().split(maxsplit=1)
        if len(fields) == 2:
            yield int(fields[0]), fields[1]


def verified(path):
    subprocess.run(['/usr/bin/codesign', '--verify', '--deep', '--strict', str(path)], check=True)


with (app / 'Contents/Info.plist').open('rb') as info:
    assert plistlib.load(info)['CFBundleIdentifier'] == 'local.openlist.macos'
with tempfile.TemporaryDirectory(prefix='.openlist-install-', dir='/Applications') as stage:
    candidate = Path(stage) / 'candidate.app'
    backup = Path(stage) / 'previous.app'
    subprocess.run(['/usr/bin/ditto', '--norsrc', '--noextattr', str(source), str(candidate)], check=True)
    verified(candidate)
    for pid, command in processes():
        if command == binary or command.startswith(binary + ' '):
            os.kill(pid, signal.SIGTERM)
    os.rename(app, backup)
    try:
        os.rename(candidate, app)
        verified(app)
    except BaseException:
        if app.exists():
            os.rename(app, candidate)
        os.rename(backup, app)
        raise

register = '/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister'
subprocess.run([register, '-f', str(app)], check=True)
subprocess.run(['/usr/bin/open', str(app)], check=True)
print('更新后的安装版签名已校验并打开。', flush=True)

sys.path.insert(0, str(project.parent))
sys.argv = ['verify-playback.py', '/Quark-Web']
from deploy import BASE, get_admin, request
support = runpy.run_path(str(project.parent / 'verify-playback.py'))
token = get_admin()
path, video = support['find_film'](token)
detail = request('fs/get', {'path': path}, token)['data']
media = detail['raw_url']
assert media.startswith(BASE + '/p/') and '?sign=' in media
before = {pid for pid, _ in processes()}
subprocess.run(['/usr/bin/open', 'openlist-local://play?' + urlencode({'file': media})], check=True)
deadline = time.monotonic() + 22
while time.monotonic() < deadline:
    for pid, command in processes():
        if (pid not in before
                and command.startswith('/Applications/IINA.app/Contents/MacOS/IINA ')
                and 'sub-files=' in command and 'The.Odyssey.2026' in command):
            print('安装版已处理网页跳转，IINA 收到《奥德赛》原文件和同名 ASS。', flush=True)
            os.kill(pid, signal.SIGTERM)
            sys.exit(0)
    time.sleep(0.35)
raise SystemExit('安装版跳转后未确认 IINA 进程及 ASS 参数。')
