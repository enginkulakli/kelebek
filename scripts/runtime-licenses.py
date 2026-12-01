"""Collect the notices shipped by the Python runtime and the bundled distributions."""
from importlib import metadata
from pathlib import Path
import shutil
import sys
import sysconfig

dest=Path(sys.argv[1])
dest.mkdir(parents=True,exist_ok=True)
for name in ("yt-dlp","yt-dlp-ejs","requests","urllib3","charset-normalizer","idna","certifi","brotli","websockets","pycryptodomex","mutagen","PyInstaller","setuptools"):
    try:
        package=metadata.distribution(name)
    except metadata.PackageNotFoundError:
        continue
    for file in package.files or ():
        if file.name.lower().startswith(("license","licence","copying","notice","authors")):
            source=Path(package.locate_file(file))
            if source.is_file():
                target=dest/name/file.name
                target.parent.mkdir(exist_ok=True)
                shutil.copyfile(source,target)
for source in (Path(sysconfig.get_path("stdlib"))/"LICENSE.txt",Path(sys.base_prefix)/"LICENSE.txt"):
    if source.exists():
        shutil.copyfile(source,dest/"Python.txt")
        break
else:
    raise RuntimeError("Python lisansı bulunamadı")
