import json
import os
import plistlib
import shutil
import sys
from pathlib import Path
version=os.environ.get('KELEBEK_MAC_VERSION','0.3.5')
build=os.environ.get('KELEBEK_MAC_BUILD','4')
contents=Path(sys.argv[1])
res=contents/"Resources"
for name in ["source.js","icon.png","LICENSE"]:
    shutil.copyfile(Path("extension")/name,res/name)
for name in ["background.js","block-stream.js","pair.js","browser-download.js","browser-settings.js"]:
    shutil.copyfile(Path("safari")/name,res/name)
(res/"background.js").write_text("const KELEBEK_SAFARI_COMMIT = "+json.dumps(os.environ.get("KELEBEK_GIT_COMMIT",""))+";\n"+(res/"background.js").read_text())
shutil.copyfile(Path("ios/Safari/observe.js"),res/"observe.js")
content=Path("extension/content.js").read_text().replace("chrome.","browser.").replace("browserHLS:false","browserHLS:true")
(res/"content.js").write_text(content)
(res/"settings.js").write_text(Path("extension/settings.js").read_text().replace("chrome.","browser."))
panel=Path("extension/settings.html").read_text().replace("<h2>Video filtreleri",'<h2>Kelebek ile eşleştir</h2><p>Safari uzantısı · Derleme '+build+'</p><label>Kelebek ayarlarındaki kod <input type="password" id="code"></label><button id="pair">Eşleştir</button><p role="status" id="status"></p><script src="pair.js"></script><label><input type="checkbox" id="browserHLS"> Erken tarama ve Kelebek’e aktarım (HLS ve MP4)</label><script src="browser-settings.js"></script><h2>Video filtreleri')
(res/"panel.html").write_text(panel)
m=dict(manifest_version=2,name="Kelebek",description="Oynatılan videoyu Kelebek ile indir.",version=version,
       icons={"128":"icon.png"}, permissions=["webRequest","nativeMessaging","storage","http://*/*","https://*/*"],
       background={"scripts":["source.js","block-stream.js","background.js"],"persistent":True},
       browser_action={"default_popup":"panel.html","default_icon":"icon.png","default_title":"Kelebek"},
       content_scripts=[dict(matches=["http://*/*","https://*/*"],all_frames=True,run_at="document_start",js=["source.js","observe.js","browser-download.js","content.js"])])
(res/"manifest.json").write_text(json.dumps(m,ensure_ascii=False))
info=dict(CFBundleIdentifier="tr.kelebek.indir.Safari",CFBundleDisplayName="Kelebek",CFBundleName="Kelebek",
          CFBundleExecutable="KelebekSafari",CFBundlePackageType="XPC!",CFBundleVersion=build,
          CFBundleShortVersionString=version,CFBundleDevelopmentRegion="tr",LSMinimumSystemVersion="13.0",
          NSExtension=dict(NSExtensionPointIdentifier="com.apple.Safari.web-extension",NSExtensionPrincipalClass="KelebekSafari.SafariWebExtensionHandler"))
(contents/"Info.plist").write_bytes(plistlib.dumps(info))

# Safari can load classic scripts in the embedding document's text encoding.
# Emit ASCII JavaScript with Unicode escapes so every document decodes the same strings.
for script in res.glob("*.js"):
    code=script.read_text(encoding="utf-8")
    script.write_text("".join(ch if ord(ch)<128 else json.dumps(ch)[1:-1] for ch in code),encoding="ascii")
