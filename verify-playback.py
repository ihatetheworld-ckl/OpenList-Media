from collections import deque
from pathlib import Path
import json
import os
import re
import socket
import subprocess
import sys
import tempfile
import time
from urllib.parse import quote, urlsplit
from urllib.request import Request

from deploy import BASE, OPENER, get_admin, request, storage

MOUNT = sys.argv[1] if len(sys.argv) > 1 else '/Quark'
TITLE = re.compile(r'奥德赛|奧德賽|odyssey', re.IGNORECASE)
VIDEO = {'.mkv', '.mp4', '.mov', '.m2ts', '.ts', '.avi', '.webm', '.iso'}


def checked(token, route, payload=None):
    result = request(route, payload, token)
    if result['code'] != 200:
        message = result.get('message', '')
        known = re.search(r'设备数超限|未扫码|未授权|expired|require login|401|403', message, flags=re.IGNORECASE)
        detail = f'（{known[0]}）' if known else ''
        raise RuntimeError(f'{route} 返回 {result["code"]}{detail}')
    return result.get('data')


def find_film(token):
    queue = deque([(MOUNT, 0)])
    large = []
    for _ in range(60):
        if not queue:
            break
        path, depth = queue.popleft()
        page = 1
        while True:
            result = checked(token, 'fs/list', {'path': path, 'page': page, 'per_page': 100})
            for obj in result['content'] or []:
                child = f'{path}/{obj["name"]}'
                if obj['is_dir']:
                    if depth < 5:
                        (queue.appendleft if TITLE.search(obj['name']) else queue.append)((child, depth + 1))
                elif Path(child).suffix.lower() in VIDEO and obj['size'] >= 45_000_000_000:
                    large.append((child, obj))
            if page * 100 >= result['total']:
                break
            page += 1
        matching = [(child, obj) for child, obj in large if TITLE.search(child)]
        if matching:
            return min(matching, key=lambda pair: abs(pair[1]['size'] - 80_000_000_000))
    raise RuntimeError(f'在已检查的目录中没有匹配《奥德赛》的大体积视频，找到 {len(large)} 个大体积视频文件。')


def prepare_link(token, path, size):
    item = checked(token, 'admin/setting/get?key=sign_all')
    if item['value'] != 'true':
        checked(token, 'admin/setting/save', [{**item, 'value': 'true'}])
    details = checked(token, 'fs/get', {'path': path})
    raw = urlsplit(details.get('raw_url') or '')
    if raw.netloc != urlsplit(BASE).netloc or not raw.path.startswith(('/p/', '/d/')):
        raise RuntimeError('没有可用的 OpenList 本机原文件链接。')
    url = details['raw_url']
    with OPENER.open(Request(url, headers={'Range': 'bytes=0-4095'}), timeout=18) as response:
        if response.status != 206 or not response.headers.get('Content-Range', '').endswith(f'/{size}'):
            raise RuntimeError('HTTP 分段响应报告的总文件大小与网盘原文件不一致。')
        prefix = response.read(4096)
        if not prefix or prefix.startswith(b'#EXTM3U'):
            raise RuntimeError('未收到原视频文件数据。')
    print(f'文件总大小与网盘一致。HTTP 206，{size:,} 字节。', flush=True)
    return url


class Player:
    def __init__(self, connection):
        self.connection = connection
        self.buffer = b''
        self.id = 0

    def command(self, *args):
        self.id += 1
        self.connection.sendall(json.dumps({'command': args, 'request_id': self.id}).encode() + b'\n')
        while True:
            if b'\n' not in self.buffer:
                more = self.connection.recv(16384)
                if not more:
                    raise RuntimeError('IINA 已退出。')
                self.buffer += more
                continue
            line, self.buffer = self.buffer.split(b'\n', 1)
            event = json.loads(line)
            if event.get('request_id') == self.id:
                return event.get('data') if event.get('error') == 'success' else None

    def get(self, name):
        return self.command('get_property', name)


def play(url):
    with tempfile.TemporaryDirectory(prefix='ol-iina-', dir='/tmp') as workspace:
        ipc = f'{workspace}/mpv.sock'
        subprocess.run(['/opt/homebrew/bin/iina', '--no-stdin', '--mpv-volume=25',
                        f'--mpv-input-ipc-server={ipc}', url], stdout=subprocess.DEVNULL,
                       stderr=subprocess.DEVNULL, check=True, timeout=12)
        with socket.socket(socket.AF_UNIX) as connection:
            connection.settimeout(4)
            for _ in range(75):
                try:
                    connection.connect(ipc)
                    break
                except (FileNotFoundError, ConnectionRefusedError):
                    time.sleep(0.2)
            else:
                raise RuntimeError('IINA 已打开，但无法读取播放状态。')
            player = Player(connection)
            for _ in range(60):
                start = player.get('time-pos')
                video = player.get('video-params')
                if video and start is not None and start > 0.5:
                    break
                time.sleep(0.5)
            else:
                raise RuntimeError('IINA 尚未解码出有效画面。')
            started = time.monotonic()
            time.sleep(8)
            end = player.get('time-pos')
            paused_for_cache = player.get('paused-for-cache')
            print(f'IINA: {video.get("w")}×{video.get("h")}，{player.get("video-codec-name")}，'
                  f'{video.get("gamma")}，{player.get("audio-codec-name")}；'
                  f'{time.monotonic() - started:.1f} 秒内进度推进 {end - start:.1f} 秒，'
                  f'缓冲中={paused_for_cache}。', flush=True)
            if end - start < 4 or paused_for_cache:
                print('短测检测到缓冲或推进偏慢。', flush=True)
            player.command('seek', 120, 'absolute')
            for _ in range(40):
                position = player.get('time-pos')
                if position is not None and 119 <= position <= 140 and not player.get('paused-for-cache'):
                    print(f'跳播到约 {position:.0f} 秒后恢复画面。', flush=True)
                    break
                time.sleep(0.5)
            else:
                print('短测未确认跳播恢复。', flush=True)
            player.command('set_property', 'pause', True)


if __name__ == '__main__':
    token = get_admin()
    rows = checked(token, 'admin/storage/list')['content'] or []
    mount = next((row for row in rows if row['mount_path'] == MOUNT), None)
    if mount is None or mount['status'] != 'work':
        raise SystemExit('夸克挂载尚未可用。')
    path, obj = find_film(token)
    print('匹配文件:', obj['name'], flush=True)
    url = prepare_link(token, path, obj['size'])
    play(url)
