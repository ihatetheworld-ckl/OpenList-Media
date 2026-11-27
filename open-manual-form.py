import json
import os
from pathlib import Path
import subprocess
import sys
import signal
import time
from deploy import BASE, SERVICE, get_admin, request

token = get_admin()
mounts = request('admin/storage/list', token=token)['data']['content']
mount = next((row for row in mounts if row['mount_path'] == '/Quark-Web'), None)
if mount is None:
    created = request('admin/storage/create', {
        'mount_path': '/Quark-Web', 'driver': 'Quark', 'web_proxy': True,
        'webdav_policy': 'native_proxy', 'cache_expiration': 1, 'disabled': True,
        'addition': json.dumps({'root_folder_id': '0', 'use_transcoding_address': False, 'cookie': ''}),
    }, token)
    storage_id = (created.get('data') or {}).get('id')
    if created['code'] != 200 or storage_id is None:
        raise RuntimeError('普通夸克挂载草稿创建失败')
else:
    storage_id = mount['id']
password = subprocess.check_output(['/usr/bin/security', 'find-generic-password', '-s', SERVICE, '-w'],
                                   stderr=subprocess.DEVNULL, timeout=12)
root = Path(__file__).resolve().parent
ready = root / 'form.ready'
ready.unlink(missing_ok=True)
if '--form-only' not in sys.argv:
    subprocess.run(['/usr/bin/open', '-a', 'Google Chrome', 'https://pan.quark.cn/list#/list/all'], check=True)
launcher = str(root / 'LocalForm')
for line in subprocess.check_output(['/bin/ps', '-ax', '-o', 'pid=,command='], text=True).splitlines():
    if len(line.split(maxsplit=1)) == 2:
        pid, command = line.strip().split(maxsplit=1)
        if command.startswith(launcher + ' '):
            os.kill(int(pid), signal.SIGTERM)
process = subprocess.Popen([str(root / 'LocalForm'), f'{BASE}/@manage/storages/edit/{storage_id}', str(ready)],
                           stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                           start_new_session=True)
process.stdin.write(password.rstrip(b'\r\n') + b'\n')
process.stdin.close()
for _ in range(65):
    if ready.exists():
        print('本机 OpenList 普通夸克编辑表单已打开，并定位到 Cookie 输入框。', flush=True)
        break
    if process.poll() is not None:
        raise RuntimeError('本机表单窗口已关闭')
    time.sleep(0.2)
else:
    print('已启动本机 OpenList 窗口，未确认 Cookie 字段已显示。', flush=True)
