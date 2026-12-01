"""Download a small, independent public media file and attempt public extractor fixtures."""
import concurrent.futures, json, os, pathlib, shutil, subprocess, tempfile, urllib.request
sources={
    "YouTube":"https://www.youtube.com/watch?v=jNQXAC9IVRw",
    "Shorts":"https://www.youtube.com/shorts/BGQWPY4IigY",
    "X":"https://x.com/SpaceX/status/2077785645645209727",
    "TikTok":"https://www.tiktok.com/@patroxofficial/video/6742501081818877190",
    "Facebook":"https://www.facebook.com/cnn/videos/10155529876156509/",
    "Instagram Reels":"https://www.instagram.com/reel/Chunk8-jurw/",
}
binary=pathlib.Path("build/root/Kelebek.app/Contents/Resources/yt-dlp/yt-dlp").resolve()
def attempt(item):
    name, url=item
    with tempfile.TemporaryDirectory() as root:
        command=[str(binary),"--ignore-config","--no-cache-dir","--no-playlist","--test","--socket-timeout","8","--retries","0",
                 "--print","after_move:filepath","--no-simulate","-f","b[ext=mp4]/b","-o",root+"/video.%(ext)s"]
        command+=["--js-runtimes","deno:"+str(binary.parents[1]/"media/deno"),"--ffmpeg-location",str(binary.parents[1]/"media")]
        try:
            proc=subprocess.run(command+["--",url],capture_output=True,text=True,timeout=40)
            success=proc.returncode==0 and any(p.stat().st_size>0 for p in pathlib.Path(root).glob("video.*") if p.suffix not in (".part",".ytdl"))
            return name,dict(status="başarılı" if success else "başarısız",mode="gerçek kaynaktan sınırlı aktarım (yt-dlp --test)",detail=proc.stderr[-700:])
        except (subprocess.TimeoutExpired,OSError) as e:
            return name,dict(status="başarısız",detail=type(e).__name__)
with tempfile.TemporaryDirectory() as folder:
    p=subprocess.run(["build/test-transfer","https://interactive-examples.mdn.mozilla.net/media/cc0-videos/flower.mp4",folder],capture_output=True,text=True,timeout=45)
    complete=any(f.stat().st_size>10000 for f in pathlib.Path(folder).glob("*.mp4"))
    result={"macOS doğrudan MP4":{"status":"başarılı" if p.returncode==0 and complete else "başarısız","detail":p.stderr[-500:]}}
with concurrent.futures.ThreadPoolExecutor(max_workers=3) as executor:
    result.update(executor.map(attempt,sources.items()))
report=json.dumps(result,ensure_ascii=False,indent=2)
print(report)
pathlib.Path("build/public-media.json").write_text(report)
