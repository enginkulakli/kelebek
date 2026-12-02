function safariSources(){
 return [...new Set(performance.getEntriesByType('resource').filter(e=>performance.now()-e.startTime<90000).filter(e=>mediaType(e.name,e.contentType)).map(e=>e.name)
   .filter(s=>parseHttpUrl(s)))];
}
