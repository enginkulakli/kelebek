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
class Missing(BaseHTTPRequestHandler):
    def do_GET(self):self.send_error(404)
    def log_message(self,*args):pass

with tempfile.TemporaryDirectory() as tmp,ThreadingHTTPServer(('127.0.0.1',0),Missing) as srv:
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
    url=f'http://127.0.0.1:{srv.server_port}/missing.m3u8?token=private-fixture-key'
    reply=call(action='probe',jobId=op,url=url,events=[dict(stage='discovery',result='seen',media='HLS',url=url)])
    assert '404' in reply.get('error',''),reply
    target=home/'report.zip'
    ctl(action='report',op=op,target=str(target),ffmpeg=str(app/'Resources/media/ffmpeg'))
    with zipfile.ZipFile(target) as z:
        rows=[json.loads(e) for e in z.read('events.jsonl').splitlines()]
        source=next(e['source'] for e in rows if e['stage']=='discovery')
        assert any(e.get('http')==404 and e['stage']=='manifest' and e['source']==source for e in rows),rows
        assert any(e['stage']=='probe' and e['result']=='fail' for e in rows)
        assert not any(b'private-fixture-key' in z.read(name) or tmp.encode() in z.read(name) for name in z.namelist())
    ctl(action='toggle',on=False)
    srv.shutdown()
print('PACKAGED_MAC_MANIFEST_404_REPORT_OK')
