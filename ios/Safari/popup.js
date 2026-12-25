function detect() {
  const results = [];
  const videos = [...document.querySelectorAll("video")];
  let blocked = false, stream=false, local=false;
  const origins=[];
  for(const frame of document.querySelectorAll("iframe[src]")){
    try{
      const u=new URL(frame.src);
      if(u.protocol==="https:" && u.origin!==location.origin && !u.port)origins.push(u.origin);
    }catch{}
  }
  const embedded=origins.length>0;
  const seen=new Set();
  function add(link,quality=""){
    let u;
    try{u=new URL(link)}catch{return}
    if(u.protocol!=="https:" || u.username || u.password || seen.has(u.href))return;
    if(/\.(m3u8|mpd)$/i.test(u.pathname)){stream=true;return}
    if(!/\.(mp4|mov|m4v)$/i.test(u.pathname) && !quality)return;
    seen.add(u.href);
    results.push({url:u.href,title:u.hostname+quality});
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
  for (const v of videos) {
    if(code && !matches(v))continue;
    if (v.mediaKeys || v.controlsList?.contains("nodownload")) {blocked=true;continue;}
    const current=v.currentSrc || v.src;
    if(current?.startsWith("blob:"))local=true;
    add(current,v.videoHeight ? " · "+v.videoHeight+"p":"");
    for(const source of v.querySelectorAll("source[src]"))add(source.src);
  }
  // Only use resource timing for a single, unrestricted blob player.
  if(local && !blocked && !code && videos.length===1 && !results.length){
    const entries=performance.getEntriesByType("resource").filter(e=>["video","fetch","xmlhttprequest"].includes(e.initiatorType));
    const files=new Set();
    for(const e of entries){
      let u;try{u=new URL(e.name)}catch{continue}
      if(/\.(m3u8|mpd)$/i.test(u.pathname))stream=true;
      if(/\.mp4$/i.test(u.pathname) && !/[?&](range|bytestart|byteend)=/i.test(e.name))files.add(e.name);
    }
    if(!stream && files.size===1)add([...files][0]," · MP4 adayı");
  }
  if(!blocked && location.protocol==="https:" && /(^|\.)(threads\.(com|net)|instagram\.com|youtube\.com|youtu\.be|tiktok\.com|facebook\.com|fb\.watch|x\.com|twitter\.com)$/i.test(location.hostname)){
    results.push({url:location.href,title:"Gönderi bağlantısı"});
  }
  return {items:results.slice(0,16),blocked,stream,local,embedded,origins,origin:location.origin};
}
async function main(){
  const [tab]=await browser.tabs.query({active:true,currentWindow:true});
  const scan=allFrames=>browser.scripting.executeScript({target:{tabId:tab.id,allFrames},func:detect});
  let frames;
  try{frames=await scan(true)}catch{frames=await scan(false)}
  const data=frames.map(f=>f.result).filter(Boolean);
  const items=[...new Map(data.flatMap(f=>f.items).map(x=>[x.url,x])).values()];
  const status=document.querySelector("p");
  status.textContent=items.length ? "İndirme izniniz olan videoyu seçin.":
    data.some(f=>f.blocked) ? "Oynatıcı indirmeye izin vermiyor.":
    data.some(f=>f.stream) ? "HLS veya DASH akışı bulundu. iPhone sürümü bunu tek dosyaya çeviremiyor.":
    data.some(f=>f.embedded) ? "Gömülü oynatıcı bulundu. Safari’de oynatıcının sitesine de izin verip tekrar deneyin.":
    data.some(f=>f.local) ? "Oynatıcı geçici bir adres kullanıyor. Aktarılabilir MP4 bulunamadı.":
    "Oynatmayı başlatıp tekrar deneyin.";
  if(!items.length && browser.permissions?.request){
    const scanned=new Set(data.map(f=>f.origin));
    for(const origin of new Set(data.flatMap(f=>f.origins||[]))){
      if(scanned.has(origin))continue;
      const grant=document.createElement("button");
      grant.textContent=new URL(origin).hostname+" için izin iste";
      grant.onclick=async()=>{
        try{
          if(await browser.permissions.request({origins:[origin+"/*"]})){
            document.querySelector("div").replaceChildren();
            await main();
          }else status.textContent="Oynatıcı izni verilmedi.";
        }catch{status.textContent="Safari’den oynatıcı sitesi için izin verin."}
      };
      document.querySelector("div").append(grant);
    }
  }
  for(const item of items.slice(0,24)){
    const button=document.createElement("button");
    button.textContent=item.title;
    button.onclick=async()=>{
      button.disabled=true;
      try {
        const reply=await browser.runtime.sendNativeMessage("tr.kelebek.indir.mobile",{url:item.url});
        status.textContent=reply?.ok ? "Kelebek’e eklendi. Uygulamayı açıp indirmeyi başlatın." : reply?.error || "Aktarım onaylanmadı.";
      }catch{status.textContent="Kelebek bağlantısı kurulamadı.";}
      finally{button.disabled=false;}
    };
    document.querySelector("div").append(button);
  }
}
main().catch(()=>{document.querySelector("p").textContent="Safari’de bu sayfa için Kelebek’e izin verin.";});
