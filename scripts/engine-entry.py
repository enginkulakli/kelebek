import sys

if __name__ == "__main__":
    if sys.argv[1:]==["--kelebek-diagnostics"]:
        import json
        from pathlib import Path
        from keltrace import dispatch
        request=json.load(sys.stdin)
        print(json.dumps(dispatch(Path(request.pop("root")),request)))
    else:
        import yt_dlp
        import os
        if os.environ.get("KELEBEK_TRACE_OP"):
            from pathlib import Path
            from keltrace import Trace,observe_request
            trace=Trace(Path(os.environ["KELEBEK_TRACE_ROOT"]),os.environ["KELEBEK_TRACE_OP"],os.environ.get("KELEBEK_TRACE_CANDIDATE",""))
            if trace.enabled:
                original=yt_dlp.YoutubeDL.urlopen
                def observed(self,req):
                    return observe_request(lambda value:original(self,value),trace,req)
                yt_dlp.YoutubeDL.urlopen=observed
        yt_dlp.main()
