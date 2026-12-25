"""Use only the packaged binaries to create and check deterministic local A/V fixtures."""
import json, math, os, struct, subprocess, tempfile
from pathlib import Path

media = Path("build/root/Kelebek.app/Contents/Resources/media").resolve()
with tempfile.TemporaryDirectory(dir=Path("build").resolve()) as d:
    root = Path(d).resolve()
    env=dict(os.environ, HOME=str(root), CFFIXED_USER_HOME=str(root))
    def make(name, height=0, seconds=4, sound=4, language="tur", offset=0):
        args=[media/"ffmpeg","-nostdin","-v","error","-y"]
        if height:
            width=1920 if height==800 else height*16//9
            video=root/"frame.yuv"
            frame=bytes([48])*(width*height)+bytes([128])*(width*height//2)
            video.write_bytes(frame)
            args+=["-stream_loop",str(seconds*5-1),"-f","rawvideo","-pix_fmt","yuv420p",
                   "-s",f"{width}x{height}","-r","5","-i",video]
        if sound:
            raw=root/"sound.s16"
            block=b''.join(struct.pack("<hh",0,int(3000*math.sin(i*math.pi/24))) for i in range(4800))
            silence=bytes(len(block))
            count=int(sound*10)
            data=[(silence if (name=="padding" and i>=30) or (name=="right" and i<280) else block) for i in range(count)]
            raw.write_bytes(b''.join(data))
            args+=["-f","s16le","-ar","48000","-ac","2","-i",raw,"-c:a","aac","-metadata:s:a:0","language="+language]
        if height:args+=["-c:v","mpeg4"]
        subprocess.run(args+["-output_ts_offset",str(offset),root/(name+".mp4")],check=True,env=env)
    make("normal",720)
    make("silent",720,sound=0)
    make("short",720,3,3)
    make("short-audio",720,sound=1)
    make("high",1080)
    make("wide",800,sound=0)
    for name in ("padding","right","extra"):make(name,sound=28.5)
    make("too-long",sound=36)
    make("late",offset=1)
    make("wrong",language="eng")
    subprocess.run(["build/browser-integrity"],env=env,check=True,timeout=90)
    results=[]
    for file in (root/"out").glob("*.m*"):
        raw=subprocess.check_output([media/"ffprobe","-v","error","-show_streams","-of","json",file])
        streams=json.loads(raw)["streams"]
        results.append((file.suffix,streams[0]["height"],len(streams)))
    assert sorted(results)==[(".mkv",720,1),(".mkv",800,2),(".mkv",1080,2),(".mp4",720,2)],results
    print("OFFLINE_MEDIA_OK",results)
