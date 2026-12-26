(()=>{
  if(globalThis.__kelebekLists || typeof PerformanceObserver!=="function")return;
  const lists=new Map();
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
    if(!/\.m3u8$/i.test(u.pathname) && !/mpegurl/i.test(e.contentType||""))return;
    keep(lists,u.href,entry,24);
  }
  const observer=new PerformanceObserver(batch=>batch.getEntries().forEach(accept));
  try{
    try{observer.observe({type:"resource",buffered:true})}
    catch{observer.observe({entryTypes:["resource"]})}
    globalThis.__kelebekLists=lists;
    addEventListener("pagehide",()=>{
      observer.disconnect();
      lists.clear();delete globalThis.__kelebekLists;
    },{once:true});
  }catch{observer.disconnect()}
})();
