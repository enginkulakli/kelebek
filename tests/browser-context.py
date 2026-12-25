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
import uuid

import imageio_ffmpeg
import sync_fixture

ffmpeg = imageio_ffmpeg.get_ffmpeg_exe()

with tempfile.TemporaryDirectory() as directory:
    root = Path(directory)
    dest = root/'downloads'
    dest.mkdir()
    sync_fixture.create(root,ffmpeg)
    # Progressive MP4 with a labelled Turkish track. The server caps each range.
    subprocess.run([ffmpeg,'-v','error','-i',root/'sync/picture.mp4','-i',root/'sync/tur.mp4',
                    '-map','0:v:0','-map','1:a:0','-c','copy','-metadata:s:a:0','language=tur',
                    '-movflags','faststart',root/'direct.mp4'],check=True)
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
    (root/'missing-segment.m3u8').write_text('#EXTM3U\n#EXTINF:1,\nmissing.ts\n#EXT-X-ENDLIST\n')
    (root/'encrypted.m3u8').write_text('#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="placeholder"\n')
    long_run=os.environ.get('KELEBEK_LONG_HLS')=='1'
    if long_run:
        (root/'long').mkdir()
        subprocess.run([ffmpeg,'-v','error','-f','lavfi','-i','testsrc2=s=256x144:r=5:d=1800',
                        '-f','lavfi','-i','sine=d=1800','-c:v','libx264','-preset','ultrafast',
                        '-g','7','-c:a','aac','-hls_time','1.4','-hls_list_size','0',
                        str(root/'long/list.m3u8')],check=True)
        print('HLS parçaları',len(list((root/'long').glob('*.ts'))),flush=True)
    key = base64.b64encode(secrets.token_bytes(32)).decode()
    env = dict(os.environ, HOME=directory, CFFIXED_USER_HOME=directory)
    child = subprocess.Popen(['build/browser-host', dest, key], env=env)
    def native(message):
        data = json.dumps(dict(key=key, request=message)).encode()
        result = subprocess.run(['build/browser-client'], input=data, capture_output=True, timeout=20, check=True)
        return json.loads(result.stdout)

    safari_done = threading.Event()
    safari_result = []

    class Local(SimpleHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def end_headers(self):
            if self.server is cdn and not self.path.startswith('/denied'):
                self.send_header('Access-Control-Allow-Origin',origin)
                if not self.path.startswith('/opaque-range.mp4'):
                    self.send_header('Access-Control-Expose-Headers','Content-Range')
            super().end_headers()

        def do_GET(self):
            if self.path=='/managed.mp4':
                self.server.attempts += 1
                if self.server.attempts==1:
                    self.send_error(503)
                    return
                raw=(root/'managed.mp4').read_bytes()
                start=int(self.headers.get('Range','bytes=0-')[6:-1])
                self.server.offsets.append(start)
                self.send_response(206 if start else 200)
                self.send_header('Content-Type','video/mp4')
                self.send_header('Last-Modified',self.date_time_string((root/'managed.mp4').stat().st_mtime))
                if start:self.send_header('Content-Range',f'bytes {start}-{len(raw)-1}/{len(raw)}')
                self.send_header('Content-Length',str(len(raw)-start))
                self.end_headers()
                try:
                    for i in range(start,len(raw),8192):
                        self.wfile.write(raw[i:i+8192])
                        time.sleep(.04)
                except (BrokenPipeError,ConnectionResetError):pass
                return
            if self.path == '/sync/observed.m3u8?fixture=a%2Fb':
                # The player reads 200, the menu gets a cacheable 404, then
                # revalidation of exactly the same URL recovers the master.
                self.server.reads = getattr(self.server, 'reads', 0) + 1
                missing = self.server.reads == 2
                data = b'' if missing else (root/'sync/master.m3u8').read_bytes()
                self.send_response(404 if missing else 200)
                self.send_header('Content-Type','application/vnd.apple.mpegurl')
                self.send_header('Cache-Control','max-age=60' if missing else 'no-store')
                self.send_header('Content-Length',str(len(data)))
                self.end_headers()
                self.wfile.write(data)
                return
            if self.path == '/opaque-range.mp4?test=a%2Fb':
                # CORS permits reading video but does not expose Content-Range.
                assert self.server is cdn
                assert 'Cookie' not in self.headers and 'Authorization' not in self.headers
                span = self.headers.get('Range')
                cdn.mp4_requests.append(span)
                path = root/'direct.mp4'
                with path.open('rb') as data:
                    self.send_response(206 if span else 200)
                    self.send_header('Content-Type','video/mp4')
                    self.send_header('Cache-Control','no-store')
                    if span:
                        self.send_header('Content-Range',f'bytes 0-65535/{path.stat().st_size}')
                        self.send_header('Content-Length','65536')
                    # No Content-Length on the full response. HTTP/1.0 EOF.
                    self.end_headers()
                    if span:
                        self.wfile.write(data.read(65536))
                    else:
                        while block := data.read(65536):
                            self.wfile.write(block)
                return
            if self.path == '/refused.mp4':
                self.send_error(403)
                return
            if self.path == '/direct.mp4':
                if 'Cookie' in self.headers or 'Authorization' in self.headers:
                    self.send_error(403)
                    return
                first = int(self.headers['Range'].removeprefix('bytes=').removesuffix('-'))
                assert first == getattr(self.server,'direct_bytes',0)
                with (root/'direct.mp4').open('rb') as data:
                    size = (root/'direct.mp4').stat().st_size
                    data.seek(first)
                    body = data.read(1024*1024)
                self.server.direct_bytes = first+len(body)
                self.send_response(206)
                self.send_header('Content-Type','video/mp4')
                self.send_header('Content-Range',f'bytes {first}-{first+len(body)-1}/{size}')
                self.send_header('ETag','"fixture-mp4"')
                self.send_header('Content-Length',str(len(body)))
                self.end_headers()
                self.wfile.write(body)
                return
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
            if (self.server is not server or self.headers.get('Host')!=origin.split('//')[1] or
                    self.headers.get('Origin') not in (None,origin) or self.path not in ('/bridge','/safari-result')):
                self.send_error(403)
                return
            length = int(self.headers.get('Content-Length',0))
            if not 0<length<200000:
                self.send_error(400)
                return
            message = json.loads(self.rfile.read(length))
            if self.path=='/safari-result':
                safari_result.append(message.get('ok') is True)
                safari_done.set()
                reply=b'{}'
            else:
                if not message.get('action','').startswith('browser-hls-'):
                    self.send_error(403)
                    return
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
        def transfer(action, job, **fields):
            return native(dict(action='browser-hls-'+action, jobId=job, **fields))

        first,second,third=[str(uuid.uuid4()) for _ in range(3)]
        assert transfer('begin', first, tracks=['ts'])['ok']
        assert transfer('begin', first, tracks=['ts'])['reason']=='duplicate-job'
        assert native(dict(action='status',jobId=first,progress=.37))['progress']==.37
        assert native(dict(action='pause',jobId=first))['status']=='Duraklatıldı'
        assert native(dict(action='resume',jobId=first))['status']=='Aktarılıyor'
        assert transfer('begin', second, tracks=['ts'])['ok']
        assert transfer('begin', third, tracks=['ts'])['reason']=='busy'
        assert transfer('chunk', first, index=1, track=0, data='AQID')['reason']=='out-of-order'
        assert transfer('chunk', first, index=0, track=0, data='AQID')['ok']
        assert transfer('chunk', first, index=0, track=0, data='AQID')['ok']
        assert transfer('chunk', first, index=0, track=0, data='BAUG')['reason']=='out-of-order'
        assert (root/'Library/Application Support/Kelebek/SafariAktarim'/first.upper()/'0.ts').read_bytes()==bytes([1,2,3])
        assert transfer('abort', first)['ok']
        assert transfer('abort', first)['ok']
        assert transfer('begin', first, tracks=['ts'])['reason']=='duplicate-job'
        assert not transfer('abort', first).get('committed')
        assert transfer('commit', first, index=1)['reason']=='incomplete'
        assert transfer('begin', third, tracks=['ts'])['ok']
        assert transfer('chunk', first, index=1, track=0, data='AQID')['reason']=='missing-job'
        for job in (second,third):
            assert transfer('abort', job)['ok']
        print('SAFARI_ABORT_RETRY_OK',flush=True)
        handler=functools.partial(Local,directory=directory)
        with ThreadingHTTPServer(('127.0.0.1',0),handler) as server, ThreadingHTTPServer(('127.0.0.1',0),handler) as cdn:
            origin=f'http://127.0.0.1:{server.server_port}'
            cross_origin=f'http://127.0.0.1:{cdn.server_port}'
            cdn.mp4_requests=[]
            (root/'mp4-fixture.json').write_text(json.dumps(cross_origin+'/opaque-range.mp4?test=a%2Fb'))
            for name, prefix in [('cors',''),('cors-denied','denied/')]:
                (root/(name+'.m3u8')).write_text('#EXTM3U\n#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio",NAME="AAC",DEFAULT=YES,URI="'
                    +cross_origin+'/'+prefix+'sound/entry.m3u8"\n#EXT-X-STREAM-INF:BANDWIDTH=250000,RESOLUTION=640x320,AUDIO="audio"\npicture/entry.m3u8\n')
            (root/'denied').mkdir()
            (root/'denied'/'sound').symlink_to(root/'sound',target_is_directory=True)
            threading.Thread(target=cdn.serve_forever,daemon=True).start()
            threading.Thread(target=server.serve_forever, daemon=True).start()
            (root/'managed.mp4').write_bytes(b'0'*4000000)
            server.attempts=0
            server.offsets=[]
            managed=str(uuid.uuid4())
            request=dict(action='enqueue',jobId=managed,url=origin+'/managed.mp4',format='best',title='Managed')
            assert native(request)['ok'] and native(request)['ok']
            def control(action):
                return native(dict(action=action,jobId=managed))
            def wait_for(predicate):
                for _ in range(100):
                    reply=control('status')
                    if predicate(reply):return reply
                    time.sleep(.1)
                raise AssertionError((reply,server.attempts,server.offsets,[p.stat().st_size for p in dest.glob('.kelebek-*/veri')]))
            # Require two updates from the same process, not just a non-zero first sample.
            initial=wait_for(lambda r:r['progress']>0)
            second=wait_for(lambda r:r['progress']>initial['progress']+.01)
            assert '/s' in second['detail'] and '4.00 MB' in second['detail'] and 'Kalan' in second['detail'],second
            # The client exits after every native message. No polling or open port while downloading.
            time.sleep(.45)
            assert control('status')['progress']>second['progress']
            print('CLIENT_EXIT_PROGRESS_OK',flush=True)
            control('pause')
            paused=wait_for(lambda r:r['status']=='Duraklatıldı')
            assert paused['progress']>0
            # New native client per call, as after a page reload.
            assert control('status')['progress']==paused['progress']
            control('resume')
            wait_for(lambda r:r['progress']>paused['progress']+.02)
            assert server.attempts==3 and server.offsets[1]>0, server.offsets
            control('cancel')
            wait_for(lambda r:r['status']=='İptal edildi')
            history=json.loads((root/'Library/Application Support/Kelebek/indirilenler.json').read_text())
            assert sum(j['id'].lower()==managed for j in history)==1
            print('MANAGED_RETRY_PAUSE_RANGE_CANCEL_OK',flush=True)
            begin = time.monotonic()
            js = [os.environ.get('KELEBEK_NODE','node')]
            if js[0].endswith('deno'):
                js += ['run','-A']
            else:
                subprocess.run([*js, 'tests/safari-transfer.cjs'], check=True, timeout=30)
            origin=f'http://127.0.0.1:{server.server_port}'
            if os.environ.get('KELEBEK_SAFARI_UI')=='1':
                (root/'frame.html').write_text('<iframe src="/player.html" width="720" height="560" title="Safari HLS testi"></iframe>')
                (root/'player.html').write_text('''<!doctype html><meta charset="utf-8">
                    <title>Kelebek Safari testi</title><video width="640" height="360" controls
                       src="/360/entry.m3u8" muted playsinline></video>
                    <button id="run">Safari HLS testini başlat</button><p id="status">Hazır</p>
                    <script src="/block-stream.js"></script>
                    <script src="/browser-download.js"></script><script src="/fixture.js"></script>''')
                (root/'block-stream.js').write_text(Path('safari/block-stream.js').read_text())
                (root/'browser-download.js').write_text(Path('safari/browser-download.js').read_text())
                case=Path('tests/browser-context-case.js').read_text()
                (root/'fixture.js').write_text('''const media=browserMedia; window.verifyCrossOrigin=true;
                  let nativeChunks=0;
                  const native=async m=>{
                    if(m.action==='browser-hls-chunk')nativeChunks++;
                    return (await fetch('/bridge',{method:'POST',body:JSON.stringify(m)})).json();
                  };
                  const browser={runtime:{sendMessage:m=>transferBlocks(m,native)}};
                  function assert(ok){if(!ok)throw Error('fixture assertion');}
                  assert.equal=(a,b)=>assert(a===b);
                  assert.rejects=async (p,pattern)=>{try{await p}catch(e){
                    if(pattern && !pattern.test(e.message))throw e;return;
                  }throw Error('fixture rejection expected');};
                  const status=document.querySelector('#status');
                  document.querySelector('#run').onclick=async ()=>{
                    document.querySelector('#run').disabled=true;status.textContent='Çalışıyor';
                    let ok=false;
                    try {
                      const video=document.querySelector('video');
                      await Promise.race([video.play(),new Promise((_,reject)=>setTimeout(()=>reject(Error('Oynatma zaman aşımı')),10000))]);
                      const result=await ('''+case+''')();
                      assert.equal(nativeChunks,0);
                      ok=true;status.textContent='Safari testi geçti · '+result;
                    } catch(error){status.textContent='Safari testi başarısız: '+error.message;}
                    await fetch('/safari-result',{method:'POST',body:JSON.stringify({ok})});
                  };''')
                if long_run:
                    script=root/'fixture.js'
                    script.write_text('window.longTest=true;'+script.read_text())
                print(origin+'/frame.html',flush=True)
                assert safari_done.wait(420 if long_run else 150) and safari_result==[True], 'Safari arayüz testi tamamlanmadı.'
                print('Gerçek Safari tarayıcısı, iframe ve oynatma; uzantı API’si için test adaptörü.',flush=True)
            elif os.environ.get('KELEBEK_WEBKIT')=='1':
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
                    frame.add_script_tag(path='safari/block-stream.js')
                    frame.evaluate('''() => {
                        const native=browser.runtime.sendMessage;
                        window.nativeChunks=0;
                        browser.runtime.sendMessage=m=>transferBlocks(m,request=>{
                          if(request.action==='browser-hls-chunk')window.nativeChunks++;
                          return native(request);
                        });
                    }''')
                    frame.add_script_tag(path='safari/browser-download.js')
                    frame.evaluate('window.media=browserMedia; window.verifyCrossOrigin=true')
                    print(frame.evaluate(Path('tests/browser-context-case.js').read_text()))
                    assert frame.evaluate('window.nativeChunks')==0, 'WebKit veri kanalı açılamadı'
                    print('Playwright WebKit iframe · Native Messaging API yerine test adaptörü kullanıldı.')
                    browser.close()
            else:
                subprocess.run([*js,'tests/browser-context.cjs',origin],timeout=420 if long_run else 90,check=True)
            assert server.reads == 3, 'Expected player GET, 404 and one revalidation'
            state = root/'Library/Application Support/Kelebek'
            deadline = time.monotonic()+(180 if long_run else 30)
            browser_run=any(os.environ.get(k)=='1' for k in ('KELEBEK_WEBKIT','KELEBEK_SAFARI_UI'))
            expected=6 if browser_run else 4
            if browser_run:
                assert cdn.mp4_requests==['bytes=0-',None], cdn.mp4_requests
                print('SAFARI_CORS_MP4_206_THEN_FULL_200_OK',flush=True)
            assert server.direct_bytes==(root/'direct.mp4').stat().st_size
            expected+=int(long_run)+1
            while time.monotonic()<deadline and len(list(dest.glob('*.mkv')))<expected:
                time.sleep(.2)
            long_files=0
            checked_sync=0
            for output in sorted(dest.glob('*.mkv')):
                ffprobe = Path('build/root/Kelebek.app/Contents/Resources/media/ffprobe')
                data = json.loads(subprocess.check_output([ffprobe,'-v','error','-show_streams','-show_format','-of','json',output]))
                streams = data['streams']
                assert {s['codec_type'] for s in streams}=={'audio','video'}
                duration = float(data['format']['duration'])
                if streams[0].get('height')==1080:
                    checked_sync+=1
                    sync_fixture.verify(root, ffmpeg, ffprobe, output, streams)
                elif duration>10:
                    assert abs(duration-1800)<0.5
                    long_files+=1
                else:
                    assert 3.9 < duration < 4.3
                report = {'bytes':output.stat().st_size, 'seconds':duration, 'elapsedBatchSeconds':round(time.monotonic()-begin,2),
                          'streams':[(s['codec_type'],s['codec_name'],s.get('width'),s.get('height')) for s in streams]}
                print(json.dumps(report),flush=True)
                subprocess.run([ffmpeg,'-v','error','-xerror','-i',output,'-map','0:v','-map','0:a','-f','null','-'],check=True)
            assert len(list(dest.glob('*.mkv')))==expected
            assert checked_sync==(3 if browser_run else 2) and long_files==int(long_run)
            # Simulate a lost commit reply after the job moved from inbox to history.
            completed='00000000-0000-4000-8000-000000000000'
            assert transfer('commit', completed, index=0)['committed']
            assert transfer('abort', completed)['committed']
            assert transfer('begin', completed, tracks=['ts'])['reason']=='duplicate-job'
            assert not list((state/'Gelen').glob('*.json'))
            assert len(list(dest.glob('*.mkv')))==expected
            assert not any((state/'SafariAktarim').iterdir())
            server.shutdown()
            cdn.shutdown()
    finally:
        child.terminate()
        child.wait(timeout=10)
