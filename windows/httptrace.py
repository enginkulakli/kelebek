"""Observe headers assembled by yt-dlp's urllib HTTP connection, without logging values."""
from contextvars import ContextVar
from urllib.parse import urlsplit

from keltrace import request_stage, safe_record


logical_request = ContextVar("kelebek_logical_request", default=None)


def referer_for(source, value):
    def origin(raw):
        try:
            parts = urlsplit(raw)
            if parts.scheme in ('http', 'https') and parts.hostname and parts.username is None:
                return parts.scheme, parts.hostname, parts.port or (443 if parts.scheme == 'https' else 80)
        except ValueError:
            pass
        return None

    allowed = origin(source)
    if not allowed or origin(value) != allowed or any(c in value for c in '\r\n'):
        return lambda _: None
    return lambda url: value if origin(url) == allowed else None


def install_urllib_trace(trace, referer=lambda _: None):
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

        value = referer(url)
        added = bool(value and not request.has_header('Referer'))
        if added:
            request.add_unredirected_header('Referer', value)
        try:
            response = original(handler, connection, request, **options)
        finally:
            if added:
                request.unredirected_hdrs.pop('Referer', None)
        if trace is None:
            return response
        status = response.status
        stage, detail = request_stage(logical_request.get() or url, trace.url)
        fields = dict(observer='engineTransport', url=url, candidateUrl=trace.url,
                      stage=stage, requestStage=detail, requestVerb=request.get_method(),
                      result='fail' if status >= 400 else 'seen', http=status)
        for key, name in [('hasReferer', 'referer'), ('hasOrigin', 'origin'),
                          ('hasUserAgent', 'user-agent'), ('hasCookie', 'cookie')]:
            fields[key] = name in names
        fields['refererDecision'] = 'applied' if added else 'existingHeader' if fields.get('hasReferer') else 'outsideScopeOrNotConfigured'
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


def install_requests_trace(trace, referer=lambda _: None):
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
        token = active.set(names if trace is not None else None)
        value = referer(prepared.url)
        added = bool(value and 'Referer' not in prepared.headers)
        if added:
            prepared.headers['Referer'] = value
        try:
            response = original_send(adapter, prepared, *args, **kwargs)
        finally:
            active.reset(token)
            if added:
                prepared.headers.pop("Referer", None)
        if trace is None:
            return response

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
        fields['refererDecision'] = 'applied' if added else 'existingHeader' if fields.get('hasReferer') else 'outsideScopeOrNotConfigured'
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
