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

function probeReason(result){
  if(['http404','http403','http401','http410','format','drm','network','unsupported'].includes(result?.reason))return result.reason;
  const message=result?.error || '';
  const status=message.match(/HTTP(?: Error)? (404|403|401|410)\b/i);
  if(status)return 'http'+status[1];
  if(/desteklenmiyor|unsupported url/i.test(message))return 'unsupported';
  if(/formatı sunmadı|format (?:kaynakta|artık) kullanılamıyor|requested format is not available/i.test(message) ||
     (!message && Array.isArray(result?.formats) && !result.formats.length))return 'format';
  if(/drm/i.test(message))return 'drm';
  if(/ağ bağlantısı/i.test(message))return 'network';
  return 'unknown';
}
function probeReasonLabel(reason){
  if(reason.startsWith('http'))return 'HTTP '+reason.slice(4);
  return {unsupported:'çıkarıcı desteklemiyor',format:'uygun biçim yok',network:'ağ hatası',drm:'DRM koruması',unknown:'nedeni belirlenemedi'}[reason];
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
    .map(e=>({url:e.name,type:e.contentType || '',at:(performance.timeOrigin+e.startTime)/1000,http:e.responseStatus||undefined,method:'timing'}));
}

function observeMedia(api, safariDiagnostics=false){
  const frames=new Map(), watching=new Set(), responses=new Map();
  const key=(tab,frame)=>tab+':'+frame;
  const pending=new Map(), contexts=new Map(), usable=new Map();
  // Read only these names, never copy header values into the trace.
  try { api.webRequest?.onBeforeSendHeaders?.addListener(d=>{
    const id=key(d.tabId,d.frameId);
    if(!d.requestHeaders)return;
    const url=parseHttpUrl(d.url);
    if(safariDiagnostics && d.tabId>=0 && d.method==='GET' && url &&
       !['main_frame','sub_frame','stylesheet','font','image'].includes(d.type) &&
       !/\.(ts|m4s|cmfv|cmfa|js|css|png|jpe?g|gif|webp|svg|woff2?|ico)$/i.test(url.pathname)){
      const header=d.requestHeaders.find(h=>h.name.toLowerCase()==='referer')?.value;
      const ref=parseHttpUrl(header);
      const userAgent=d.requestHeaders.find(h=>h.name.toLowerCase()==='user-agent')?.value;
      const credentials=d.requestHeaders.some(h=>/^(cookie|authorization)$/i.test(h.name));
      let decision='ready', value;
      if(header==null)decision='headerNotVisible';
      else if(!ref || ref.username || ref.password)decision='unsafeReferer';
      else if(ref.origin!==url.origin){
        decision=credentials?'credentialedRequest':'crossOrigin';
        value=ref.origin+'/';
      }else{
        decision=credentials?'credentialedRequest':'ready';
        value=(ref.search || ref.hash)?ref.origin+ref.pathname:header;
      }
      contexts.set(d.requestId,{id,url:d.url,hasReferer:header!=null,userAgent,decision,value,at:Date.now()});
      if(contexts.size>256)contexts.delete(contexts.keys().next().value);
    }
    if(!watching.has(id))return;
    const names=new Set(d.requestHeaders.map(h=>h.name.toLowerCase()));
    pending.set(d.requestId,{id,hasReferer:names.has('referer'),hasOrigin:names.has('origin'),hasUserAgent:names.has('user-agent')});
    if(safariDiagnostics)pending.get(d.requestId).hasCookie=names.has('cookie');
    if(pending.size>256)pending.delete(pending.keys().next().value);
  },{urls:['http://*/*','https://*/*']},['requestHeaders']); } catch { /* Some Safari versions expose responses only. */ }
  api.webRequest?.onHeadersReceived.addListener(d=>{
    const id=key(d.tabId,d.frameId);
    if (d.type==='main_frame' || d.type==='sub_frame'){frames.delete(id);responses.delete(id);watching.delete(id);usable.delete(id);}
    const type=d.responseHeaders?.find(h=>h.name.toLowerCase()==='content-type')?.value || '';
    const kind=mediaKind(d.url,type);
    const observed=contexts.get(d.requestId);contexts.delete(d.requestId);
    if(observed?.id===id && observed.url===d.url && d.statusCode>=200 && d.statusCode<300 && ['HLS','MP4','WebM'].includes(kind)){
      const prior=usable.get(id)||[];usable.delete(id);usable.set(id,[observed,...prior.filter(x=>x.url!==d.url)].slice(0,8));
      if(usable.size>64)usable.delete(usable.keys().next().value);
    }
    const saved=pending.get(d.requestId);pending.delete(d.requestId);
    const context=watching.has(id)?{observer:'browser',requestVerb:d.method}: {};
    if(saved?.id===id && watching.has(id)){
      for(const k of ['hasReferer','hasOrigin','hasUserAgent'])context[k]=saved[k];
      if(safariDiagnostics)context.hasCookie=saved.hasCookie;
    }
    const segment=/\.(ts|m4s|cmfv|cmfa)$/i.test(parseHttpUrl(d.url)?.pathname || '');
    if(watching.has(id) && (segment || kind || d.type==='media') && d.statusCode>=200){
      const stage=d.statusCode>=300 && d.statusCode<400?'redirect':segment?'segment':['HLS','DASH'].includes(kind)?'manifest':'http';
      responses.set(id,[...(responses.get(id)||[]),{...context,stage,result:d.statusCode<400?'seen':'fail',url:d.url,http:d.statusCode,media:kind || 'unknown',at:Date.now()/1000}].slice(-24));
    }
    if (d.tabId<0 || d.statusCode<200 || d.statusCode>=300 || !kind) return;
    const group=kind==='HLS' || kind==='DASH'?'manifests':'files';
    const frame=frames.get(id) || {manifests:[],files:[]};
    frame[group]=[{...context,url:d.url,type,at:Date.now()/1000,method:"network",http:d.statusCode,documentUrl:d.documentUrl,doc:d.documentId,parent:d.parentFrameId},...frame[group].filter(x=>x.url!==d.url)].slice(0,8);
    frames.set(id,frame);
  },{urls:['http://*/*','https://*/*']},['responseHeaders']);
  api.webRequest?.onBeforeRedirect?.addListener(d=>{
    const id=key(d.tabId,d.frameId);
    if(!watching.has(id))return;
    const hit=(responses.get(id)||[]).slice().reverse().find(e=>e.stage==='redirect' && e.url===d.url && e.http===d.statusCode && !e.finalUrl);
    if(hit && parseHttpUrl(d.redirectUrl))hit.finalUrl=d.redirectUrl;
  },{urls:['http://*/*','https://*/*']});
  api.tabs?.onRemoved?.addListener(tab=>{
    for(const cache of [frames,watching,responses,usable]) for(const id of cache.keys()) if(id.startsWith(tab+':')) cache.delete(id);
  });
  const sources=sender=>{
    const frame=frames.get(key(sender.tab.id,sender.frameId));
    return frame?[...frame.manifests,...frame.files].filter(x=>(!x.doc || !sender.documentId || x.doc===sender.documentId) && (!x.documentUrl || !sender.url || x.documentUrl.split('#')[0]===sender.url.split('#')[0])):[];
  };
  sources.refererDecision=(sender,url)=>{
    const match=sources(sender).find(candidate=>candidate.url===url);
    if(!match || !['HLS','MP4','WebM'].includes(mediaKind(url,match.type)))return {decision:'noMatchingFrameRequest'};
    const fallback=()=>{
      const frame=parseHttpUrl(sender.url || match.documentUrl);
      const target=parseHttpUrl(url);
      if(!frame || !target || frame.username || frame.password)return undefined;
      return frame.origin===target.origin?frame.origin+frame.pathname:frame.origin+'/';
    };
    const entry=usable.get(key(sender.tab.id,sender.frameId))?.find(x=>x.url===url);
    if(!entry)return {decision:'headersNotObserved',value:safariDiagnostics?fallback():undefined};
    const {hasReferer,userAgent,decision,value}=entry;
    if(Date.now()-entry.at>=1800000)return {hasReferer,decision:'observationExpired'};
    if(decision==='headerNotVisible' && safariDiagnostics)return {hasReferer,userAgent,decision,value:fallback()};
    return {hasReferer,userAgent,decision,value};
  };
  sources.referer=(sender,url)=>sources.refererDecision(sender,url).value;
  sources.watch=(sender,on)=>{
    const id=key(sender.tab.id,sender.frameId);
    if(on)watching.add(id);else{watching.delete(id);responses.delete(id);}
  };
  sources.http=sender=>responses.get(key(sender.tab.id,sender.frameId)) || [];
  return sources;
}

// Keep only failed bridge operations from a confirmed diagnostic session.
// A reconnect to a different session discards them.
async function recoverBridge(api,state,nativeSend){
  const saved=(await api.storage.local.get('bridgeFailures')).bridgeFailures || [];
  if(!saved.length)return;
  for(const failure of saved){
    if(state.enabled && failure.session===state.session){
      await nativeSend({action:'trace',jobId:failure.id,events:[{at:failure.at,stage:'bridge',result:'fail',reason:failure.reason}]});
    }
  }
  await api.storage.local.remove('bridgeFailures');
}
async function rememberBridge(api,message,reason){
  if(!message.traceSession || !/^[a-f0-9]{20}$/.test(message.traceSession) || !/^[a-f0-9-]{36}$/i.test(message.jobId||''))return;
  const saved=(await api.storage.local.get('bridgeFailures')).bridgeFailures || [];
  await api.storage.local.set({bridgeFailures:[...saved.filter(e=>e.id!==message.jobId).slice(-7),{id:message.jobId,at:Date.now()/1000,session:message.traceSession,reason}]});
}
