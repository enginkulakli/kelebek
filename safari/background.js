installOverlayRelay(browser);
let sources=()=>[];
try {sources=observeMedia(browser);} catch { /* Resource Timing remains available in the frame. */ }
browser.runtime.onMessage.addListener((message,sender)=>{
  if(!sender.tab || !parseHttpUrl(sender.url || sender.tab.url)) return;
  if(message.action==='sources')return Promise.resolve(sources(sender));
  if(message.action==='status' ? typeof message.jobId!=='string' : (!['probe','enqueue'].includes(message.action) || !parseHttpUrl(message.url))) return;
  return browser.storage.local.get('pairKey').then(async ({pairKey})=>{
    if(!pairKey)return {stage:'Masaüstüne aktarım',error:'Safari araç çubuğundaki Kelebek simgesinden uygulamayı eşleştirin.'};
    try{return await browser.runtime.sendNativeMessage('tr.kelebek.indir',{key:pairKey,request:message})}
    catch{return {stage:'Masaüstüne aktarım',error:'Kelebek’e ulaşılamadı. Uygulamayı açıp eşleştirmeyi kontrol edin.'}}
  });
});
