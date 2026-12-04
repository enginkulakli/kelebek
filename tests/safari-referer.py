"""Authorized HLS fixture through the desktop Safari message handler and queue."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit

import imageio_ffmpeg

ffmpeg = imageio_ffmpeg.get_ffmpeg_exe()
with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    dest = root / 'out'
    dest.mkdir()
    subprocess.run([ffmpeg, '-v', 'error', '-f', 'lavfi', '-i', 'color=s=480x270:d=2',
                    '-c:v', 'libx264', '-f', 'hls', str(root/'child.m3u8')], check=True)
    subprocess.run([ffmpeg, '-v', 'error', '-i', str(root/'child.m3u8'), '-c', 'copy',
                    str(root/'movie.mp4')], check=True)
    media_requests = []
    ua = 'Kelebek Safari fixture'
    master = b'#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=250000,RESOLUTION=480x270\nchild.m3u8\n'
    observed = []
    unrelated = []

    class RedirectTarget(BaseHTTPRequestHandler):
        def log_message(self, *_): pass

        def do_GET(self):
            unrelated.append(self.headers.get('Referer'))
            self.send_error(404)

    class CrossCdnEdge(BaseHTTPRequestHandler):
        def log_message(self, *_): pass

        def do_GET(self):
            name = urlsplit(self.path).path.lstrip('/')
            got = self.headers.get('Referer')
            cross_observed.append(('edge', name, got))
            if got != iframe_origin:
                self.send_error(401)
                return
            body = (root / name).read_bytes()
            self.send_response(200)
            self.send_header('Content-Type', 'video/mp2t' if name.endswith('.ts') else 'application/vnd.apple.mpegurl')
            self.send_header('Content-Length', str(len(body)))
            self.end_headers()
            self.wfile.write(body)

    class CrossCdnEntry(BaseHTTPRequestHandler):
        def log_message(self, *_): pass

        def do_GET(self):
            name = urlsplit(self.path).path.lstrip('/')
            got = self.headers.get('Referer')
            cross_observed.append(('entry', name, got))
            if name == 'redirect.m3u8':
                self.send_response(302)
                self.send_header('Location', f'http://127.0.0.1:{edge.server_port}/child.m3u8')
                self.end_headers()
                return
            if got != iframe_origin:
                self.send_error(401)
                return
            body = f'#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=250000\nhttp://127.0.0.1:{edge.server_port}/child.m3u8\n'.encode()
            self.send_response(200)
            self.send_header('Content-Type', 'application/vnd.apple.mpegurl')
            self.send_header('Content-Length', str(len(body)))
            self.end_headers()
            self.wfile.write(body)

    cross_observed = []

    class Fixture(BaseHTTPRequestHandler):
        def log_message(self, *_): pass

        def do_GET(self):
            name = urlsplit(self.path).path.lstrip('/')
            if name == 'movie.mp4':
                media_requests.append((self.headers.get('Referer'), self.headers.get('User-Agent'),
                                       self.headers.get('Cookie'), self.headers.get('Authorization')))
                if media_requests[-1][:2] != (origin + '/', ua):
                    self.send_error(403)
                    return
                body = (root / name).read_bytes()
                self.send_response(200)
                self.send_header('Content-Type', 'video/mp4')
                self.send_header('Content-Length', str(len(body)))
                self.end_headers()
                self.wfile.write(body)
                return
            has_referer = self.headers.get('Referer') == referer
            observed.append((name, has_referer))
            if name == 'redirect.m3u8':
                self.send_response(302)
                self.send_header('Location', f'http://127.0.0.1:{other.server_port}/external.m3u8')
                self.end_headers()
                return
            if not has_referer or (name == 'entry.m3u8' and self.headers.get('User-Agent') != ua):
                self.send_error(401)
                return
            body = master if name == 'entry.m3u8' else (root/name).read_bytes()
            self.send_response(200)
            self.send_header('Content-Type', 'video/mp2t' if name.endswith('.ts') else 'application/vnd.apple.mpegurl')
            self.send_header('Content-Length', str(len(body)))
            self.end_headers()
            self.wfile.write(body)

    with ThreadingHTTPServer(('127.0.0.1', 0), Fixture) as server, \
         ThreadingHTTPServer(('127.0.0.1', 0), RedirectTarget) as other, \
         ThreadingHTTPServer(('127.0.0.1', 0), CrossCdnEntry) as entry, \
         ThreadingHTTPServer(('127.0.0.1', 0), CrossCdnEdge) as edge:
        for instance in (server, other, entry, edge):
            threading.Thread(target=instance.serve_forever, daemon=True).start()
        origin = f'http://127.0.0.1:{server.server_port}'
        referer = origin + '/fixture-private-ref'
        url = origin + '/entry.m3u8'
        env = dict(os.environ, HOME=tmp, CFFIXED_USER_HOME=tmp, NO_PROXY='127.0.0.1', no_proxy='127.0.0.1')
        trace_root = root/'Library/Application Support/Kelebek/Tanilama'
        worker = 'build/root/Kelebek.app/Contents/Resources/yt-dlp/yt-dlp'
        def control(**request):
            result = subprocess.check_output([worker, '--kelebek-diagnostics'], env=env,
                                             input=json.dumps(dict(root=str(trace_root), **request)).encode())
            return json.loads(result)

        control(action='toggle', on=True)
        result = subprocess.run(['build/safari-referer', url, referer, dest, ua], env=env, timeout=50, capture_output=True)
        assert result.returncode == 0, 'Yerel Safari köprü/kuyruk testi başarısız.'
        assert observed[0] == ('entry.m3u8', False)
        assert all((name, True) in observed for name in ('entry.m3u8', 'child.m3u8', 'child0.ts'))
        subprocess.run([ffmpeg, '-v', 'error', '-i', next(dest.glob('*.mkv')), '-f', 'null', '-'], check=True)
        assert b'fixture-private-ref' not in (root/'Library/Application Support/Kelebek/indirilenler.json').read_bytes()
        redirect = origin + '/redirect.m3u8'
        attempts = control(action='list')
        rows = [row for entry_row in attempts for row in control(action='view', op=entry_row['id'])]
        for observer, decision in [('nativeBridge', 'notReceived'), ('nativeBridge', 'accepted'),
                                   ('engine', 'configured'), ('engineTransport', 'applied')]:
            assert any(r.get('observer') == observer and r.get('refererDecision') == decision for r in rows)
        assert 'fixture-private-ref' not in json.dumps(rows)
        result = subprocess.run([worker, '--ignore-config', '--dump-single-json', '--', redirect],
                                env=dict(env, KELEBEK_HLS_SOURCE=redirect, KELEBEK_HLS_REFERER=referer),
                                capture_output=True, timeout=20)
        assert result.returncode != 0 and unrelated == [origin + '/']

        # Cross-origin iframe (with query) -> CDN1 entry.m3u8 -> CDN2 child.m3u8 + segment
        iframe_origin = f'http://127.0.0.1:{server.server_port}/'
        iframe_referer = f'http://127.0.0.1:{server.server_port}/private-iframe-path?token=secret-query'
        cross_dest = root / 'cross-out'
        cross_dest.mkdir()
        cross_url = f'http://127.0.0.1:{entry.server_port}/stream?id=7'
        cross_result = subprocess.run(['build/safari-referer', cross_url, iframe_referer, cross_dest], env=env, timeout=50, capture_output=True)
        assert cross_result.returncode == 0, 'Cross-origin CDN Safari köprü/kuyruk testi başarısız.'
        assert ('entry', 'stream', None) in cross_observed
        assert ('entry', 'stream', iframe_origin) in cross_observed
        assert ('edge', 'child.m3u8', iframe_origin) in cross_observed
        assert ('edge', 'child0.ts', iframe_origin) in cross_observed
        subprocess.run([ffmpeg, '-v', 'error', '-i', next(cross_dest.glob('*.mkv')), '-f', 'null', '-'], check=True)
        assert b'private-iframe-path' not in (root/'Library/Application Support/Kelebek/indirilenler.json').read_bytes()
        assert b'secret-query' not in (root/'Library/Application Support/Kelebek/indirilenler.json').read_bytes()
        print('SAFARI_HANDLER_HLS_401_200_SEGMENT_MKV_AND_CROSS_CDN_OK')
        direct_dest = root / 'direct-out'
        direct_dest.mkdir()
        subprocess.run(['build/safari-referer', origin + '/movie.mp4', referer, direct_dest, ua],
                       env=env, timeout=50, check=True, capture_output=True)
        assert media_requests == [(origin + '/', ua, None, None)]
        subprocess.run([ffmpeg, '-v', 'error', '-i', next(direct_dest.glob('*.mkv')), '-f', 'null', '-'], check=True)
        assert ua.encode() not in (root/'Library/Application Support/Kelebek/indirilenler.json').read_bytes()
        print('SAFARI_HANDLER_DIRECT_MP4_HEADERS_AND_PLAYABLE_OUTPUT_OK')
        server.shutdown()
        other.shutdown()
        entry.shutdown()
        edge.shutdown()
