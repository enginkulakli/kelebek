"""Local diagnostics. Only typed fields from the allowlist are persisted or exported."""
import hashlib
import hmac
import json
import os
import platform
import re
import secrets
import sqlite3
import subprocess
import tempfile
import time
import uuid
import zipfile
from datetime import datetime, timezone
from pathlib import Path

STAGES = "referer discovery selection bridge queue probe download manifest segment redirect ffmpeg yt-dlp http".split()
RESULTS = "seen duplicate excluded selected sent accepted start ok fail paused".split()
METHODS = "html timing network extractor page direct auto user manifest frame blob HTML5 segment".split()
REASONS = "http404 http403 http410 http401 network drm unsupported format pairing connection no-source no-ack process multiple unknown http range partial cancelled cross-origin cors-or-network cors-not-verified".split()
REASONS += ("native-message content-message encode pack connect waiting send read timeout "
            "invalid-response storage busy duplicate-job invalid-tracks missing-job "
            "invalid-block out-of-order size-limit incomplete commit-unknown").split()
LABELS = dict(discovery="Kaynak keşfi", selection="Kaynak seçimi", bridge="Masaüstü bağlantısı",
              queue="Kuyruk", probe="Kaynak çözümleme", download="İndirme", manifest="Manifest",
              segment="Medya parçası", redirect="Yönlendirme", ffmpeg="FFmpeg", http="HTTP")
ENUMS = dict(observer=["browser","browserAcquisition","nativeBridge","engine","engineTransport"],stage=STAGES, refererDecision=["ready","headerNotVisible","unsafeReferer","crossOrigin","credentialedRequest","notHLS","noMatchingFrameRequest","headersNotObserved","observationExpired","accepted","notReceived","rejected","configured","sourceMismatch","applied","existingHeader","outsideScopeOrNotConfigured"], result=RESULTS, method=METHODS, reason=REASONS,
             browser=["Safari","Chrome","Edge","Firefox","Desktop"], media=["HLS","DASH","MP4","WebM","unknown"],
             requestStage=["directMP4","entryManifest","childPlaylist","segment","qualityManifest","videoPlaylist","audioPlaylist","initSegment","mediaSegment","nativeBegin","nativeChunk","nativeCommit","nativeAbort"], requestVerb=["GET","HEAD","POST"],player=["HTML5","blob"], extractor=["Youtube","Generic","HTML5MediaEmbed","Vimeo","TikTok","Twitter","Instagram","Facebook","other"])
RESULT_LABELS=dict(seen="gözlendi",duplicate="tekrar görüldü",excluded="elendi",selected="seçildi",sent="gönderildi",accepted="kabul edildi",start="başladı",ok="başarılı",fail="hata",paused="duraklatıldı")
LIMIT=4000
TTL=7*86400

def uid(value):
    try:return str(uuid.UUID(str(value)))
    except (ValueError,TypeError):return None

def reason(error):
    s=str(error).lower()
    for code in (404,403,410,401):
        if re.search(r'\bhttp(?: error)?\s*'+str(code)+r'\b',s):return 'http'+str(code)
    for label, words in [('drm',['drm']),('network',['network','timed out','ağ bağlantısı']),
                         ('unsupported',['unsupported','desteklenmiyor']),('format',['requested format is not available','no video formats','formatı sunmadı','format kaynakta kullanılamıyor']),
                         ('pairing',['eşleşt']),('connection',['connection','bağlantı'])]:
        if any(w in s for w in words):return label
    return 'unknown'

def clean(event):
    if not isinstance(event,dict):return {}
    out={k:event[k] for k,allowed in ENUMS.items() if event.get(k) in allowed}
    for k in ('count','frame','parent','playerId','durationMs','afterPlayMs','http','exit','candidateIndex','height',
              'blockIndex','segmentIndex','track','videoMs','audioMs','playerMs','videoParts','audioParts'):
        v=event.get(k)
        if type(v) is int and -1<=v<=2147483647:out[k]=v
    for k in ('source','candidate','finalSource','page','parentPage'):
        if re.fullmatch('[0-9a-f]{20}',str(event.get(k,''))):out[k]=event[k]
    for k in ('hasReferer','hasOrigin','hasUserAgent','hasCookie'):
        if type(event.get(k)) is bool:out[k]=event[k]
    if re.fullmatch(r'[0-9a-f]{40}',str(event.get('componentCommit',''))):out['componentCommit']=event['componentCommit']
    for k in ('browserVersion','componentVersion'):
        if re.fullmatch(r'[0-9]{1,4}(?:\.[0-9]{1,5}){0,3}',str(event.get(k,''))):out[k]=event[k]
    return out if 'stage' in out and 'result' in out else {}

