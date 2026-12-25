"""Public metadata only. No credentials, third-party file publication or access retries on denials."""
import concurrent.futures, os, pathlib, subprocess, tempfile
links={
    "YouTube":"https://www.youtube.com/watch?v=jNQXAC9IVRw",
    "X":"https://x.com/SpaceX/status/2077785645645209727",
    "TikTok":"https://www.tiktok.com/@patroxofficial/video/6742501081818877190",
    "Facebook":"https://www.facebook.com/cnn/videos/10155529876156509/",
    "Instagram":"https://www.instagram.com/reel/Chunk8-jurw/",
    "Threads.com":"https://www.threads.com/@djloversclub/post/DKP5-rFPSuL",
    "Threads.net":"https://www.threads.net/t/CuYrF4qpuJa/"
}
def probe(item):
    site,url=item
    with tempfile.TemporaryDirectory() as root:
        try:
            result=subprocess.run(["build/test-transfer",url,root,"--probe-only"],capture_output=True,text=True,
                    timeout=70,env=dict(os.environ,HOME=root,CFFIXED_USER_HOME=root))
            return site, result.stdout.strip() if result.returncode==0 else "UNVERIFIED "+result.stderr.strip()[-200:]
        except subprocess.TimeoutExpired:
            return site,"UNVERIFIED timeout"
with concurrent.futures.ThreadPoolExecutor(3) as pool:
    for site,result in pool.map(probe,links.items()):
        print("LINK_PROBE",site,result,flush=True)
