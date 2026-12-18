"""Open the app extracted from the actual installer with an isolated user home and fresh queue."""
import json
import os
from pathlib import Path
import struct
import subprocess
import tempfile
import time
import uuid

root = Path(__file__).resolve().parents[1]
pkg = next((root/"build").glob("Kelebek-*-macOS-arm64.pkg"))
url = "https://interactive-examples.mdn.mozilla.net/media/cc0-videos/flower.mp4"

with tempfile.TemporaryDirectory() as tmp:
    work = Path(tmp).resolve()
    home = work/"user"
    dest = home/"Downloads"
    dest.mkdir(parents=True)
    env = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home))
    if os.environ.get('KELEBEK_LOCAL_MP4')=='1':
        import functools
        import threading
        import imageio_ffmpeg
        from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
        fixture = work/'fixture'
        fixture.mkdir()
        subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(), '-v', 'error', '-f', 'lavfi', '-i',
                        'testsrc2=s=320x240:d=3', '-f', 'lavfi', '-i', 'sine=d=3',
                        '-c:v', 'libx264', '-c:a', 'aac', fixture/'sample.mp4'], check=True)
        server = ThreadingHTTPServer(('127.0.0.1', 0), functools.partial(SimpleHTTPRequestHandler,directory=fixture))
        threading.Thread(target=server.serve_forever, daemon=True).start()
        url = f'http://127.0.0.1:{server.server_port}/sample.mp4'
    subprocess.run(["pkgutil", "--expand-full", pkg, work/"pkg"], check=True)
    contents = next((work/"pkg").rglob("Kelebek.app"))/"Contents"
    exe = contents/"MacOS/Kelebek"
    media = contents/"Resources/media"
    subprocess.run(["codesign","--verify","--deep","--strict",contents.parent],check=True)
    subprocess.run([contents/"Resources/yt-dlp/yt-dlp","--version"],check=True,env=env)
    req = json.dumps({"action":"probe","url":url}).encode()
    origin = "chrome-extension://"+(root/"extension-id.txt").read_text().strip()+"/"
    output = subprocess.check_output([exe,origin],input=struct.pack("<I",len(req))+req,env=env)
    fmt = json.loads(output[4:])["formats"][0]
    key = str(uuid.uuid4()).upper()
    data = home/"Library/Application Support/Kelebek"
    incoming = data/"Gelen"
    incoming.mkdir(parents=True)
    job = dict(id=key,url=url,format=fmt["id"],quality=fmt["label"],title="Kelebek MP4 testi",folderPath=str(dest),
               autoContainer=True,status="İndirme Kuyruğu",detail="",fraction=0)
    (incoming/(key+".json")).write_text(json.dumps(job))
    for iteration in range(2):
        (data/"desktop.lock").unlink(missing_ok=True)
        process = subprocess.Popen([exe,"-folder",str(dest)],env=env)
        try:
            for _ in range(240):
                if process.poll() is not None:raise RuntimeError(f"Uygulama kapandı ({process.returncode})")
                history=data/"indirilenler.json"
                rows=json.loads(history.read_text()) if history.exists() else []
                if rows and rows[0]["status"] in ("Hata","Yarım Kaldı"):raise RuntimeError(rows[0]["detail"])
                if rows and rows[0]["status"]=="Tamamlananlar" and (iteration==0 or (data/"desktop.lock").exists()):
                    break
                time.sleep(.25)
            else:raise RuntimeError("Paketli uygulama indirmeyi tamamlamadı.")
            path=Path(rows[0]["output"]["path"])
            assert path.suffix==".mkv" and path.parent.resolve()==dest and path.stat().st_size>10000
            streams=json.loads(subprocess.check_output([media/"ffprobe","-v","error","-show_streams","-of","json",path]))
            assert any(s["codec_type"]=="video" for s in streams["streams"])
            if iteration==0:
                subprocess.run(["/usr/bin/open","-R",path],check=True)
                print("PKG_MP4_FINDER_OK",path.stat().st_size,flush=True)
            else:print("PKG_HISTORY_OK",flush=True)
        finally:
            process.terminate()
            process.wait(timeout=10)
