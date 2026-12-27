installOverlayRelay(browser);
let recovery, retryTimer;
function scheduleRecovery(){
  if(!retryTimer)retryTimer=setTimeout(()=>{
    retryTimer=null;
    void recoverTransfers().catch(scheduleRecovery);
  },15000);
}
function recoverTransfers(){
  if(!recovery)recovery=drainTransfers().finally(()=>{recovery=null;});
  return recovery;
}
async function retryAborts(local){
    const aborts=Object.keys(local).filter(k=>k.startsWith('hlsAbort:'));
    for(const key of aborts){
      const jobId=key.slice('hlsAbort:'.length);
      if(Date.now()-local[key]<300000){
        scheduleRecovery();
        if(!local.pairKey)continue;
        const request={action:'browser-hls-abort',jobId};
        const reply=await browser.runtime.sendNativeMessage('tr.kelebek.indir',{key:local.pairKey,request});
        if(!reply?.ok || reply.jobId?.toLowerCase()!==jobId.toLowerCase())continue;
      }
      await browser.storage.local.remove(key);
    }
}
async function drainTransfers(){
    const local=await browser.storage.local.get(null);
    await retryAborts(local).catch(scheduleRecovery);
    const pending=Object.keys(local).filter(k=>k.startsWith('hlsFailure:'))
      .sort((a,b)=>local[b].event.at-local[a].event.at);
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
}
// Recover after a restart or tab close without polling idle installations.
browser.storage.onChanged?.addListener(changes=>{
  if(Object.keys(changes).some(k=>k.startsWith('hlsFailure:') || k.startsWith('hlsAbort:')))scheduleRecovery();
});
scheduleRecovery();
async function abortAbandoned(jobId){
  try{
    const reply=await transferBlocks({action:'browser-hls-abort',jobId},sendBlockFallback);
    if(reply?.ok && reply.jobId?.toLowerCase()===jobId.toLowerCase())return;
  }catch{}
  try{await browser.storage.local.set({['hlsAbort:'+jobId]:Date.now()});}catch{}
}
browser.runtime.onConnect?.addListener(port=>transferBlocks.watch(port,abortAbandoned));
browser.tabs?.onRemoved?.addListener(id=>transferBlocks.tabClosed(id,abortAbandoned));
let sources=()=>[];
try {sources=observeMedia(browser,true);} catch { /* Resource Timing remains available in the frame. */ }
// Only store opaque task IDs for the lifetime of this tab.
const tabJobs=new Map();
browser.tabs?.onRemoved?.addListener(id=>tabJobs.delete(id));
browser.runtime.onMessage.addListener((message,sender)=>{
  if(!sender.tab || !parseHttpUrl(sender.url || sender.tab.url)) return;
  if(message.action==='watch-job' || message.action==='restore-job'){
    const id=sender.tab.id;
    if(id==null || typeof message.key!=='string')return;
    const key=new URL(sender.url || sender.tab.url).origin+'|'+message.key;
    const jobs=tabJobs.get(id) || new Map();
    if(message.action==='watch-job'){
      if(message.jobId)jobs.set(key,message.jobId);else jobs.delete(key);
      if(jobs.size>48)jobs.delete(jobs.keys().next().value);
      tabJobs.set(id,jobs);
    }
    return Promise.resolve({jobId:jobs.get(key)});
  }
  if(message.action==='sources')return Promise.resolve(sources(sender));
  if(message.action==='browser-hls-chunk' && transferBlocks.hasStream(message.jobId))
    return transferBlocks(message,sendBlockFallback).catch(nativeFailure);
  if(!message.action?.startsWith('browser-hls-') && !['trace-state','trace','trace-open'].includes(message.action))
  if(['status','pause','resume','cancel'].includes(message.action) ? typeof message.jobId!=='string' : (!['probe','enqueue'].includes(message.action) || !parseHttpUrl(message.url))) return;
  return browser.storage.local.get('pairKey').then(async ({pairKey})=>{
    if(message.action==='browser-hls-begin')
      await browser.storage.local.get(null).then(retryAborts).catch(scheduleRecovery);
    if(!pairKey){void rememberBridge(browser,message,"pairing").catch(()=>{});return {stage:'Masaüstüne aktarım',reason:'pairing',error:'Safari araç çubuğundaki Kelebek simgesinden uygulamayı eşleştirin.'};}
    const candidate=['probe','enqueue'].includes(message.action);
    const context=candidate?(sources.refererDecision?.(sender,message.url) || {decision:'headersNotObserved'}):{};
    const events=(message.events||[]).map(e=>({...e,frame:sender.frameId}));
    if(candidate && message.traceSession){
      events.unshift({stage:'referer',result:'seen',observer:'browser',url:message.url,hasReferer:context.hasReferer,
        refererDecision:context.decision,componentCommit:typeof KELEBEK_SAFARI_COMMIT==='string'?KELEBEK_SAFARI_COMMIT:undefined,
        componentVersion:browser.runtime.getManifest?.().version});
    }
    const native=request=>browser.runtime.sendNativeMessage('tr.kelebek.indir',{key:pairKey,request});
    try{
      const result=message.action.startsWith('browser-hls-')
        ? await transferBlocks(message.action==='browser-hls-begin' && message.plan
          ? {...message,playerOrigin:new URL(sender.url || sender.tab.url).origin}:message,native,sender)
        : await native({...message,playerOrigin:(message.checkAccess || message.safariMP4) && sender.url
            ? new URL(sender.url).origin : undefined,referer:context.value,observedHLS:context.decision==='ready',events});
      if(message.action==='trace-state'){sources.watch?.(sender,result?.enabled);void recoverBridge(browser,result,msg=>browser.runtime.sendNativeMessage('tr.kelebek.indir',{key:pairKey,request:msg})).catch(()=>{});return {...result,http:sources.http?.(sender)||[]};}
      return result}
    catch{
      if(!events.some(e=>e.observer==='browserAcquisition'))void rememberBridge(browser,message,"connection").catch(()=>{});
      return nativeFailure();
    }
  });
});

function nativeFailure(){
  return {stage:'Masaüstüne aktarım',reason:'native-message',error:'Safari yerel iletişimi kesildi. Kelebek’in açık olduğunu kontrol edin.'};
}

async function sendBlockFallback(request){
  const {pairKey}=await browser.storage.local.get('pairKey');
  if(!pairKey)return {reason:'pairing',error:'Kelebek ile eşleştirin.'};
  return browser.runtime.sendNativeMessage('tr.kelebek.indir',{key:pairKey,request});
}
