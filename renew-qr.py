from deploy import DIRECTORY, get_admin, request, storage
import base64
import json
import re
import subprocess
import time

token = get_admin()
mount = storage(token)
if mount is None:
    raise SystemExit('现有夸克挂载点未找到。')
detail = request(f'admin/storage/get?id={mount["id"]}', token=token)
old = json.loads(detail['data']['addition'])
if not mount.get('disabled'):
    request(f'admin/storage/disable?id={mount["id"]}', {}, token)
update = request('admin/storage/update', {
    'id': mount['id'], 'mount_path': '/Quark', 'driver': 'QuarkTV',
    'web_proxy': True, 'webdav_policy': 'native_proxy', 'cache_expiration': 1,
    'disabled': True, 'addition': json.dumps({'root_folder_id': '0', 'link_method': 'download',
        'device_id': old.get('device_id', ''), 'refresh_token': '', 'query_token': ''}),
}, token)
if update['code'] != 200:
    raise SystemExit('无法清理本次夸克 TV 挂载的旧授权状态。')
result = request(f'admin/storage/enable?id={mount["id"]}', {}, token)
status = storage(token)['status']
match = re.search(r'data:image/jpeg;base64,([A-Za-z0-9+/=]+)', status + result.get('message', ''))
if not match:
    brief = re.sub(r'https?://[^\s]+', '<URL>', status or result.get('message', ''))
    raise SystemExit(f'重新出码失败：{brief[:150]}')
path = DIRECTORY / f'夸克扫码授权-{int(time.time())}.jpg'
path.write_bytes(base64.b64decode(match[1], validate=True))
path.chmod(0o600)
subprocess.run(['/usr/bin/open', '-a', 'Preview', str(path)], check=True)
print('已在预览中打开新生成的夸克 TV 授权码。')
