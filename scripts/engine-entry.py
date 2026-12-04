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
        trace = None
        if os.environ.get("KELEBEK_TRACE_OP"):
            from pathlib import Path
            from keltrace import Trace, observe_request
            trace = Trace(Path(os.environ["KELEBEK_TRACE_ROOT"]), os.environ["KELEBEK_TRACE_OP"],
                          os.environ.get("KELEBEK_TRACE_CANDIDATE", ""))
            if not trace.enabled:
                trace = None

        source = os.environ.pop("KELEBEK_HLS_SOURCE", "")
        value = os.environ.pop("KELEBEK_HLS_REFERER", "")
        user_agent = os.environ.pop("KELEBEK_MEDIA_USER_AGENT", "")
        scoped = bool(source and sys.argv[-1:] == [source] and (value or user_agent))
        if trace is not None:
            from keltrace import safe_record
            safe_record(trace,dict(stage="referer",result="seen",observer="engine",url=trace.url,
                                   hasReferer=bool(value),refererDecision="configured" if scoped
                                   else "sourceMismatch" if value else "notReceived"))
        if trace is not None or scoped:
            from httptrace import install_requests_trace, install_urllib_trace, logical_request, referer_for
            referer = referer_for(source, value) if scoped else lambda _: None
            install_urllib_trace(trace, referer, source if scoped else "", user_agent)
            install_requests_trace(trace, referer, source if scoped else "", user_agent)
            original = yt_dlp.YoutubeDL.urlopen

            def observed(self, req):
                token = logical_request.set(getattr(req, "url", req if isinstance(req, str) else None))
                try:
                    if trace is not None:
                        return observe_request(lambda value: original(self, value), trace, req)
                    return original(self, req)
                finally:
                    logical_request.reset(token)

            yt_dlp.YoutubeDL.urlopen = observed
        yt_dlp.main()
