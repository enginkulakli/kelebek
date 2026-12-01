importScripts('source.js');
installOverlayRelay(chrome);
const host = 'tr.kelebek.indir';
const observed = new Map();
const frameKey = d => d.tabId + ':' + d.frameId;
function mediaType(url, type) {
  if (!parseHttpUrl(url)) return false;
  return /\.(mp4|webm|m3u8|mpd)$/i.test(new URL(url).pathname) ||
    /^(video\/(mp4|webm)|application\/(vnd\.apple\.mpegurl|x-mpegurl|dash\+xml))(;|$)/i.test(type || '');
}
chrome.webRequest.onHeadersReceived.addListener(d => {
  const key = frameKey(d);
  if (d.type === 'main_frame' || d.type === 'sub_frame') observed.delete(key);
  const type = d.responseHeaders?.find(h => h.name.toLowerCase() === 'content-type')?.value;
  if (d.tabId < 0 || d.statusCode >= 400 || !mediaType(d.url,type)) return;
  const entry = {url:d.url, time:Date.now(), doc:d.documentId};
  observed.set(key,[entry,...(observed.get(key)||[]).filter(x => x.url !== d.url)].slice(0,8));
}, {urls:['http://*/*','https://*/*']}, ['responseHeaders']);
chrome.tabs.onRemoved.addListener(id => {
  for (const key of observed.keys()) if (key.startsWith(id+':')) observed.delete(key);
});
chrome.runtime.onMessage.addListener((m,s,reply) => {
  if (!s.tab || !parseHttpUrl(s.url)) return false;
  if (m.action === 'sources') {
    const entries = observed.get(frameKey({tabId:s.tab.id,frameId:s.frameId})) || [];
    reply(entries.filter(x => (x.doc === undefined || x.doc === s.documentId) && Date.now()-x.time<90000).map(x=>x.url));
    return false;
  }
  if (m.action === 'status' ? typeof m.jobId !== 'string' : (!['probe','enqueue'].includes(m.action) || !parseHttpUrl(m.url))) return false;
  chrome.runtime.sendNativeMessage(host,{action:m.action,url:m.url,format:m.format||'best',title:m.title,quality:m.quality,jobId:m.jobId},r=>{
    reply(chrome.runtime.lastError ? {error:'Kelebek uygulamasını Uygulamalar klasörüne taşıyıp bir kez açın.'} : r);
  });
  return true;
});
