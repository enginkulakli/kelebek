"""Use real Safari if WebDriver permits it, otherwise Playwright WebKit. Browser APIs are injected.
The packaged extension resources and native handler/desktop bridge are real; Safari extension activation is a manual check."""
import base64, json, os, pathlib, secrets, subprocess, tempfile, threading, time
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
import browser_trace
import safari_hls
import imageio_ffmpeg
from playwright.sync_api import sync_playwright
root=pathlib.Path.cwd()
app=root/"build/root/Kelebek.app"
ext=app/"Contents/PlugIns/KelebekSafari.appex/Contents/Resources"
def main():
    with tempfile.TemporaryDirectory() as temp:
        temp=pathlib.Path(temp);dest=temp/"indirilenler";dest.mkdir()
        key=base64.b64encode(secrets.token_bytes(32)).decode()
        subprocess.run(["defaults","write","tr.kelebek.indir","safariKey","-string",key],check=True)
        subprocess.run(["defaults","write","tr.kelebek.indir","folder","-string",str(dest)],check=True)
        trace_root=browser_trace.start()
        desktop=subprocess.Popen([str(app/"Contents/MacOS/Kelebek")])
        def native(message):
            request=json.dumps(message).encode()
            r=subprocess.run(["build/safari-client"],input=request,capture_output=True,check=True,timeout=25)
            return json.loads(r.stdout)
        testurl="https://example.invalid/deneme.mp4"
        try:
            for _ in range(35):
                if native({"key":key,"request":{"action":"probe","url":testurl}}).get("formats"):break
                time.sleep(.4)
            else:raise AssertionError("Safari yerel köprüsü açılamadı.")
            assert "error" in native({"key":base64.b64encode(secrets.token_bytes(32)).decode(),"request":{"action":"probe","url":testurl}})
            video=temp/"video.mp4"
            subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(),"-loglevel","error","-f","lavfi","-i","color=c=green:s=480x270:d=6","-pix_fmt","yuv420p","-movflags","+faststart",str(video)],check=True)
            scripts="\n".join((ext/p).read_text() for p in ["source.js","background.js","content.js"])
            # Make test controls inspectable while retaining the actual event and trusted-click checks.
            scripts=scripts.replace("mode:'closed'","mode:'open'")
            html="""<!doctype html><meta charset=utf-8><button id=play>Oynat</button><script>
window.messages=[];window.addEventListener('error',e=>window.messages.push(e.message));window.addEventListener('unhandledrejection',e=>window.messages.push(String(e.reason)));
window.browser={storage:{local:{get:async d=>typeof d==='string'?{pairKey:'fixture'}:d},onChanged:{addListener(){}}},
runtime:{onMessage:{handlers:[],addListener(fn){this.handlers.push(fn)}},sendMessage(m){for(const fn of this.onMessage.handlers){const r=fn(m,{tab:{url:location.href},url:location.href},()=>{});if(r)return r;}return Promise.resolve()},
sendNativeMessage:async(id,msg)=>(await fetch('/native',{method:'POST',body:JSON.stringify(msg.request)})).json()}};
document.querySelector('#play').onclick=async()=>{const v=document.createElement('video');v.width=480;v.height=270;v.playsInline=true;v.preload='auto';v.muted=true;v.controls=true;for(const ev of ['loadstart','error','playing','play','stalled'])v.addEventListener(ev,()=>messages.push(ev));document.body.append(v);await(await fetch('/preview.mp4')).blob();v.src=URL.createObjectURL(await(await fetch('/safari-test.mp4')).blob());v.load();v.play().catch(e=>messages.push(String(e)))};
</script><script src=/scripts.js></script>"""
            class Handler(BaseHTTPRequestHandler):
                def serve(self,head=False):
                    if self.path.endswith(".mp4"):body,mime=video.read_bytes(),"video/mp4"
                    elif self.path=="/scripts.js":body,mime=scripts.encode(),"text/javascript"
                    else:body,mime=html.encode(),"text/html"
                    range_header=self.headers.get("Range","")
                    partial=self.path.endswith(".mp4") and range_header.startswith("bytes=")
                    if partial:
                        first,last=range_header[6:].split("-",1);start=int(first or 0);end=min(len(body)-1,int(last) if last else len(body)-1)
                        full=len(body);body=body[start:end+1]
                    self.send_response(206 if partial else 200)
                    if partial:self.send_header("Content-Range",f"bytes {start}-{end}/{full}")
                    self.send_header("Accept-Ranges","bytes");self.send_header("Content-Type",mime);self.send_header("Content-Length",str(len(body)));self.end_headers()
                    if not head:self.wfile.write(body)
                def do_GET(self):self.serve()
                def do_HEAD(self):self.serve(True)
                def do_POST(self):
                    value=json.loads(self.rfile.read(int(self.headers["Content-Length"])))
                    print("Safari isteği:",value.get("action"),flush=True)
                    reply=json.dumps(native({"key":key,"request":value})).encode()
                    self.send_response(200);self.send_header("Content-Type","application/json");self.send_header("Content-Length",str(len(reply)));self.end_headers();self.wfile.write(reply)
            with ThreadingHTTPServer(("127.0.0.1",0),Handler) as srv:
                threading.Thread(target=srv.serve_forever,daemon=True).start()
                pageurl="http://127.0.0.1:"+str(srv.server_port)
                driver=None
                try:
                    from selenium import webdriver
                    driver=webdriver.Safari()
                except Exception as e:print("Safari WebDriver kullanılamadı:",type(e).__name__,flush=True)
                if driver:
                    try:
                        from selenium.webdriver.support.ui import WebDriverWait
                        driver.get(pageurl);driver.execute_script("document.getElementById(\u0027play\u0027).click()")
                        def locate(d, selector):
                            return d.execute_script("return [...document.querySelectorAll('div')].map(e=>e.shadowRoot?.querySelector(arguments[0])).find(e=>e && !e.hidden) || null",selector)
                        print("Safari oynatıcı:",driver.execute_script("return [document.readyState,document.querySelectorAll('video').length,window.messages]"),flush=True)
                        from selenium.webdriver.common.keys import Keys
                        for selector in ["section > button","aside button"]:
                            element=WebDriverWait(driver,20).until(lambda d:locate(d,selector))
                            element.send_keys(Keys.ENTER)
                            if selector=="section > button":
                                from selenium.webdriver.support.ui import Select
                                menu=Select(WebDriverWait(driver,30).until(lambda d:locate(d,".source")))
                                movie=next(o for o in menu.options if "safari-test" in o.text)
                                menu.select_by_value(movie.get_attribute("value"))
                        safari_hls.exercise(temp,dest,scripts,native,key,trace_root,driver=driver)
                        print("Safari WebDriver: gerçek Safari sayfasında video ve düğme tıklamaları geçti.",flush=True)
                    except Exception:
                        print("Safari tanısı:",driver.execute_script("return [window.messages,document.querySelector('video')?.currentSrc,document.querySelector('video')?.readyState,document.querySelector('video')?.error?.message,[...document.querySelectorAll('div')].map(e=>e.shadowRoot?.textContent?.slice(-180))]"),flush=True)
                        raise
                    finally:driver.quit()
                else:
                    with sync_playwright() as pw:
                        browser=pw.webkit.launch()
                        page=browser.new_page();page.goto(pageurl)
                        for name in ["Oynat","🦋 Videoyu İndir"]:page.get_by_role("button",name=name,exact=True).click()
                        movie=page.locator(".source option").filter(has_text="safari-test")
                        page.locator(".source").select_option(value=movie.get_attribute("value"))
                        page.get_by_role("button",name="İndir",exact=True).click()
                        safari_hls.exercise(temp,dest,scripts,native,key,trace_root,page=page)
                        browser.close()
                    print("WebKit: video ve düğme tıklamaları geçti. Safari uzantı oturumu sınanmadı.",flush=True)
                target=dest/"safari-test.mkv"
                for _ in range(120):
                    if target.is_file():break
                    time.sleep(.2)
                subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(),"-v","error","-i",str(target),"-map","0:v","-f","null","-"],check=True)
                print("Safari yerel işleyicisi → şifreli köprü → masaüstü indirme: MKV video doğrulaması geçti.")
                browser_trace.verify(trace_root,"Safari")
                srv.shutdown()
        finally:desktop.terminate();desktop.wait(timeout=15)
if __name__=="__main__":main()
