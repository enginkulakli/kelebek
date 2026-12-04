"""Offline verification for Referer scoping across JS, Swift, and Python transport."""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "windows"))

import httptrace  # noqa: E402


def test_python_policy():
    # 1. Cross-origin iframe with query -> multi-CDN HLS (entry -> 302 redirect -> child -> segment)
    iframe_ref = "https://iframe.example/embed/player?id=42&token=secret#autoplay"
    entry = "https://cdn1.example/live/master.m3u8?sig=abc"
    policy = httptrace.referer_for(entry, iframe_ref)
    assert policy(entry) == "https://iframe.example/"
    # 302 redirect to a second CDN origin
    redirect_target = "https://cdn2.example/edge/master.m3u8?node=2"
    policy.observe_response(entry, 302, {"Location": redirect_target})
    assert policy(redirect_target) == "https://iframe.example/"
    # Child playlist and segment on third/fourth CDN origins
    assert policy("https://cdn3.example/1080p/index.m3u8") == "https://iframe.example/"
    assert policy("https://cdn4.example/seg0.ts") == "https://iframe.example/"
    # Extensionless segment/key fetched inside yt-dlp logical_request
    tok = httptrace.logical_request.set("https://cdn5.example/chunk/0")
    try:
        assert policy("https://cdn5.example/chunk/0") == "https://iframe.example/"
    finally:
        httptrace.logical_request.reset(tok)

    # 2. Extensionless HLS entry verified via Content-Type; HTML page must NOT leak Referer
    extless = "https://cdn1.example/manifest?id=9"
    ext_policy = httptrace.referer_for(extless, iframe_ref)
    assert ext_policy(extless) == "https://iframe.example/"
    ext_policy.observe_response(extless, 200, {"Content-Type": "application/vnd.apple.mpegurl; charset=utf-8"})
    tok = httptrace.logical_request.set("https://cdn2.example/chunk/0")
    try:
        assert ext_policy("https://cdn2.example/chunk/0") == "https://iframe.example/"
    finally:
        httptrace.logical_request.reset(tok)

    html_page = "https://site.example/watch?v=1"
    html_policy = httptrace.referer_for(html_page, "https://site.example/home?q=1")
    assert html_policy(html_page) == "https://site.example/home"
    html_policy.observe_response(html_page, 200, {"Content-Type": "text/html; charset=UTF-8"})
    tok = httptrace.logical_request.set("https://unrelated.example/tracker")
    try:
        assert html_policy("https://unrelated.example/tracker") is None
    finally:
        httptrace.logical_request.reset(tok)

    # 3. Same-origin clean Referer is preserved verbatim; query/fragment are stripped
    same = "https://embed.example/hls/entry.m3u8"
    assert httptrace.referer_for(same, "https://embed.example/fixture-private-ref")(same) == "https://embed.example/fixture-private-ref"
    assert httptrace.referer_for(same, "https://embed.example/player?secret=1#t=9")(same) == "https://embed.example/player"

    # 4. Unsafe Referer values are rejected
    assert httptrace.referer_for(same, "https://user:pass@embed.example/player")(same) is None
    assert httptrace.referer_for(same, "https://embed.example/a\r\nX-Evil: 1")(same) is None
    print("PYTHON_HTTPTRACE_REFERER_OK")


def test_swift_context():
    swiftc = shutil.which("swiftc")
    if not swiftc:
        print("SWIFT_SKIPPED")
        return
    driver = """
import Foundation

@main struct RefererContextTest {
    static func fail(_ msg: String) -> Never {
        fputs(msg + "\\n", stderr)
        exit(1)
    }
    static func envFor(_ source: String, _ ref: String?, target: String? = nil) -> [String: String]? {
        guard let src = URL(string: source),
              let ctx = SafariRequestContext(source: src, value: ref) else { return nil }
        let p = Process()
        ctx.configure(p, for: target.flatMap(URL.init(string:)) ?? src)
        return p.environment
    }
    static func main() {
        // Cross-origin iframe with query -> sanitized origin + /
        let e1 = envFor("https://cdn.example/stream?id=7", "https://embed.example/player?v=1#t=5")
        guard e1?["KELEBEK_HLS_REFERER"] == "https://embed.example/",
              e1?["KELEBEK_HLS_SOURCE"] == "https://cdn.example/stream?id=7" else { fail("cross-origin failed") }

        // Same-origin with query -> strips query and fragment
        let e2 = envFor("https://embed.example/entry.m3u8", "https://embed.example/watch?token=abc#p")
        guard e2?["KELEBEK_HLS_REFERER"] == "https://embed.example/watch" else { fail("same-origin query strip failed") }

        // Same-origin clean -> preserved
        let e3 = envFor("http://127.0.0.1:8080/entry.m3u8", "http://127.0.0.1:8080/fixture-private-ref")
        guard e3?["KELEBEK_HLS_REFERER"] == "http://127.0.0.1:8080/fixture-private-ref" else { fail("same-origin clean failed") }

        // Unrelated target URL must not receive env vars
        let e4 = envFor("https://cdn.example/a.m3u8", "https://embed.example/", target: "https://other.example/b.m3u8")
        guard e4?["KELEBEK_HLS_REFERER"] == nil else { fail("target mismatch leaked referer") }

        // Userinfo / newline rejected
        if SafariRequestContext(source: URL(string: "https://cdn.example/a.m3u8")!, value: "https://u:p@embed.example/") != nil {
            fail("userinfo accepted")
        }
        if SafariRequestContext(source: URL(string: "https://cdn.example/a.m3u8")!, value: "https://embed.example/\\n") != nil {
            fail("newline accepted")
        }
        print("SWIFT_SAFARI_CONTEXT_OK")
    }
}
"""
    with tempfile.TemporaryDirectory() as tmp:
        tmp_path = Path(tmp)
        test_file = tmp_path / "test_context.swift"
        test_bin = tmp_path / "test_context"
        test_file.write_text(driver, encoding="utf8")
        subprocess.run(
            [
                swiftc, "-swift-version", "5", "-target", "arm64-apple-macos13",
                "-module-cache-path", str(tmp_path / "cache"), "-parse-as-library",
                str(ROOT / "mac/Engine.swift"), str(test_file), "-o", str(test_bin),
            ],
            check=True,
        )
        res = subprocess.run([str(test_bin)], check=True, capture_output=True, text=True)
        print(res.stdout.strip())


