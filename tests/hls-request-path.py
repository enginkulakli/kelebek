"""Exercise actual yt-dlp HTTP requests and anonymous diagnostics on local HLS."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.request import Request, urlopen
import uuid

engine_modules = str(Path(__file__).resolve().parents[1] / 'windows')
sys.path.insert(0, engine_modules)
import keltrace

# CI installs imageio-ffmpeg in the test Python on PATH, while this script
# runs with the runtime Python that provides the packaged yt-dlp dependencies.
fixture_ffmpeg = subprocess.check_output(
    ['python', '-c', 'import imageio_ffmpeg; print(imageio_ffmpeg.get_ffmpeg_exe())'],
    text=True,
).strip()

with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    subprocess.run([fixture_ffmpeg, '-loglevel', 'error', '-f', 'lavfi',
                    '-i', 'color=s=320x240:d=2', '-c:v', 'libx264', '-f', 'hls',
                    str(root / 'child.m3u8')], check=True)
    child = (root / 'child.m3u8').read_bytes()
    segment = (root / 'child0.ts').read_bytes()
    requests = []

    class Fixture(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_GET(self):
            path = self.path.split('?')[0]
            requests.append((self.command, self.path, self.headers.get('Referer')))
            mode, name = path.strip('/').split('/')
            status, body = 200, b''
            if name == 'entry.m3u8':
                if mode == 'redirect':
                    self.send_response(302)
                    self.send_header('Location', '/missing/entry.m3u8?redirect=a%2Fb')
                    self.end_headers()
                    return
                if mode == 'missing' or (mode == 'headers' and not self.headers.get('Referer')):
                    status = 404
                else:
                    body = b'#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=300000\nchild.m3u8\n'
            elif name == 'child.m3u8' and mode != 'child404':
                body = child
            elif name == 'child0.ts' and mode != 'segment404':
                body = segment
            else:
                status = 404
            self.send_response(status)
            self.send_header('Content-Type', 'video/mp2t' if name.endswith('.ts') else 'application/vnd.apple.mpegurl')
            self.send_header('Content-Length', str(len(body)))
            self.end_headers()
            self.wfile.write(body)

    with ThreadingHTTPServer(('127.0.0.1', 0), Fixture) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        origin = f'http://127.0.0.1:{server.server_port}'
        diag = root / 'trace'
        keltrace.toggle(diag, True)

        def run(mode, *args):
            requests.clear()
            op = str(uuid.uuid4())
            path = f'/{mode}/entry.m3u8?secret=a%2Fb&second=2'
            url = origin + path
            if mode == 'headers':
                with urlopen(Request(url, headers={'Referer': origin + '/private-frame'})) as response:
                    assert response.status == 200
            env = dict(os.environ, KELEBEK_TRACE_ROOT=str(diag), KELEBEK_TRACE_OP=op,
                       KELEBEK_TRACE_CANDIDATE=url)
            env['PYTHONPATH'] = os.pathsep.join(filter(None, (engine_modules, env.get('PYTHONPATH'))))
            result = subprocess.run([sys.executable, 'scripts/engine-entry.py', '--ignore-config',
                                     '--downloader', 'm3u8:native', '--retries', '0', '--fragment-retries', '0',
                                     '--abort-on-unavailable-fragments', '--no-cache-dir', *args, '--', url],
                                    env=env, capture_output=True, timeout=35)
            rows = keltrace.read(diag, op)
            assert 'secret=' not in json.dumps(rows) and 'private-frame' not in json.dumps(rows)
            assert requests[0][:2] == ('GET', path)
            return result, rows

        for mode, expected in [('missing', 'entryManifest'), ('headers', 'entryManifest'),
                               ('child404', 'childPlaylist'), ('segment404', 'segment'),
                               ('redirect', 'entryManifest')]:
            result, rows = run(mode, '-o', str(root / (mode + '.mp4')))
            assert result.returncode != 0, mode
            hit = next((r for r in rows if r.get('http') == 404 and r.get('observer') == 'engine'), None)
            assert hit and hit.get('requestStage') == expected, (mode, rows)
            transport = [r for r in rows if r.get('observer') == 'engineTransport']
            real_404 = next(r for r in transport if r['http'] == 404)
            assert real_404['requestStage'] == expected
            assert real_404['requestVerb'] == 'GET' and real_404['hasUserAgent']
            assert not real_404['hasCookie'] and not real_404['hasOrigin']
            if mode == 'redirect':
                hop = next(r for r in transport if r['http'] == 302)
                assert hop['stage'] == 'redirect' and hop['finalSource'] == real_404['source']
                assert requests[:2] == [('GET', '/redirect/entry.m3u8?secret=a%2Fb&second=2', None),
                                        ('GET', '/missing/entry.m3u8?redirect=a%2Fb', None)]
                assert hit.get('finalSource') and hit['finalSource'] != hit['source'], hit
            if mode == 'headers':
                assert len(requests) == 2 and requests[0][1] == requests[1][1]
                assert requests[0][2] and requests[1][2] is None
            print(mode, expected, 'OK', flush=True)

        output = root / 'valid.mkv'
        result, _ = run('valid', '--remux-video', 'mkv', '-o', str(root / 'valid.%(ext)s'))
        assert result.returncode == 0, result.stderr
        # The packaged build has the MPEG-4 encoder but omits wrapped_avframe.
        subprocess.run(['ffmpeg', '-v', 'error', '-xerror', '-i', str(output),
                        '-map', '0:v:0', '-c:v', 'mpeg4', '-f', 'null', '-'], check=True)
        print('valid MKV decoded')
        server.shutdown()
