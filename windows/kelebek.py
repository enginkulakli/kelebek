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
import uuid
from urllib.parse import urlsplit

from yt_dlp import YoutubeDL

ROOT = Path(getattr(sys, "_MEIPASS", Path(__file__).resolve().parents[1]))
DATA = Path(os.environ.get("LOCALAPPDATA", Path.home())) / "Kelebek" / "Veriler"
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

def opts():
    return dict(quiet=True, no_warnings=True, noplaylist=True, socket_timeout=20,
                cachedir=False, logtostderr=True, concurrent_fragment_downloads=4)

def probe(value):
    with YoutubeDL(opts()) as ydl:
        info = ydl.extract_info(url(value), download=False)
    rows = [r for r in info.get("formats",[]) if not r.get("has_drm")]
    audio = next((r["format_id"] for r in reversed(rows) if r.get("vcodec")=="none" and r.get("acodec")!="none"),None)
    formats=[]
    for row in reversed(rows):
        if row.get("vcodec")=="none":
            continue
        fid=str(row["format_id"])
        if audio and row.get("acodec")=="none":
            if not shutil.which("ffmpeg"):
                continue
            fid += "+" + audio
        if re.fullmatch(r"[A-Za-z0-9_.-]+(?:\+[A-Za-z0-9_.-]+)?",fid):
            label=str(row.get("height") or "Özgün")+("p" if row.get("height") else "")
            formats.append(dict(id=fid,label=f"{label} · {row.get('ext','video').upper()} · {fid}"))
    if info.get("has_drm") or not formats:
        raise ValueError("İndirilebilir format bulunamadı. İçerik korumalı olabilir veya FFmpeg gerekebilir.")
    return dict(title=info.get("title") or "Video", formats=formats)

def ticket(msg):
    value=url(msg["url"])
    fid=msg["format"]
    if not re.fullmatch(r"[A-Za-z0-9_.-]{1,100}(?:\+[A-Za-z0-9_.-]{1,100})?",fid):
        raise ValueError("Geçersiz format.")
    return dict(id=uuid.uuid4().hex,url=value,format=fid,title=str(msg.get("title") or "Video")[:160],
                quality=str(msg.get("quality") or fid)[:160],status="Sırada",detail="")

def handle(msg):
    if msg.get("action")=="probe":
        return probe(msg["url"])
    if msg.get("action")!="enqueue":
        raise ValueError("Bilinmeyen işlem.")
    job=ticket(msg)
    write(INBOX/(job["id"]+".json"),job)
    subprocess.Popen([sys.executable],stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,
                     creationflags=subprocess.CREATE_NO_WINDOW)
    return dict(ok=True)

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
        reply=dict(error=str(e))
    except Exception:
        reply=dict(error="İşlem tamamlanamadı. Kaynak korumalı veya bağlantı geçersiz olabilir.")
    data=json.dumps(reply).encode()
    sys.stdout.buffer.write(struct.pack("<I",len(data))+data)
    sys.stdout.buffer.flush()

def register():
    import winreg
    manifest=DATA/"host.json"
    write(manifest,dict(name=HOST,description="Kelebek",path=sys.executable,type="stdio",allowed_origins=[ORIGIN]))
    for browser in [r"Google\Chrome",r"Microsoft\Edge"]:
        with winreg.CreateKey(winreg.HKEY_CURRENT_USER,"Software\\"+browser+"\\NativeMessagingHosts\\"+HOST) as key:
            winreg.SetValueEx(key,"",0,winreg.REG_SZ,str(manifest))

