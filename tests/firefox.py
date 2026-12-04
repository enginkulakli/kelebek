"""Firefox WebDriver installs the real unsigned XPI temporarily and exercises Native Messaging."""
import http.server, os, pathlib, subprocess, tempfile, threading, time
import browser_trace
import imageio_ffmpeg
from selenium import webdriver
from selenium.webdriver.support.ui import WebDriverWait
from selenium.webdriver.common.by import By

root=pathlib.Path.cwd()
windows=os.name=="nt"
app=root/"build/root/Kelebek.app"
exe=(root/"dist/Kelebek/Kelebek.exe") if windows else (app/"Contents/MacOS/Kelebek")
extension=root/"build/Kelebek-Firefox-0.3.5.xpi"
page=b"""<!doctype html><button id=play>Oynat</button><script>
document.querySelector('button').onclick=()=>{
 const v=document.createElement('video');v.width=480;v.height=270;v.muted=true;v.controls=true;
 document.body.append(v);v.src='/firefox-test.webm';v.play();
};
</script>"""
with tempfile.TemporaryDirectory() as folder:
    temp=pathlib.Path(folder);dest=temp/"target";dest.mkdir()
    movie=temp/"clip.webm"
    subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(),"-loglevel","error","-f","lavfi","-i","color=c=green:s=480x270:d=6","-c:v","libvpx",str(movie)],check=True)
    payload=movie.read_bytes()
    class Server(http.server.BaseHTTPRequestHandler):
        def send(self,head=False):
            movie=self.path.endswith(".webm")
            data=payload if movie else page
            self.send_response(200);self.send_header("Content-Type","video/webm" if movie else "text/html")
            self.send_header("Content-Length",str(len(data)));self.end_headers()
            if not head:self.wfile.write(data)
        def do_GET(self):self.send()
        def do_HEAD(self):self.send(True)
    if windows:
        import json
        os.environ["LOCALAPPDATA"]=str(temp)
        data=temp/"Kelebek/Veriler";data.mkdir(parents=True)
        (data/"ayarlar.json").write_text(json.dumps({"klasor":str(dest)}),encoding="utf8")
        manifest=data/"firefox-host.json"
    else:
        subprocess.run(["defaults","write","tr.kelebek.indir","folder","-string",str(dest)],check=True)
        manifest=pathlib.Path.home()/"Library/Application Support/Mozilla/NativeMessagingHosts/tr.kelebek.indir.json"
    trace_root=browser_trace.start()
    desktop=subprocess.Popen([str(exe)])
    try:
        for _ in range(30):
            if manifest.exists():break
            time.sleep(.5)
        assert manifest.exists()
        opts=webdriver.FirefoxOptions();opts.add_argument("-headless")
        opts.set_preference("media.autoplay.default",0)
        opts.set_preference("extensions.webextensions.restrictedDomains","")
        with http.server.ThreadingHTTPServer(("127.0.0.1",0),Server) as server, webdriver.Firefox(options=opts) as driver:
            threading.Thread(target=server.serve_forever,daemon=True).start()
            driver.install_addon(str(extension),temporary=True)
            driver.get("http://127.0.0.1:"+str(server.server_port))
            driver.find_element(By.ID,"play").click()
            # Closed shadow root remains closed in production. Firefox's Marionette
            # driver exposes it via its native shadow-root lookup.
            wait=WebDriverWait(driver,24)
            def overlay(d):
                return next((el for el in d.find_elements(By.CSS_SELECTOR,"html > div")
                             if "2147483647" in (el.get_attribute("style") or "")),None)
            layer=wait.until(overlay)
            shadow=layer.shadow_root
            shadow.find_element(By.CSS_SELECTOR,"button[aria-label]").click()
            wait.until(lambda d: d.execute_script("return getComputedStyle(arguments[0]).display",layer)=="none")
            driver.execute_script("document.getElementById('play').click()")
            wait.until(lambda d: len(d.find_elements(By.CSS_SELECTOR,"html > div"))>=2)
            assert driver.execute_script("return [...document.querySelectorAll('html > div')].every(e=>getComputedStyle(e).display==='none')")
            driver.execute_script("history.pushState({}, '', '/sonraki')")
            wait.until(lambda d: d.execute_script("return getComputedStyle(arguments[0]).display",layer)=="block")
            shadow.find_element(By.CSS_SELECTOR,"button[aria-label]").click()
            driver.refresh()
            driver.find_element(By.ID,"play").click()
            layer=wait.until(overlay)
            shadow=layer.shadow_root
            shadow.find_element(By.CSS_SELECTOR,"section > button").click()
            control=wait.until(lambda _: (el if (el:=shadow.find_element(By.CSS_SELECTOR,"aside button")).is_displayed() else None))
            control.click()
            file=dest/"firefox-test.mkv"
            for _ in range(120):
                if file.exists():break
                time.sleep(.2)
            assert file.read_bytes().startswith(bytes.fromhex("1a45dfa3"))
            subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(),"-v","error","-i",str(file),"-map","0:v","-f","null","-"],check=True)
            completed = "Tamamlandı" if os.name == "nt" else "Tamamlananlar"
            wait.until(lambda _: completed in shadow.find_element(By.CSS_SELECTOR,"[role=status]").text)
            driver.get("http://127.0.0.1:"+str(server.server_port)+"/container")
            for frame_path in ("/wrapper","/embedded"):
                driver.execute_script("let frame=document.createElement('iframe');frame.width=640;frame.height=420;frame.src=arguments[0];document.body.append(frame)",frame_path)
                wait.until(lambda d:d.find_element(By.TAG_NAME,"iframe"))
                driver.switch_to.frame(driver.find_element(By.TAG_NAME,"iframe"))
                wait.until(lambda d: d.execute_script("return location.pathname === arguments[0] && document.readyState === 'complete'", frame_path))
            driver.execute_async_script("""
              const done=arguments[0]; (async()=>{
                await (await fetch('/preview.webm')).blob();
                const movie=await (await fetch('/feature.webm')).blob();
                const v=document.createElement('video');v.width=480;v.height=270;v.muted=true;
                document.body.append(v);v.src=URL.createObjectURL(movie);await v.play();done();
              })().catch(e=>done(String(e)));
            """)
            layer=wait.until(overlay);shadow=layer.shadow_root
            shadow.find_element(By.CSS_SELECTOR,"section > button").click()
            menu=wait.until(lambda _: (el if (el:=shadow.find_element(By.CSS_SELECTOR,".source")).is_displayed() else None))
            from selenium.webdriver.support.ui import Select
            source=Select(menu)
            choice=next(option for option in source.options if "feature" in option.text)
            source.select_by_value(choice.get_attribute("value"))
            shadow.find_element(By.CSS_SELECTOR,"aside button").click()
            wait.until(lambda _:any(dest.glob("feature*.mkv")))
            assert not any(dest.glob("preview*.mkv"))
            print("FIREFOX_IFRAME_SOURCE_SELECTION_OK")
            browser_trace.verify(trace_root,"Firefox")
            print("FIREFOX_NATIVE_DOWNLOAD_OK")
            server.shutdown()
    finally:
        desktop.terminate();desktop.wait(timeout=15)
