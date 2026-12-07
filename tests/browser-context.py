"""Local authorized VODs. JS fetch through a real HTTP server and encrypted native bridge."""
import base64
import functools
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import secrets
import subprocess
import tempfile
import threading
import time

import imageio_ffmpeg

ffmpeg = imageio_ffmpeg.get_ffmpeg_exe()

with tempfile.TemporaryDirectory() as directory:
    root = Path(directory)
    dest = root/'downloads'
    dest.mkdir()
    for height, form in [(360, 'mpegts'), (240, 'fmp4')]:
        folder = root/str(height)
        folder.mkdir()
        subprocess.run([ffmpeg, '-v', 'error', '-f', 'lavfi', '-i', f'testsrc2=s=640x{height}:d=4',
                        '-f', 'lavfi', '-i', 'sine=d=4', '-c:v', 'libx264', '-g', '25', '-c:a', 'aac',
                        '-hls_time', '1', '-hls_segment_type', form, str(folder/'entry.m3u8')], check=True)
    for kind in ('sound','picture'):
        folder=root/kind
        folder.mkdir()
        media=['-i','sine=d=4','-c:a','aac'] if kind=='sound' else [
            '-i','testsrc2=s=640x320:d=4','-c:v','libx264','-g','25']
        subprocess.run([ffmpeg,'-v','error','-f','lavfi',*media,'-hls_time','1',
                        '-hls_segment_type','fmp4','-hls_flags','single_file',str(folder/'entry.m3u8')],check=True)
    (root/'separate.m3u8').write_text('#EXTM3U\n#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio",NAME="AAC",DEFAULT=YES,URI="sound/entry.m3u8"\n'
                                     '#EXT-X-STREAM-INF:BANDWIDTH=250000,RESOLUTION=640x320,AUDIO="audio"\npicture/entry.m3u8\n')
    (root/'master.m3u8').write_text('#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=400000,RESOLUTION=640x360\n360/entry.m3u8\n'
                                   '#EXT-X-STREAM-INF:BANDWIDTH=200000,RESOLUTION=640x240\n240/entry.m3u8\n')
    (root/'encrypted.m3u8').write_text('#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="placeholder"\n')
    key = base64.b64encode(secrets.token_bytes(32)).decode()
    env = dict(os.environ, HOME=directory, CFFIXED_USER_HOME=directory)
    child = subprocess.Popen(['build/browser-host', dest, key], env=env)
    def native(message):
        data = json.dumps(dict(key=key, request=message)).encode()
        result = subprocess.run(['build/browser-client'], input=data, capture_output=True, timeout=20, check=True)
        return json.loads(result.stdout)

    class Local(SimpleHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_GET(self):
            if 'Range' not in self.headers:
                return super().do_GET()
            target = Path(self.translate_path(self.path))
            first,last = (int(n) for n in self.headers['Range'].removeprefix('bytes=').split('-'))
            with target.open('rb') as data:
                size = target.stat().st_size
                data.seek(first)
                body = data.read(last-first+1)
            self.send_response(206)
            self.send_header('Content-Type','video/mp4')
            self.send_header('Content-Range', f'bytes {first}-{last}/{size}')
            self.send_header('Content-Length',str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def do_POST(self):
            message = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
            reply = json.dumps(native(message)).encode()
            self.send_response(200)
            self.send_header('Content-Type','application/json')
            self.send_header('Content-Length', str(len(reply)))
            self.end_headers()
            self.wfile.write(reply)

    try:
        for _ in range(20):
            if native({'action':'trace-state'}).get('enabled') is not None:
                break
            time.sleep(.2)
        else:
            raise AssertionError('Yalıtılmış köprü başlamadı.')
        with ThreadingHTTPServer(('127.0.0.1',0),functools.partial(Local,directory=directory)) as server:
            threading.Thread(target=server.serve_forever, daemon=True).start()
            begin = time.monotonic()
            js = [os.environ.get('KELEBEK_NODE','node')]
            if js[0].endswith('deno'):
                js += ['run','-A']
            origin=f'http://127.0.0.1:{server.server_port}'
            if os.environ.get('KELEBEK_WEBKIT')=='1':
                from playwright.sync_api import sync_playwright
                with sync_playwright() as pw:
                    browser=pw.webkit.launch()
                    page=browser.new_page()
                    (root/'frame.html').write_text('<iframe src="/player.html"></iframe>')
                    (root/'player.html').write_text('<!doctype html><title>İzinli HLS oynatıcı çerçevesi</title>')
                    page.goto(origin+'/frame.html')
                    frame=page.frame(url=origin+'/player.html')
                    frame.evaluate('''() => {
                        window.browser={runtime:{sendMessage:async m=>
                            (await fetch('/bridge',{method:'POST',body:JSON.stringify(m)})).json()}};
                        window.assert=(ok)=>{if(!ok)throw Error('fixture assertion')};
                        assert.equal=(a,b)=>assert(a===b);
                        assert.deepEqual=(a,b)=>assert(JSON.stringify(a)===JSON.stringify(b));
                        assert.rejects=async (promise,pattern)=>{try{await promise}catch(e){
                            if(pattern && !pattern.test(e.message))throw e;return;
                        }throw Error('fixture rejection expected')};
                    }''')
                    frame.add_script_tag(path='safari/browser-download.js')
                    frame.evaluate('window.media=browserMedia')
                    print(frame.evaluate(Path('tests/browser-context-case.js').read_text()))
                    print('Playwright WebKit iframe · Native Messaging API yerine test adaptörü kullanıldı.')
                    browser.close()
            else:
                subprocess.run([*js,'tests/browser-context.cjs',origin],timeout=90,check=True)
            state = root/'Library/Application Support/Kelebek'
            deadline = time.monotonic()+30
            while time.monotonic()<deadline and len(list(dest.glob('*.mkv')))<3:
                time.sleep(.2)
            for output in sorted(dest.glob('*.mkv')):
                ffprobe = Path('build/root/Kelebek.app/Contents/Resources/media/ffprobe')
                data = json.loads(subprocess.check_output([ffprobe,'-v','error','-show_streams','-show_format','-of','json',output]))
                streams = data['streams']
                assert {s['codec_type'] for s in streams}=={'audio','video'}
                duration = float(data['format']['duration'])
                assert 3.9 < duration < 4.3
                report = {'bytes':output.stat().st_size, 'seconds':duration, 'elapsedBatchSeconds':round(time.monotonic()-begin,2),
                          'streams':[(s['codec_type'],s['codec_name'],s.get('width'),s.get('height')) for s in streams]}
                print(json.dumps(report),flush=True)
                subprocess.run([ffmpeg,'-v','error','-xerror','-i',output,'-map','0:v','-map','0:a','-f','null','-'],check=True)
            assert len(list(dest.glob('*.mkv')))==3
            assert not any((state/'SafariAktarim').iterdir())
            server.shutdown()
    finally:
        child.terminate()
        child.wait(timeout=10)
