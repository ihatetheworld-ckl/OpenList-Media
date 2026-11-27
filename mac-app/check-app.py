from pathlib import Path
import base64
import json
import os
import re
import runpy
import socket
import subprocess
import sys
import tempfile
import time

project = Path(__file__).resolve().parent
sys.path.insert(0, str(project.parent))
sys.argv = ['verify-playback.py', '/Quark-Web']

from deploy import get_admin

support = runpy.run_path(str(project.parent / 'verify-playback.py'))
video, details = support['find_film'](get_admin())


def to_seconds(stamp):
    hour, minute, seconds = stamp.strip().split(':')
    return int(hour) * 3600 + int(minute) * 60 + float(seconds)


with tempfile.TemporaryDirectory(prefix='openlist-qa-', dir='/tmp') as temp:
    ipc = f'{temp}/iina.sock'
    client = subprocess.Popen([str(project / 'OpenList-QA'), '--verify-playback', video, ipc],
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        end = time.monotonic() + 38
        while time.monotonic() < end and not Path(ipc).exists():
            time.sleep(0.25)
        if not Path(ipc).exists():
            raise SystemExit('未收到应用「本地播放」发起的 IINA 播放连接。')
        with socket.socket(socket.AF_UNIX) as connection:
            connection.settimeout(7)
            connection.connect(ipc)
            player = support['Player'](connection)
            deadline = time.monotonic() + 40
            while time.monotonic() < deadline:
                tracks = player.get('track-list') or []
                external = next((track for track in tracks if track.get('type') == 'sub' and track.get('external')), None)
                params = player.get('video-params')
                if external and params:
                    break
                time.sleep(0.25)
            else:
                raise SystemExit('IINA 未同时识别原视频和外挂字幕。')
            sub_path = Path(external['external-filename'])
            if sub_path.name != Path(details['name']).with_suffix('.ass').name:
                raise SystemExit('加载的外挂字幕不是目标电影的同名 ASS。')
            if not external.get('selected'):
                player.command('set_property', 'sid', external['id'])
                initially_selected = False
            else:
                initially_selected = True
            print(f'应用播放按钮验证通过。分辨率 {params["w"]}×{params["h"]}，HDR={params.get("gamma") == "pq"}。', flush=True)
            print(f'IINA 已加载所选的同名 ASS，外置轨道自动选中={initially_selected}。', flush=True)
            subtitle_events = []
            for line in sub_path.read_text(encoding='utf-8-sig', errors='replace').splitlines():
                if line.startswith('Dialogue:'):
                    parts = line.split(',', 9)
                    if len(parts) == 10 and parts[9].strip():
                        start, end = to_seconds(parts[1]), to_seconds(parts[2])
                        if 30 < start < 600 and end - start > 1.5:
                            subtitle_events.append((start, end))
            if not subtitle_events:
                raise SystemExit('ASS 已载入，但没有可供验证的前十分钟对白时间点。')
            start, end = min(subtitle_events, key=lambda pair: abs(pair[0] - 120))
            mark = start + min((end - start) / 2, 0.75)
            player.command('set_property', 'pause', True)
            player.command('seek', mark, 'absolute+exact')
            for _ in range(100):
                pos = player.get('time-pos')
                if pos is not None and start <= pos < end and player.get('sub-text'):
                    print(f'确认 {pos:.1f} 秒处 IINA 已渲染外部字幕文本。', flush=True)
                    break
                time.sleep(0.25)
            else:
                raise SystemExit('ASS 轨道已挂载，但没有确认该时间点的字幕已显示。')
    finally:
        client.terminate()
        client.wait(timeout=10)
