import json
import plistlib
import shutil
import sys
from pathlib import Path
contents=Path(sys.argv[1])
res=contents/"Resources"
for name in ["source.js","icon.png","LICENSE"]:
    shutil.copyfile(Path("extension")/name,res/name)
for name in ["background.js","pair.js","resources.js"]:
    shutil.copyfile(Path("safari")/name,res/name)
content=Path("extension/content.js").read_text().replace("chrome.","browser.")
content=content.replace("await browser.runtime.sendMessage({action:'sources'})","safariSources()")
(res/"content.js").write_text(content)
(res/"settings.js").write_text(Path("extension/settings.js").read_text().replace("chrome.","browser."))
panel=Path("extension/settings.html").read_text().replace("<h2>Video filtreleri",'<h2>Kelebek ile eşleştir</h2><label>Kelebek ayarlarındaki kod <input type="password" id="code"></label><button id="pair">Eşleştir</button><p role="status" id="status"></p><script src="pair.js"></script><h2>Video filtreleri')
(res/"panel.html").write_text(panel)
m=dict(manifest_version=2,name="Kelebek",description="Oynatılan videoyu Kelebek ile indir.",version="0.2.0",
       icons={"128":"icon.png"}, permissions=["nativeMessaging","storage","http://*/*","https://*/*"],
       background={"scripts":["source.js","background.js"],"persistent":False},
       browser_action={"default_popup":"panel.html","default_icon":"icon.png","default_title":"Kelebek"},
       content_scripts=[dict(matches=["http://*/*","https://*/*"],all_frames=True,run_at="document_start",js=["source.js","resources.js","content.js"])])
(res/"manifest.json").write_text(json.dumps(m,ensure_ascii=False))
info=dict(CFBundleIdentifier="tr.kelebek.indir.Safari",CFBundleDisplayName="Kelebek",CFBundleName="Kelebek",
          CFBundleExecutable="KelebekSafari",CFBundlePackageType="XPC!",CFBundleVersion="2",
          CFBundleShortVersionString="0.2.0",CFBundleDevelopmentRegion="tr",LSMinimumSystemVersion="13.0",
          NSExtension=dict(NSExtensionPointIdentifier="com.apple.Safari.web-extension",NSExtensionPrincipalClass="SafariWebExtensionHandler"))
(contents/"Info.plist").write_bytes(plistlib.dumps(info))
