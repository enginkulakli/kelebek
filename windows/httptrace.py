"""Observe headers assembled by yt-dlp's urllib HTTP connection, without logging values."""
from contextvars import ContextVar
from urllib.parse import urljoin, urlsplit, urlunsplit

from keltrace import request_stage, safe_record


logical_request = ContextVar("kelebek_logical_request", default=None)


def referer_for(source, value):
    def origin(raw):
        try:
            parts = urlsplit(raw)
            if parts.scheme in ('http', 'https') and parts.hostname and parts.username is None and parts.password is None:
                return parts.scheme.lower(), parts.hostname.lower(), parts.port or (443 if parts.scheme.lower() == 'https' else 80)
        except ValueError:
            pass
        return None

    source_origin = origin(source)
    ref_origin = origin(value)
    if not source_origin or not ref_origin or any(c in value for c in '\r\n'):
        return lambda _: None

    ref_parts = urlsplit(value)
    same_origin_ref = urlunsplit((ref_parts.scheme.lower(), ref_parts.netloc, ref_parts.path or '/', '', ''))
    cross_origin_ref = f'{ref_parts.scheme.lower()}://{ref_parts.netloc}/'
    allowed_urls = {source}
    hls_verified = urlsplit(source).path.lower().endswith('.m3u8')

    class Policy:
        def __call__(self, url):
            target_origin = origin(url)
            if not target_origin:
                return None
            logical_url = logical_request.get()
            in_scope = (
                url in allowed_urls
                or logical_url in allowed_urls
                or target_origin == source_origin
                or (hls_verified and (logical_url is not None or request_stage(url, source)[0] in ('manifest', 'segment')))
            )
            if not in_scope:
                return None
            return same_origin_ref if target_origin == ref_origin else cross_origin_ref

        def observe_response(self, url, status, headers):
            nonlocal hls_verified
            logical_url = logical_request.get()
            tracked = url in allowed_urls or logical_url in allowed_urls
            if status in (301, 302, 303, 307, 308) and (tracked or hls_verified):
                location = headers.get('Location') if headers else None
                if location:
                    try:
                        target = urljoin(url, location)
                        if origin(target) and len(allowed_urls) < 64:
                            allowed_urls.add(target)
                    except ValueError:
                        pass
            elif 200 <= status < 300 and tracked:
                ctype = (headers.get('Content-Type') if headers else '') or ''
                mime = ctype.split(';', 1)[0].strip().lower()
                path = urlsplit(url).path.lower()
                if path.endswith('.m3u8') or 'mpegurl' in mime or mime in ('', 'application/octet-stream', 'text/plain'):
                    hls_verified = True

    return Policy()


def install_urllib_trace(trace, referer=lambda _: None, source="", user_agent=""):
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
        # Apply the observed UA to the exact media URL. Redirects get their own headers.
        previous_ua = request.unredirected_hdrs.get('User-agent')
        scoped_ua = bool(user_agent and url == source)
        if scoped_ua:
            request.add_unredirected_header('User-agent', user_agent)
        try:
            response = original(handler, connection, request, **options)
        finally:
            if added:
                request.unredirected_hdrs.pop('Referer', None)
            if scoped_ua:
                if previous_ua is None:
                    request.unredirected_hdrs.pop('User-agent', None)
                else:
                    request.unredirected_hdrs['User-agent'] = previous_ua
        observe = getattr(referer, 'observe_response', None)
        if observe is not None:
            observe(url, response.status, response.headers)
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


def install_requests_trace(trace, referer=lambda _: None, source="", user_agent=""):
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
        previous_ua = prepared.headers.get('User-Agent')
        scoped_ua = bool(user_agent and prepared.url == source)
        if scoped_ua:
            prepared.headers['User-Agent'] = user_agent
        try:
            response = original_send(adapter, prepared, *args, **kwargs)
        finally:
            active.reset(token)
            if added:
                prepared.headers.pop("Referer", None)
            if scoped_ua:
                if previous_ua is None:
                    prepared.headers.pop('User-Agent', None)
                else:
                    prepared.headers['User-Agent'] = previous_ua
        observe = getattr(referer, 'observe_response', None)
        if observe is not None:
            observe(prepared.url, response.status_code, response.headers)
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