def session(root):
    try:
        v=(root/'session').read_text('ascii')
        return v if re.fullmatch('[0-9a-f]{64}',v) else ''
    except (OSError,UnicodeError):return ''

def connect(root):
    root.mkdir(parents=True,exist_ok=True,mode=0o700)
    db=sqlite3.connect(root/'events.sqlite',timeout=2)
    db.execute('CREATE TABLE IF NOT EXISTS events(id INTEGER PRIMARY KEY, ts REAL, session TEXT, op TEXT, data TEXT)')
    return db

def toggle(root,on):
    if not on:
        (root/'session').unlink(missing_ok=True)
    elif not session(root):
        root.mkdir(parents=True,exist_ok=True,mode=0o700)
        with tempfile.NamedTemporaryFile(dir=root,mode='w',delete=False) as f:f.write(secrets.token_hex(32))
        os.replace(f.name,root/'session')

def record(root,operation,events,expected_session=None):
    key=session(root);op=uid(operation)
    if not key or not op:return False
    sid=hashlib.sha256(key.encode()).hexdigest()[:20]
    if expected_session is not None and expected_session!=sid:return False
    rows=[]
    now=time.time()
    for item in events[:96]:
        ev=clean(item)
        if not ev:continue
        for raw,name in [('candidateUrl','candidate'),('finalUrl','finalSource'),('url','source'),('pageUrl','page'),('parentUrl','parentPage')]:
            value=item.get(raw)
            if isinstance(value,str) and value:
                ev[name]=hmac.new(bytes.fromhex(key),value.encode(),hashlib.sha256).hexdigest()[:20]
        at=item.get("at",now)
        stamp=at if type(at) in (int,float) and now-86400<=at<=now else now
        rows.append((stamp,sid,op,json.dumps(ev)))
    if not rows:return False
    db=connect(root)
    try:
        with db:
            # A recovered first error may have been written before the reply was lost.
            if expected_session and events[0].get('observer')=='browserAcquisition':
                db.execute('BEGIN IMMEDIATE')
                previous=db.execute('SELECT data FROM events WHERE ts=? AND session=? AND op=?',rows[0][:3])
                if any(json.loads(data).get('observer')=='browserAcquisition' for data, in previous):
                    rows=rows[1:]
            db.executemany('INSERT INTO events(ts,session,op,data) VALUES(?,?,?,?)',rows)
            db.execute('DELETE FROM events WHERE ts<? OR id <= (SELECT max(id) FROM events)-?',(now-TTL,LIMIT))
    finally:db.close()
    return True

def read(root,operation=None):
    if not (root/'events.sqlite').exists():return []
    db=connect(root)
    try:
        args=[time.time()-TTL];query='SELECT ts,session,op,data FROM events WHERE ts>=?'
        if operation:query+=' AND op=?';args.append(uid(operation))
        rows=[]
        for ts,s,op,data in db.execute(query+' ORDER BY ts,id',args):
            try:event=clean(json.loads(data))
            except (TypeError,ValueError):continue
            if event and uid(op) and re.fullmatch('[0-9a-f]{20}',s):
                rows.append(dict(time=datetime.fromtimestamp(ts,timezone.utc).isoformat(timespec='milliseconds'),session=s,operation=uid(op),**event))
        return rows
    finally:db.close()

def list_ops(root):
    latest={}
    for row in read(root):
        op=row['operation']
        latest[op]=(row['time'][:19]+' UTC · '+LABELS.get(row['stage'],row['stage'])+' · '+RESULT_LABELS[row['result']])
    return [dict(id=k,label=v) for k,v in reversed(list(latest.items()))]

