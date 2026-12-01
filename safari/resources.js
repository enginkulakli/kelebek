function safariSources(){
 return [...new Set(performance.getEntriesByType('resource').filter(e=>performance.now()-e.startTime<90000).map(e=>e.name)
   .filter(s=>parseHttpUrl(s) && /\.(mp4|webm|m3u8|mpd)$/i.test(new URL(s).pathname)))];
}
