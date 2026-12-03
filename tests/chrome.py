"""macOS CI: exercise installed MV3 code, actual playback, native messaging and download."""
import http.server
import json
import os
import sys
import contextlib
import pathlib
import subprocess
import tempfile
import threading
import time
from playwright.sync_api import sync_playwright

ROOT=pathlib.Path(__file__).resolve().parents[1]
APP=ROOT/"build/root/Kelebek.app"
WINDOWS=os.name=="nt"
EXT=ROOT/"extension" if WINDOWS else APP/"Contents/Resources/extension"
EXE=ROOT/"dist/Kelebek/Kelebek.exe" if WINDOWS else APP/"Contents/MacOS/Kelebek"
ORIGIN=(ROOT/"extension-id.txt").read_text().strip()
PAGE=b"""<html lang="tr"><body><button id="play">Oynat</button><script>
document.querySelector('#play').onclick=async()=>{
 const canvas=document.createElement('canvas');canvas.width=360;canvas.height=200;
 const ctx=canvas.getContext('2d'), stream=canvas.captureStream(15);
 const recorder=new MediaRecorder(stream,{mimeType:'video/webm;codecs=vp8'});
 const parts=[];recorder.ondataavailable=e=>parts.push(e.data);
 recorder.onstop=async()=>{
   await fetch('/movie',{method:'POST',body:new Blob(parts,{type:'video/webm'})});
   const v=document.createElement('video');v.width=360;v.height=200;v.muted=true;v.controls=true;
   document.body.append(v);v.src='/kelebek-browser-test.webm';await v.play();
 };recorder.start();
 let i=0;const timer=setInterval(()=>{ctx.fillStyle=i++%2?'green':'blue';ctx.fillRect(0,0,360,200);
 if(i===20){clearInterval(timer);recorder.stop();stream.getTracks().forEach(t=>t.stop());}},70);
};</script></body></html>"""

class Server(http.server.BaseHTTPRequestHandler):
    video=b""
    def do_POST(self):
        Server.video=self.rfile.read(int(self.headers["Content-Length"]))
        self.send_response(200);self.end_headers()
    def serve(self,head=False):
        movie=self.path.endswith('.webm')
        body=Server.video if movie else PAGE
        self.send_response(200)
        self.send_header("Content-Type","video/webm" if movie else "text/html")
        self.send_header("Content-Length",str(len(body)));self.end_headers()
        if not head:self.wfile.write(body)
    def do_GET(self):self.serve()
    def do_HEAD(self):self.serve(True)

def button(session, title):
    # Chrome accessibility includes interactive controls inside closed shadow roots.
    deadline=time.monotonic()+40
    while time.monotonic()<deadline:
        nodes=session.send("Accessibility.getFullAXTree")["nodes"]
        for node in nodes:
            if node.get("role",{}).get("value")=="button" and node.get("name",{}).get("value")==title:
                quad=session.send("DOM.getBoxModel",{"backendNodeId":node["backendDOMNodeId"]})["model"]["content"]
                return sum(quad[::2])/4,sum(quad[1::2])/4
        time.sleep(.2)
    raise AssertionError("Düğme görünmedi: "+title+" · "+str([n.get("name",{}).get("value") for n in nodes if n.get("name",{}).get("value")]))

def main(channel="chromium"):
    with tempfile.TemporaryDirectory() as temp,contextlib.ExitStack() as cleanup,http.server.ThreadingHTTPServer(("127.0.0.1",0),Server) as server:
        temp=pathlib.Path(temp)
        dest=temp/"indirilenler";dest.mkdir()
        profile=temp/"profile"
        if WINDOWS:
            os.environ["LOCALAPPDATA"]=str(temp)
            data=temp/"Kelebek/Veriler"
            data.mkdir(parents=True)
            (data/"ayarlar.json").write_text(json.dumps({"klasor":str(dest)}),encoding="utf8")
            desktop=subprocess.Popen([str(EXE)])
            def stop():
                desktop.terminate();desktop.wait(timeout=10)
            cleanup.callback(stop)
            for _ in range(100):
                if (data/"host.json").exists():break
                time.sleep(.1)
            assert (data/"host.json").is_file()
        else:
            subprocess.run(["defaults","write","tr.kelebek.indir","folder","-string",str(dest)],check=True)
            manifest={"name":"tr.kelebek.indir","description":"Kelebek","type":"stdio","path":str(EXE),"allowed_origins":["chrome-extension://"+ORIGIN+"/"]}
            browser={"chromium":"Chromium","chrome":"Google/Chrome","msedge":"Microsoft Edge"}[channel]
            for base in (pathlib.Path.home()/"Library/Application Support"/browser,profile):
                native_dir=base/"NativeMessagingHosts"
                native_dir.mkdir(parents=True,exist_ok=True)
                (native_dir/"tr.kelebek.indir.json").write_text(json.dumps(manifest))
        threading.Thread(target=server.serve_forever,daemon=True).start()
        with sync_playwright() as pw:
            args=(["--disable-extensions-except="+str(EXT),"--load-extension="+str(EXT)] if channel=="chromium" else ["--enable-unsafe-extension-debugging"])
            context=pw.chromium.launch_persistent_context(str(profile),channel=channel,headless=True,
                ignore_default_args=["--disable-extensions"],args=args)
            if channel!="chromium":
                if not context.browser:
                    print("Çalıştırılamadı: Tarayıcı düzeyinde CDP oturumu yok.")
                    raise SystemExit(77)
                cdp=context.browser.new_browser_cdp_session()
                try:
                    loaded=cdp.send("Extensions.loadUnpacked",{"path":str(EXT)})
                except Exception as exc:
                    if "Method not available" in str(exc) or "wasn't found" in str(exc):
                        print("Çalıştırılamadı: Tarayıcı uzantı yükleme komutunu sunmuyor.")
                        raise SystemExit(77) from exc
                    raise
                assert loaded["id"]==ORIGIN,loaded
            page=context.new_page();page.goto("http://127.0.0.1:"+str(server.server_port))
            page.get_by_role("button",name="Oynat").click()
            session=context.new_cdp_session(page)
            for title in ["🦋 Videoyu İndir","İndir"]:
                x,y=button(session,title)
                print("Düğme",title,x,y,"ekran",page.viewport_size,flush=True)
                page.mouse.click(x,y)
            target=dest/"kelebek-browser-test.mkv"
            for _ in range(240):
                if target.exists():break
                time.sleep(.25)
            assert Server.video and target.read_bytes().startswith(bytes.fromhex("1a45dfa3"))
            context.close()
        server.shutdown()
if __name__=="__main__":main(sys.argv[1] if len(sys.argv)>1 else "chromium")
