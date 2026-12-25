"""Bundled, read-only resolver. Transfers remain owned by URLSession."""
import json
import re
from urllib.parse import urlsplit
from yt_dlp import YoutubeDL


class Quiet:
    def debug(self, msg): pass
    def warning(self, msg): pass
    def error(self, msg): pass


def resolve(video_id):
    if not re.fullmatch(r'[A-Za-z0-9_-]{11}', video_id):
        return '[]'
    opts = dict(quiet=True, logger=Quiet(), noplaylist=True, cachedir=False,
                socket_timeout=12, retries=1, extractor_retries=1,
                js_runtimes={}, remote_components=set(),
                skip_download=True, ignore_no_formats_error=True,
                ffmpeg_location='/unavailable')
    with YoutubeDL(opts) as ydl:
        info = ydl.extract_info('https://www.youtube.com/watch?v='+video_id, download=False, process=False)
    if (info.get('id') != video_id or info.get('is_live') or info.get('has_drm')
            or info.get('availability') not in (None,'public','unlisted')
            or info.get('age_limit',0) >= 18 or info.get('downloadable') is False):
        return '[]'
    formats = []
    for f in info.get('formats', []):
        link = f.get('url','')
        parsed = urlsplit(link)
        if (parsed.scheme != 'https' or not (parsed.hostname or '').endswith('.googlevideo.com')
                or f.get('has_drm') or f.get('protocol') not in (None,'https')
                or f.get('fragments') or parsed.path != '/videoplayback'):
            continue
        video, audio = f.get('vcodec') or '', f.get('acodec') or ''
        if video.startswith(('avc1','hvc1','av01')) and audio=='none' and f.get('height'):
            formats.append(dict(url=link,codec=video,height=f['height'],rate=f.get('tbr') or 0))
        if audio.startswith('mp4a') and video=='none' and not f.get('format_id','').endswith('-drc'):
            formats.append(dict(url=link,codec=audio,height=0,rate=f.get('abr') or f.get('tbr') or 0,
                                preference=f.get('language_preference') or 0))
    return json.dumps(formats)