def test_js_extension():
    node = shutil.which("node")
    if node:
        res = subprocess.run([node, str(ROOT / "tests/extension.cjs")], cwd=ROOT, check=True, capture_output=True, text=True)
        print(res.stdout.strip())
        return
    jsc = Path("/System/Library/Frameworks/JavaScriptCore.framework/Versions/Current/Helpers/jsc")
    if not jsc.exists():
        print("JS_SKIPPED")
        return
    prelude = """
function URL(raw) {
  const m = String(raw).match(/^(https?):\\/\\/([^\\/?#]+)([^?#]*)(\\?[^#]*)?(#.*)?$/i);
  if (!m) throw new Error('Invalid URL');
  const scheme = m[1].toLowerCase();
  const authority = m[2];
  let hostport = authority, username = '', password = '';
  const at = authority.lastIndexOf('@');
  if (at >= 0) {
    const creds = authority.slice(0, at);
    hostport = authority.slice(at + 1);
    const colon = creds.indexOf(':');
    username = colon >= 0 ? creds.slice(0, colon) : creds;
    password = colon >= 0 ? creds.slice(colon + 1) : '';
  }
  const hostname = hostport.replace(/:\\d+$/, '').toLowerCase();
  this.protocol = scheme + ':';
  this.hostname = hostname;
  this.origin = scheme + '://' + hostport.toLowerCase();
  this.pathname = m[3] || '/';
  this.search = m[4] || '';
  this.hash = m[5] || '';
  this.username = username;
  this.password = password;
  this.href = raw;
  this.searchParams = { has() { return false; }, delete() {} };
  this.toString = () => raw;
}
function assertEq(a, b, msg) {
  if (JSON.stringify(a) !== JSON.stringify(b)) {
    throw new Error((msg || 'assertEq failed') + ': got ' + JSON.stringify(a) + ' expected ' + JSON.stringify(b));
  }
}
const noop = () => ({ addListener() {} });
let beforeFn, afterFn, msgFn;
var sentPayloads = [];
var browser = {
  webRequest: {
    onBeforeSendHeaders: { addListener(fn) { beforeFn = fn; } },
    onHeadersReceived: { addListener(fn) { afterFn = fn; } },
  },
  tabs: { onRemoved: noop(), sendMessage() { return Promise.resolve(); } },
  storage: { local: { async get() { return { pairKey: 'fixture-key' }; } } },
  runtime: {
    getManifest() { return { version: '0.3.5' }; },
    onMessage: { addListener(fn) { msgFn = fn; } },
    sendNativeMessage(id, payload) {
      sentPayloads.push(payload);
      return Promise.resolve({ title: 'Test', formats: [{ id: 'best', label: 'Best' }] });
    }
  }
};
function importScripts() {}
"""
    checks = """
// 1. Cross-origin iframe with query + Cookie -> sanitized origin Referer
const sender = { tab: { id: 1, url: 'https://top-site.example/movie' }, frameId: 5, documentId: 'doc5', url: 'https://iframe-player.example/embed?id=42&secret=1' };
const manifestUrl = 'https://cdn-hls.example/stream/playlist?token=abc';
beforeFn({
  url: manifestUrl, tabId: 1, frameId: 5, requestId: 'r1', method: 'GET', type: 'xmlhttprequest',
  requestHeaders: [{ name: 'Referer', value: sender.url }, { name: 'Cookie', value: 'cf=1' }]
});
afterFn({
  url: manifestUrl, tabId: 1, frameId: 5, requestId: 'r1', method: 'GET', statusCode: 200,
  documentId: 'doc5', documentUrl: sender.url,
  responseHeaders: [{ name: 'Content-Type', value: 'application/vnd.apple.mpegurl' }]
});
const dec = sources.refererDecision(sender, manifestUrl);
assertEq(dec.decision, 'credentialedRequest', 'decision');
assertEq(dec.value, 'https://iframe-player.example/', 'cross-origin sanitized value');

// 2. Same-origin with query & hash -> strips query & hash, keeps pathname
const sameManifest = 'https://iframe-player.example/hls/master.m3u8';
beforeFn({
  url: sameManifest, tabId: 1, frameId: 5, requestId: 'r2', method: 'GET', type: 'xmlhttprequest',
  requestHeaders: [{ name: 'Referer', value: 'https://iframe-player.example/embed?id=42#t=9' }]
});
afterFn({
  url: sameManifest, tabId: 1, frameId: 5, requestId: 'r2', method: 'GET', statusCode: 200,
  documentId: 'doc5', documentUrl: sender.url, responseHeaders: []
});
assertEq(sources.referer(sender, sameManifest), 'https://iframe-player.example/embed', 'same-origin query stripped');

// 3. headerNotVisible -> falls back to frame origin
beforeFn({ url: manifestUrl, tabId: 1, frameId: 5, requestId: 'r3', method: 'GET', type: 'xmlhttprequest', requestHeaders: [] });
afterFn({
  url: manifestUrl, tabId: 1, frameId: 5, requestId: 'r3', method: 'GET', statusCode: 200,
  documentId: 'doc5', documentUrl: sender.url,
  responseHeaders: [{ name: 'Content-Type', value: 'application/vnd.apple.mpegurl' }]
});
const hidden = sources.refererDecision(sender, manifestUrl);
assertEq(hidden.decision, 'headerNotVisible', 'headerNotVisible decision');
assertEq(hidden.value, 'https://iframe-player.example/', 'headerNotVisible fallback');

// 4. Non-matching frame stays rejected
assertEq(sources.refererDecision({ ...sender, frameId: 9 }, manifestUrl).decision, 'noMatchingFrameRequest', 'wrong frame');
assertEq(sources.refererDecision({ ...sender, frameId: 9 }, manifestUrl).value, undefined, 'wrong frame no value');

// 6. Run full tests/extension.cjs assertions under jsc
const __extCjs = %s;
const __assert = Object.assign(
  (cond, msg) => { if (!cond) throw new Error(msg || 'assert failed'); },
  {
    equal(a, b, msg) { if (a !== b) throw new Error((msg || 'equal') + ': ' + a + ' !== ' + b); },
    deepEqual(a, b, msg) { assertEq(a, b, msg || 'deepEqual'); },
  }
);
const __fs = { readFileSync(p) { return __files[p]; } };
const __vm = {
  createContext(obj) { return obj; },
  runInContext(code, ctx) {
    const keys = Object.keys(ctx);
    const vals = keys.map(k => ctx[k]);
    const fn = new Function(...keys, code + '; return { mediaType, mediaCandidates, mediaKind, observeMedia, probeReason };');
    Object.assign(ctx, fn(...vals));
  }
};
const __files = { 'extension/source.js': %s, 'extension/background.js': %s };
function require(name) {
  if (name === 'node:assert/strict') return __assert;
  if (name === 'node:fs') return __fs;
  if (name === 'node:vm') return __vm;
  throw new Error('Unsupported require: ' + name);
}
var console = { log() {} };
(new Function('require', 'console', __extCjs))(require, console);

// 5. safari/background.js native bridge payload
const res = msgFn({ action: 'probe', url: sameManifest, traceSession: 'aaaaaaaaaaaaaaaaaaaa', jobId: '11111111-1111-4111-8111-111111111111' }, sender);
res.then(() => {
  assertEq(sentPayloads.length, 1, 'native sent');
  assertEq(sentPayloads[0].request.referer, 'https://iframe-player.example/embed', 'native referer');
  assertEq(sentPayloads[0].request.events[0].refererDecision, 'ready', 'event decision');
  print('JSC_SAFARI_EXTENSION_OK');
}).catch(e => { print('ERR:' + e); quit(1); });
""" % (
        __import__("json").dumps((ROOT / "tests/extension.cjs").read_text(encoding="utf8")),
        __import__("json").dumps((ROOT / "extension/source.js").read_text(encoding="utf8")),
        __import__("json").dumps((ROOT / "extension/background.js").read_text(encoding="utf8")),
    )
    script = prelude + "\n" + (ROOT / "extension/source.js").read_text(encoding="utf8") + "\n" + (ROOT / "safari/background.js").read_text(encoding="utf8") + "\n" + checks
    with tempfile.NamedTemporaryFile("w", suffix=".js", delete=False, encoding="utf8") as f:
        f.write(script)
        path = f.name
    try:
        res = subprocess.run([str(jsc), path], capture_output=True, text=True)
        assert res.returncode == 0 and "JSC_SAFARI_EXTENSION_OK" in res.stdout, (res.returncode, res.stdout, res.stderr)
        print(res.stdout.strip())
    finally:
        os.unlink(path)


if __name__ == "__main__":
    test_python_policy()
    test_swift_context()
    test_js_extension()
