"""Real local HLS and DASH downloads with generated video and separate audio."""
import functools, http.server, os, pathlib, subprocess, tempfile, threading
import imageio_ffmpeg

exe=pathlib.Path("build/test-transfer").resolve()
ffmpeg=imageio_ffmpeg.get_ffmpeg_exe()
with tempfile.TemporaryDirectory() as temp:
    root=pathlib.Path(temp)
    (root/"ffmpeg").symlink_to(ffmpeg)
    env=dict(os.environ,PATH=temp+os.pathsep+os.environ["PATH"])
    for name,args in [("clip.m3u8",["-f","hls","-hls_time","1","-hls_playlist_type","vod"]),
                      ("clip.mpd",["-f","dash","-seg_duration","1"])]:
        folder=root/name.split(".")[1];folder.mkdir()
        subprocess.run([ffmpeg,"-v","error","-f","lavfi","-i","color=c=green:s=320x180:r=25:d=2","-f","lavfi","-i","sine=d=2",
                        "-c:v","libx264","-g","25","-c:a","aac",*args,str(folder/name)],check=True)
        handler=functools.partial(http.server.SimpleHTTPRequestHandler,directory=folder)
        with http.server.ThreadingHTTPServer(("127.0.0.1",0),handler) as server:
            threading.Thread(target=server.serve_forever,daemon=True).start()
            dest=folder/"output";dest.mkdir()
            r=subprocess.run([str(exe),f"http://127.0.0.1:{server.server_port}/{name}",str(dest)],env=env,capture_output=True,text=True,timeout=45)
            assert r.returncode==0,r.stderr
            file=dest/"Deneme.mkv"
            result=subprocess.run([ffmpeg,"-v","error","-i",str(file),"-map","0:v","-map","0:a","-f","null","-"],capture_output=True)
            assert result.returncode==0,result.stderr
            print("STREAM_VIDEO_AUDIO_OK",name)
            if name.endswith(".m3u8"):
                # Make only the MKV muxer unavailable in an isolated test runtime.
                import shutil, shlex
                testexe=root/"fallback"/"test-transfer"
                fake=testexe.parent/"root/Kelebek.app/Contents/Resources"
                (fake/"media").mkdir(parents=True)
                original=exe.parent/"root/Kelebek.app/Contents/Resources"
                shutil.copy2(exe,testexe)
                (fake/"yt-dlp").symlink_to(original/"yt-dlp")
                (fake/"media/ffprobe").symlink_to(original/"media/ffprobe")
                wrapper=fake/"media/ffmpeg"
                wrapper.write_text('#!/bin/sh\nfor arg do last=$arg; done\ncase "$last" in *.kelebek.mkv) exit 1;; esac\nexec '+shlex.quote(str(original/"media/ffmpeg"))+' "$@"\n')
                wrapper.chmod(0o755)
                fallback=folder/"fallback";fallback.mkdir()
                subprocess.run([testexe,f"http://127.0.0.1:{server.server_port}/{name}",fallback],env=env,check=True,timeout=45)
                subprocess.run([ffmpeg,"-v","error","-i",fallback/"Deneme.mp4","-map","0:v","-map","0:a","-f","null","-"],check=True)
                print("MP4_FALLBACK_AUDIO_VIDEO_OK")
            server.shutdown()
