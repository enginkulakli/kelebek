"""macOS CI: exercise installed MV3 code, actual playback, native messaging and download."""
import http.server
import json
import pathlib
import subprocess
import tempfile
import threading
import time
from playwright.sync_api import sync_playwright

ROOT=pathlib.Path(__file__).resolve().parents[1]
APP=ROOT/"build/root/Kelebek.app"
EXT=APP/"Contents/Resources/extension"
EXE=APP/"Contents/MacOS/Kelebek"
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

def main():
    with tempfile.TemporaryDirectory() as temp,http.server.ThreadingHTTPServer(("127.0.0.1",0),Server) as server:
        temp=pathlib.Path(temp)
        dest=temp/"indirilenler";dest.mkdir()
        subprocess.run(["defaults","write","tr.kelebek.indir","folder","-string",str(dest)],check=True)
        base=pathlib.Path.home()/"Library/Application Support/Chromium/NativeMessagingHosts"
        base.mkdir(parents=True,exist_ok=True)
        manifest={"name":"tr.kelebek.indir","description":"Kelebek","type":"stdio","path":str(EXE),"allowed_origins":["chrome-extension://"+ORIGIN+"/"]}
        (base/"tr.kelebek.indir.json").write_text(json.dumps(manifest))
        profile=temp/"profile"
        native_dir=profile/"NativeMessagingHosts"
        native_dir.mkdir(parents=True)
        (native_dir/"tr.kelebek.indir.json").write_text(json.dumps(manifest))
        threading.Thread(target=server.serve_forever,daemon=True).start()
        with sync_playwright() as pw:
            context=pw.chromium.launch_persistent_context(str(temp/"profile"),channel="chromium",headless=True,
                args=["--disable-extensions-except="+str(EXT),"--load-extension="+str(EXT)])
            worker=context.service_workers[0] if context.service_workers else context.wait_for_event("serviceworker")
            reply=worker.evaluate("""async () => {
                try {return await chrome.runtime.sendNativeMessage('tr.kelebek.indir',{action:'probe',url:'https://example.org/a.mp4'})}
                catch(e){return {error:String(e),id:chrome.runtime.id}}
            }""")
            assert reply.get("formats"),reply
            page=context.new_page();page.goto("http://127.0.0.1:"+str(server.server_port))
            page.get_by_role("button",name="Oynat").click()
            session=context.new_cdp_session(page)
            for title in ["🦋 Videoyu İndir","İndir"]:
                x,y=button(session,title)
                print("Düğme",title,x,y,"ekran",page.viewport_size,flush=True)
                page.mouse.click(x,y)
            target=dest/"kelebek-browser-test.webm"
            for _ in range(240):
                if target.exists():break
                time.sleep(.25)
            assert Server.video and target.read_bytes()==Server.video
            context.close()
        server.shutdown()
if __name__=="__main__":main()
