// Derived from vanloctech/youwee (MIT), see LICENSE.
  const ALLOWLIST_HOSTS = [
    'youtube.com',
    'youtu.be',
    'music.youtube.com',
    'tiktok.com',
    'instagram.com',
    'facebook.com',
    'fb.watch',
    'x.com',
    'twitter.com',
    'vimeo.com',
    'twitch.tv',
    'clips.twitch.tv',
    'bilibili.com',
    'b23.tv',
    'dailymotion.com',
    'dai.ly',
    'soundcloud.com',
  ];

  const YOUTUBE_HOSTS = new Set([
    'youtube.com',
    'www.youtube.com',
    'm.youtube.com',
    'music.youtube.com',
    'youtu.be',
  ]);

  function normalizeHost(hostname) {
    return String(hostname || '')
      .toLowerCase()
      .replace(/^www\./, '');
  }

  function hostMatches(hostname, allowlistHost) {
    const normalizedHost = normalizeHost(hostname);
    const normalizedAllowlistHost = normalizeHost(allowlistHost);
    return (
      normalizedHost === normalizedAllowlistHost ||
      normalizedHost.endsWith(`.${normalizedAllowlistHost}`)
    );
  }

  function parseHttpUrl(rawUrl) {
    try {
      const parsed = new URL(rawUrl);
      if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') {
        return null;
      }
      return parsed;
    } catch {
      return null;
    }
  }

  function isYouTubeUrl(rawUrl) {
    const parsed = parseHttpUrl(rawUrl);
    if (!parsed) return false;
    return YOUTUBE_HOSTS.has(parsed.hostname.toLowerCase());
  }

  function isAllowlistedUrl(rawUrl) {
    const parsed = parseHttpUrl(rawUrl);
    if (!parsed) return false;
    const host = parsed.hostname.toLowerCase();
    return ALLOWLIST_HOSTS.some((allowlistHost) => hostMatches(host, allowlistHost));
  }

  function normalizeVideoUrl(rawUrl) {
    const parsed = parseHttpUrl(rawUrl);
    if (!parsed) return rawUrl;

    const host = parsed.hostname.toLowerCase();
    if (YOUTUBE_HOSTS.has(host)) {
      const hasVideoId = parsed.searchParams.has('v') || host === 'youtu.be';
      if (hasVideoId) {
        parsed.searchParams.delete('list');
        parsed.searchParams.delete('index');
      }
    }

    return parsed.toString();
  }



// Relay only overlay visibility within the sender's tab. The top document holds the
// state so that replacing an iframe or suspending the background worker preserves it.
function installOverlayRelay(api) {
  if (!api.tabs?.sendMessage) return;
  api.runtime.onMessage.addListener((message, sender, reply) => {
    if (!sender.tab || !['overlay-read','overlay-hide','overlay-reset'].includes(message.action)) return false;
    if (message.action==='overlay-reset' && sender.frameId!==0) return false;
    const read=message.action==='overlay-read';
    const value={action:read?'overlay-state':message.action==='overlay-hide'?'overlay-hidden':'overlay-visible'};
    const result=read ? api.tabs.sendMessage(sender.tab.id,value,{frameId:0}) : api.tabs.sendMessage(sender.tab.id,value);
    Promise.resolve(result).then(reply,()=>reply(undefined));
    return true;
  });
}

function mediaCandidates(page,src,source,sources){
        const explicit=[src,source].filter(u=>parseHttpUrl(u));
        const observed=[...new Set((sources||[]).filter(u=>parseHttpUrl(u)))];
        const manifests=observed.filter(u=>/\.(m3u8|mpd)$/i.test(new URL(u).pathname));
        const media=manifests.length?manifests:observed;
        return new Set([...(isAllowlistedUrl(page)?[page]:[]),...explicit,...media,page]);
}
function mediaType(url, type) {
  if (!parseHttpUrl(url)) return false;
  return /\.(mp4|webm|m3u8|mpd)$/i.test(new URL(url).pathname) ||
    /^(video\/(mp4|webm)|application\/(vnd\.apple\.mpegurl|x-mpegurl|dash\+xml))(;|$)/i.test(type || '');
}

function observeMedia(api){
const observed = new Map();
const frameKey = d => d.tabId + ':' + d.frameId;
api.webRequest?.onHeadersReceived.addListener(d => {
  const key = frameKey(d);
  if (d.type === 'main_frame' || d.type === 'sub_frame') observed.delete(key);
  const type = d.responseHeaders?.find(h => h.name.toLowerCase() === 'content-type')?.value;
  if (d.tabId < 0 || d.statusCode < 200 || d.statusCode >= 300 || !mediaType(d.url,type)) return;
  const entry = {url:d.url, time:Date.now(), doc:d.documentId};
  observed.set(key,[entry,...(observed.get(key)||[]).filter(x => x.url !== d.url)].slice(0,8));
}, {urls:['http://*/*','https://*/*']}, ['responseHeaders']);
api.tabs?.onRemoved?.addListener(id => {
  for (const key of observed.keys()) if (key.startsWith(id+':')) observed.delete(key);
});

  return sender=>(observed.get(frameKey({tabId:sender.tab.id,frameId:sender.frameId}))||[])
    .filter(x=>(!x.doc || !sender.documentId || x.doc===sender.documentId) && Date.now()-x.time<90000)
    .map(x=>x.url);
}
