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
        const observations=(sources || []).map(x=>typeof x==='string'?{url:x}:x).filter(x=>parseHttpUrl(x?.url));
        const manifests=observations.filter(x=>['HLS','DASH'].includes(mediaKind(x.url,x.type)));
        const media=(manifests.length?manifests:observations).map(x=>x.url);
        return new Set([...(isAllowlistedUrl(page)?[page]:[]),...explicit,...media,page]);
}
function mediaKind(url,type='') {
  const path=parseHttpUrl(url)?.pathname.toLowerCase();
  if (!path || /\.(m4s|ts|cmfv|cmfa)$/.test(path)) return '';
  const mime=type.toLowerCase().split(';')[0].trim();
  if (path.endsWith('.m3u8') || /^(application|audio)\/(x-|vnd\.apple\.)?mpegurl$/.test(mime)) return 'HLS';
  if (path.endsWith('.mpd') || mime==='application/dash+xml') return 'DASH';
  if (path.endsWith('.mp4') || mime==='video/mp4') return 'MP4';
  if (path.endsWith('.webm') || mime==='video/webm') return 'WebM';
  return '';
}
function mediaType(url,type){return Boolean(mediaKind(url,type));}

function frameResources() {
  if (typeof performance==='undefined' || !performance.getEntriesByType) return [];
  return performance.getEntriesByType('resource')
    .filter(e=>mediaType(e.name,e.contentType))
    .map(e=>({url:e.name,type:e.contentType || ''}));
}

function observeMedia(api){
  const frames=new Map();
  const key=(tab,frame)=>tab+':'+frame;
  api.webRequest?.onHeadersReceived.addListener(d=>{
    const id=key(d.tabId,d.frameId);
    if (d.type==='main_frame' || d.type==='sub_frame') frames.delete(id);
    const type=d.responseHeaders?.find(h=>h.name.toLowerCase()==='content-type')?.value || '';
    const kind=mediaKind(d.url,type);
    if (d.tabId<0 || d.statusCode<200 || d.statusCode>=300 || !kind) return;
    const group=kind==='HLS' || kind==='DASH'?'manifests':'files';
    const frame=frames.get(id) || {manifests:[],files:[]};
    frame[group]=[{url:d.url,type,doc:d.documentId},...frame[group].filter(x=>x.url!==d.url)].slice(0,8);
    frames.set(id,frame);
  },{urls:['http://*/*','https://*/*']},['responseHeaders']);
  api.tabs?.onRemoved?.addListener(tab=>{
    for(const id of frames.keys()) if(id.startsWith(tab+':')) frames.delete(id);
  });
  return sender=>{
    const frame=frames.get(key(sender.tab.id,sender.frameId));
    return frame?[...frame.manifests,...frame.files].filter(x=>!x.doc || !sender.documentId || x.doc===sender.documentId):[];
  };
}
