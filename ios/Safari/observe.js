(()=>{
  if(globalThis.__kelebekLists || typeof PerformanceObserver!=="function")return;
  const lists=new Map(), unknown=new Map();
  function keep(map,key,value,limit){
    map.delete(key);
    map.set(key,value);
    if(map.size>limit)map.delete(map.keys().next().value);
  }
  function accept(e){
    if(e.responseStatus && e.responseStatus!==200)return;
    let u;
    try{u=new URL(e.name)}catch{return}
    if(u.protocol!=="https:" || u.username || u.password)return;
    if(u.origin!==location.origin && !["fetch","xmlhttprequest","video"].includes(e.initiatorType))return;
    const entry={name:u.href,responseEnd:e.responseEnd,responseStatus:e.responseStatus,
      initiatorType:e.initiatorType,contentType:e.contentType};
    if(!/\.m3u8$/i.test(u.pathname) && !/mpegurl/i.test(e.contentType||"")){
      // Keep a separate window so segments cannot evict confirmed playlists.
      if(u.origin===location.origin && ["fetch","xmlhttprequest"].includes(e.initiatorType) &&
         !/\.(ts|m4s|cmfv|cmfa|mp4|aac|jpg|png|webp)$/i.test(u.pathname) &&
         (!e.contentType || /octet-stream|text\/plain/i.test(e.contentType)))
        keep(unknown,u.href,entry,24);
      return;
    }
    keep(lists,u.href,entry,24);
  }
  const observer=new PerformanceObserver(batch=>batch.getEntries().forEach(accept));
  try{
    try{observer.observe({type:"resource",buffered:true})}
    catch{observer.observe({entryTypes:["resource"]})}
    globalThis.__kelebekLists=lists;
    globalThis.__kelebekUnknown=unknown;
    const previous=globalThis.__kelebekPreviousMedia=new Set();
    const remember=event=>{
      const v=event.target;
      if(v?.tagName!=="VIDEO")return;
      const src=v.currentSrc||v.src;
      if(!src || src.startsWith("blob:"))return;
      previous.add(src);
      if(previous.size>24)previous.delete(previous.values().next().value);
    };
    const ended=event=>{
      remember(event);
      if(event.target?.tagName==="VIDEO" && document.querySelectorAll("video").length===1)
        globalThis.__kelebekMediaBoundary=performance.now();
    };
    document.addEventListener?.("playing",remember,true);
    document.addEventListener?.("ended",ended,true);
    addEventListener("pagehide",()=>{
      document.removeEventListener?.("playing",remember,true);
      document.removeEventListener?.("ended",ended,true);
      delete globalThis.__kelebekMediaBoundary;
      delete globalThis.__kelebekPreviousMedia;
      delete globalThis.__kelebekPlayer;
      observer.disconnect();
      unknown.clear();delete globalThis.__kelebekUnknown;
      lists.clear();delete globalThis.__kelebekLists;
    },{once:true});
  }catch{observer.disconnect()}
})();
