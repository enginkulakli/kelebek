"""Disposable simulator. Launch in foreground, put Safari in front during the slow transfer and check durable output."""
import imageio_ffmpeg,json,os,pathlib,subprocess,threading,time
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
from pathlib import Path
def sim(*args,**kw):
    return subprocess.check_output(["xcrun","simctl",*args],text=True,**kw).strip()
runtimes=[r for r in json.loads(sim("list","runtimes","-j"))["runtimes"] if r["isAvailable"] and r["name"].startswith("iOS ")]
runtime=max(runtimes,key=lambda r:tuple(map(int,r["version"].split("."))))
devices=json.loads(sim("list","devices","available","-j"))["devices"][runtime["identifier"]]
device=next(d for d in devices if d["name"].startswith("iPhone"))
uid=sim("create","Kelebek Test",device["deviceTypeIdentifier"],runtime["identifier"])
app="tr.kelebek.indir.mobile"
try:
    sim("boot",uid)
    sim("bootstatus",uid,"-b")
    sim("install",uid,"build/ios/Build/Products/Debug-iphonesimulator/Kelebek.app")
    file=Path("build/check.mp4")
    subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(),"-y","-v","error","-f","lavfi","-i","testsrc2=size=640x360:rate=25","-f","lavfi","-i","anullsrc=r=44100:cl=stereo","-t","12","-c:v","libx264","-pix_fmt","yuv420p","-c:a","aac",file],check=True)
    raw=file.read_bytes()
    class Server(BaseHTTPRequestHandler):
        def do_GET(self):
            self.send_response(200)
            self.send_header("Content-Type","video/mp4")
            self.send_header("Content-Length",str(len(raw)))
            self.end_headers()
            for i in range(0,len(raw),8192):
                self.wfile.write(raw[i:i+8192]);self.wfile.flush();time.sleep(.075)
    with ThreadingHTTPServer(("127.0.0.1",0),Server) as srv:
        threading.Thread(target=srv.serve_forever,daemon=True).start()
        fixture=f"http://127.0.0.1:{srv.server_port}/check.mp4"
        sim("launch",uid,app,env=dict(os.environ,SIMCTL_CHILD_KELEBEK_SIM_TEST=fixture))
        root=Path(sim("get_app_container",uid,app,"data"))/"Library/Application Support/Kelebek"
        background=False
        state=None
        foreground=False\n        staged=False\n        for tick in range(120):
            time.sleep(1)
            if not (root/"history.json").exists():continue
            rows=json.loads((root/"history.json").read_text())
            if len(rows)!=1:continue
            state=rows[0]
            if not background and state['phase']=='İndiriliyor' and 0<state['sample']['bytes']<len(raw):
                sim("io",uid,"screenshot","build/screen-light.png")
                sim("launch",uid,"com.apple.mobilesafari")
                background=True
            if background and state["phase"]=="Doğrulanıyor" and not staged:
                assert (root/(state["id"]+".mp4")).read_bytes()==raw
                staged=tick
                print("SIMULATOR_BACKGROUND_BYTES_OK",len(raw),flush=True)
            if staged and tick-staged>25 and not foreground:
                print("SIMULATOR_VALIDATION_RESUMED_IN_FOREGROUND",flush=True)
                sim("launch",uid,app)
                foreground=True
            if state["phase"] in ["Tamamlandı","Yarım kaldı"]:break
        assert state and state["phase"]=="Tamamlandı" and background,state
        assert (root/(state['id']+'.mp4')).read_bytes()==raw
        print("SIMULATOR_BACKGROUND_FILE_OK",len(raw),"validation_foreground",foreground)
        sim("ui",uid,"appearance","dark")
        sim("launch",uid,app)
        time.sleep(3)
        sim("io",uid,"screenshot","build/screen-dark.png")
        srv.shutdown()
finally:
    sim("shutdown",uid)
    sim("delete",uid)