def gui():
    import tkinter as tk
    from tkinter import ttk, filedialog
    handle_mutex=ctypes.windll.kernel32.CreateMutexW(None,False,"Local\\KelebekDesktop01")
    if not handle_mutex or ctypes.windll.kernel32.GetLastError()==183:
        return
    window=tk.Tk()
    window.title("Kelebek")
    window.geometry("760x480")
    window.iconphoto(True,tk.PhotoImage(file=str(ROOT/"extension/icon.png")))
    register()
    INBOX.mkdir(parents=True,exist_ok=True)
    history=DATA/"gecmis.json"
    jobs=json.loads(history.read_text(encoding="utf8")) if history.exists() else []
    for job in jobs:
        if job["status"]=="İndiriliyor":
            job.update(status="Hata",detail="Oturum kapandı.")
    events=queue.Queue()
    settings=DATA/"ayarlar.json"
    prefs=json.loads(settings.read_text(encoding="utf8")) if settings.exists() else {}
    folder=tk.StringVar(value=prefs.get("klasor",str(Path.home()/"Downloads")))
    text=tk.StringVar(); status=tk.StringVar(); labels=[]; active=set()
    tabs=ttk.Notebook(window);tabs.pack(fill="both",expand=True)
    form=ttk.Frame(tabs,padding=20); listing=ttk.Frame(tabs,padding=12); config=ttk.Frame(tabs,padding=16)
    for panel,title in [(form,"Bağlantıdan İndir"),(listing,"İndirilenler"),(config,"Ayarlar")]:
        tabs.add(panel,text=title)
    ttk.Label(form,text="Video bağlantısı").pack(anchor="w")
    ttk.Entry(form,textvariable=text).pack(fill="x",pady=6)
    name=tk.StringVar()
    def inspect():
        value=text.get().strip()
        status.set("Kaliteler aranıyor…")
        def worker():
            try: events.put(("formats",value,probe(value)))
            except Exception: events.put(("warning",value,"Video bilgileri alınamadı."))
        threading.Thread(target=worker,daemon=True).start()
    ttk.Button(form,text="Kaliteleri getir",command=inspect).pack(anchor="w")
    ttk.Label(form,text="Dosya adı").pack(anchor="w",pady=5)
    ttk.Entry(form,textvariable=name).pack(fill="x")
    quality=ttk.Combobox(form,state="readonly");quality.pack(fill="x",pady=10)
    def invalidate(*_):
        labels.clear();quality.set("");quality["values"]=()
    text.trace_add("write",invalidate)
    def enqueue():
        if quality.current()<0:return
        fmt=labels[quality.current()]
        job=ticket(dict(url=text.get().strip(),format=fmt["id"],quality=fmt["label"],title=name.get()))
        write(INBOX/(job["id"]+".json"),job);tabs.select(listing)
    ttk.Button(form,text="İndirmeyi başlat",command=enqueue).pack(anchor="w")
    ttk.Label(form,textvariable=status).pack(anchor="w")
    tree=ttk.Treeview(listing,columns=("quality","state","progress"))
    for key,title in [("#0","Video"),("quality","Kalite"),("state","Durum"),("progress","İlerleme")]:
        tree.heading(key,text=title);tree.column(key,width=150)
    tree.pack(fill="both",expand=True)
    def retry():
        for job in jobs:
            if job["id"] in tree.selection() and job["status"]=="Hata":
                job.update(status="Sırada",detail="")
    ttk.Button(listing,text="Yeniden dene",command=retry).pack(anchor="w")
    def choose():
        dest=filedialog.askdirectory()
        if dest:folder.set(dest);write(settings,{"klasor":dest})
    ttk.Label(config,textvariable=folder).pack(anchor="w")
    ttk.Button(config,text="İndirme klasörünü seç",command=choose).pack(anchor="w")
    ttk.Button(config,text="Chrome eklenti klasörünü aç",command=lambda:os.startfile(ROOT/"extension")).pack(anchor="w")
    def transfer(job,dest):
        def progress(d):
            size=d.get("total_bytes") or d.get("total_bytes_estimate") or 0
            done=d.get("downloaded_bytes") or 0
            events.put(("progress",job["id"],f"%{done*100/size:.0f}" if size else f"{done/1e6:.1f} MB"))
        try:
            stem=re.sub(r'[<>:"/\\|?*%\x00-\x1f]',"_",job["title"]).strip(". ")[:90] or "Video"
            options=dict(opts(),format=job["format"],paths={"home":dest},
                         outtmpl=stem+"-"+job["id"][:8]+".%(ext)s",progress_hooks=[progress],windowsfilenames=True)
            with YoutubeDL(options) as ydl:
                if ydl.download([job["url"]]):raise RuntimeError()
            events.put(("done",job["id"],"Tamamlandı"))
        except Exception:events.put(("done",job["id"],"Hata"))
    def tick():
        changed=False
        for file in sorted(INBOX.glob("*.json")):
            job=json.loads(file.read_text(encoding="utf8"))
            if all(j["id"]!=job["id"] for j in jobs):jobs.append(job)
            write(history,jobs);file.unlink()
        while not events.empty():
            action,key,result=events.get_nowait()
            if action=="formats" and key==text.get().strip():
                labels[:]=result["formats"];quality["values"]=[r["label"] for r in labels]
                quality.current(0);name.set(result["title"]);status.set("")
            if action=="warning" and key==text.get().strip():status.set(result)
            if action in ("progress","done"):
                job=next(j for j in jobs if j["id"]==key)
                if action=="done":
                    active.discard(key);job.update(status=result,detail="Tamamlandı" if result=="Tamamlandı" else "Bağlantıyı kontrol edin.");changed=True
                else:job["detail"]=result
        for job in jobs:
            if not active and job["status"]=="Sırada":
                active.add(job["id"]);job["status"]="İndiriliyor";changed=True
                threading.Thread(target=transfer,args=(job.copy(),folder.get()),daemon=True).start()
            values=(job["quality"],job["status"],job["detail"])
            if tree.exists(job["id"]):tree.item(job["id"],values=values)
            else:tree.insert("","end",iid=job["id"],text=job["title"],values=values)
        if changed:write(history,jobs)
        window.after(400,tick)
    tick();window.mainloop()
if __name__=="__main__":
    if len(sys.argv)>1 and sys.argv[1].startswith("chrome-extension://"):
        if sys.argv[1]==ORIGIN:native()
    else:
        hwnd=ctypes.windll.kernel32.GetConsoleWindow()
        if hwnd:ctypes.windll.user32.ShowWindow(hwnd,0)
        gui()
