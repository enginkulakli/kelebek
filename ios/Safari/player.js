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
  player=globalThis.__kelebekPlayer ?? (videos.length===1?videos[0]:null);
  if(!canRead(player))return {};
  const src=player.currentSrc||player.src;
  if(!src || (!src.startsWith("blob:") && !urls.includes(src)))return {};
  // Only consider CDN manifests loaded by this player frame. The reader
  // separately verifies CORS for every playlist and segment.
  const allowed=new Set([src]);
  if(src.startsWith("blob:")){
    for(const e of [...(globalThis.performance?.getEntriesByType?.("resource")||[]),...(globalThis.__kelebekLists?.values()||[])]){
      if(urls.includes(e.name) && e.responseEnd>0 && (!e.responseStatus || e.responseStatus===200) &&
        ["fetch","xmlhttprequest","video"].includes(e.initiatorType))allowed.add(e.name);
    }
  }
  const candidates=[...new Set(urls.filter(url=>browserMedia.sameOrigin(url) || (allowed.has(url) && /^https:\/\//i.test(url))))].slice(0,8);
  const entries=await browserMedia.discover(candidates,
    candidates.includes(src)?src:null,new AbortController().signal,recentReads(candidates),allowed);
  for(const entry of entries)if(!entry.error)confirmed.set(entry.url,Date.now()/1000);
  if(entries.length && entries.every(entry=>entry.error?.http===404))
    return {choices:[],message:"Kalite listesi bulunamadı (HTTP 404). Sayfayı yenileyip videoyu oynatın ve yeniden tarayın."};
  if(!canRead(player))return {};
  const choices=[];
  // Independent VOD playlists from a pre-roll can survive the switch to the feature.
  const matching=entries.filter(e=>!e.error && e.snapshot && Number.isFinite(player.duration) && player.duration>0 &&
    Math.abs(e.snapshot.lines.reduce((sum,line)=>sum+(line.startsWith("#EXTINF:")?parseFloat(line.slice(8)):0),0)-player.duration)<=3);
  for(const entry of entries){
    if(entry.error)continue;
    if(entry.snapshot && Number.isFinite(player.duration) && player.duration>0 && !matching.includes(entry))continue;
    for(const choice of entry.choices){
      if(!choice.height && !choice.audio && !choice.expectsAudio && entries.length>1 &&
         !(matching.length===1 && matching[0]===entry))continue;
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
  if((op==="start" || op==="handoff") && !state.active){
    const choice=selected[index];
    if(!choice || !canRead(player) || (player.currentSrc||player.src)!==choice.src)
      return {message:"Oynatıcı değişti. Yeniden tarayın."};
    controller=new AbortController();
    paused=false;
    state.active=true;
    state.message="Listeler denetleniyor…";
    const stop=()=>controller.abort();
    player.addEventListener("encrypted",stop,{once:true});
    choice.iosNative=true;
    choice.handoff=op==="handoff";
    state.handoff=choice.handoff;
    let fallback="";
    choice.onBrowserOnly=reason=>{state.handoff=false;fallback=reason+" Safari ile devam ediliyor. ";state.message=fallback};
    choice.readSegment=readSegment;
    choice.retryChunkAck=true;
    const started=Date.now();
    let at=started,previous=0,speed="",finished=0,completedBytes=0;
    choice.makeTransmuxer=makeTransmuxer;
    choice.paused=()=>paused;
    browserMedia.transfer(crypto.randomUUID(),choice,controller.signal,(done,total,bytes)=>{
      const now=Date.now();
      if(now-at>=1000){
        const rate=(bytes-previous)*1000/(now-at)/1024;
        speed=" · "+(rate>=1024?(rate/1024).toFixed(1)+" MB/s":Math.round(rate)+" KB/s");
        at=now;previous=bytes;
      }
      const percent=done===total?"100":done/total<0.001 && bytes?"<0,1":(Math.floor(1000*done/total)/10).toLocaleString("tr-TR");
      if(done>finished){finished=done;completedBytes=bytes}
      const estimate=done>=2 && done<total?completedBytes*total/done:0;
      const rate=bytes/Math.max(1,(Date.now()-started)/1000);
      const seconds=rate>0?Math.ceil((estimate-bytes)/rate):0;
      const extra=estimate>bytes?" / ≈"+(estimate/1048576).toFixed(1)+" MB · Kalan ≈"+Math.floor(seconds/60)+":"+String(seconds%60).padStart(2,"0"):"";
      state.message=fallback+percent+"% · "+(bytes/1048576).toFixed(1)+" MB"+extra+speed;
    }).then(()=>{state.message=choice.handoff?"İndirme listesi kaydedildi. Sekmeyi kapatabilirsiniz. İndirmeyi başlatmak için Kelebek’i açın.":"Aktarıldı. Dosyayı doğrulamak için Kelebek’i açın.";})
      .catch(error=>{state.message=controller.signal.aborted?"İptal edildi.":error.message;})
      .finally(()=>{state.active=false;player.removeEventListener("encrypted",stop);});
  }
  return {message:state.message,active:state.active,handoff:state.handoff,paused};
};
globalThis.__kelebekVOD=state;

// Finish the network read before advancing the TS parser or writing any bytes.
// Retry only this segment, with a fresh idle deadline on each received slice.
async function readSegment(open,signal,range,index,checkpoint){
  const limit=24*1024*1024;
  for(let attempt=0;attempt<4;attempt++){
    await checkpoint();
    const controller=new AbortController();
    const cancel=()=>controller.abort();
    signal.addEventListener("abort",cancel,{once:true});
    let timer,reader;
    const reset=()=>{clearTimeout(timer);timer=setTimeout(cancel,45000)};
    try{
      if(signal.aborted)throw Error("İptal edildi.");
      reset();
      const response=await open(controller.signal);
      reader=response.body.getReader();
      const expected=range?range.end-range.start+1:Number(response.headers.get("Content-Length"));
      const pieces=[];
      let size=0;
      while(true){
        reset();
        const {done,value}=await reader.read();
        if(done)break;
        size+=value.length;
        if(size>limit)throw Object.assign(Error("Medya parçası 24 MB sınırını aşıyor."),{reason:"limit"});
        pieces.push(value);
      }
      if(!size || (expected>0 && expected!==size))throw Error("Eksik parça");
      return new Response(new Blob(pieces));
    }catch(error){
      if(signal.aborted)throw Error("İndirme iptal edildi.");
      if(!controller.signal.aborted && error.reason && !["network","cors-or-network"].includes(error.reason))throw error;
      if(attempt===3)throw Error((index+1)+". medya parçası dört denemede alınamadı. Bağlantı kesildi veya zaman aşımı oluştu.");
    }finally{
      clearTimeout(timer);
      signal.removeEventListener("abort",cancel);
      if(reader)await reader.cancel().catch(()=>{});
    }
    state.message=(index+1)+". parça yeniden alınıyor · "+(attempt+2)+"/4";
    await new Promise(resolve=>setTimeout(resolve,400*2**attempt));
  }
}
