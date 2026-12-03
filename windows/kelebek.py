"""Kelebek · Windows arayüzü ve Chrome Native Messaging sunucusu."""
import ctypes
import json
import os
from pathlib import Path
import queue
import re
import shutil
import struct
import subprocess
import sys
import threading
import time
import hashlib
from urllib.request import Request, urlopen
import uuid
from urllib.parse import urlsplit

from yt_dlp import YoutubeDL
import keltrace

ROOT = Path(getattr(sys, "_MEIPASS", Path(__file__).resolve().parents[1]))
DATA = Path(os.environ.get("LOCALAPPDATA", Path.home())) / "Kelebek" / "Veriler"
def trace_root():return DATA/"Tanilama"

INBOX = DATA / "Gelen"
ORIGIN = "chrome-extension://" + (ROOT / "extension-id.txt").read_text().strip() + "/"
HOST = "tr.kelebek.indir"

def write(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix("." + uuid.uuid4().hex + ".tmp")
    tmp.write_text(json.dumps(data, ensure_ascii=False), encoding="utf8")
    os.replace(tmp, path)

def url(value):
    parsed = urlsplit(value)
    if parsed.scheme not in ("http","https") or not parsed.hostname or parsed.username or len(value)>16384:
        raise ValueError("Geçerli bir HTTP veya HTTPS bağlantısı girin.")
    return value

def diagnostic(exc):
    detail=re.sub(r'https?://[^\s"\'<>]+','[adres]',str(exc))
    detail=re.sub(r'(?im)^.*(?:authorization|cookie|set-cookie)\s*[:=].*$', '[gizli başlık]', detail)
    detail=re.sub(r"""[?&][^\s"'<>]+""", '[parametre]', detail)
    try:
        DATA.mkdir(parents=True,exist_ok=True)
        with (DATA/"kelebek.log").open("a",encoding="utf8") as f:
            f.write(time.strftime("%Y-%m-%d %H:%M:%S")+" "+type(exc).__name__+" "+keltrace.reason(exc)+"\n")
    except OSError:pass
    if type(exc) is ValueError:return str(exc)
    s=detail.lower()
    for phrases, message in [
        (("drm protected","drm-protected"),"Video DRM ile korunuyor."),
        (("http error 404","404: not found"),"Medya sunucusu kaynağı bulamadı (HTTP 404)."),
        (("not a bot",),"Site otomatik erişim doğrulaması istiyor."),
        (("sign in","login","cookies","private video","403"),"Site erişimi reddetti veya oturum istiyor."),
        (("javascript runtime","challenge solving"),"YouTube JavaScript doğrulaması tamamlanamadı."),
        (("timed out","network","connection"),"Ağ bağlantısı kurulamadı veya süre doldu."),
        (("unsupported url",),"Bu video bağlantısı desteklenmiyor."),

        (("requested format is not available","no video formats","no formats found"),"Seçilen format artık kullanılamıyor.")]:
        if any(p in s for p in phrases):return message
    return "Video işlemi başarısız oldu. Ayrıntılar kelebek.log dosyasında."

def ffmpeg():
    bundled=ROOT/"media"/"ffmpeg.exe"
    return str(bundled) if bundled.is_file() else shutil.which("ffmpeg")

def opts():
    return dict(quiet=True,noplaylist=True,socket_timeout=20,cachedir=False,logtostderr=True,
                ffmpeg_location=ffmpeg(),concurrent_fragment_downloads=4,js_runtimes={"deno":{"path":str(ROOT/"media"/"deno.exe")}} if (ROOT/"media"/"deno.exe").exists() else {"deno":{}})

def probe(value, allow_list=False, operation=None, initial=()):
    trace=keltrace.Trace(trace_root(),operation,value,initial)
    return trace.run('probe',lambda:probe_source(value,allow_list,trace))

def watch_http(ydl,trace):
    if trace.enabled:
        original=ydl.urlopen
        ydl.urlopen=lambda request:keltrace.observe_request(original,trace,request)

def probe_source(value,allow_list,trace):
    with YoutubeDL(opts()) as ydl:
        watch_http(ydl,trace)
        info = trace.run('yt-dlp',lambda:ydl.extract_info(url(value), download=False))
        trace.add('probe','seen',extractor=info.get('extractor_key','other'))
    if "entries" in info:
        sources=[]
        for entry in info["entries"] or []:
            if not entry or entry.get("has_drm"):continue
            page=entry.get("webpage_url")
            standalone=not entry.get("requested_formats") and entry.get("acodec")!="none" and entry.get("vcodec")!="none"
            candidate=page if page and page!=value else entry.get("url") if standalone else None
            if not candidate or candidate==value or candidate in sources:continue
            try:sources.append(url(candidate))
            except ValueError:continue
            if len(sources)==8:break
        if allow_list and sources:return dict(sources=sources)
        raise ValueError("Sayfa bir medya listesi döndürdü. Tarayıcıdaki oynatıcıdan bir kaynak seçin.")
    rows = [r for r in info.get("formats",[]) if not r.get("has_drm")]
    audio = next((r["format_id"] for r in reversed(rows) if r.get("vcodec")=="none" and r.get("acodec")!="none"),None)
    formats=[]
    seen=set()
    labels={4320:" (8K)",2160:" (4K)",1440:" (2K)",1080:" (Full HD)",720:" (HD)",480:"",360:"",240:""}
    for row in reversed(rows):
        if row.get("vcodec")=="none":
            continue
        fid=str(row["format_id"])
        if audio and row.get("acodec")=="none":
            if not ffmpeg():
                continue
            fid += "+" + audio
        if re.fullmatch(r"[A-Za-z0-9_.-]+(?:\+[A-Za-z0-9_.-]+)?",fid):
            if not formats:formats.append(dict(id=fid,label="Otomatik (En iyi kalite)"))
            height=row.get("height")
            if height in labels and height not in seen:
                seen.add(height)
                formats.append(dict(id=fid,label=f"{height}p{labels[height]}"))
    if info.get("has_drm"):raise ValueError("Video DRM ile korunuyor.")
    if not formats:raise ValueError("Kaynak indirilebilir bir video formatı sunmadı.")
    return dict(title=info.get("title") or "Video", formats=formats)

def ticket(msg):
    value=url(msg["url"])
    fid=msg["format"]
    if not re.fullmatch(r"[A-Za-z0-9_.-]{1,100}(?:\+[A-Za-z0-9_.-]{1,100})?",fid):
        raise ValueError("Geçersiz format.")
    return dict(autoContainer=True,id=uuid.uuid4().hex,url=value,format=fid,title=str(msg.get("title") or "Video")[:160],
                quality=str(msg.get("quality") or fid)[:160],status="Sırada",detail="")

def read_jobs():
    p=DATA/"gecmis.json"
    return json.loads(p.read_text(encoding="utf8")) if p.exists() else []

def find_job(key):
    return next((j for j in read_jobs() if j["id"]==key),None)

def handle(msg):
    action=msg.get('action')
    if action=='trace-state':
        key=keltrace.session(trace_root())
        return dict(enabled=bool(key),session=hashlib.sha256(key.encode()).hexdigest()[:20] if key else '')
    trace=keltrace.Trace(trace_root(),msg.get('jobId'),msg.get('url',''),msg.get('events',[]))
    if action=='trace-open' and trace.enabled:
        write(trace_root()/'report-request',trace.op)
        return dict(ok=True)
    if action=='trace':
        trace.flush();return dict(ok=True)
    if action=='enqueue':
        trace.add('queue','sent')
        try:r=handle_request(msg)
        except Exception as e:
            trace.add('queue','fail',reason=keltrace.reason(e));raise
        else:
            trace.add('queue','accepted' if r.get('ok') else 'fail');return r
        finally:trace.flush()
    return handle_request(msg)

def handle_request(msg):
    if msg.get("action")=="status":
        result=find_job(uuid.UUID(msg["jobId"]).hex)
        return dict(jobId=result["id"],status=result["status"],detail=result["detail"]) if result else dict(error="Görev listede bulunmuyor.")
    if msg.get("action")=="probe":
        return probe(msg["url"],allow_list=True,operation=msg.get("jobId"),initial=msg.get("events",[]))
    if msg.get("action")!="enqueue":
        raise ValueError("Bilinmeyen işlem.")
    job=ticket(msg)
    if msg.get("jobId"):job["id"]=uuid.UUID(msg["jobId"]).hex
    job["deadline"]=time.time()+7
    existing=find_job(job["id"])
    if existing:return dict(ok=True,jobId=job["id"],status=existing["status"])
    write(INBOX/(job["id"]+".json"),job)
    subprocess.Popen([sys.executable],stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,
                     creationflags=subprocess.CREATE_NO_WINDOW)
    for _ in range(70):
        accepted=find_job(job["id"])
        if accepted:return dict(ok=True,jobId=job["id"],status=accepted["status"])
        time.sleep(.1)
    return dict(error="Kelebek kuyruğu görevi onaylamadı. Açık uygulamayı kontrol edin.")

def native():
    length=sys.stdin.buffer.read(4)
    if len(length)!=4:
        return
    size=struct.unpack("<I",length)[0]
    if not 0<size<=65536:
        return
    try:
        reply=handle(json.loads(sys.stdin.buffer.read(size)))
    except ValueError as e:
        reply=dict(error=diagnostic(e),reason=keltrace.reason(e),protected=" DRM " in str(e))
    except Exception as e:
        message=diagnostic(e);reply=dict(error=message,reason=keltrace.reason(e),protected=" DRM " in message)
    data=json.dumps(reply).encode()
    sys.stdout.buffer.write(struct.pack("<I",len(data))+data)
    sys.stdout.buffer.flush()

def register():
    import winreg
    manifest=DATA/"host.json"
    write(manifest,dict(name=HOST,description="Kelebek",path=sys.executable,type="stdio",allowed_origins=[ORIGIN]))
    firefox=DATA/"firefox-host.json"
    write(firefox,dict(name=HOST,description="Kelebek",path=sys.executable,type="stdio",allowed_extensions=["kelebek@kelebek.local"]))
    for browser,file in [(r"Google\Chrome",manifest),(r"Microsoft\Edge",manifest),(r"Mozilla",firefox)]:
        with winreg.CreateKey(winreg.HKEY_CURRENT_USER,"Software\\"+browser+"\\NativeMessagingHosts\\"+HOST) as key:
            winreg.SetValueEx(key,"",0,winreg.REG_SZ,str(file))

def jobdir(job, create=False):
    directory=Path(job["folder"])/(".kelebek-"+uuid.UUID(job["id"]).hex)
    marker=directory/".sahip"
    if not directory.exists():
        if not create:return None
        directory.mkdir(parents=True)
        marker.write_text(job["id"])
    if directory.is_symlink() or getattr(directory,"is_junction",lambda:False)() or marker.read_text()!=job["id"]:
        raise ValueError("Kısmi dosya klasörü doğrulanamadı.")
    return directory

def identity(path):
    st=path.stat()
    return dict(path=str(path),inode=st.st_ino,device=st.st_dev,created=st.st_ctime_ns)

def saved_path(job):
    record=job.get("output")
    if not record:raise ValueError("Bu eski kayıtta dosya yolu saklanmamış.")
    path=Path(record["path"])
    if not path.is_file() or identity(path)!=record:raise ValueError("Dosya taşınmış, silinmiş veya değiştirilmiş.")
    return path

def reveal_file(job, launch=subprocess.Popen, folder=None):
    if job.get("output"):
        file=saved_path(job)
    else:
        base=Path(folder or Path.home()/"Downloads")
        directory=base/Path(job.get("folder") or ".")
        stem=re.sub(r'[<>:"/\\|?*%\x00-\x1f]',"_",job["title"]).strip(". ")[:90] or "Video"
        media={".mp4",".webm",".mkv",".mov",".m4v",".ts"}
        legacy=stem+"-"+uuid.UUID(job["id"]).hex[:8]
        try:
            matches=[p for p in directory.iterdir() if p.is_file() and not p.is_symlink()
                     and p.suffix.lower() in media and (p.name==stem or p.stem in (stem,legacy))]
        except OSError:matches=[]
        if len(matches)!=1:
            raise ValueError("Dosya kayıtlı klasörde bulunamadı veya birden fazla aday var. Dosyayı elle seçin.")
        file=matches[0].absolute()
    launch(["explorer.exe","/select,"+str(file)])

class WorkerLifetime:
    """Close the Windows job handle on parent exit, including an unexpected GUI exit."""
    def __init__(self):
        from ctypes import wintypes as wt
        class Basic(ctypes.Structure):
            _fields_=[("process_time",ctypes.c_int64),("job_time",ctypes.c_int64),("flags",wt.DWORD),
                      ("min_ws",ctypes.c_size_t),("max_ws",ctypes.c_size_t),("processes",wt.DWORD),
                      ("affinity",ctypes.c_size_t),("priority",wt.DWORD),("schedule",wt.DWORD)]
        class Extended(ctypes.Structure):
            _fields_=[("basic",Basic),("io",ctypes.c_uint64*6),("process_mem",ctypes.c_size_t),
                      ("job_mem",ctypes.c_size_t),("peak_process",ctypes.c_size_t),("peak_job",ctypes.c_size_t)]
        self.api=ctypes.WinDLL("kernel32",use_last_error=True)
        self.api.CreateJobObjectW.restype=wt.HANDLE
        self.api.SetInformationJobObject.argtypes=[wt.HANDLE,ctypes.c_int,ctypes.c_void_p,wt.DWORD]
        self.api.AssignProcessToJobObject.argtypes=[wt.HANDLE,wt.HANDLE]
        self.api.CloseHandle.argtypes=[wt.HANDLE]
        self.handle=self.api.CreateJobObjectW(None,None)
        if not self.handle:raise ctypes.WinError(ctypes.get_last_error())
        limits=Extended();limits.basic.flags=0x2000  # JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
        if not self.api.SetInformationJobObject(self.handle,9,ctypes.byref(limits),ctypes.sizeof(limits)):
            self.close();raise OSError("İndirme işlemi denetlenemedi.")
    def attach(self,process):
        if not self.api.AssignProcessToJobObject(self.handle,int(process._handle)):
            raise ctypes.WinError(ctypes.get_last_error())
    def close(self):
        if self.handle:self.api.CloseHandle(self.handle);self.handle=None

class JobLock:
    def __init__(self,job):
        self.name="Local\\KelebekIndirme-"+uuid.UUID(job["id"]).hex
    def __enter__(self):
        api=ctypes.WinDLL("kernel32",use_last_error=True)
        api.CreateMutexW.restype=ctypes.c_void_p
        api.CloseHandle.argtypes=[ctypes.c_void_p]
        self.api=api
        self.handle=api.CreateMutexW(None,False,self.name)
        if not self.handle:raise OSError("İndirme kilidi alınamadı.")
        if ctypes.get_last_error()==183:
            api.CloseHandle(self.handle);raise ValueError("Önceki indirme işlemi hâlâ çalışıyor.")
    def __exit__(self,*_):
        self.api.CloseHandle(self.handle)

def clean_work(directory):
    for p in directory.iterdir():
        if p.is_symlink() or not p.is_file() or (p.name!=".sahip" and not p.name.startswith("video.")):
            raise ValueError("Çalışma klasöründe tanınmayan dosya var.")
    shutil.rmtree(directory)

def erase_files(job):
    with JobLock(job):erase_locked(job)

def erase_locked(job):
    if job.get("output") and Path(job["output"]["path"]).exists():
        saved_path(job).unlink()
    if job.get("folder"):
        directory=jobdir(job)
        if directory:clean_work(directory)

def check_resume(ydl, job, directory):
    partials=list(directory.glob("*.part"))
    if not partials or list(directory.glob("*.ytdl")):return
    info=ydl.extract_info(url(job["url"]),download=False)
    formats=info.get("requested_formats") or [info]
    for part in partials:
        length=part.stat().st_size
        if not length:continue
        candidates=[f for f in formats if len(formats)==1 or ".f"+str(f.get("format_id"))+"." in part.name]
        msg="Kaynak devam isteğini doğrulamadı. Kısmi dosya korundu. Yeniden Başlat seçeneğini kullanın."
        if len(candidates)!=1:raise ValueError(msg)
        f=candidates[0];begin=max(0,length-4096)
        if not str(f.get("url","")).startswith(("http://","https://")):raise ValueError(msg)
        headers=dict(f.get("http_headers") or {});headers["Range"]=f"bytes={begin}-{length-1}"
        try:
            with urlopen(Request(f["url"],headers=headers),timeout=20) as r, part.open("rb") as local:
                local.seek(begin)
                if r.status!=206 or not r.headers.get("Content-Range","").startswith(f"bytes {begin}-{length-1}/") or r.read(length-begin)!=local.read():raise ValueError(msg)
        except Exception as exc:raise ValueError(msg) from exc

def transfer_worker(job):
    trace=keltrace.Trace(trace_root(),job["id"],job["url"])
    return trace.run("download",lambda:perform_transfer(job,trace))

def perform_transfer(job,trace):
    def emit(**value):
        print(json.dumps(value),flush=True)
    def progress(d):
        total=d.get("total_bytes") or d.get("total_bytes_estimate") or 0
        done=d.get("downloaded_bytes") or 0
        value=f"%{done*100/total:.0f}" if total else f"{done/1e6:.1f} MB"
        if d.get("speed"):value+=f" · {d['speed']/1000:.0f} KB/sn"
        if d.get("eta") is not None:value+=f" · {d['eta']} sn"
        emit(progress=value)
    directory=jobdir(job,True)
    options=dict(opts(),format=job["format"],paths={"home":str(directory)},outtmpl="video.%(ext)s",
                 continuedl=True,progress_hooks=[progress],windowsfilenames=True)
    with YoutubeDL(options) as ydl:
        watch_http(ydl,trace)
        check_resume(ydl,job,directory)
        if trace.run("yt-dlp",lambda:ydl.download([url(job["url"])])):raise ValueError("İndirme motoru dosyayı tamamlayamadı.")
    products=[p for p in directory.glob("video.*") if p.stem=="video" and p.suffix not in (".part",".ytdl")]
    if len(products)!=1:raise ValueError("Tamamlanan dosya belirlenemedi.")
    if job.get("autoContainer"):
        source=products[0]
        for container in ("mkv","mp4"):
            if source.suffix=="."+container:break
            output=directory/("video.kelebek."+container)
            trace.add("ffmpeg","start");started=time.monotonic()
            result=subprocess.run([ffmpeg(),"-nostdin","-v","error","-y","-i",str(source),"-map","0:v","-map","0:a?","-c","copy",str(output)],capture_output=True)
            trace.add("ffmpeg","ok" if result.returncode==0 else "fail",exit=result.returncode,durationMs=int(1000*(time.monotonic()-started)))
            if result.returncode==0:
                products=[output]
                break
            diagnostic(RuntimeError(result.stderr.decode(errors="replace")))
            output.unlink(missing_ok=True)
        else:raise ValueError("Kaynak MKV veya MP4 içine kayıpsız aktarılamadı.")
    stem=re.sub(r'[<>:"/\\|?*%\x00-\x1f]',"_",job["title"]).strip(". ")[:90] or "Video"
    if stem.split(".")[0].upper() in {"CON","PRN","AUX","NUL",*(f"COM{i}" for i in range(1,10)),*(f"LPT{i}" for i in range(1,10))}:stem="_"+stem
    for n in range(10000):
        dest=Path(job["folder"])/(stem+(" ("+str(n)+")" if n else "")+products[0].suffix)
        try:products[0].rename(dest);break
        except FileExistsError:continue
    else:raise ValueError("Kullanılabilir dosya adı bulunamadı.")
    output=identity(dest)
    write(DATA/"Sonuclar"/(job["id"]+".json"),output)
    clean_work(directory)
    emit(output=output)

def gui(ready=None,open_explorer=subprocess.Popen):
    import tkinter as tk
    from tkinter import ttk, filedialog, messagebox
    handle_mutex=ctypes.windll.kernel32.CreateMutexW(None,False,"Local\\KelebekDesktop01")
    if not handle_mutex or ctypes.windll.kernel32.GetLastError()==183:
        return
    workers=WorkerLifetime()
    window=tk.Tk()
    window.title("Kelebek")
    window.geometry("760x480")
    window.iconphoto(True,tk.PhotoImage(file=str(ROOT/"extension/icon.png")))
    try:register()
    except OSError as e:diagnostic(e)
    INBOX.mkdir(parents=True,exist_ok=True)
    history=DATA/"gecmis.json"
    history_issue=False
    try:jobs=read_jobs()
    except (OSError,ValueError) as e:
        diagnostic(e);jobs=[];history_issue=True
    for job in jobs:
        if job["status"] in ("İndiriliyor","Durduruluyor","Hazırlanıyor"):
            job.update(status="Yarım Kaldı",detail="Kısmi veri korundu.")
        receipt=DATA/"Sonuclar"/(job["id"]+".json")
        if receipt.is_file():
            job.update(output=json.loads(receipt.read_text(encoding="utf8")),status="Tamamlandı",detail="%100")
    events=queue.Queue()
    settings=DATA/"ayarlar.json"
    prefs=json.loads(settings.read_text(encoding="utf8")) if settings.exists() else {}
    folder=tk.StringVar(value=prefs.get("klasor",str(Path.home()/"Downloads")))
    text=tk.StringVar(); status=tk.StringVar(value="İndirme geçmişi okunamadı. Mevcut kayıt dosyası korundu." if history_issue else ""); labels=[]; active={}; deletion={}; closing=False
    version=(ROOT/"version.txt").read_text().strip() if (ROOT/"version.txt").exists() else "Geliştirme"
    ttk.Label(window,text="Kelebek v"+version if version!="Geliştirme" else "Kelebek · Geliştirme").pack(side="bottom",anchor="w",padx=14,pady=6)
    ttk.Style(window).configure("Kelebek.TNotebook",tabposition="wn")
    tabs=ttk.Notebook(window,style="Kelebek.TNotebook");tabs.pack(fill="both",expand=True)
    form=ttk.Frame(tabs,padding=20); listing=ttk.Frame(tabs,padding=12); config=ttk.Frame(tabs,padding=16)
    completed=ttk.Frame(tabs,padding=12)
    for panel,title in [(listing,"İndirmeler"),(completed,"Tamamlananlar"),(form,"Bağlantıdan İndir"),(config,"Ayarlar")]:
        tabs.add(panel,text=title)
    canvas=tk.Canvas(config,highlightthickness=0)
    scrollbar=ttk.Scrollbar(config,orient="vertical",command=canvas.yview)
    scrollbar.pack(side="right",fill="y");canvas.pack(fill="both",expand=True)
    canvas.configure(yscrollcommand=scrollbar.set)
    config=ttk.Frame(canvas)
    content=canvas.create_window((0,0),window=config,anchor="nw")
    config.bind("<Configure>",lambda _:canvas.configure(scrollregion=canvas.bbox("all")))
    canvas.bind("<Configure>",lambda e:canvas.itemconfigure(content,width=e.width))
    window.bind("<MouseWheel>",lambda e:canvas.yview_scroll(-int(e.delta/120),"units") if tabs.select()==str(canvas.master) else None,add="+")
    ttk.Label(form,text="Video bağlantısı").pack(anchor="w")
    ttk.Entry(form,textvariable=text).pack(fill="x",pady=6)
    name=tk.StringVar()
    attempt=[uuid.uuid4().hex]
    def inspect():
        attempt[0]=op=uuid.uuid4().hex
        value=text.get().strip()
        status.set("Kaliteler aranıyor…")
        def worker():
            try: events.put(("formats",value,probe(value,operation=op,initial=[dict(stage="discovery",result="seen",browser="Desktop",url=value)])))
            except Exception as e: events.put(("warning",value,diagnostic(e)))
        threading.Thread(target=worker,daemon=True).start()
    ttk.Button(form,text="Kaliteleri getir",command=inspect).pack(anchor="w")
    ttk.Label(form,text="Dosya adı").pack(anchor="w",pady=5)
    ttk.Entry(form,textvariable=name).pack(fill="x")
    quality=ttk.Combobox(form,state="readonly");quality.pack(fill="x",pady=10)
    def invalidate(*_):
        labels.clear();quality.set("");quality["values"]=()
    text.trace_add("write",invalidate)
    def enqueue():
        if history_issue or quality.current()<0:return
        fmt=labels[quality.current()]
        job=ticket(dict(url=text.get().strip(),format=fmt["id"],quality=fmt["label"],title=name.get()))
        job["id"]=attempt[0];attempt[0]=uuid.uuid4().hex
        write(INBOX/(job["id"]+".json"),job);tabs.select(listing)
    ttk.Button(form,text="İndirmeyi başlat",command=enqueue).pack(anchor="w")
    ttk.Label(form,textvariable=status).pack(anchor="w")
    views={}
    for panel in (listing,completed):
        tree=ttk.Treeview(panel,columns=("quality","state","progress"))
        for key,title in [("#0","Dosya"),("quality","Kalite"),("state","Durum"),("progress","Boyut / tarih" if panel is completed else "İlerleme")]:
            tree.heading(key,text=title);tree.column(key,width=150)
        tree.pack(fill="both",expand=True)
        views[panel]=tree
    def current_tree():
        return views[completed if tabs.select()==str(completed) else listing]
    def picked():
        tree=current_tree()
        selection=tree.selection()
        return next((j for j in jobs if j["id"] in selection),None)
    def stop(job):
        p=active.get(job["id"])
        if p and p.poll() is None:
            job["status"]="Durduruluyor";write(history,jobs)
            subprocess.run(["taskkill","/PID",str(p.pid),"/T","/F"],capture_output=True,creationflags=subprocess.CREATE_NO_WINDOW)
    def pause():
        if (j:=picked()):stop(j)
    def resume(fresh=False):
        j=picked()
        if not j or j["id"] in active:return
        try:
            if fresh:erase_files(j)
            j.update(status="Sırada",detail="");write(history,jobs)
        except (OSError,ValueError):messagebox.showerror("Kelebek","Kısmi dosya temizlenemedi.")
    def remove(j,files):
        if j["id"] in active:
            deletion[j["id"]]=files;stop(j);return
        try:
            if files:erase_files(j)
            write(history,[x for x in jobs if x["id"]!=j["id"]])
            jobs.remove(j)
            for tree in views.values():
                if tree.exists(j["id"]):tree.delete(j["id"])
            (DATA/"Sonuclar"/(j["id"]+".json")).unlink(missing_ok=True)
        except (OSError,ValueError):messagebox.showerror("Kelebek","Dosya konumu doğrulanamadı veya silinemedi.")
    def delete():
        j=picked()
        if not j:return
        dialog=tk.Toplevel(window);dialog.title("İndirmeyi sil");dialog.transient(window);dialog.grab_set()
        ttk.Label(dialog,text=j["title"]).pack(padx=16,pady=10)
        def decision(files):
            dialog.destroy();remove(j,files)
        ttk.Button(dialog,text="Listeden Kaldır",command=lambda:decision(False)).pack(fill="x")
        if j["status"]=="Tamamlandı" and not j.get("output"):
            def locate():
                file=filedialog.askopenfilename(title="Bu kayda ait dosyayı seçin",parent=dialog)
                if file:
                    j["output"]=identity(Path(file));write(history,jobs);dialog.destroy();delete()
            ttk.Button(dialog,text="Eski kayda ait dosyayı seç",command=locate).pack(fill="x")
        else:
            if j.get("output"):ttk.Label(dialog,text=j["output"]["path"]).pack()
            ttk.Button(dialog,text="Dosyayla Birlikte Sil",command=lambda:decision(True)).pack(fill="x")
        ttk.Button(dialog,text="Vazgeç",command=dialog.destroy).pack(fill="x")
    def reveal(event=None):
        j=picked()
        if event is not None and (not j or event.widget.identify_row(event.y)!=j["id"]):return
        if j and j["status"]=="Tamamlandı":
            try:reveal_file(j,open_explorer,folder.get())
            except (OSError,ValueError) as exc:messagebox.showwarning("Kelebek",str(exc) if isinstance(exc,ValueError) else "Dosya konumu açılamadı.")
    actions=[]
    for panel,tree in views.items():
        tree.bind("<Double-1>",reveal)
        bar=ttk.Frame(panel);bar.pack(fill="x")
        for title,cmd,states in [
            ("Duraklat",pause,["Hazırlanıyor","İndiriliyor"]),("Devam Ettir",resume,["Duraklatıldı","Yarım Kaldı","Hata"]),
            ("Yeniden Başlat",lambda:resume(True),["Yarım Kaldı"]),("Dosya Gezgini’nde Göster",reveal,["Tamamlandı"]),
            ("Sil",delete,["Sırada","Hazırlanıyor","İndiriliyor","Tamamlandı","Duraklatıldı","Yarım Kaldı","Hata"])]:
            actions.append((ttk.Button(bar,text=title,command=cmd),states))
    def buttons(*_):
        j=picked()
        for btn,states in actions:
            if j and j["status"] in states:btn.pack(side="left")
            else:btn.pack_forget()
    for tree in views.values():tree.bind("<<TreeviewSelect>>",buttons)
    tabs.bind("<<NotebookTabChanged>>",buttons)
    notify=tk.BooleanVar(value=prefs.get("notify",True))
    sound=tk.StringVar(value=prefs.get("sound","Sistem sesi"))
    start_sound=tk.StringVar(value=prefs.get("startSound","Kanat"))
    volume=tk.DoubleVar(value=prefs.get("volume",.8))
    def save_notifications(*_):
        prefs.update(notify=notify.get(),sound=sound.get(),startSound=start_sound.get(),volume=volume.get())
        write(settings,prefs)
    def play(choice=None):
        import winsound, wave, io, struct
        choice=choice or sound.get()
        if choice=="Sessiz" or volume.get()<=0:return
        names={"Kanat":"kanat","Rüzgâr":"ruzgar","Çan":"zil","Kelebek sesi":"kelebek"}
        path=ROOT/"media"/(names.get(choice,"zil")+".wav")
        if choice=="Sistem sesi":
            system=Path(os.environ.get("WINDIR","C:/Windows"))/"Media/Windows Notify System Generic.wav"
            if system.is_file():path=system
        level=volume.get()
        def playback():
            try:
                with wave.open(str(path),"rb") as src:
                    params=src.getparams()
                    if params.sampwidth!=2:return
                    raw=src.readframes(params.nframes)
                data=io.BytesIO()
                with wave.open(data,"wb") as out:
                    out.setparams(params)
                    out.writeframes(b"".join(struct.pack("<h",round(n*level)) for n, in struct.iter_unpack("<h",raw)))
                winsound.PlaySound(data.getvalue(),winsound.SND_MEMORY)
            except (OSError,RuntimeError,wave.Error) as exc:diagnostic(exc)
        threading.Thread(target=playback,daemon=True).start()
    def complete(title):
        if notify.get():
            script="""[Windows.UI.Notifications.ToastNotificationManager,Windows.UI.Notifications,ContentType=WindowsRuntime] > $null
[Windows.Data.Xml.Dom.XmlDocument,Windows.Data.Xml.Dom.XmlDocument,ContentType=WindowsRuntime] > $null
$d=New-Object Windows.Data.Xml.Dom.XmlDocument
$d.LoadXml('<toast><visual><binding template="ToastGeneric"><text>Kelebek</text><text>İndirme tamamlandı</text><text/></binding></visual><audio silent="true"/></toast>')
$d.GetElementsByTagName('text').Item(2).InnerText=$env:KELEBEK_TITLE
$n=[Windows.UI.Notifications.ToastNotification]::new($d)
[Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier('tr.kelebek.indir').Show($n)"""
            subprocess.Popen(["powershell.exe","-NoProfile","-NonInteractive","-Command",script],env=dict(os.environ,KELEBEK_TITLE=title),creationflags=subprocess.CREATE_NO_WINDOW)
        play()
    ttk.Label(config,text="İndirme Bildirimleri").pack(anchor="w")
    ttk.Checkbutton(config,text="İndirme tamamlandığında bildirim göster",variable=notify,command=save_notifications).pack(anchor="w")
    ttk.Label(config,text="Başlangıç sesi").pack(anchor="w")
    ttk.Combobox(config,state="readonly",textvariable=start_sound,values=("Kanat","Rüzgâr","Sessiz")).pack(anchor="w")
    ttk.Button(config,text="Başlangıcı dinle",command=lambda:play(start_sound.get())).pack(anchor="w")
    start_sound.trace_add("write",save_notifications)
    ttk.Label(config,text="Ses seviyesi").pack(anchor="w")
    ttk.Scale(config,variable=volume,from_=0,to=1,command=save_notifications).pack(anchor="w")
    ttk.Label(config,text="Tamamlanma sesi").pack(anchor="w")
    ttk.Combobox(config,state="readonly",textvariable=sound,values=("Sistem sesi","Kelebek sesi","Çan","Sessiz")).pack(anchor="w")
    sound.trace_add("write",save_notifications)
    ttk.Button(config,text="Ses önizleme",command=play).pack(anchor="w")
    def choose():
        dest=filedialog.askdirectory()
        if dest:folder.set(dest);prefs.update(klasor=dest);write(settings,prefs)
    ttk.Label(config,textvariable=folder).pack(anchor="w")
    ttk.Button(config,text="İndirme klasörünü seç",command=choose).pack(anchor="w")
    ttk.Button(config,text="Chrome eklenti klasörünü aç",command=lambda:os.startfile(ROOT/"extension")).pack(anchor="w")
    def export_report(op):
        target=filedialog.asksaveasfilename(parent=window,title="Tanılama Raporu Oluştur",defaultextension=".zip",initialfile="Kelebek-Tanilama-"+op[:8]+".zip")
        if not target:return
        try:keltrace.report(trace_root(),op,target,ffmpeg())
        except Exception:messagebox.showerror("Kelebek","Bu işlem için kayıt yok veya ZIP yazılamadı.")
        else:messagebox.showinfo("Kelebek","ZIP kaydedildi. Paylaşmadan önce içeriğini inceleyebilirsiniz.")
    ttk.Label(config,text="Gelişmiş → Hata Ayıklama").pack(anchor="w")
    trace_on=tk.BooleanVar(value=bool(keltrace.session(trace_root())))
    def toggle_trace():
        try:keltrace.toggle(trace_root(),trace_on.get())
        except OSError:
            trace_on.set(bool(keltrace.session(trace_root())));messagebox.showerror("Kelebek","Tercih kaydedilemedi.")
    ttk.Checkbutton(config,text="Ayrıntılı log kaydı",variable=trace_on,command=toggle_trace).pack(anchor="w")
    def inspect_log():
        dialog=tk.Toplevel(window);dialog.title("Son tanılama kayıtları")
        ops=keltrace.list_ops(trace_root())
        if not ops:ttk.Label(dialog,text="Henüz kayıt yok.").pack();return
        menu=ttk.Combobox(dialog,state="readonly",width=64,values=[r["label"]+" · "+r["id"][:8] for r in ops])
        menu.pack();menu.current(0)
        details=tk.Text(dialog,height=14,width=78);details.pack()
        def show(*_):
            details.configure(state="normal");details.delete("1.0","end")
            for e in keltrace.read(trace_root(),ops[menu.current()]["id"])[-100:]:
                details.insert("end"," · ".join(str(e[k]) for k in ("time","stage","result","reason","source") if k in e)+"\n")
            details.configure(state="disabled")
        menu.bind("<<ComboboxSelected>>",show);show()
        ttk.Button(dialog,text="Tanılama Raporu Oluştur",command=lambda:export_report(ops[menu.current()]["id"])).pack()
    ttk.Button(config,text="Son kayıtları görüntüle / Tanılama Raporu Oluştur",command=inspect_log).pack(anchor="w")
    ttk.Button(config,text="Eski logları temizle",command=lambda:keltrace.dispatch(trace_root(),dict(action="clear"))).pack(anchor="w")
    if listing in views:
        b=ttk.Button(listing,text="Bu işlem için tanılama raporu oluştur",command=lambda:export_report(picked()["id"]))
        actions.append((b,["Yarım Kaldı","Hata"]))
    ttk.Button(form,text="Bu işlem için tanılama raporu oluştur",command=lambda:export_report(attempt[0])).pack(anchor="w")
    def start(job):
        args=[sys.executable]+([] if getattr(sys,"frozen",False) else [__file__])+["--transfer"]
        p=subprocess.Popen(args,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,creationflags=subprocess.CREATE_NO_WINDOW)
        try:workers.attach(p)
        except OSError:
            p.kill();p.wait();raise
        active[job["id"]]=p
        p.stdin.write(json.dumps(job).encode());p.stdin.close()
        def monitor():
            error="İndirme işlemi beklenmedik biçimde kapandı."
            for line in p.stdout:
                try:msg=json.loads(line)
                except ValueError:continue
                if "progress" in msg:events.put(("progress",job["id"],msg["progress"]))
                if "error" in msg:error=msg["error"]
            code=p.wait()
            if code:diagnostic(RuntimeError(f"İndirme işlemi çıkış kodu {code}"))
            events.put(("done",job["id"],error))
        threading.Thread(target=monitor,daemon=True).start()
    def close():
        nonlocal closing
        closing=True
        for j in jobs:
            if j["id"] in active:stop(j)
        if not active:window.destroy()
    window.protocol("WM_DELETE_WINDOW",close)
    def tick():
        request=trace_root()/"report-request"
        if request.exists():
            try:
                requested=keltrace.uid(json.loads(request.read_text("utf8")));request.unlink()
                if requested:window.after_idle(lambda:export_report(requested))
            except (OSError,ValueError):pass
        if history_issue:return
        changed=False
        for file in sorted(INBOX.glob("*.json")):
            try:
                job=json.loads(file.read_text(encoding="utf8"))
                if job.pop("deadline",time.time()+1)<time.time():file.unlink();continue
                if all(j["id"]!=job["id"] for j in jobs):
                    write(history,jobs+[job]);jobs.append(job)
                file.unlink()
            except (ValueError,OSError) as e:
                diagnostic(e);status.set("Tarayıcı görevi kaydedilemedi.")
        while not events.empty():
            action,key,result=events.get_nowait()
            if action=="formats" and key==text.get().strip():
                labels[:]=result["formats"];quality["values"]=[r["label"] for r in labels]
                quality.current(0);name.set(result["title"]);status.set("")
            if action=="warning" and key==text.get().strip():status.set(result)
            if action in ("progress","done"):
                job=next(j for j in jobs if j["id"]==key)
                if action=="done":
                    active.pop(key,None)
                    receipt=DATA/"Sonuclar"/(key+".json")
                    if receipt.is_file():
                        job.update(output=json.loads(receipt.read_text(encoding="utf8")),status="Tamamlandı",detail="%100",completedAt=time.time())
                        if key not in deletion:
                            try:complete(job["title"])
                            except (OSError,RuntimeError) as exc:diagnostic(exc)
                        try:job["size"]=Path(job["output"]["path"]).stat().st_size
                        except OSError:pass
                    elif job["status"]=="Durduruluyor":job.update(status="Duraklatıldı",detail="Kısmi dosya korundu.")
                    else:job.update(status="Yarım Kaldı" if job["status"]=="İndiriliyor" else "Hata",detail=result)
                    changed=True
                    if key in deletion:remove(job,deletion.pop(key))
                else:
                    if job["status"]=="Hazırlanıyor":
                        job["status"]="İndiriliyor";play(start_sound.get())
                    job["detail"]=result
        for job in jobs:
            if not closing and not active and job["status"]=="Sırada":
                job.setdefault("folder",folder.get());job["status"]="Hazırlanıyor";write(history,jobs)
                try:start(job.copy())
                except OSError as exc:diagnostic(exc);job.update(status="Hata",detail="İndirme işlemi başlatılamadı.");changed=True
            done=job["status"]=="Tamamlandı"
            tree=views[completed if done else listing]
            other=views[listing if done else completed]
            if other.exists(job["id"]):other.delete(job["id"])
            detail=job["detail"]
            title=job["title"]
            if done and job.get("output"):
                title=Path(job["output"]["path"]).name
                date=job.get("completedAt") or job["output"].get("created",0)/1e9
                parts=[]
                if "size" in job:parts.append(f"{job['size']/1e6:.2f} MB")
                if date:parts.append(time.strftime("%d.%m.%Y %H:%M",time.localtime(date)))
                detail=" · ".join(parts) or detail
            values=(job["quality"],job["status"],detail)
            if tree.exists(job["id"]):tree.item(job["id"],values=values)
            else:tree.insert("","end",iid=job["id"],text=title,values=values)
        if changed:write(history,jobs)
        buttons()
        if closing and not active:window.destroy();return
        window.after(400,tick)
    tick()
    if ready:window.after(100,lambda:ready(window,views[completed]))
    try:window.mainloop()
    finally:workers.close()
if __name__=="__main__":
    if sys.argv[1:]==["--transfer"]:
        try:
            job=json.load(sys.stdin)
            with JobLock(job):transfer_worker(job)
        except Exception as e:
            print(json.dumps({"error":diagnostic(e)}),flush=True);sys.exit(1)
    elif len(sys.argv)>1 and sys.argv[1].startswith("chrome-extension://"):
        if sys.argv[1]==ORIGIN:native()
    elif len(sys.argv)>=3 and sys.argv[2]=="kelebek@kelebek.local":
        native()
    else:
        hwnd=ctypes.windll.kernel32.GetConsoleWindow()
        if hwnd:ctypes.windll.user32.ShowWindow(hwnd,0)
        gui()
