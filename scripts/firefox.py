import json, shutil, zipfile
from pathlib import Path
root=Path("build/firefox")
root.mkdir(parents=True,exist_ok=True)
source=Path("extension")
manifest=json.loads((source/"manifest.json").read_text())
for key in ("key","host_permissions","background"):
    manifest.pop(key,None)
manifest["browser_action"] = manifest.pop("action")
manifest.update(manifest_version=2,background={"scripts":["source.js","background.js"],"persistent":False},
                browser_specific_settings={"gecko":{"id":"kelebek@kelebek.local","strict_min_version":"121.0","data_collection_permissions":{"required":["none"]}}})
manifest["permissions"] += ["http://*/*","https://*/*"]
for p in source.iterdir():
    if p.is_file() and p.name!="manifest.json":
        shutil.copyfile(p,root/p.name)
(root/"background.js").write_text((root/"background.js").read_text().replace("importScripts('source.js');",""))
for name in ("content.js","settings.js","script-diagnostics.js"):
    p=root/name
    p.write_text(p.read_text().replace("chrome.","browser."))
(root/"manifest.json").write_text(json.dumps(manifest,ensure_ascii=False,indent=2))
with zipfile.ZipFile("build/Kelebek-Firefox-0.3.5.xpi","w",zipfile.ZIP_DEFLATED) as package:
    for file in root.iterdir():
        package.write(file,file.name)
