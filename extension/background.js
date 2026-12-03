importScripts('source.js');
installOverlayRelay(chrome);
const host = 'tr.kelebek.indir';
const sources=observeMedia(chrome);
chrome.runtime.onMessage.addListener((m,s,reply) => {
  if (!s.tab || !parseHttpUrl(s.url)) return false;
  if (m.action === 'sources') {
    reply(sources(s));
    return false;
  }
  if(!['trace-state','trace','trace-open'].includes(m.action))
  if (m.action === 'status' ? typeof m.jobId !== 'string' : (!['probe','enqueue'].includes(m.action) || !parseHttpUrl(m.url))) return false;
  chrome.runtime.sendNativeMessage(host,{action:m.action,url:m.url,format:m.format||'best',title:m.title,quality:m.quality,jobId:m.jobId,events:(m.events||[]).map(e=>({...e,frame:s.frameId}))},r=>{
    if(chrome.runtime.lastError)void rememberBridge(chrome,m,"connection").catch(()=>{});
    if(m.action==='trace-state' && !chrome.runtime.lastError){sources.watch(s,r?.enabled);void recoverBridge(chrome,r,msg=>chrome.runtime.sendNativeMessage(host,msg)).catch(()=>{});reply({...r,http:sources.http(s)});return;}
    reply(chrome.runtime.lastError ? {stage:'Masaüstüne aktarım',error:'Kelebek uygulamasını Uygulamalar klasörüne taşıyıp bir kez açın.'} : r);
  });
  return true;
});
