function detect() {
  const results = [];
  const roots=[document];
  // Open shadow roots are not included by document.querySelectorAll("video").
  for(const root of roots){
    for(const el of root.querySelectorAll("*")){
      if(el.shadowRoot && roots.length<64)roots.push(el.shadowRoot);
    }
  }
  const code=/(^|\.)threads\.(com|net)$/i.test(location.hostname) &&
    location.pathname?.match(/\/(?:post|t)\/([\w-]+)/)?.[1];
  function matches(v){
    for(let el=v.parentElement;el && el!==document.body;el=el.parentElement){
      const ids=Array.from(el.querySelectorAll('a[href*="/post/"],a[href*="/t/"]'),a=>{
        const u=new URL(a.href);
        if(!/(^|\.)threads\.(com|net)$/i.test(u.hostname))return null;
        return u.pathname.match(/\/(?:post|t)\/([\w-]+)/)?.[1];
      }).filter(Boolean);
      if(ids.length)return ids.every(id=>id===code);
    }
    return false;
  }
  const allVideos=roots.flatMap(root=>[...root.querySelectorAll("video")])
    .filter(v=>!/^((preRoll|vast)Video_)/i.test(v.id||"") &&
      !v.closest?.(".ima-ad-container,.video-ads,.jw-ads,.vjs-ad-playing,[data-ad-slot]"));
  // A skipped ad can stay in the DOM, or remain as a source on the same element.
  const eligible=allVideos.filter(v=>!v.ended && !v.hidden && (!code || matches(v)));
  const playing=eligible.filter(v=>v.paused===false && v.readyState>=2);
  const visible=playing.filter(v=>!v.getClientRects || v.getClientRects().length);
  const videos=visible.length?visible:playing.length?playing:eligible;
  globalThis.__kelebekPlayer=videos.length===1?videos[0]:null;
  const waiting=!!document.querySelector?.(".play-box-iframe #fimcnt .play-button")?.nodeType;
  const players=[];
  let blocked = false, stream=false, local=false;
  const origins=[],manifests=[];
  function observe(u,type="",current=false){
    if(/\.m3u8$/i.test(u.pathname) || /mpegurl/i.test(type)){
      stream=true;
      if(u.protocol==="https:" && (current || u.origin===location.origin) && !u.username && !u.password && !manifests.includes(u.href))
        manifests.push(u.href);
    }
  }
  for(const frame of roots.flatMap(root=>[...root.querySelectorAll("iframe[src]")])){
    try{
      const u=new URL(frame.src);
      if(u.protocol!=="https:" || u.port || u.username || u.password)continue;
      if(u.origin!==location.origin)origins.push(u.origin);
      if(frame.closest?.(".stplayer,.play-box-iframe") && !frame.closest?.("#reklamCodeiframe") &&
          frame.title==="Video Player")players.push(u.origin);
    }catch{}
  }
  const embedded=origins.length>0;
  const seen=new Set();
  function add(link,quality="",current=false){
    let u;
    try{u=new URL(link)}catch{return}
    if(u.protocol!=="https:" || u.username || u.password || seen.has(u.href))return;
    if(current){
      const type=globalThis.performance?.getEntriesByName?.(u.href)?.at(-1)?.contentType || "";
      const likely=/\/hls\//i.test(u.pathname) && !/\.(mp4|mov|m4v)$/i.test(u.pathname) && !/^video\/(mp4|quicktime|x-m4v)$/i.test(type);
      observe(u,likely?"application/vnd.apple.mpegurl":type,true);
      if(manifests.includes(u.href))return;
    }else observe(u);
    if(/\.(m3u8|mpd)$/i.test(u.pathname)){stream=true;return}
    if(!/\.(mp4|mov|m4v)$/i.test(u.pathname) && !quality)return;
    seen.add(u.href);
    const playerOrigin=current && location.protocol==="https:" && !location.port &&
      /\.(mp4|mov|m4v)$/i.test(u.pathname) ? location.origin : undefined;
    results.push({url:u.href,title:u.hostname+quality,playerOrigin,media:true});
  }
  for (const v of videos) {
    if (v.mediaKeys || v.controlsList?.contains("nodownload")) {blocked=true;continue;}
    const current=v.currentSrc || v.src;
    if(current?.startsWith("blob:"))local=true;
    add(current,v.videoHeight ? " · "+v.videoHeight+"p":"",true);
    if(!current && !v.srcObject)for(const source of v.querySelectorAll("source[src]"))add(source.src);
  }
  // Only use resource timing for a single, unrestricted blob player.
  if(local && !blocked && !code && videos.length===1 && !results.length){
    const entries=[...performance.getEntriesByType("resource"),...(globalThis.__kelebekLists?.values()||[])]
      .sort((a,b)=>(b.responseEnd||0)-(a.responseEnd||0));
    const files=new Set();
    const otherSources=new Set(roots.flatMap(root=>[...root.querySelectorAll("video")])
      .flatMap(v=>[v.currentSrc,v.src,...Array.from(v.querySelectorAll("source[src]"),s=>s.src)]));
    // A blob can replace a playlist on the same element. Only suppress old
    // direct files here. Playlist candidates still need VOD/duration checks.
    const previous=globalThis.__kelebekPreviousMedia;
    const cutoff=globalThis.__kelebekMediaBoundary||0;
    for(const e of entries){

      let u;try{u=new URL(e.name)}catch{continue}
      const observedCDN=e.responseEnd>0 && (!e.responseStatus || e.responseStatus===200) &&
        ["fetch","xmlhttprequest","video"].includes(e.initiatorType) && !u.port &&
        /\.[a-z]{2,}$/i.test(u.hostname) && !/\.(local|internal|localhost)$/i.test(u.hostname);
      observe(u,e.contentType,observedCDN);
      if(/\.(m3u8|mpd)$/i.test(u.pathname))stream=true;
      if(otherSources.has(e.name) || previous?.has(e.name) || (cutoff && e.responseEnd<=cutoff))continue;
      if(["video","fetch","xmlhttprequest"].includes(e.initiatorType) && /\.mp4$/i.test(u.pathname) && !/[?&](range|bytestart|byteend)=/i.test(e.name))files.add(e.name);
    }
    if(!manifests.length){
      for(const source of videos[0].querySelectorAll("source[src]")){
        try{observe(new URL(source.src),source.type||"")}catch{}
      }
    }
    if(!stream && files.size===1)add([...files][0]," · MP4 adayı");
  }
  if(!blocked && location.protocol==="https:" && /(^|\.)(threads\.(com|net)|instagram\.com|youtube\.com|youtu\.be|tiktok\.com|facebook\.com|fb\.watch|x\.com|twitter\.com)$/i.test(location.hostname)){
    results.push({url:location.href,title:"Gönderi bağlantısı"});
  }
  return {playing:playing.length>0,manifests:blocked||videos.length!==1?[]:manifests,active:!!globalThis.__kelebekVOD?.active,waiting,players,videoCount:videos.length,items:results.slice(0,16),blocked,stream,local,embedded,origins,origin:location.origin};
}
// Resource Timing can omit the MIME type. Recover it from the same frame's
// HTTP cache only. Never replay arbitrary player requests over the network.
async function cachedLists(){
  const urls=new Set(), hints=new Set();
  const entries=[...(globalThis.__kelebekUnknown?.values()||[]),...performance.getEntriesByType("resource")];
  for(const e of entries.reverse()){
    if(!["fetch","xmlhttprequest","video"].includes(e.initiatorType) ||
       (e.responseStatus && e.responseStatus!==200))continue;
    let u;
    try{u=new URL(e.name)}catch{continue}
    if(u.protocol!=="https:" || u.origin!==location.origin || u.username || u.password ||
       /\.(ts|m4s|cmfv|cmfa|mp4|aac|jpg|png|webp)$/i.test(u.pathname))continue;
    if(/\/hls\/|\/(master|playlist|manifest)(?:[./]|$)/i.test(u.pathname) &&
       !/^(video|image)\//i.test(e.contentType||""))hints.add(u.href);
    else if(!e.contentType || /octet-stream|text\/plain/i.test(e.contentType))urls.add(u.href);
  }
  const candidates=[...hints,...urls].slice(0,12);
  const found=await Promise.all(candidates.map(async url=>{
    try{
      const req=new Request(url,{mode:"same-origin",cache:"only-if-cached",redirect:"error",credentials:"omit"});
      if(req.cache!=="only-if-cached")return;
      const response=await fetch(req);
      response.body?.cancel().catch(()=>{});
      if(response.status===200 && /^(application|audio)\/(x-|vnd\.apple\.)?mpegurl(?:;|$)/i.test(response.headers.get("content-type")||""))return url;
    }catch{}
  }));
  return [...new Set([...found.filter(Boolean),...hints])].slice(0,8);
}

async function main(granted=new Set()){
  const status=document.querySelector("p");
  const list=document.querySelector("div");
  list.replaceChildren?.();
  status.textContent="Video aranıyor…";
  const [tab]=await browser.tabs.query({active:true,currentWindow:true});
  // Install the same observer for already open pages after a user grants access.
  try {await browser.scripting.executeScript({target:{tabId:tab.id,allFrames:true},files:["observe.js"]})} catch {}
  const scan=allFrames=>browser.scripting.executeScript({target:{tabId:tab.id,allFrames},func:detect});
  let frames=[],partial=false;
  try {frames=await scan(true)} catch {partial=true}
  if(!frames.some(f=>f.result)){
    frames=await scan(false);
    partial=true;
  }
  let data=frames.map(f=>f.result).filter(Boolean);
  const top=frames.find(f=>f.frameId===0)?.result ?? data[0];
  // A lazy player shell may coexist with unrelated adverts and a trailer.
  // Follow only its own player and frames nested inside that player.
  if(top?.players?.length){
    const allowed=new Set(top.players);
    const remaining=new Set(data.filter(f=>f!==top));
    data=[{...top,origins:top.players,items:[],videoCount:0,blocked:false,local:false,stream:false}];
    let changed=true;
    while(changed){
      changed=false;
      for(const f of remaining){
        if(!allowed.has(f.origin))continue;
        remaining.delete(f);
        data.push(f);
        for(const child of f.origins||[])allowed.add(child);
        changed=true;
      }
    }
  }
  if(data.some(f=>f.playing))data=data.filter(f=>f.active || f.playing);
  const candidates=data.filter(f=>!f.blocked && f.videoCount===1);
  const player=candidates.find(f=>f.local || f.stream) || candidates[0];
  await earlyControl(top?.waiting ? null : player);
  if(!top?.players?.length && top?.waiting){
    status.textContent="Oynatıcı henüz yüklenmedi. Bu pencereyi kapatın, sayfadaki oynat düğmesine dokunun ve video başlayınca Kelebek’i açın.";
    const retry=document.createElement("button");
    retry.textContent="Yeniden tara";
    retry.onclick=()=>refresh(granted);
    list.append(retry);
    return;
  }
  for(const frame of frames){
    const f=frame.result;
    if(!f || !data.includes(f) || f.blocked || !Number.isInteger(frame.frameId))continue;
    if(!f.active && !f.manifests?.length && f.local && f.videoCount===1 && !f.items?.length){
      try{
        const hits=await browser.scripting.executeScript({target:{tabId:tab.id,frameIds:[frame.frameId]},func:cachedLists});
        const urls=hits.find(hit=>hit.frameId===frame.frameId)?.result;
        if(Array.isArray(urls) && urls.length){f.manifests=urls;f.stream=true}
      }catch{}
    }
    if(!f.active && !f.manifests?.length)continue;
    try {
      if(await showStream(tab.id,frame.frameId,f,status,list))return;
    }catch {status.textContent="Safari oynatıcıya erişemedi. Oynatmayı başlatıp yeniden tarayın.";return}
  }
  const items=[...new Map(data.flatMap(f=>f.items).map(x=>[x.url,x])).values()];
  if(!items.length){
    const scanned=new Set(data.map(f=>f.origin));
    const pending=[];
    let unavailable=partial || frames.some(f=>f.error);
    for(const origin of new Set(data.flatMap(f=>f.origins||[]))){
      if(scanned.has(origin))continue;
      const permission={origins:[origin+"/*"]};
      let allowed=granted.has(origin);
      if(!allowed && browser.permissions?.contains){
        try {allowed=await browser.permissions.contains(permission)} catch {}
      }
      if(allowed || !browser.permissions?.request){unavailable=true;continue}
      pending.push({origin,permission});
    }
    status.textContent=data.some(f=>f.blocked) ? "Oynatıcı indirmeye izin vermiyor.":
      data.some(f=>f.stream) ? "Bu akış için okunabilir bir HLS listesi bulunamadı.":
      data.some(f=>f.local) ? "Oynatıcı geçici bir adres kullanıyor. Okunabilir HLS listesi veya MP4 bulunamadı.":
      data.some(f=>f.videoCount) ? "Video bulundu ancak dosya adresi henüz hazır değil. Oynatmayı başlatıp yeniden tarayın.":
      pending.length ? "Bazı gömülü sayfalar taranamadı. Yalnızca tanıdığınız oynatıcıya izin verin.":
      unavailable ? "Safari bazı çerçeveleri tarayamadı. Sayfayı yenileyin ve videoyu oynatıp yeniden tarayın.":
      "Video bulunamadı. Oynatmayı başlatıp yeniden tarayın.";
    if(!data.some(f=>f.blocked || f.stream || f.local || f.videoCount)){
      for(const {origin,permission} of pending){
        const grant=document.createElement("button");
        grant.textContent=new URL(origin).hostname+" için izin iste";
        grant.onclick=async()=>{
          try {
            if(!await browser.permissions.request(permission)){
              status.textContent="Oynatıcı izni verilmedi.";
              return;
            }
            granted.add(origin);
          } catch {status.textContent="Safari bu site için izin isteğini açamadı.";return}
          await refresh(granted);
        };
        list.append(grant);
      }
    }
    const retry=document.createElement("button");
    retry.textContent="Yeniden tara";
    retry.onclick=()=>refresh(granted);
    list.append(retry);
    return;
  }
  status.textContent="İndirme izniniz olan videoyu seçin.";
  for(const item of items.slice(0,24)){
    const button=document.createElement("button");
    button.textContent=item.title;
    button.onclick=async()=>{
      button.disabled=true;
      try {
        if(item.media){
          const fresh=await scan(!partial);
          const live=fresh.map(f=>f.result).filter(Boolean);
          if(!live.some(f=>!f.blocked && (!live.some(row=>row.playing) || f.playing) &&
             f.items.some(x=>x.url===item.url && x.playerOrigin===item.playerOrigin))){
            status.textContent="Oynatıcı değişti. Pencereyi kapatıp asıl video oynarken yeniden açın.";
            return;
          }
        }
        const reply=await browser.runtime.sendNativeMessage("tr.kelebek.indir.mobile",{url:item.url,playerOrigin:item.playerOrigin});
        status.textContent=reply?.ok ? "Kelebek’e eklendi. Uygulamayı açıp indirmeyi başlatın." : reply?.error || "Aktarım onaylanmadı.";
      }catch{status.textContent="Kelebek bağlantısı kurulamadı.";}
      finally{button.disabled=false;}
    };
    document.querySelector("div").append(button);
  }
}
async function showStream(tabId,frameId,f,status,list){
  const target={tabId,frameIds:[frameId]};
  const invoke=async(func,...args)=>{
    const [reply]=await browser.scripting.executeScript({target,func,args});
    if(!reply?.result)throw Error("Oynatıcı kapandı.");
    return reply.result;
  };
  const add=(title,action)=>{
    const button=document.createElement("button");
    button.textContent=title;
    button.onclick=()=>action().catch(()=>{status.textContent="Oynatıcıya ulaşılamadı. Sayfayı yenileyin."});
    list.append(button);
  };
  async function control(op,index){
    const update=await invoke((op,i)=>globalThis.__kelebekVOD.control(op,i),op,index??-1);
    status.textContent=update.message+(update.active && !update.handoff?" · Safari sekmesini açık tutun.":"");
    list.replaceChildren();
    if(update.active){
      add(update.paused?"Devam et":"Duraklat",()=>control(update.paused?"resume":"pause"));
      add("İptal",()=>control("cancel"));
      clearTimeout(control.timer);
      control.timer=setTimeout(()=>control("status").catch(()=>{status.textContent="Oynatıcı kapandı."}),1200);
    }else add("Yeniden tara",()=>refresh());
  }
  if(f.active){await control("status");return true}
  await browser.scripting.executeScript({target,files:["ios-player.js"]});
  const result=await invoke(urls=>globalThis.__kelebekVOD.scan(urls),f.manifests);
  if(result.active){await control("status");return true}
  if(!result.choices?.length && !result.message)return false;
  status.textContent=result.message||"İndirme izniniz olan kaliteyi seçin. İndirmeyi başlatmak için ardından Kelebek’i açın.";
  const labels=new Set();
  for(const item of result.choices||[]){
    if(labels.has(item.label))continue;
    labels.add(item.label);
    add(item.label+" · İndir",()=>control("handoff",item.index));
  }
  add("Yeniden tara",()=>refresh());
  return true;
}
async function refresh(granted){
  await earlyControl(null);
  try {await main(granted)}
  catch {
    document.querySelector("p").textContent="Safari bu sayfayı tarayamadı. Sayfayı yenileyip tekrar deneyin.";
    const retry=document.createElement("button");
    retry.textContent="Yeniden tara";
    retry.onclick=()=>refresh(granted);
    document.querySelector("div").append(retry);
  }
}
refresh();

async function earlyControl(player){
  const button=document.querySelector("#early"), hint=document.querySelector("#hint");
  const api=browser.scripting;
  function render(label,note,action=null){
    button.textContent="Erken tarama · "+label;
    button.setAttribute?.("aria-pressed",label==="Açık"?"true":label==="Kapalı"?"false":"mixed");
    button.disabled=!action;
    button.onclick=action;
    hint.textContent=note;
  }
  if(!player?.origin?.startsWith("https://")){
    render("Oynatıcı bekleniyor","Videoyu başlatın ve yeniden tarayın.");
    return;
  }
  const host=new URL(player.origin).hostname;
  const id="kelebek-v2-"+host, matches=[player.origin+"/*"];
  if(!api?.registerContentScripts || !api.getRegisteredContentScripts || !api.unregisterContentScripts){
    render("Kullanılamıyor","Safari açılışta taramayı desteklemiyor. Oynatırken yeniden tarayın.");
    return;
  }
  const pref="off:"+host;
  async function register(){
    await api.registerContentScripts([{id,matches,allFrames:true,runAt:"document_start",
      js:["observe.js"],persistAcrossSessions:true}]);
    return "İlk kullanım için sayfayı bir kez yenileyin.";
  }
  async function sync(note=""){
    try {
      const ids=[id];
      const scripts=await api.getRegisteredContentScripts({ids});
      const registered=scripts.some(script=>script.id===id);
      const permitted=browser.permissions?.contains ? await browser.permissions.contains({origins:matches}):registered;
      const allowed=registered && permitted;
      if(!registered && permitted && !note && !globalThis.localStorage?.getItem(pref)){
        try{return sync(await register())}catch{note="Otomatik tarama açılamadı."}
      }
      render(allowed?"Açık":"Kapalı",host+" · "+(note || (allowed?"Kapatmak için dokunun.":"Açmak için dokunun.")),async()=>{
        button.disabled=true;
        try {
          if(allowed){
            await api.unregisterContentScripts({ids:scripts.filter(s=>ids.includes(s.id)).map(s=>s.id)});
          }else{
            if(browser.permissions?.request && !await browser.permissions.request({origins:matches})){
              return sync("Site izni verilmedi.");
            }
            globalThis.localStorage?.removeItem(pref);
            if(!registered)return sync(await register());
          }
          if(allowed)globalThis.localStorage?.setItem(pref,"1");
          await sync("Değişikliğin uygulanması için sayfayı yenileyin.");
        }catch{await sync("Ayar değiştirilemedi. Safari site iznini kontrol edin.")}
      });
    }catch{render("Durum okunamadı",host+" · Tekrar denemek için dokunun.",()=>sync())}
  }
  await sync();
}
