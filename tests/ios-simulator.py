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
        retries=0
        ranges=[]
        def do_GET(self):
            if self.path=="/retry.mp4" and not Server.retries:
                Server.retries+=1
                self.send_error(503)
                return
            if self.path=="/corrupt.mp4":
                self.send_response(200)
                self.send_header("Content-Type","video/mp4")
                self.send_header("Content-Length","4096")
                self.end_headers()
                self.wfile.write(bytes(4096))
                return
            start=int(self.headers.get("Range","bytes=0-").split("=")[1].split("-")[0])
            if start:Server.ranges.append(start)
            self.send_response(206 if start else 200)
            self.send_header("ETag",'"fixture"')
            self.send_header("Accept-Ranges","bytes")
            if start:self.send_header("Content-Range",f"bytes {start}-{len(raw)-1}/{len(raw)}")
            self.send_header("Content-Type","video/mp4")
            self.send_header("Content-Length",str(len(raw)-start))
            self.end_headers()
            try:
                for i in range(start,len(raw),8192):
                    self.wfile.write(raw[i:i+8192]);self.wfile.flush()
                    time.sleep(.075 if self.path=="/check.mp4" else .025)
            except (ConnectionResetError,BrokenPipeError):pass
    with ThreadingHTTPServer(("127.0.0.1",0),Server) as srv:
        threading.Thread(target=srv.serve_forever,daemon=True).start()
        fixture=f"http://127.0.0.1:{srv.server_port}/check.mp4"
        sim("launch",uid,app,env=dict(os.environ,SIMCTL_CHILD_KELEBEK_SIM_TEST=fixture))
        root=Path(sim("get_app_container",uid,app,"data"))/"Library/Application Support/Kelebek"
        for _ in range(60):
            if (root/"engine-check").exists():break
            time.sleep(0.25)
        assert (root/"engine-check").read_text()=="OK"
        print("SIMULATOR_EMBEDDED_YTDLP_OK",flush=True)
        background=False
        state=None
        foreground=False
        staged=False
        for tick in range(120):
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
        def check(name,phase):
            url=fixture.replace("check.mp4",name+".mp4")
            sim("terminate",uid,app)
            sim("launch",uid,app,env=dict(os.environ,SIMCTL_CHILD_KELEBEK_SIM_TEST=url))
            for _ in range(90):
                time.sleep(1)
                rows=json.loads((root/"history.json").read_text())
                assert sum(r["source"]==fixture and r["phase"]=="Tamamlandı" for r in rows)==1
                match=[r for r in rows if r["source"]==url]
                if len(match)==1 and match[0]["phase"]==phase and match[0]["note"]!="Durduruluyor…":break
            else:raise AssertionError((name,match))
            row=match[0]
            file=root/(row["id"]+".mp4")
            if phase=="Tamamlandı":assert file.read_bytes()==raw
            else:assert not file.exists()
            print("SIMULATOR_CONTROL_OK",name,phase,row["sample"]["bytes"],row["attempts"],flush=True)
            return row
        paused=check("controls","Duraklatıldı")
        assert paused["sample"]["bytes"]>0
        assert check("controls","Tamamlandı")["id"]==paused["id"]
        print("SIMULATOR_RESUME_OFFSETS",Server.ranges,flush=True)
        check("cancel","İptal edildi")
        check("corrupt","Yarım kaldı")
        assert check("retry","Tamamlandı")["attempts"]==1
        srv.shutdown()
finally:
    sim("shutdown",uid)
    sim("delete",uid)
