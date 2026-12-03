"""Controlled frame fixtures. The browser can load every manifest; native probes see the configured 404s."""
import json
import subprocess
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit

import browser_trace
import imageio_ffmpeg


def exercise(temp, dest, scripts, native, key, trace_root, *, driver=None, page=None):
    media = temp / 'hls'
    media.mkdir()
    subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(), '-loglevel', 'error', '-f', 'lavfi',
                    '-i', 'color=c=blue:s=320x240:d=2', '-c:v', 'libx264', '-f', 'hls',
                    '-hls_time', '2', '-hls_segment_type', 'fmp4', str(media / 'child.m3u8')], check=True)
    playlist = (media/'child.m3u8').read_bytes()
    observed, messages = [], []
    # Source fetches use the frame's real Resource Timing entries. Only extension APIs are injected.
    stub = """
    window.browser={storage:{local:{get:async d=>typeof d==='string'?{pairKey:'fixture'}:d},onChanged:{addListener(){}}},
    runtime:{onMessage:{handlers:[],addListener(fn){this.handlers.push(fn)}},sendMessage(m){
    for(const fn of this.onMessage.handlers){const r=fn(m,{frameId:1,tab:{id:1,url:location.href},url:location.href},()=>{});if(r)return r}return Promise.resolve()},
    sendNativeMessage:async(id,m)=>(await fetch('/native',{method:'POST',body:JSON.stringify(m.request)})).json()}};
    document.querySelector('button').onclick=async()=>{
      const names=location.pathname==='/miss'?['one','two','three']:['one','valid'];
      let active;
      for(const n of names){const r=await fetch('/'+n+'.m3u8?sig=a%2Fb&x=1',{headers:{'X-Fixture-Playback':'yes'}});if(!r.ok)throw Error('fixture');active=await r.text()}
      const init=active.split('URI=\x22')[1].split('\x22')[0];
      const chunks=active.split(/\\r?\\n/).filter(line=>line && !line.startsWith('#'));
      const parts=await Promise.all([init,...chunks].map(async path=>(await fetch(path)).arrayBuffer()));
      const v=document.querySelector('video');v.muted=true;v.src=URL.createObjectURL(new Blob(parts,{type:'video/mp4'}));await v.play();
    };"""
    class Handler(BaseHTTPRequestHandler):
        def log_message(self,*args):pass
        def reply(self,body,mime,code=200):
            self.send_response(code);self.send_header('Content-Type',mime)
            self.send_header('Content-Length',str(len(body)));self.end_headers()
            self.wfile.write(body)
        def do_GET(self):
            path=urlsplit(self.path).path
            if path=='/parent':
                frame='/miss' if self.path.endswith('miss') else '/recover'
                return self.reply(f'<iframe width="800" height="550" src="{frame}"></iframe>'.encode(),'text/html')
            if path in ('/miss','/recover'):
                return self.reply(b'<meta charset=utf-8><button>Oynat</button><video width=400 height=260 playsinline></video><script src="/code"></script>','text/html')
            if path=='/code':return self.reply((stub+'\n'+scripts).encode(),'text/javascript')
            if path in ('/init.mp4','/child0.m4s'):
                return self.reply((media/path[1:]).read_bytes(),'application/octet-stream')
            playback=self.headers.get('X-Fixture-Playback')=='yes'
            code=200 if playback or path=='/valid.m3u8' else 404
            observed.append((self.path,playback,code))
            self.reply(playlist if code==200 else b'', 'application/vnd.apple.mpegurl',code)
        def do_POST(self):
            m=json.loads(self.rfile.read(int(self.headers['Content-Length'])))
            messages.append(m)
            self.reply(json.dumps(native({'key':key,'request':m})).encode(),'application/json')
    with ThreadingHTTPServer(('127.0.0.1',0),Handler) as server:
        threading.Thread(target=server.serve_forever,daemon=True).start()
        origin='http://127.0.0.1:'+str(server.server_port)
        for mode in ('miss','recover'):
            messages.clear();observed.clear()
            address=origin+'/parent?'+mode
            if driver:
                from selenium.webdriver.support.ui import WebDriverWait
                from selenium.webdriver.common.by import By
                driver.switch_to.default_content();driver.get(address)
                driver.switch_to.frame(driver.find_element(By.TAG_NAME,'iframe'))
                driver.find_element(By.TAG_NAME,'button').click()
                wait=WebDriverWait(driver,90)
                def element(selector):
                    return driver.execute_script("return [...document.querySelectorAll('div')].map(e=>e.shadowRoot?.querySelector(arguments[0])).find(e=>e && !e.hidden)",selector)
                wait.until(lambda _:element('section > button')).click()
                if mode=='miss':wait.until(lambda _:'3 × HLS · HTTP 404' in element('aside p').text and 'çıkarıcı desteklemiyor' in element('aside p').text)
                else:wait.until(lambda _:element('aside button')).click()
            else:
                page.goto(address);frame=page.frame_locator('iframe')
                frame.get_by_text('Oynat',exact=True).click()
                frame.get_by_text('🦋 Videoyu İndir',exact=True).click()
                if mode=='miss':
                    frame.get_by_text('3 × HLS · HTTP 404',exact=False).wait_for(timeout=90000)
                    assert 'çıkarıcı desteklemiyor' in frame.locator('aside p').inner_text()
                else:frame.get_by_text('İndir',exact=True).click(timeout=90000)
            names=['one','two','three'] if mode=='miss' else ['one','valid']
            paths=['/'+n+'.m3u8?sig=a%2Fb&x=1' for n in names]
            assert all((p,True,200) in observed for p in paths)
            probes=[m for m in messages if m.get('action')=='probe']
            assert [m['url'] for m in probes]==[origin+p for p in paths]+([origin+'/miss'] if mode=='miss' else [])
            assert all((p,False,200 if 'valid' in p else 404) in observed for p in paths)
            if mode=='recover':
                deadline=time.monotonic()+40
                while time.monotonic()<deadline and not list(dest.glob('valid*.mkv')):time.sleep(.2)
                file=next(dest.glob('valid*.mkv'))
                subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(),'-v','error','-i',file,'-map','0:v','-f','null','-'],check=True)
            if trace_root:
                op=probes[0]['jobId']
                for _ in range(50):
                    rows=browser_trace.keltrace.read(trace_root,op)
                    if any(r['reason']=='multiple' for r in rows if 'reason' in r) or any(r['stage']=='download' and r['result']=='ok' for r in rows):break
                    time.sleep(.2)
                failed=[r['reason'] for r in rows if r['stage']=='selection' and r['result']=='excluded' and 'reason' in r]
                assert failed==(['http404']*3+['unsupported'] if mode=='miss' else ['http404']),failed
                entries=[r for r in rows if r.get('requestStage')=='entryManifest']
                assert entries and all(r['source']==r['candidate'] for r in entries)
                assert 'sig=' not in json.dumps(rows)
            print('IFRAME_HLS_'+mode.upper()+'_VERIFIED',flush=True)
        server.shutdown()
