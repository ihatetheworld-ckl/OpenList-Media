import base64
import hashlib
import json
import os
from pathlib import Path
import re
import secrets
import shutil
import socket
import subprocess
import tarfile
import time
import urllib.error
import urllib.request

HERE = Path(__file__).resolve().parent
DIRECTORY = Path.home() / 'Library' / 'Application Support' / 'OpenList'
BASE = 'http://127.0.0.1:5244'
SERVICE = 'org.oplist.local.admin'
PUBLISHED_SHA256 = '160f22aba518107bc4523c4b1a27afb6af3b00aed9870ea37505ebca2d4b8ccc'
OPENER = urllib.request.build_opener(urllib.request.ProxyHandler({}))


def request(route, payload=None, token=None):
    headers = {}
    if token:
        headers['Authorization'] = token
    body = None
    if payload is not None:
        body = json.dumps(payload).encode()
        headers['Content-Type'] = 'application/json'
    with OPENER.open(urllib.request.Request(BASE + '/api/' + route, body, headers), timeout=12) as response:
        return json.load(response)


def admin(password):
    login = request('auth/login', {'username': 'admin', 'password': password})
    if login.get('code') != 200:
        raise RuntimeError('OpenList 本机管理员登录失败')
    return login['data']['token']


def install():
    if DIRECTORY.exists():
        raise RuntimeError('已有 OpenList 安装目录，需要先检查现有配置')
    with socket.socket() as listener_check:
        listener_check.bind(('127.0.0.1', 5244))
    with (HERE / 'openlist-darwin-arm64.tar.gz').open('rb') as archive:
        digest = hashlib.sha256()
        for block in iter(lambda: archive.read(2**20), b''):
            digest.update(block)
        if digest.hexdigest() != PUBLISHED_SHA256:
            raise RuntimeError('OpenList 官方包校验失败')
        archive.seek(0)
        os.umask(0o077)
        data = DIRECTORY / 'data'
        data.mkdir(parents=True)
        binary = DIRECTORY / 'openlist'
        with tarfile.open(fileobj=archive, mode='r:gz') as tar, binary.open('wb') as out:
            member = tar.getmember('openlist')
            if not member.isfile():
                raise RuntimeError('OpenList 发布包未包含常规二进制文件')
            with tar.extractfile(member) as source:
                shutil.copyfileobj(source, out)
        binary.chmod(0o700)
    config = {
        'force': False, 'site_url': BASE,
        'scheme': {'address': '127.0.0.1', 'http_port': 5244, 'https_port': -1},
        'log': {'enable': False},
    }
    (data / 'config.json').write_text(json.dumps(config, indent=2) + '\n')
    launcher = DIRECTORY / '启动 OpenList.command'
    launcher.write_text('''#!/bin/zsh
cd -- "${0:A:h}" || exit 1
exec ./openlist --data "$PWD/data" server
''')
    launcher.chmod(0o700)
    password = secrets.token_urlsafe(28)
    env = {key: value for key, value in os.environ.items() if not key.startswith(('OPENLIST_', 'ALIST_'))}
    env['OPENLIST_ADMIN_PASSWORD'] = password
    process = subprocess.Popen(
        [str(binary), '--data', str(data), 'server'], cwd=DIRECTORY, env=env,
        stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        start_new_session=True,
    )
    try:
        for _ in range(60):
            if process.poll() is not None:
                raise RuntimeError('OpenList 在本机启动失败，请检查 5244 端口')
            try:
                token = admin(password)
                break
            except (OSError, urllib.error.URLError):
                time.sleep(0.25)
        else:
            raise RuntimeError('OpenList 启动超时')
        account = os.getlogin() if os.isatty(0) else (os.environ.get('USER') or DIRECTORY.parts[2])
        subprocess.run(['/usr/bin/security', 'add-generic-password', '-a', account, '-s', SERVICE, '-w', password, '-U'],
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True, timeout=12)
    except BaseException:
        process.terminate()
        process.wait(5)
        raise
    (DIRECTORY / 'current.pid').write_text(str(process.pid) + '\n')
    print('OpenList v4.2.10 已启动，管理员密码保存在本机钥匙串。')
    return token


def get_admin():
    password = subprocess.check_output(['/usr/bin/security', 'find-generic-password', '-s', SERVICE, '-w'],
                                       stderr=subprocess.DEVNULL, text=True, timeout=12).strip()
    return admin(password)


def storage(token):
    result = request('admin/storage/list', token=token)
    if result['code'] != 200:
        raise RuntimeError('读取本机挂载列表失败')
    return next((item for item in result['data']['content'] or [] if item['mount_path'] == '/Quark'), None)


def show_qr(token):
    result = request('admin/storage/create', {
        'mount_path': '/Quark', 'driver': 'QuarkTV', 'web_proxy': True,
        'webdav_policy': 'native_proxy', 'cache_expiration': 1,
        'addition': json.dumps({'root_folder_id': '0', 'link_method': 'download'}),
    }, token)
    mount = storage(token)
    match = re.search(r'data:image/jpeg;base64,([A-Za-z0-9+/=]+)', (mount or {}).get('status', '') + result.get('message', ''))
    if not match:
        brief = re.sub(r'https?://[^\s&]+', '<URL>', (mount or {}).get('status', '') or result.get('message', ''))
        print(f'夸克 TV 未返回二维码，状态 {brief[:250]}')
        return
    path = DIRECTORY / '夸克扫码授权.jpg'
    path.write_bytes(base64.b64decode(match[1], validate=True))
    subprocess.run(['/usr/bin/open', '-a', 'Preview', str(path)], check=True)
    print('已在 Mac 的预览中打开夸克扫码授权。')


if __name__ == '__main__':
    token = install()
    show_qr(token)
