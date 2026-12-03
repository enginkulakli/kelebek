"""Windows runner: interrupt the real packaged worker and restart it in another process."""
import importlib.util,json,os,pathlib,subprocess,sys,tempfile,threading,time
from urllib.parse import urlsplit
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
root=pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0,str(root/"windows"))
class Handler(BaseHTTPRequestHandler):
    ranges=[]
    def serve(self,head=False):
        size=4*1024*1024
        header=self.headers.get('Range','')
        start,end=0,size-1
        if header:
            a,b=header[6:].split('-',1);start=int(a);end=min(end,int(b)) if b else end
            Handler.ranges.append((start,end))
        self.send_response(206 if header else 200)
        if header:self.send_header('Content-Range',f'bytes {start}-{end}/{size}')
        self.send_header('Content-Type','video/mp4');self.send_header('Content-Length',str(end-start+1));self.end_headers()
        if not head:
            try:
                for pos in range(start,end+1,16384):
                    self.wfile.write(b'X'*min(16384,end+1-pos));self.wfile.flush();time.sleep(.012)
            except (BrokenPipeError,ConnectionResetError,ConnectionAbortedError):pass
    def do_GET(self):self.serve()
    def do_HEAD(self):self.serve(True)
def main():
    with tempfile.TemporaryDirectory() as tmp, ThreadingHTTPServer(('127.0.0.1',0),Handler) as server:
        threading.Thread(target=server.serve_forever,daemon=True).start()
        os.environ["LOCALAPPDATA"]=tmp
        spec=importlib.util.spec_from_file_location("kelebek",root/"windows/kelebek.py")
        k=importlib.util.module_from_spec(spec);spec.loader.exec_module(k)
        job=k.ticket(dict(url=f"http://127.0.0.1:{server.server_port}/deneme.mp4",format="best",title="Örnek"))
        job.pop("autoContainer",None)  # Earlier persisted transfer with synthetic Range payload.
        job["folder"]=tmp
        exe=root/"dist/Kelebek/Kelebek.exe"
        def start():
            p=subprocess.Popen([str(exe),"--transfer"],stdin=subprocess.PIPE,stdout=subprocess.DEVNULL)
            p.stdin.write(json.dumps(job).encode());p.stdin.close();return p
        owner=k.WorkerLifetime()
        p=start();owner.attach(p)
        end=time.monotonic()+45;work=pathlib.Path(tmp)/(".kelebek-"+job["id"])
        while not any(f.stat().st_size>32768 for f in work.glob("*.part")) and time.monotonic()<end:time.sleep(.05)
        assert p.poll() is None
        owner.close();p.wait(timeout=15)
        assert list(work.glob("*.part"))
        p=start();assert p.wait(timeout=60)==0
        rec=k.DATA/"Sonuclar"/(job["id"]+".json");job["output"]=json.loads(rec.read_text(encoding="utf8"))
        file=k.saved_path(job)
        assert file.read_bytes()==b'X'*(4*1024*1024)
        assert any(start>0 and end==4*1024*1024-1 for start,end in Handler.ranges)
        called=[];k.reveal_file(job,called.append);assert called==[["explorer.exe","/select,"+str(file)]]
        # Drive the real Tk bindings. The Explorer launch is captured instead of opening a shell window.
        job.update(status="Tamamlandı",detail="%100");k.write(k.DATA/"gecmis.json",[job])
        launched=[];events=[]
        def ready(window,tree):
            window.deiconify();tree.master.master.select(tree.master);window.update()
            x,y,width,height=tree.bbox(job["id"],"#0");point=dict(x=x+12,y=y+height//2)
            def click():
                stamp=int(time.monotonic()*1000)%2000000000
                tree.event_generate("<ButtonPress-1>",time=stamp,**point);tree.event_generate("<ButtonRelease-1>",time=stamp+1,**point)
            click();events.append(len(launched))
            def double():
                click();click();window.after(100,window.destroy)
            window.after(850,double)
        k.gui(ready=ready,open_explorer=launched.append)
        assert events==[0] and launched==[["explorer.exe","/select,"+str(file)]],(events,launched)
        k.erase_files(job);assert not file.exists()
        server.shutdown()
if __name__=="__main__":main()
