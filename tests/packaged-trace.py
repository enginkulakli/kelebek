"""Exercise the packaged Mac native host and ZIP exporter with an isolated home."""
import json
import os
from pathlib import Path
import struct
import subprocess
import tempfile
import threading
import uuid
import zipfile
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer

app=Path('build/root/Kelebek.app/Contents').resolve()
host=app/'MacOS/Kelebek'
worker=app/'Resources/yt-dlp/yt-dlp'
origin='chrome-extension://'+Path('extension-id.txt').read_text().strip()+'/'
observed=[]
class Fixture(BaseHTTPRequestHandler):
    def do_GET(self):
        is_hls=self.path.startswith('/entry.m3u8?')
        headers=tuple(name in self.headers for name in ('Referer','User-Agent','Origin','Cookie'))
        status=(200 if headers[0] else 401) if is_hls else 404
        observed.append((self.command,status,headers))
        body=b'#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=250000\nchild.m3u8\n' if status==200 else b''
        self.send_response(status)
        self.send_header('Content-Type','application/vnd.apple.mpegurl')
        self.send_header('Content-Length',str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    def log_message(self,*args):pass

with tempfile.TemporaryDirectory() as tmp,ThreadingHTTPServer(('127.0.0.1',0),Fixture) as srv:
    home=Path(tmp)
    env=dict(os.environ,HOME=tmp,CFFIXED_USER_HOME=tmp,NO_PROXY='127.0.0.1',no_proxy='127.0.0.1')
    root=home/'Library/Application Support/Kelebek/Tanilama'
    op=str(uuid.uuid4())
    def ctl(**m):
        out=subprocess.check_output([worker,'--kelebek-diagnostics'],input=json.dumps(dict(root=str(root),**m)).encode(),env=env,timeout=20)
        return json.loads(out)
    def call(**m):
        data=json.dumps(m).encode()
        out=subprocess.check_output([host,origin],input=struct.pack('<I',len(data))+data,env=env,timeout=45)
        return json.loads(out[4:])
    assert not call(action='trace-state')['enabled']
    ctl(action='toggle',on=True)
    assert call(action='trace-state')['enabled']
    threading.Thread(target=srv.serve_forever,daemon=True).start()
    base=f'http://127.0.0.1:{srv.server_port}'
    url=base+'/entry.m3u8?token=private-fixture-key'
    error=call(action='probe',jobId=op,url=url,events=[dict(stage='discovery',result='seen',media='HLS',url=url)])
    assert error.get('reason')=='http401',error
    missing=str(uuid.uuid4())
    reply=call(action='probe',jobId=missing,url=base+'/missing.m3u8')
    assert reply.get('reason')=='http404',reply

    # Same packaged yt-dlp executable and resolution arguments. The only variation
    # is a static fixture Referer passed by this test, never by the app.
    pair=[]
    for enabled in (False,True):
        attempt=str(uuid.uuid4())
        settings=dict(env,KELEBEK_TRACE_ROOT=str(root),KELEBEK_TRACE_OP=attempt,KELEBEK_TRACE_CANDIDATE=url)
        flags=['--referer',base+'/private-fixture-referer'] if enabled else []
        result=subprocess.run([worker,'--ignore-config','--no-cache-dir','--no-playlist',
                               '--socket-timeout','20','--retries','2','--dump-single-json',
                               *flags,'--',url],env=settings,capture_output=True,timeout=25)
        assert (result.returncode==0)==enabled
        row=next(e for e in ctl(action='view',op=attempt) if
                 e.get('observer')=='engineTransport' and e.get('requestStage')=='entryManifest')
        assert row['http']==(200 if enabled else 401) and row['requestVerb']=='GET'
        headers=tuple(row.get(k) for k in ('hasReferer','hasUserAgent','hasOrigin','hasCookie'))
        assert headers==(enabled,True,False,False)
        assert ('GET',row['http'],headers) in observed
        pair.append(row['source'])
        print(f"HLS · entryManifest · GET {row['http']} · presence Referer/UA/Origin/Cookie={headers}")
    assert pair[0]==pair[1]
    assert any(event[1]==404 for event in observed)
    row=next(e for e in ctl(action="view",op=missing) if e.get("observer")=="engineTransport")
    headers=tuple(row.get(k) for k in ("hasReferer","hasUserAgent","hasOrigin","hasCookie"))
    assert (row["requestStage"],row["requestVerb"],row["http"],headers)==("entryManifest","GET",404,(False,True,False,False))
    print(f"HLS · entryManifest · GET 404 · presence Referer/UA/Origin/Cookie={headers}")

    target=home/'report.zip'
    ctl(action='report',op=op,target=str(target),ffmpeg=str(app/'Resources/media/ffmpeg'))
    with zipfile.ZipFile(target) as z:
        rows=[json.loads(e) for e in z.read('events.jsonl').splitlines()]
        source=next(e['source'] for e in rows if e['stage']=='discovery')
        assert any(e.get('http')==401 and e['stage']=='manifest' and e['source']==source for e in rows)
        assert any(e['stage']=='probe' and e.get('reason')=='http401' for e in rows)
        assert not any(b'private-fixture' in z.read(name) or tmp.encode() in z.read(name) for name in z.namelist())
    ctl(action='toggle',on=False)
    srv.shutdown()
print('PACKAGED_MAC_MANIFEST_404_REPORT_OK')