def report(root,op,target,media=None):
    op=uid(op)
    if not op:raise ValueError('Bir işlem seçin.')
    rows=read(root,op)
    if not rows:raise ValueError('Bu işlem için tanılama kaydı yok.')
    env=dict(application='0.3.5',system=platform.system(),osVersion=platform.release(),architecture=platform.machine())
    from yt_dlp.version import __version__
    env['yt-dlp']=__version__
    env['browsers']=sorted({e['browser']+' '+e.get('browserVersion','') for e in rows if 'browser' in e})
    env['ffmpeg']='doğrulanamadı'
    if media:
        try:
            line=subprocess.check_output([media,'-version'],timeout=4,stderr=subprocess.DEVNULL).decode().splitlines()[0]
            m=re.search(r'ffmpeg version (\d+(?:\.\d+){0,3})',line)
            if m:env['ffmpeg']=m[1]
        except (OSError,ValueError,subprocess.SubprocessError,IndexError):pass
    def describe(e):
        details=' · '+e['requestStage'] if e.get('requestStage') else ''
        if e.get('candidateIndex'):details+=f" · HLS {e['candidateIndex']}"
        if e.get('height'):details+=f" · {e['height']}p"
        for field,label in [('track','İz'),('segmentIndex','Parça'),('blockIndex','Blok'),
                            ('videoMs','Görüntü ms'),('audioMs','Ses ms'),('playerMs','Oynatıcı ms'),
                            ('videoParts','Görüntü parça sayısı'),('audioParts','Ses parça sayısı')]:
            if field in e:details+=f" · {label} {e[field]}"
        return f"{e['time']} · {LABELS.get(e['stage'],e['stage'])} · {RESULT_LABELS[e['result']]} · kaynak {e.get('source','—')} · {e.get('reason','')} {e.get('http','')}{details}"
    errors=[describe(e) for e in rows if e['result']=='fail' or e.get('http',0)>=400]
    summary=f"İşlem {op}\n{len(rows)} olay kaydedildi.\nSon gözlem: {describe(rows[-1])}\n"+'\n'.join(errors)
    summary+='\n\nReferer aktarım kararları\n'
    for e in rows:
        if 'refererDecision' not in e:continue
        header='var' if e.get('hasReferer') is True else 'yok' if e.get('hasReferer') is False else 'gözlenmedi'
        summary+=f"{e.get('observer','?')} · {e.get('source','?')} · {header} · {e['refererDecision']} · sürüm {e.get('componentVersion','—')} · commit {e.get('componentCommit','—')}\n"
    browser={}
    for e in rows:
        if e.get('observer')=='browser' and e.get('source') and 200<=e.get('http',0):
            previous=browser.get((e['session'],e['source'],e['stage']=='redirect'),{})
            if not previous or e.get('requestVerb') or not previous.get('requestVerb'):
                browser[e['session'],e['source'],e['stage']=='redirect']=e
    def context(e):
        return ' · '.join([e.get('requestVerb','yöntem bilinmiyor'),str(e.get('http','?'))]+[
            label+' '+('gözlenmedi' if key not in e else 'var' if e[key] else 'görünen başlıklarda yok')
            for key,label in [('hasReferer','Referer'),('hasOrigin','Origin'),('hasUserAgent','UA'),('hasCookie','Cookie')]])
    summary+='\n\nTarayıcı ve motor karşılaştırması (WebExtension ve urllib HTTP bağlantısı)\n'
    for e in rows:
        if e.get('observer') not in ('engine','engineTransport'):continue
        source=e.get('source'); b=browser.get((e['session'],source,e['stage']=='redirect'))
        boundary='motor HTTP bağlantısı' if e['observer']=='engineTransport' else 'motor (adaptör öncesi; gönderim doğrulanmadı)'
        summary+=f"Aday {e.get('candidate','?')} · istek {source} · {e.get('requestStage',e['stage'])} · son adres {e.get('finalSource','ayrı adres gözlenmedi')}\n"
        summary+=('Aynı URL · tarayıcı '+context(b)  + (' · yönlendirme hedefi '+b['finalSource'] if b.get('finalSource') else '') if b else 'Bu istek için tarayıcıda eşleşme gözlenmedi')+' · '+boundary+' '+context(e)+'\n'
    files={'summary.txt':summary,'events.jsonl':'\n'.join(json.dumps(e,ensure_ascii=False) for e in rows)+'\n',
        'errors.txt':'\n'.join(errors) or 'Hata kaydedilmedi.', 'environment.json':json.dumps(env,ensure_ascii=False,indent=2),
        'README.txt':'Saatler UTC. Kaynak, sayfa ve üst sayfa kimlikleri yalnızca aynı kayıt oturumu içinde karşılaştırılabilir. HTTP 404 tek başına bağlantının süresinin dolduğunu kanıtlamaz. finalSource, ağ katmanının döndürdüğü anonim son adrestir. HTTP yönlendirme kodları yalnızca gözlendiğinde yazılır. engineTransport urllib veya urllib3 HTTP bağlantısının oluşturduğu başlıkları ve aldığı yanıtı gösterir. Diğer adaptörler, ağ aracı değişiklikleri ve yanıtsız istekler bu sınırda doğrulanmaz. Safari yalnızca WebExtension API’sinin görünür kıldığı başlıkları raporlar. Başlık değerleri kaydedilmez. Raporu paylaşmadan önce içeriğini inceleyebilirsiniz.'}
    target=Path(target)
    with tempfile.NamedTemporaryFile(dir=target.parent,delete=False) as f:tmp=Path(f.name)
    try:
        with zipfile.ZipFile(tmp,'w',zipfile.ZIP_DEFLATED) as z:
            for k,v in files.items():z.writestr(k,v)
        os.replace(tmp,target)
    finally:tmp.unlink(missing_ok=True)

