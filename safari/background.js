installOverlayRelay(browser);
let sources=()=>[];
try {sources=observeMedia(browser,true);} catch { /* Resource Timing remains available in the frame. */ }
browser.runtime.onMessage.addListener((message,sender)=>{
  if(!sender.tab || !parseHttpUrl(sender.url || sender.tab.url)) return;
  if(message.action==='sources')return Promise.resolve(sources(sender));
  if(!['trace-state','trace','trace-open'].includes(message.action))
  if(message.action==='status' ? typeof message.jobId!=='string' : (!['probe','enqueue'].includes(message.action) || !parseHttpUrl(message.url))) return;
  return browser.storage.local.get('pairKey').then(async ({pairKey})=>{
    if(!pairKey){void rememberBridge(browser,message,"pairing").catch(()=>{});return {stage:'Masaüstüne aktarım',error:'Safari araç çubuğundaki Kelebek simgesinden uygulamayı eşleştirin.'};}
    const candidate=['probe','enqueue'].includes(message.action);
    const context=candidate?(sources.refererDecision?.(sender,message.url) || {decision:'headersNotObserved'}):{};
    const events=(message.events||[]).map(e=>({...e,frame:sender.frameId}));
    if(candidate && message.traceSession){
      events.unshift({stage:'referer',result:'seen',observer:'browser',url:message.url,hasReferer:context.hasReferer,hasUserAgent:Boolean(context.userAgent),
        refererDecision:context.decision,componentCommit:typeof KELEBEK_SAFARI_COMMIT==='string'?KELEBEK_SAFARI_COMMIT:undefined,
        componentVersion:browser.runtime.getManifest?.().version});
    }
    try{const result=await browser.runtime.sendNativeMessage('tr.kelebek.indir',{key:pairKey,request:{...message,referer:context.value,userAgent:context.userAgent,events}})
      if(message.action==='trace-state'){sources.watch?.(sender,result?.enabled);void recoverBridge(browser,result,msg=>browser.runtime.sendNativeMessage('tr.kelebek.indir',{key:pairKey,request:msg})).catch(()=>{});return {...result,http:sources.http?.(sender)||[]};}
      return result}
    catch{void rememberBridge(browser,message,"connection").catch(()=>{});return {stage:'Masaüstüne aktarım',error:'Kelebek’e ulaşılamadı. Uygulamayı açıp eşleştirmeyi kontrol edin.'}}
  });
});
