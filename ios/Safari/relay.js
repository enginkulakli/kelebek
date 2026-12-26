// Only isolated content scripts in this extension can send these messages.
browser.runtime.onMessage.addListener((message,sender)=>{
  if(!sender.tab || !/^browser-hls-(begin|chunk|commit|abort)$/.test(message?.action))return;
  const url=new URL(sender.url);
  if(url.protocol!=="https:")return;
  return browser.runtime.sendNativeMessage("tr.kelebek.indir.mobile",{
    ...message,origin:url.origin
  });
});
