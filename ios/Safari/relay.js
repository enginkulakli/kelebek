// Only isolated content scripts in this extension can send these messages.
browser.runtime.onMessage.addListener((message,sender)=>{
  if(!sender.tab || !/^browser-hls-(begin|chunk|commit|abort)$/.test(message?.action))return;
  const url=new URL(sender.url);
  if(url.protocol!=="https:")return;
  return browser.runtime.sendNativeMessage("tr.kelebek.indir.mobile",{
    ...message,origin:url.origin
  });
});

// Registrations from build 14 can survive an extension update.
async function retirePageScripts(){
  const api=browser.scripting;
  try{
    const scripts=await api.getRegisteredContentScripts();
    const ids=scripts.filter(s=>s.id.startsWith("kelebek-headers-") &&
      s.js?.includes("headers.js")).map(s=>s.id);
    if(ids.length)await api.unregisterContentScripts({ids});
  }catch{/* The legacy file is inert on platforms without registration APIs. */}
}
browser.runtime.onInstalled?.addListener(retirePageScripts);
browser.runtime.onStartup?.addListener(retirePageScripts);
retirePageScripts();