def dispatch(root,m):
    a=m['action']
    if a=='toggle':toggle(root,m['on'])
    elif a=='record':return record(root,m['op'],m['events'],m.get('session'))
    elif a=='list':return list_ops(root)
    elif a=='view':return read(root,m['op'])[-100:]
    elif a=='report':report(root,m['op'],m['target'],m.get('ffmpeg'))
    elif a=='clear':
        db=connect(root)
        try:
            with db:db.execute('DELETE FROM events')
            db.execute('VACUUM')
        finally:db.close()
    return True

class Trace:
    def __init__(self,root,op,url='',initial=()):
        self.root,self.op,self.url=root,uid(op),url
        self.enabled=bool(self.op and session(root))
        self.events=list(initial[:64]) if self.enabled else []
        self.segment_seen=False

    def add(self,stage,result,**fields):
        if self.enabled:
            self.events.append(dict(at=time.time(),url=self.url,stage=stage,result=result,**fields))
            if len(self.events)>=72:self.flush()

    def flush(self):
        if not self.events:return
        try:record(self.root,self.op,self.events)
        except (ValueError,OSError,sqlite3.Error):pass
        self.events=[]

    def run(self,stage,fn):
        start=time.monotonic()
        self.add(stage,'start')
        try:
            value=fn()
            self.add(stage,'ok',durationMs=int(1000*(time.monotonic()-start)))
            return value
        except Exception as e:
            self.add(stage,'fail',reason=reason(e),durationMs=int(1000*(time.monotonic()-start)))
            raise
        finally:self.flush()

def safe_record(trace, fields):
    try:
        record(trace.root, trace.op, [fields])
    except (ValueError, OSError, sqlite3.Error):
        pass


def request_stage(url, candidate):
    from urllib.parse import urlsplit
    path = urlsplit(url).path.lower()
    if path.endswith(('.m3u8', '.mpd')):
        return 'manifest', 'entryManifest' if url == candidate else (
            'childPlaylist' if urlsplit(candidate).path.lower().endswith('.m3u8') and path.endswith('.m3u8') else None)
    if path.endswith(('.m4s', '.ts', '.cmfv', '.cmfa')):
        return 'segment', 'segment'
    return 'http', None


def observe_request(original,trace,request):
    """Observe the downloader before adapter processing."""
    url=getattr(request,'url',request if isinstance(request,str) else '')
    stage,detail=request_stage(url,trace.url)
    fields=dict(observer="engine",url=url,candidateUrl=trace.url,requestStage=detail)
    headers=getattr(request,'headers',None)
    if headers is not None:
        names={key.lower() for key in headers}
        fields.update(requestVerb=getattr(request,'method',None),hasOrigin='origin' in names,hasReferer='referer' in names)
        # yt-dlp may add a default UA inside urlopen; only assert presence.
        if 'user-agent' in names:fields['hasUserAgent']=True
    elif isinstance(request,str):
        fields['requestVerb']='GET'

    def outcome(response):
        final_url=getattr(response,'url',None)
        if final_url and final_url!=url:
            return dict(fields,finalUrl=final_url)
        return fields

    start=time.monotonic()
    try:response=original(request)
    except Exception as e:
        code=getattr(e,'status',None) or getattr(e,'code',None)
        ev=dict(stage=stage,result='fail',**outcome(getattr(e,'response',e)),reason=reason(e),durationMs=int(1000*(time.monotonic()-start)))
        if isinstance(code,int):
            ev['http']=int(code)
            if code in (401,403,404,410):ev['reason']='http'+str(int(code))
        try:record(trace.root,trace.op,[ev])
        except (ValueError,OSError,sqlite3.Error):pass
        raise
    if stage=='manifest' or (stage=='segment' and not trace.segment_seen):
        if stage=='segment':trace.segment_seen=True
        code=getattr(response,'status',None)
        if isinstance(code,int) and 200<=code<300:
            try:record(trace.root,trace.op,[dict(stage=stage,result='ok',http=int(code),**outcome(response))])
            except (OSError,ValueError,sqlite3.Error):pass
    # Some adapters expose the original redirect responses. Never infer a 302
    # merely from a changed final URL.
    for hop in (getattr(response,'history',None) or [])[:8]:
        code=getattr(hop,'status',None) or getattr(hop,'status_code',None)
        if type(code) is int and 300<=code<400:
            try:record(trace.root,trace.op,[dict(observer='engine',stage='redirect',result='seen',http=code,url=getattr(hop,'url',url),candidateUrl=trace.url)])
            except (OSError,ValueError,sqlite3.Error):pass
    return response
