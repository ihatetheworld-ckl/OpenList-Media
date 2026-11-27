from deploy import DIRECTORY, get_admin, request, storage
import re

token = get_admin()
mount = storage(token)
if not mount:
    raise SystemExit('没有找到预置的夸克挂载点。')
if mount['status'] != 'work':
    for action in ('disable', 'enable'):
        result = request(f'admin/storage/{action}?id={mount["id"]}', {}, token)
        if result['code'] != 200:
            brief = re.sub(r'data:image/[^,]+,[A-Za-z0-9+/=]+', '<二维码>', result.get('message', ''))
            brief = re.sub(r'https?://[^\s]+', '<URL>', brief)
            raise SystemExit(f'夸克挂载未启用：{brief[:160]}')
mount = storage(token)
if mount['status'] != 'work':
    raise SystemExit('夸克挂载尚未就绪。')
for path in DIRECTORY.glob('夸克扫码授权*.jpg'):
    path.unlink()
print('夸克网盘已挂载，视频链接模式为原文件下载。', flush=True)
