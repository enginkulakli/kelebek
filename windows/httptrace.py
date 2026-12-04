"""Observe headers assembled by yt-dlp's urllib HTTP connection, without logging values."""
from contextvars import ContextVar
from urllib.parse import urlsplit

from keltrace import request_stage, safe_record


logical_request = ContextVar("kelebek_logical_request", default=None)


def install_urllib_trace(trace):
    from yt_dlp.networking._urllib import HTTPHandler

    original = HTTPHandler.do_open

    def observed(handler, factory, request, **options):
        names = set()
        url = request.full_url

        def connection(*args, **kwargs):
            conn = factory(*args, **kwargs)
            putheader = conn.putheader

            def header(name, *values):
                putheader(name, *values)
                if isinstance(name, str):
                    names.add(name.lower())
                elif isinstance(name, bytes):
                    names.add(name.decode('ascii', errors='ignore').lower())

            conn.putheader = header
            return conn

        response = original(handler, connection, request, **options)
        status = response.status
        stage, detail = request_stage(logical_request.get() or url, trace.url)
        fields = dict(observer='engineTransport', url=url, candidateUrl=trace.url,
                      stage=stage, requestStage=detail, requestVerb=request.get_method(),
                      result='fail' if status >= 400 else 'seen', http=status)
        for key, name in [('hasReferer', 'referer'), ('hasOrigin', 'origin'),
                          ('hasUserAgent', 'user-agent'), ('hasCookie', 'cookie')]:
            fields[key] = name in names
        location = response.headers.get('Location')
        if status in (301, 302, 303, 307, 308) and location:
            from urllib.parse import urljoin
            fields['stage'] = 'redirect'
            try:
                target = urljoin(url, location)
                if urlsplit(target).scheme in ('http', 'https'):
                    fields['finalUrl'] = target
            except ValueError:
                pass
        safe_record(trace, fields)
        return response

    HTTPHandler.do_open = observed


def install_requests_trace(trace):
    from urllib.parse import urljoin

    try:
        from yt_dlp.networking._requests import RequestsHTTPAdapter
        from urllib3.connection import HTTPConnection
    except ImportError:
        return

    active = ContextVar('kelebek_http_headers', default=None)
    original_header = HTTPConnection.putheader
    original_request = HTTPConnection.request
    original_send = RequestsHTTPAdapter.send

    def header(connection, name, *values):
        original_header(connection, name, *values)
        names = active.get()
        if names is not None:
            names.add(name.lower() if isinstance(name, str) else name.decode('ascii', errors='ignore').lower())

    def request(connection, *args, **kwargs):
        # urllib3 may reconnect or retry. Keep the last request's emitted names.
        names = active.get()
        if names is not None:
            names.clear()
        return original_request(connection, *args, **kwargs)

    def send(adapter, prepared, *args, **kwargs):
        names = set()
        token = active.set(names)
        try:
            response = original_send(adapter, prepared, *args, **kwargs)
        finally:
            active.reset(token)

        # If the connection did not expose its headers, preserve the unknown state.
        status = response.status_code
        stage, detail = request_stage(logical_request.get() or prepared.url, trace.url)
        fields = dict(observer='engineTransport', url=prepared.url, candidateUrl=trace.url,
                      stage=stage, requestStage=detail, requestVerb=prepared.method,
                      result='fail' if status >= 400 else 'seen', http=status)
        if names:
            for key, name in [('hasReferer', 'referer'), ('hasOrigin', 'origin'),
                              ('hasUserAgent', 'user-agent'), ('hasCookie', 'cookie')]:
                fields[key] = name in names
        location = response.headers.get('Location')
        if status in (301, 302, 303, 307, 308) and location:
            fields['stage'] = 'redirect'
            try:
                fields['finalUrl'] = urljoin(prepared.url, location)
            except ValueError:
                pass
        safe_record(trace, fields)
        return response

    HTTPConnection.request = request
    HTTPConnection.putheader = header
    RequestsHTTPAdapter.send = send
