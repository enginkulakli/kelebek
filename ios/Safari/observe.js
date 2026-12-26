(()=>{
  if(globalThis.__kelebekLists || typeof PerformanceObserver!=="function")return;
  const lists=new Map(), recent=new Map(), hints=new Map();
  function keep(map,key,value,limit){
    map.delete(key);
    map.set(key,value);
    if(map.size>limit)map.delete(map.keys().next().value);
  }
  function accept(e){
    if(e.responseStatus && e.responseStatus!==200)return;
    let u;
    try{u=new URL(e.name)}catch{return}
    if(u.origin!==location.origin || u.protocol!=="https:" || u.username || u.password)return;
    const entry={name:u.href,responseEnd:e.responseEnd,responseStatus:e.responseStatus,
      initiatorType:e.initiatorType,contentType:e.contentType};
    if(!/\.m3u8$/i.test(u.pathname) && !/mpegurl/i.test(e.contentType||"")){
      if(!["fetch","xmlhttprequest"].includes(e.initiatorType))return;
      keep(recent,u.href,entry,64);
      if(!hints.has(u.href))return;
      entry.contentType="application/vnd.apple.mpegurl";
    }
    keep(lists,u.href,entry,24);
  }
  // Fetch headers may arrive before the resource timing entry, XHR after it.
  function hint(event){
    const url=event.detail;
    if(typeof url!=="string" || url.length>8192)return;
    keep(hints,url,true,24);
    if(recent.has(url))accept(recent.get(url));
  }
  const observer=new PerformanceObserver(batch=>batch.getEntries().forEach(accept));
  try{
    try{observer.observe({type:"resource",buffered:true})}
    catch{observer.observe({entryTypes:["resource"]})}
    globalThis.__kelebekLists=lists;
    document.addEventListener?.("kelebek-playlist-type",hint);
    addEventListener("pagehide",()=>{
      observer.disconnect();
      document.removeEventListener?.("kelebek-playlist-type",hint);
      lists.clear();recent.clear();hints.clear();delete globalThis.__kelebekLists;
    },{once:true});
  }catch{observer.disconnect()}
})();
