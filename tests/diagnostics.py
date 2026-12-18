"""Local 404, isolation, retention, second-pass redaction and ZIP contents."""
import json, pathlib, sqlite3, sys, tempfile, threading, uuid, zipfile
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
from urllib.request import urlopen
root=pathlib.Path(__file__).resolve().parents[1];sys.path.insert(0,str(root/'windows'))
import keltrace as t

class Missing(BaseHTTPRequestHandler):
    def do_GET(self):self.send_error(404)
    def log_message(self,*args):pass

with tempfile.TemporaryDirectory() as tmp,ThreadingHTTPServer(('127.0.0.1',0),Missing) as srv:
    target=pathlib.Path(tmp);op=str(uuid.uuid4());other=str(uuid.uuid4())
    threading.Thread(target=srv.serve_forever,daemon=True).start()
    u=f"http://127.0.0.1:{srv.server_port}/secret-path/chunk.m4s?auth=secret-key"
    event=dict(url=u,stage='selection',result='selected',pageUrl=u,Authorization='private-cookie',path='/Users/private-user/profile')
    t.record(target,op,[event]);assert not list(target.iterdir())
    t.toggle(target,True);t.record(target,op,[event,dict(stage='bridge',result='accepted',browser='Firefox',browserVersion='145.0')])
    trace=t.Trace(target,op,u)
    try:t.observe_request(urlopen,trace,u)
    except Exception as error:assert error.code==404
    else:raise AssertionError('404 bekleniyordu')
    t.record(target,other,[event]);rows=t.read(target,op);assert rows[0]['source']==rows[-1]['source']
    assert rows[-1]['stage']=='segment' and rows[-1]['http']==404
    db=sqlite3.connect(target/'events.sqlite')
    data,=db.execute('SELECT data FROM events LIMIT 1').fetchone();assert 'secret' not in data and 'private' not in data
    db.execute('UPDATE events SET data=? WHERE id=1',(json.dumps(dict(json.loads(data),bad='secret-key')),));db.commit();db.close()
    z=target/'rapor.zip';t.report(target,op,z)
    with zipfile.ZipFile(z) as f:
        assert set(f.namelist())=={'summary.txt','events.jsonl','environment.json','README.txt','errors.txt'}
        body=' '.join(f.read(k).decode() for k in f.namelist())
        assert not any(k in body for k in [other,'secret-key','private-user','secret-path','private-cookie'])
    t.toggle(target,False);t.record(target,op,[event]);assert len(t.read(target,op))==len(rows)
    t.toggle(target,True);t.record(target,op,[event]);assert rows[0]['source']!=t.read(target,op)[-1]['source']
    t.dispatch(target,{'action':'clear'});assert not t.list_ops(target)
    srv.shutdown()
print('DIAGNOSTICS_404_ZIP_PRIVACY_OK')

with tempfile.TemporaryDirectory() as tmp:
    root=pathlib.Path(tmp);op=str(uuid.uuid4());t.toggle(root,True)
    url='https://fixture.invalid/master.m3u8?secret=private'
    t.record(root,op,[dict(stage='manifest',result='seen',observer='browser',url=url,http=200,requestVerb='GET',hasReferer=True),
                      dict(stage='manifest',result='fail',observer='engine',url=url,candidateUrl=url,http=404,requestVerb='GET',hasReferer=False,requestStage='entryManifest')])
    t.report(root,op,root/'test.zip')
    with zipfile.ZipFile(root/'test.zip') as archive:
        summary=archive.read('summary.txt').decode()
        assert 'Aynı URL · tarayıcı GET · 200 · Referer var' in summary
        assert 'motor (adaptör öncesi; gönderim doğrulanmadı) GET · 404 · Referer görünen başlıklarda yok' in summary
        assert all(b'private' not in archive.read(name) for name in archive.namelist())
    print('BROWSER_ENGINE_REPORT_OK')

with tempfile.TemporaryDirectory() as tmp:
    root=pathlib.Path(tmp)
    t.toggle(root,True)
    op=str(uuid.uuid4())
    sid=t.hashlib.sha256(t.session(root).encode()).hexdigest()[:20]
    event=dict(at=t.time.time(),stage='bridge',observer='browserAcquisition',result='fail',
               requestStage='nativeChunk',reason='native-message',blockIndex=17,track=0,segmentIndex=5)
    request=dict(action='record',session=sid,op=op,events=[event])
    assert t.dispatch(root,request)
    assert t.dispatch(root,request)
    assert len(t.read(root,op))==1
    t.report(root,op,root/'failure.zip')
    with zipfile.ZipFile(root/'failure.zip') as z:
        error=z.read('errors.txt').decode()
        assert all(x in error for x in ['nativeChunk','native-message','Blok 17','Parça 5','İz 0'])
    t.toggle(root,False)
    t.toggle(root,True)
    assert not t.dispatch(root,request)
    assert len(t.read(root,op))==1
    print('SAFARI_TRACE_RECOVERY_OK')
