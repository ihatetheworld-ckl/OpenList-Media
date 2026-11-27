from deploy import get_admin, request, storage

TOKEN = get_admin()


def mounts():
    listing = request('admin/storage/list', token=TOKEN)
    if listing['code'] != 200:
        raise SystemExit('读取 OpenList 存储清单失败。')
    return listing['data']['content'] or []


mount = next((row for row in mounts() if row['mount_path'] == '/Quark-Web'), None)
if not mount or mount['driver'] != 'Quark':
    raise SystemExit('普通夸克挂载点未找到。')
if mount['status'] != 'work':
    if not mount['disabled']:
        request(f'admin/storage/disable?id={mount["id"]}', {}, TOKEN)
    result = request(f'admin/storage/enable?id={mount["id"]}', {}, TOKEN)
    if result['code'] != 200:
        message = result.get('message', '')
        descriptors = {
            'require login [guest]': '夸克仍识别为访客',
            'require login [auth miss]': '夸克登录授权未生效',
            'cookie is empty': 'Cookie 尚未填入',
            'Cookie is required': 'Cookie 尚未填入',
            'context deadline exceeded': '夸克请求超时',
            '设备数超限': '夸克设备数超限',
        }
        detail = next((label for reason, label in descriptors.items() if reason in message), '请核对已保存的授权和网络')
        raise SystemExit(f'普通夸克挂载失败（{detail}）。')
result = request('fs/list', {'path': '/Quark-Web', 'page': 1, 'per_page': 1}, TOKEN)
if result['code'] != 200:
    raise SystemExit(f'挂载点已启用，但未能读取文件列表（{result["code"]}）。')
print('普通夸克挂载已启用，可以读取文件列表。', flush=True)
old_mount = storage(TOKEN)
if old_mount and old_mount['driver'] == 'QuarkTV' and not old_mount['disabled'] and old_mount['status'] != 'work':
    if request(f'admin/storage/disable?id={old_mount["id"]}', {}, TOKEN)['code'] == 200:
        print('已停用之前超限的夸克 TV 挂载。', flush=True)
