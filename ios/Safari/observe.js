(()=>{
  // Keep only playlist evidence in the authorized player frame. Resource timing
  // can evict the first requests before a user opens the extension.
  if(!globalThis.__kelebekLists && typeof PerformanceObserver==="function"){
    const lists=new Map();
    const observer=new PerformanceObserver(batch=>{
      for(const e of batch.getEntries()){
        let u;
        try{u=new URL(e.name)}catch{continue}
        if(u.origin!==location.origin || u.protocol!=="https:" || u.username || u.password ||
           !(/\.m3u8$/i.test(u.pathname) || /mpegurl/i.test(e.contentType||"")))continue;
        lists.delete(u.href);
        lists.set(u.href,{name:u.href,responseEnd:e.responseEnd,responseStatus:e.responseStatus,
          initiatorType:e.initiatorType,contentType:e.contentType});
        if(lists.size>24)lists.delete(lists.keys().next().value);
      }
    });
    try{
      observer.observe({type:"resource",buffered:true});
      globalThis.__kelebekLists=lists;
      addEventListener("pagehide",()=>{observer.disconnect();lists.clear();delete globalThis.__kelebekLists},{once:true});
    }catch{observer.disconnect()}
  }
})();
