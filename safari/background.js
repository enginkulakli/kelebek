installOverlayRelay(browser);
let recovering=false, retryTimer;
function scheduleRecovery(){
  if(!retryTimer)retryTimer=setTimeout(()=>{
    retryTimer=null;
    void recoverTransfers().catch(scheduleRecovery);
  },15000);
}
async function recoverTransfers(){
  if(recovering)return;
  recovering=true;
  try {
    const local=await browser.storage.local.get(null);
    const pending=Object.keys(local).filter(k=>k.startsWith('hlsFailure:'))
      .sort((a,b)=>local[b].event.at-local[a].event.at);
    if(!pending.length)return;
    const send=request=>browser.runtime.sendNativeMessage('tr.kelebek.indir',{key:local.pairKey,request});
    const fresh=pending.filter(k=>Date.now()/1000-local[k].event.at<86400).slice(0,16);
    for(const key of pending)if(!fresh.includes(key))await browser.storage.local.remove(key);
    if(!fresh.length)return;
    scheduleRecovery();
    if(!local.pairKey)return;
    const state=await send({action:'trace-state'});
    if(typeof state?.enabled!=='boolean')return;
    for(const key of fresh.reverse()){
      const {jobId,traceSession,event}=local[key];
      if(state.enabled && traceSession===state.session){
        const reply=await send({action:'trace',jobId,traceSession,events:[event]});
        if(!reply?.ok)break;
      }
      await browser.storage.local.remove(key);
    }
  } finally {recovering=false;}
}
// Recover after a restart or tab close without polling idle installations.
browser.storage.onChanged?.addListener(changes=>{
  if(Object.keys(changes).some(k=>k.startsWith('hlsFailure:')))scheduleRecovery();
});
scheduleRecovery();
let sources=()=>[];
try {sources=observeMedia(browser,true);} catch { /* Resource Timing remains available in the frame. */ }
browser.runtime.onMessage.addListener((message,sender)=>{
  if(!sender.tab || !parseHttpUrl(sender.url || sender.tab.url)) return;
  if(message.action==='sources')return Promise.resolve(sources(sender));
  if(!message.action?.startsWith('browser-hls-') && !['trace-state','trace','trace-open'].includes(message.action))
  if(message.action==='status' ? typeof message.jobId!=='string' : (!['probe','enqueue'].includes(message.action) || !parseHttpUrl(message.url))) return;
  return browser.storage.local.get('pairKey').then(async ({pairKey})=>{
    if(!pairKey){void rememberBridge(browser,message,"pairing").catch(()=>{});return {stage:'Masaüstüne aktarım',reason:'pairing',error:'Safari araç çubuğundaki Kelebek simgesinden uygulamayı eşleştirin.'};}
    const candidate=['probe','enqueue'].includes(message.action);
    const context=candidate?(sources.refererDecision?.(sender,message.url) || {decision:'headersNotObserved'}):{};
    const events=(message.events||[]).map(e=>({...e,frame:sender.frameId}));
    if(candidate && message.traceSession){
      events.unshift({stage:'referer',result:'seen',observer:'browser',url:message.url,hasReferer:context.hasReferer,
        refererDecision:context.decision,componentCommit:typeof KELEBEK_SAFARI_COMMIT==='string'?KELEBEK_SAFARI_COMMIT:undefined,
        componentVersion:browser.runtime.getManifest?.().version});
    }
    try{const result=await browser.runtime.sendNativeMessage('tr.kelebek.indir',{key:pairKey,request:{...message,referer:context.value,events}})
      if(message.action==='trace-state'){sources.watch?.(sender,result?.enabled);void recoverBridge(browser,result,msg=>browser.runtime.sendNativeMessage('tr.kelebek.indir',{key:pairKey,request:msg})).catch(()=>{});return {...result,http:sources.http?.(sender)||[]};}
      return result}
    catch{
      if(!events.some(e=>e.observer==='browserAcquisition'))void rememberBridge(browser,message,"connection").catch(()=>{});
      return {stage:'Masaüstüne aktarım',reason:'native-message',error:'Safari yerel iletişimi kesildi. Kelebek’in açık olduğunu kontrol edin.'};
    }
  });
});
