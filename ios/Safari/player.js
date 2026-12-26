// Included inside the same isolated closure as the desktop Safari VOD reader.
const existing=globalThis.__kelebekVOD;
if(existing?.active)return;
let controller, paused=false, selected=[], player;
const state={active:false,message:""};
// Resource timing without a response status cannot establish a successful request.
// Keep confirmed playlist reads in this isolated frame only, including on rescan.
const confirmed=existing?.confirmed || new Map();
state.confirmed=confirmed;
function recentReads(urls){
  const now=Date.now()/1000;
  const timing=globalThis.performance;
  if(Number.isFinite(timing?.timeOrigin)){
    for(const e of [...timing.getEntriesByType("resource"),...(globalThis.__kelebekLists?.values()||[])]){
      if(!urls.includes(e.name) || e.responseStatus!==200 ||
         !(["video","fetch","xmlhttprequest","other"].includes(e.initiatorType) || /mpegurl/i.test(e.contentType||"")) ||
         !Number.isFinite(e.responseEnd) || e.responseEnd<=0)continue;
      const at=(timing.timeOrigin+e.responseEnd)/1000;
      if(at<=now && now-at<30 && at>(confirmed.get(e.name)||0))confirmed.set(e.name,at);
    }
  }
  for(const [url,at] of confirmed)if(now-at>=30 || now<at)confirmed.delete(url);
  return urls.filter(url=>confirmed.has(url)).map(url=>({url,at:confirmed.get(url),method:"network",http:200}));
}
function canRead(v){
  return v && !v.mediaKeys && !v.controlsList?.contains("nodownload") && v.isConnected;
}
state.scan=async function(urls){
  if(state.active)return {message:state.message,active:true};
  selected=[];
  const videos=document.querySelectorAll("video");
  player=videos.length===1?videos[0]:null;
  if(!canRead(player))return {};
  const src=player.currentSrc||player.src;
  if(!src || (!src.startsWith("blob:") && !urls.includes(src)))return {};
  const candidates=[...new Set(urls.filter(browserMedia.sameOrigin))].slice(0,8);
  const entries=await browserMedia.discover(candidates,
    candidates.includes(src)?src:null,new AbortController().signal,recentReads(candidates));
  for(const entry of entries)if(!entry.error)confirmed.set(entry.url,Date.now()/1000);
  if(entries.length && entries.every(entry=>entry.error?.http===404))
    return {choices:[],message:"Kalite listesi bulunamadı (HTTP 404). Sayfayı yenileyip videoyu oynatın ve yeniden tarayın."};
  if(!canRead(player))return {};
  const choices=[];
  for(const entry of entries){
    if(entry.error)continue;
    for(const choice of entry.choices){
      if(!choice.height && !choice.audio && !choice.expectsAudio && entries.length>1)continue;
      selected.push({...choice,playerDuration:player.duration,src});
      choices.push({index:selected.length-1,label:(choice.height?choice.height+"p":"Özgün kalite")+" · HLS"+(choice.turkish?" · Türkçe":"")});
    }
  }
  return {choices,message:choices.length?"":entries.find(e=>e.error)?.error.message||"Uygun HLS listesi bulunamadı."};
};
state.control=function(op,index){
  if(op==="pause")paused=true;
  if(op==="resume")paused=false;
  if(op==="cancel")controller?.abort();
  if(op==="start" && !state.active){
    const choice=selected[index];
    if(!choice || !canRead(player) || (player.currentSrc||player.src)!==choice.src)
      return {message:"Oynatıcı değişti. Yeniden tarayın."};
    controller=new AbortController();
    paused=false;
    state.active=true;
    state.message="Listeler denetleniyor…";
    const stop=()=>controller.abort();
    player.addEventListener("encrypted",stop,{once:true});
    choice.retryChunkAck=true;
    choice.makeTransmuxer=makeTransmuxer;
    choice.paused=()=>paused;
    browserMedia.transfer(crypto.randomUUID(),choice,controller.signal,(done,total,bytes)=>{
      state.message=Math.floor(100*done/total)+"% · "+(bytes/1048576).toFixed(1)+" MB";
    }).then(()=>{state.message="Aktarıldı. Dosyayı doğrulamak için Kelebek’i açın.";})
      .catch(error=>{state.message=controller.signal.aborted?"İptal edildi.":error.message;})
      .finally(()=>{state.active=false;player.removeEventListener("encrypted",stop);});
  }
  return {message:state.message,active:state.active,paused};
};
globalThis.__kelebekVOD=state;
