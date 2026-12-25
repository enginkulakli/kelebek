function detect() {
  const results = [];
  const videos = [...document.querySelectorAll("video")];
  let blocked = false;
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
    for(const link of [current,...[...v.querySelectorAll("source[src]")].map(s=>s.src)]) {
      if(!link || !link.startsWith("https://") || results.some(r=>r.url===link))continue;
      if(!/\.(mp4|mov|m4v)$/i.test(new URL(link).pathname)) continue;
      const quality=link===current && v.videoHeight ? " · "+v.videoHeight+"p":"";
      results.push({url:link,title:"Video "+(results.length+1)+quality});
    }
  }
  if(!blocked && location.protocol==="https:" && /(^|\.)(threads\.(com|net)|instagram\.com|youtube\.com|youtu\.be|tiktok\.com|facebook\.com|fb\.watch|x\.com|twitter\.com)$/i.test(location.hostname)){
    results.push({url:location.href,title:"Gönderi bağlantısı"});
  }
  return results.slice(0,16);
}
async function main(){
  const [tab]=await browser.tabs.query({active:true,currentWindow:true});
  const [frame]=await browser.scripting.executeScript({target:{tabId:tab.id},func:detect});
  const status=document.querySelector("p");
  status.textContent=frame?.result?.length ? "İndirme izniniz olan videoyu seçin.":"Uygun bir video bulunamadı. Oynatmayı başlatıp tekrar deneyin.";
  for(const item of frame?.result || []){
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
